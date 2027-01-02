import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

/// A deterministic byte source so the exchanges are
/// reproducible: successive calls hand out successive
/// byte ranges.
AtdrmRandomBytes _makeRand(int start) {
  var next = start;
  return (n) {
    final out = Uint8List.fromList(List.generate(n, (i) => (next + i) & 0xFF));
    next += n;
    return out;
  };
}

Uint8List _be32(int v) =>
    (ByteData(4)..setUint32(0, v, Endian.big)).buffer.asUint8List();

AtdrmHeaderInfo _header(List<int> baseKey, int seed) => AtdrmHeaderInfo(
      period: 0,
      baseKey: Uint8List.fromList(baseKey),
      counterSeed: seed,
      rawTail: Uint8List(16),
      plain: Uint8List(188),
    );

/// The device side of the exchange, simulated from the
/// measured form (design section 17): it verifies the
/// client's D against its own X chain and answers
/// hex(Ddev || Rdev).
class _Device {
  _Device({required this.p, required List<int> baseKey, required int seed})
      : _x = Uint8List.fromList(baseKey),
        _ctr = seed;

  final Uint8List p;
  Uint8List _x;
  int _ctr;
  final _rand = _makeRand(0x80);
  int received = 0;

  String exchange(String clientInformation) {
    received++;
    final req = atdrmHexToBytes(clientInformation);
    expect(req.length, 32, reason: 'ClientInformation is 32 bytes');
    final d = req.sublist(0, 16);
    final rm = req.sublist(16, 32);
    _ctr = (_ctr + 1) & 0xFFFFFFFF;
    final expectD = md5Bytes([..._be32(_ctr), ..._x, ...p]);
    expect(d, expectD, reason: 'client D verifies on the device');
    final rdev = _rand(16);
    final ddev = md5Bytes([..._be32(_ctr), ...rm, ...p]);
    _x = rdev;
    return atdrmBytesToHex([...ddev, ...rdev]);
  }
}

void main() {
  final p = Uint8List.fromList(List.generate(16, (i) => 0x10 + i));
  final baseKey = List.generate(16, (i) => 0x40 + i);
  const seed = 0x11223344;

  group('AtdrmMutualAuth', () {
    test('three exchanges chain X through the responses', () {
      final device = _Device(p: p, baseKey: baseKey, seed: seed);
      final auth = AtdrmMutualAuth(
          p: p, header: _header(baseKey, seed), rand: _makeRand(0x20));
      for (var i = 0; i < 3; i++) {
        final info = auth.buildClientInformation();
        expect(info, info.toLowerCase(),
            reason: 'ClientInformation is lowercase hex');
        expect(auth.pendingClientInformation, info);
        expect(auth.acceptServerInformation(device.exchange(info)), isTrue);
        expect(auth.pendingClientInformation, isNull);
      }
      expect(auth.exchanges, 3);
      expect(auth.counter, seed + 3);
      expect(device.received, 3);
    });

    test('a wrong digest is rejected and the pending info survives', () {
      final device = _Device(p: p, baseKey: baseKey, seed: seed);
      final auth = AtdrmMutualAuth(
          p: p, header: _header(baseKey, seed), rand: _makeRand(0x20));
      final info = auth.buildClientInformation();
      final bad = atdrmBytesToHex(List.generate(32, (i) => 0xEE));
      expect(auth.acceptServerInformation(bad), isFalse);
      expect(auth.exchanges, 0);
      // The same information is still pending, and the
      // device (which counts the re-send as the same
      // exchange) still accepts it.
      expect(auth.pendingClientInformation, info);
      expect(auth.acceptServerInformation(device.exchange(info)), isTrue);
      expect(auth.exchanges, 1);
    });

    test('malformed responses are rejected', () {
      final auth = AtdrmMutualAuth(
          p: p, header: _header(baseKey, seed), rand: _makeRand(0x20));
      auth.buildClientInformation();
      expect(auth.acceptServerInformation('zz'), isFalse);
      expect(auth.acceptServerInformation('aabb'), isFalse);
      expect(auth.exchanges, 0);
    });

    test('accepting without a pending exchange is a no-op failure', () {
      final auth = AtdrmMutualAuth(p: p, header: _header(baseKey, seed));
      expect(auth.acceptServerInformation('aa' * 32), isFalse);
    });
  });

  group('AtdrmKeepalive', () {
    test('ticks exchange and stop ends them', () async {
      final device = _Device(p: p, baseKey: baseKey, seed: seed);
      final auth = AtdrmMutualAuth(
          p: p, header: _header(baseKey, seed), rand: _makeRand(0x20));
      final keepalive = AtdrmKeepalive(
        auth: auth,
        exchange: (info) async => device.exchange(info),
        interval: const Duration(milliseconds: 15),
      );
      keepalive.start();
      // Wait for the exchanges themselves, not a fixed time: on
      // a busy machine the ticks arrive late.
      final waited = Stopwatch()..start();
      while (device.received < 3 &&
          waited.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await keepalive.stop();
      final atStop = device.received;
      expect(atStop, greaterThanOrEqualTo(3));
      expect(auth.exchanges, atStop);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(device.received, atStop, reason: 'no ticks after stop');
    });

    test('a failed exchange is retried with the same information', () async {
      final seen = <String>[];
      var failuresLeft = 2;
      final device = _Device(p: p, baseKey: baseKey, seed: seed);
      final auth = AtdrmMutualAuth(
          p: p, header: _header(baseKey, seed), rand: _makeRand(0x20));
      final keepalive = AtdrmKeepalive(
        auth: auth,
        exchange: (info) async {
          seen.add(info);
          if (failuresLeft > 0) {
            failuresLeft--;
            throw StateError('device busy');
          }
          return device.exchange(info);
        },
        interval: const Duration(milliseconds: 10),
      );
      keepalive.start();
      // Wait for the fourth exchange itself, not a fixed time: on
      // a busy machine the ticks arrive late. The limit only
      // bounds a genuine failure.
      final waited = Stopwatch()..start();
      while (seen.length < 4 && waited.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await keepalive.stop();
      expect(seen.length, greaterThanOrEqualTo(4));
      expect(seen[0], seen[1], reason: 'first retry re-sends');
      expect(seen[1], seen[2], reason: 'second retry re-sends');
      expect(seen[3], isNot(seen[0]),
          reason: 'a success advances to a fresh information');
      expect(auth.exchanges, greaterThanOrEqualTo(1));
    });
  });
}
