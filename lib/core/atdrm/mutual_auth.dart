/// The X_ExchangeInfo mutual authentication that keeps a
/// PIXELA stream session alive (design section 17).
///
/// Measured on a POE-BR100-YB1 (2026-12-08): a stream with
/// no exchanges is closed by the device after about 60
/// seconds; exchanging every 20 seconds keeps it alive.
/// The wire form, confirmed against the vendor client's
/// implementation and the device's responses:
///
///   ctr counts up from the stream header's seed
///   ([AtdrmHeaderInfo.counterSeed]), +1 per exchange.
///   D = MD5(BE32(ctr) || X || P), where X is the header's
///   base key for the first exchange and the previous
///   response's Rdev afterwards.
///   ClientInformation = lowercase hex(D || Rm) — the
///   digest first; Rm is a fresh 16-byte random per
///   exchange, remembered for the response check.
///   ServerInformation = hex(Ddev || Rdev) with
///   Ddev = MD5(BE32(ctr) || Rm || P).
library;

import 'dart:async';
import 'dart:typed_data';

import '../diagnostics.dart';
import 'atdrm_crypto.dart';
import 'atdrm_stream.dart';

/// The mutual-auth state machine for one stream session.
class AtdrmMutualAuth {
  AtdrmMutualAuth({
    required List<int> p,
    required AtdrmHeaderInfo header,
    this._rand = secureRandomBytes,
  })  : _p = Uint8List.fromList(p),
        _x = header.baseKey,
        _counter = header.counterSeed & 0xFFFFFFFF {
    if (p.length != 16) {
      throw const AtdrmException(-1, 'P must be 16 bytes');
    }
  }

  final Uint8List _p;
  final AtdrmRandomBytes _rand;
  Uint8List _x;
  int _counter;
  Uint8List? _rm;

  /// The current counter value (the last exchange's).
  int get counter => _counter;

  /// Exchanges whose response verified successfully.
  int get exchanges => _exchanges;
  int _exchanges = 0;

  /// Builds the next ClientInformation: advances the
  /// counter and draws a fresh Rm. Until the response is
  /// accepted, [pendingClientInformation] keeps returning
  /// this same value — the vendor client re-sends the
  /// identical information after a failed exchange and
  /// only discards it on success (measured behaviour,
  /// design section 17).
  String buildClientInformation() {
    _counter = (_counter + 1) & 0xFFFFFFFF;
    final be = ByteData(4)..setUint32(0, _counter, Endian.big);
    final d = md5Bytes([...be.buffer.asUint8List(), ..._x, ..._p]);
    _rm = _rand(16);
    return _pending = atdrmBytesToHex([...d, ..._rm!]);
  }

  String? _pending;

  /// The ClientInformation awaiting a successful
  /// exchange, or null when the next tick must build one.
  String? get pendingClientInformation => _pending;

  /// Verifies a ServerInformation response. On success
  /// the response's Rdev becomes the next exchange's X
  /// and the pending information is discarded; returns
  /// true. Any mismatch or malformed value returns
  /// false and leaves the state untouched, so the same
  /// ClientInformation can be re-sent.
  bool acceptServerInformation(String responseHex) {
    final rm = _rm;
    if (rm == null || _pending == null) return false;
    final Uint8List resp;
    try {
      resp = atdrmHexToBytes(responseHex);
    } on AtdrmException {
      return false;
    }
    if (resp.length != 32) return false;
    final be = ByteData(4)..setUint32(0, _counter, Endian.big);
    final expect = md5Bytes([...be.buffer.asUint8List(), ...rm, ..._p]);
    for (var i = 0; i < 16; i++) {
      if (resp[i] != expect[i]) return false;
    }
    _x = Uint8List.fromList(resp.sublist(16, 32));
    _pending = null;
    _rm = null;
    _exchanges++;
    return true;
  }
}

/// Sends one ClientInformation and returns the device's
/// ServerInformation. Implementations throw on transport
/// failure or a missing response value.
typedef AtdrmExchange = Future<String> Function(String clientInformation);

/// Drives [AtdrmMutualAuth] exchanges on a fixed interval
/// for the life of one stream session (design section
/// 17). The first exchange fires one [interval] after
/// [start] — the vendor client's cadence. Failures are
/// logged and retried with the same ClientInformation on
/// the next tick; nothing is ever thrown into the
/// playback path, whose own error handling (the stream
/// ending) stays in charge of the visible outcome.
class AtdrmKeepalive {
  AtdrmKeepalive({
    required this.auth,
    required this.exchange,
    this.interval = const Duration(seconds: 20),
    this.diag = const DiagLog.none(),
  });

  final AtdrmMutualAuth auth;
  final AtdrmExchange exchange;
  final Duration interval;
  final DiagLog diag;

  Timer? _timer;
  bool _inFlight = false;

  bool get running => _timer != null;

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) => unawaited(tick()));
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }

  /// One exchange round, also driven directly by tests.
  /// Concurrent ticks collapse into one in-flight round.
  Future<void> tick() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final info = auth.pendingClientInformation ??
          auth.buildClientInformation();
      final String response;
      try {
        response = await exchange(info);
      } catch (e) {
        diag(DiagCategory.playback,
            'pixela keepalive: exchange failed ($e), '
            'retrying next tick');
        return;
      }
      if (auth.acceptServerInformation(response)) {
        diag(DiagCategory.playback,
            'pixela keepalive: exchange ${auth.exchanges} ok '
            '(ctr ${auth.counter})');
      } else {
        diag(DiagCategory.playback,
            'pixela keepalive: response rejected, '
            'retrying next tick');
      }
    } finally {
      _inFlight = false;
    }
  }
}
