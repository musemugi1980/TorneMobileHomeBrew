/// AtdrmProxy against a local fake stream server speaking the
/// measured wire protocol (raw socket, chunked, encrypted
/// header + body built by a mirror-image encryptor). Verifies
/// the request shape, the decryption through the loopback
/// server, and the 503 surface. Synthetic values only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

final _p = List.generate(16, (i) => 0x50 + i);
final _nonce = List.generate(16, (i) => 0x60 + i);
final _uid = List.generate(16, (i) => 0x70 + i);
const _target = 'live.TB.557.7fe0.0400.at1&resolution=1280x720'
    '&videoBitrate=6000,6000,5500,5000&dualMono=LL&deliverymode=inside';

PairingSession _session() => PairingSession(
      kCaller: List.generate(16, (i) => i),
      value: 1,
      clientId: _nonce,
      uid: _uid,
      p: _p,
      token: List.generate(32, (i) => i),
      deviceKey: List.generate(16, (i) => i),
      bDev: List.generate(64, (i) => i),
    );

Uint8List _headerBlock(int period, List<int> baseKey) {
  final plain = Uint8List(188);
  plain[0] = 0x47;
  plain[8] = 1;
  final view = ByteData.sublistView(plain);
  view.setUint32(20, period, Endian.big);
  plain.setRange(24, 40, baseKey);
  plain.setRange(172, 188, md5Bytes(plain.sublist(0, 172)));
  final kh = md5Bytes([..._target.codeUnits, ..._p]);
  return Uint8List.fromList([
    ...plain.sublist(0, 12),
    ...atdrmAesCbcEncrypt(kh, _nonce, plain.sublist(12, 188)),
  ]);
}

Uint8List _encryptBody(
    List<int> plain, List<int> baseKey, int period, List<int> rawTail) {
  var key = md5Bytes([...baseKey, ...rawTail]);
  final out = BytesBuilder();
  var offset = 0;
  while (offset < plain.length) {
    final segLen = plain.length - offset < period
        ? plain.length - offset
        : period;
    final seg = plain.sublist(offset, offset + segLen);
    final ct = atdrmAesCbcEncrypt(key, _nonce, seg);
    out.add(ct);
    key = md5Bytes([...baseKey, ...ct.sublist(ct.length - 16)]);
    offset += segLen;
  }
  return out.takeBytes();
}

/// A one-connection fake device: records the request head,
/// then serves [response] and stays open like a live stream.
class _FakeDevice {
  ServerSocket? _server;
  Socket? _client;
  String requestHead = '';
  final Completer<void> requestSeen = Completer<void>();

  int get port => _server!.port;

  Future<void> start(List<int> Function() response) async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((socket) {
      _client = socket;
      final buf = BytesBuilder();
      socket.listen((data) {
        buf.add(data);
        final text = ascii.decode(buf.takeBytes(), allowInvalid: true);
        if (text.contains('\r\n\r\n')) {
          requestHead = text;
          if (!requestSeen.isCompleted) requestSeen.complete();
          socket.add(response());
        } else {
          buf.add(text.codeUnits);
        }
      });
    });
  }

  Future<void> close() async {
    _client?.destroy();
    await _server?.close();
  }
}

List<int> _chunked(List<int> body) {
  final out = BytesBuilder();
  void chunk(List<int> data) {
    out.add('${data.length.toRadixString(16)}\r\n'.codeUnits);
    out.add(data);
    out.add('\r\n'.codeUnits);
  }

  final third = body.length ~/ 3;
  chunk(body.sublist(0, third));
  chunk(body.sublist(third, third * 2));
  chunk(body.sublist(third * 2));
  return out.takeBytes();
}

void main() {
  test('proxy decrypts the stream end to end', () async {
    final baseKey = List.generate(16, (i) => 0x90 + i);
    const period = 160;
    final header = _headerBlock(period, baseKey);
    // A whole number of TS packets: the proxy's table patcher
    // forwards complete 188-byte packets only.
    final plainBody = Uint8List(188 * 4);
    for (var i = 0; i < plainBody.length; i++) {
      plainBody[i] = i % 188 == 0 ? 0x47 : (i * 13 + 5) & 0xff;
    }
    final cipherBody =
        _encryptBody(plainBody, baseKey, period, header.sublist(172, 188));
    final wireBody = [...header, ...cipherBody];

    final device = _FakeDevice();
    await device.start(() => [
          ...'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n'
              .codeUnits,
          ..._chunked(wireBody),
        ]);
    addTearDown(device.close);

    final proxy = await AtdrmProxy.connect(
      host: '127.0.0.1',
      port: device.port,
      requestTarget: _target,
      session: _session(),
    );
    addTearDown(proxy.stop);

    await device.requestSeen.future;
    expect(device.requestHead,
        contains('GET /$_target HTTP/1.1'));
    expect(device.requestHead,
        contains('AT-ClientUID: ${atdrmBytesToHex(_nonce)}'));
    expect(device.requestHead,
        contains('AT-ClientID: ${atdrmBytesToHex(_uid)}'));

    final client = HttpClient();
    final request = await client.getUrl(proxy.uri);
    final response = await request.close();
    // The stream is endless (a live broadcast): read exactly
    // the bytes the fake device sent, then stop.
    final received = BytesBuilder();
    await for (final data in response.timeout(const Duration(seconds: 10))) {
      received.add(data);
      if (received.length >= plainBody.length) break;
    }
    client.close(force: true);
    expect(received.takeBytes(), plainBody);
  });

  test('a 503 from the device surfaces as AtdrmUpstreamException', () async {
    final device = _FakeDevice();
    await device.start(() =>
        'HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n'
            .codeUnits);
    addTearDown(device.close);

    await expectLater(
      AtdrmProxy.connect(
        host: '127.0.0.1',
        port: device.port,
        requestTarget: _target,
        session: _session(),
      ),
      throwsA(isA<AtdrmUpstreamException>()
          .having((e) => e.statusCode, 'statusCode', 503)),
    );
  });
}
