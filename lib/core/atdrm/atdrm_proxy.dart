/// The atDRM loopback proxy (docs/pixela-support-design.md
/// section 5): opens the measured stream GET on a raw socket —
/// the request is byte-shaped like the hardware-proven client,
/// which an HTTP client would not reproduce — decrypts the
/// atDRM body as it arrives, and serves the plain TS to the
/// player over a loopback HTTP server. Stopping is upstream
/// disconnect only; the device has no stop action in the
/// measured flow.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../diagnostics.dart';
import '../errors.dart';
import 'atdrm_crypto.dart';
import 'atdrm_stream.dart';
import 'pairing.dart';
import 'ts_table_patch.dart';

/// The device answered the stream GET with a non-200 status.
/// The engine treats 503 as "session no longer accepted" and
/// runs the pairing ladder once (design section 5).
class AtdrmUpstreamException implements Exception {
  const AtdrmUpstreamException(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'AtdrmUpstreamException(HTTP $statusCode)';
}

class AtdrmProxy {
  AtdrmProxy._(this._socket, this._server, this._plain, this._subscription,
      this._diag, this.headerInfo);

  final Socket _socket;
  final HttpServer _server;
  final StreamController<Uint8List> _plain;
  final StreamSubscription<Uint8List>? _subscription;
  final DiagLog _diag;

  /// The validated stream header. The mutual-auth
  /// keep-alive (design section 17) seeds itself from it.
  final AtdrmHeaderInfo headerInfo;
  bool _stopped = false;
  bool _served = false;
  int _servedBytes = 0;

  /// The loopback URL the player reads.
  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/stream.ts');

  /// Connects to the device, issues the stream GET for
  /// [requestTarget] (the res path plus the quality query,
  /// exactly as it goes on the wire — it is also the content
  /// UID the header key derives from), and returns once the
  /// status is 200/206 and the atDRM header block has been
  /// decrypted and validated. Throws [AtdrmUpstreamException]
  /// for a non-200 status.
  static Future<AtdrmProxy> connect({
    required String host,
    required int port,
    required String requestTarget,
    required PairingSession session,
    Duration timeout = const Duration(seconds: 20),
    DiagLog diag = const DiagLog.none(),
  }) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    diag(DiagCategory.network,
        'atdrm proxy: GET /$requestTarget');
    final nonce = session.clientId;
    socket.add(utf8.encode('GET /$requestTarget HTTP/1.1\r\n'
        'Host: $host\r\n'
        'Accept: */*\r\n'
        'transferMode.dlna.org: Background\r\n'
        'AT-ClientUID: ${atdrmBytesToHex(nonce)}\r\n'
        'AT-ClientID: ${atdrmBytesToHex(session.uid)}\r\n'
        'Connection: Keep-alive\r\n'
        '\r\n'));

    final plain = StreamController<Uint8List>();
    final ready = Completer<AtdrmProxy>();
    final headBuf = BytesBuilder();
    var headDone = false;
    var chunked = false;
    ChunkedBodyParser? parser;
    final bodyBuf = BytesBuilder();
    AtdrmStreamDecryptor? decryptor;
    HttpServer? server;
    StreamSubscription<Uint8List>? subscription;
    var plainBytes = 0;
    var nextPlainMark = 1 << 20;
    // TS sync check over the decrypted stream (188-byte packets
    // starting with 0x47): the correctness proof the stream
    // probe used on the real device (704/704 packets synced).
    final syncTail = BytesBuilder();
    var syncPackets = 0;
    var syncOk = 0;
    // The delivered PMT does not describe the PIDs that carry
    // the elementary streams (measured on the real device);
    // rewrite it to match the stream before serving.
    final patcher = TsTablePatcher();
    var patchLogged = false;

    void addPlain(Uint8List pt) {
      final patched = patcher.feed(pt);
      final summary = patcher.patchSummary;
      if (summary != null && !patchLogged) {
        patchLogged = true;
        diag(DiagCategory.playback, summary);
      }
      if (patched.isEmpty) return;
      plain.add(patched);
      plainBytes += patched.length;
      syncTail.add(patched);
      final all = syncTail.takeBytes();
      final whole = all.length ~/ 188 * 188;
      for (var off = 0; off < whole; off += 188) {
        syncPackets++;
        if (all[off] == 0x47) syncOk++;
      }
      if (whole < all.length) syncTail.add(all.sublist(whole));
      if (plainBytes >= nextPlainMark) {
        diag(DiagCategory.playback,
            'atdrm proxy: $plainBytes plain bytes decrypted, '
            'TS sync $syncOk/$syncPackets packets');
        nextPlainMark += 1 << 20;
      }
    }

    void fail(Object error) {
      diag(DiagCategory.playback, 'atdrm proxy: failed: $error');
      if (!ready.isCompleted) {
        ready.completeError(error);
      } else if (!plain.isClosed) {
        plain.addError(error);
        plain.close();
      }
      socket.destroy();
    }

    void handleBody(List<int> data) {
      bodyBuf.add(data);
      if (decryptor == null) {
        if (bodyBuf.length < 188) return;
        final all = bodyBuf.takeBytes();
        final AtdrmHeaderInfo info;
        try {
          info = parseAtdrmHeader(all.sublist(0, 188), requestTarget,
              session.p, nonce);
        } on AtdrmException catch (e) {
          // The header's first 12 bytes travel unencrypted
          // by design; logging them (a stage/code-level
          // discriminator, no stream content) tells a
          // different body shape from a key mismatch —
          // the key only covers bytes 12 and on, so a
          // failure at byte 0 is structural (design
          // section 12).
          diag(DiagCategory.playback,
              'atdrm proxy: header rejected ($e), first bytes '
              '${atdrmBytesToHex(all.sublist(0, 12))}');
          rethrow;
        }
        decryptor = AtdrmStreamDecryptor.fromHeader(info, nonce);
        diag(DiagCategory.playback,
            'atdrm proxy: header ok, rotation period ${info.period}');
        if (all.length > 188) {
          final pt = decryptor!.decrypt(all.sublist(188));
          if (pt.isNotEmpty) addPlain(pt);
        }
        // Header validated: the stream is real. Start serving.
        unawaited(() async {
          try {
            server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
            final proxy = AtdrmProxy._(
                socket, server!, plain, subscription, diag, info);
            server!.listen(proxy._handleRequest);
            ready.complete(proxy);
          } catch (e) {
            fail(e);
          }
        }());
        return;
      }
      final pt = decryptor!.decrypt(data);
      if (pt.isNotEmpty) addPlain(pt);
    }

    subscription = socket.listen(
      (data) {
        try {
          if (!headDone) {
            headBuf.add(data);
            final all = headBuf.takeBytes();
            final end = _headerEnd(all);
            if (end < 0) {
              if (all.length > 65536) {
                fail(NasneError.parse('atdrm:stream',
                    cause: 'response headers too large'));
              } else {
                headBuf.add(all);
              }
              return;
            }
            final headText = ascii.decode(all.sublist(0, end));
            final lines = headText.split('\r\n');
            final status =
                int.tryParse(lines.first.split(' ').elementAt(1)) ?? 0;
            diag(DiagCategory.network,
                'atdrm proxy: upstream status $status, chunked follows');
            if (status != 200 && status != 206) {
              fail(AtdrmUpstreamException(status));
              return;
            }
            chunked = lines.any((l) =>
                l.toLowerCase().startsWith('transfer-encoding:') &&
                l.toLowerCase().contains('chunked'));
            if (chunked) parser = ChunkedBodyParser();
            headDone = true;
            final rest = all.sublist(end + 4);
            if (rest.isNotEmpty) {
              handleBody(parser?.feed(rest) ?? rest);
            }
            return;
          }
          handleBody(parser?.feed(data) ?? data);
        } on AtdrmException catch (e) {
          fail(e);
        } on FormatException catch (e) {
          fail(NasneError.parse('atdrm:stream', cause: e));
        }
      },
      onError: fail,
      onDone: () {
        diag(DiagCategory.playback,
            'atdrm proxy: upstream closed, $plainBytes plain bytes total');
        if (!ready.isCompleted) {
          fail(NasneError.unreachable('atdrm:stream',
              cause: 'device closed the connection before the header'));
        } else if (!plain.isClosed) {
          plain.close();
        }
      },
    );

    return ready.future.timeout(timeout, onTimeout: () {
      socket.destroy();
      throw NasneError.unreachable('atdrm:stream',
          cause: 'timed out waiting for the stream header');
    });
  }

  static int _headerEnd(List<int> bytes) {
    for (var i = 0; i + 3 < bytes.length; i++) {
      if (bytes[i] == 0x0d &&
          bytes[i + 1] == 0x0a &&
          bytes[i + 2] == 0x0d &&
          bytes[i + 3] == 0x0a) {
        return i;
      }
    }
    return -1;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    if (_served) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }
    _served = true;
    _diag(DiagCategory.playback,
        'atdrm proxy: player request (${request.method})');
    final response = request.response;
    // Unbuffered: a live stream must reach the player as it
    // decrypts, not when a buffer happens to fill (the DTCP
    // proxy learned the same lesson).
    response.bufferOutput = false;
    response.headers.contentType = ContentType('video', 'MP2T');
    response.headers.set('Connection', 'close');
    try {
      // Headers out immediately, then each decrypted chunk
      // with its own flush (the DTCP proxy's serving shape).
      await response.flush();
      await for (final chunk in _plain.stream) {
        _servedBytes += chunk.length;
        response.add(chunk);
        await response.flush();
      }
      await response.close();
      _diag(DiagCategory.playback,
          'atdrm proxy: serving completed, $_servedBytes bytes served');
    } catch (e) {
      _diag(DiagCategory.playback,
          'atdrm proxy: serving ended with an error after '
          '$_servedBytes bytes served: $e');
      // The player went away; tear the session down.
      unawaited(stop());
    }
  }

  /// Tears the session down: loopback server closed, upstream
  /// disconnected (the measured stop). Idempotent.
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    await _subscription?.cancel();
    _socket.destroy();
    await _server.close(force: true);
    if (!_plain.isClosed) await _plain.close();
  }
}
