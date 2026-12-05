/// Offline tests for the atDRM pairing mathematics, ported from
/// the verified Python original's self-tests. The device side is
/// simulated as the mirror image of the client, so a full round
/// trip checks byte layouts, key derivations and digest inputs
/// against each other. All keys are synthetic dummies.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

final _keys = AtdrmKeys(
  kInt: List.generate(16, (i) => i * 7 + 1),
  kStore: '0123456789abcdef'.codeUnits,
);

/// Deterministic byte source for tests (NOT for real use).
AtdrmRandomBytes makeRand(String tag) {
  var counter = 0;
  return (n) {
    final out = <int>[];
    while (out.length < n) {
      final ctr = ByteData(4)..setUint32(0, counter, Endian.big);
      out.addAll(md5Bytes([...tag.codeUnits, ...ctr.buffer.asUint8List()]));
      counter++;
    }
    return Uint8List.fromList(out.sublist(0, n));
  };
}

Uint8List _hex(String s) => atdrmHexToBytes(s);

class SimulatedDevice {
  SimulatedDevice(this._rand) {
    bDev = buildDeviceInfoBlock(
        0x11223344, 'SIMULATED-TUNER!'.codeUnits, 'DEVICE-ID-000001'.codeUnits);
  }

  final AtdrmRandomBytes _rand;
  final deviceKey = Uint8List.fromList(List.generate(16, (i) => 0xA0 + i));
  late final Uint8List bDev;
  Uint8List? p;
  Uint8List? kCaller;
  Uint8List? bClient;
  Uint8List? pSeenRound2;

  String _respond(List<int> rClient, List<int> plainData) {
    final rDev = _rand(16);
    final iv = _rand(16);
    final k = md5Bytes([...rClient, ...rDev, ..._keys.kInt]);
    final header = Uint8List.fromList([...Uint8List(4), ...rDev, ...iv]);
    final trailer = md5Bytes([...header.sublist(0, 36), ...plainData]);
    final ct = atdrmAesCbcEncrypt(k, iv, [...plainData, ...trailer]);
    return atdrmBytesToHex([...header, ...ct]);
  }

  String round1(String requestHex) {
    final req = atdrmHexToBytes(requestHex);
    expect(req.length, 128);
    final r1 = req.sublist(0, 16);
    final r2 = req.sublist(16, 32);
    final ct = req.sublist(32, 128);
    final plain =
        atdrmAesCbcDecrypt(md5Bytes([...r1, ..._keys.kInt]), r2, ct);
    expect(plain.sublist(80, 96),
        md5Bytes([...r1, ...r2, ...plain.sublist(0, 80)]));
    kCaller = plain.sublist(0, 16);
    bClient = plain.sublist(16, 80);
    p = _rand(16);
    return _respond(r1, [...deviceKey, ...bDev, ...p!]);
  }

  String round2(String requestHex) {
    final req = atdrmHexToBytes(requestHex);
    expect(req.length, 144);
    final r5 = req.sublist(0, 16);
    final r6 = req.sublist(16, 32);
    final ct = req.sublist(32, 144);
    final plain =
        atdrmAesCbcDecrypt(md5Bytes([...r5, ..._keys.kInt]), r6, ct);
    expect(plain.sublist(96, 112),
        md5Bytes([...r5, ...r6, ...plain.sublist(0, 96)]));
    expect(plain.sublist(0, 16), kCaller);
    expect(plain.sublist(16, 80), bClient);
    pSeenRound2 = plain.sublist(80, 96);
    expect(pSeenRound2, p);
    return _respond(r5, [...deviceKey, ...bDev]);
  }
}

void main() {
  group('AES known answers', () {
    test('FIPS-197 AES-128 vector via ECB', () {
      final key = _hex('000102030405060708090a0b0c0d0e0f');
      final pt = _hex('00112233445566778899aabbccddeeff');
      final ct = _hex('69c4e0d86a7b0430d8cdb78070b4c55a');
      expect(atdrmAesEcbEncrypt(key, pt), ct);
      expect(atdrmAesEcbDecrypt(key, ct), pt);
    });

    test('SP 800-38A CBC-AES128, all four blocks', () {
      final key = _hex('2b7e151628aed2a6abf7158809cf4f3c');
      final iv = _hex('000102030405060708090a0b0c0d0e0f');
      final pt = _hex('6bc1bee22e409f96e93d7e117393172a'
          'ae2d8a571e03ac9c9eb76fac45af8e51'
          '30c81c46a35ce411e5fbc1191a0a52ef'
          'f69f2445df4f9b17ad2b417be66c3710');
      final ct = _hex('7649abac8119b246cee98e9b12e9197d'
          '5086cb9b507219ee95db113a917678b2'
          '73bed6b8e3c1743b7116e69e22229516'
          '3ff1caa1681fac09120eca307586e1a7');
      expect(atdrmAesCbcEncrypt(key, iv, pt), ct);
      expect(atdrmAesCbcDecrypt(key, iv, ct), pt);
    });

    test('non-multiple-of-16 input is rejected', () {
      expect(() => atdrmAesEcbEncrypt(List.filled(16, 0), [1, 2, 3]),
          throwsA(isA<AtdrmException>()));
    });
  });

  group('buildDeviceInfoBlock', () {
    test('layout, including the 0xFF padding of short ids', () {
      final id1 = List.generate(16, (i) => i);
      final id2 = [1, 2, 3, 4];
      final block = buildDeviceInfoBlock(0x01020304, id1, id2);
      expect(block.length, 64);
      expect(block.sublist(0, 4), [1, 0, 0, 0]);
      expect(block.sublist(4, 8), [1, 2, 3, 4]);
      expect(block.sublist(8, 24), [for (final b in id1) b ^ 0xFF]);
      expect(block.sublist(24, 40),
          [for (final b in id2) b ^ 0xFF, ...List.filled(12, 0xFF)]);
      expect(block.sublist(40, 64), List.filled(24, 0));
    });

    test('oversize id is rejected', () {
      expect(() => buildDeviceInfoBlock(0, List.filled(17, 1), [1]),
          throwsA(isA<AtdrmException>()));
    });
  });

  test('createClientIdUid: the device side recovers K_caller', () {
    final kCaller = List.generate(16, (i) => 16 + i);
    final ids = createClientIdUid(_keys, kCaller, rand: makeRand('id-test'));
    expect(ids.clientId.length, 16);
    expect(ids.uid.length, 16);
    final recovered = atdrmAesEcbDecrypt(
        md5Bytes([...ids.clientId, ..._keys.kInt]), ids.uid);
    expect(recovered, kCaller);
  });

  test('token unwrap round trip', () {
    final kCaller = List.generate(16, (i) => 32 + i);
    final p = List.generate(16, (i) => 48 + i);
    final token = makeToken(p, kCaller, rand: makeRand('tok'));
    expect(token.length, 32);
    expect(unwrapToken(token, kCaller), p);
  });

  test('pairing-info (K_STORE) encryption round trip', () {
    final p = List.generate(16, (i) => 64 + i);
    final blob = encryptPairingInfo(_keys, p);
    expect(blob, atdrmAesEcbEncrypt(_keys.kStore, p));
    expect(decryptPairingInfo(_keys, blob), p);
  });

  group('PairingProtocol round trip against the simulated device', () {
    late SimulatedDevice device;
    late PairingProtocol client;
    late Uint8List clientId;
    late Uint8List uid;

    setUp(() {
      final kCaller = List.generate(16, (i) => i);
      final ids =
          createClientIdUid(_keys, kCaller, rand: makeRand('ids'));
      clientId = ids.clientId;
      uid = ids.uid;
      device = SimulatedDevice(makeRand('device'));
      client = PairingProtocol(
        _keys,
        kCaller: kCaller,
        value: 0x0BADF00D,
        id1: clientId,
        id2: uid,
        rand: makeRand('client'),
      );
    });

    test('full round trip', () {
      final req1 = client.buildRequest1();
      expect(req1.length, 256);
      final resp1 = device.round1(req1);
      expect(resp1.length, 296);
      final token = client.parseResponse1(resp1);
      expect(client.p, device.p);
      expect(client.deviceKey, device.deviceKey);
      expect(client.bDev, device.bDev);
      expect(device.kCaller, client.kCaller);
      expect(device.bClient, client.bOurs);
      expect(unwrapToken(token, client.kCaller), device.p);

      final req2 = client.buildRequest2();
      expect(req2.length, 288);
      final resp2 = device.round2(req2);
      expect(resp2.length, 264);
      client.parseResponse2(resp2);
      expect(device.pSeenRound2, device.p);
      expect(client.deviceKey, device.deviceKey);
      expect(client.bDev, device.bDev);
    });

    test('tampered response 1 fails the digest check (-3)', () {
      final resp = atdrmHexToBytes(device.round1(client.buildRequest1()));
      resp[100] ^= 0x01;
      expect(
        () => client.parseResponse1(atdrmBytesToHex(resp)),
        throwsA(isA<AtdrmException>()
            .having((e) => e.code, 'code', -3)),
      );
    });

    test('device status byte is passed through', () {
      final resp = atdrmHexToBytes(device.round1(client.buildRequest1()));
      resp[0] = 7;
      expect(
        () => client.parseResponse1(atdrmBytesToHex(resp)),
        throwsA(
            isA<AtdrmException>().having((e) => e.code, 'code', 7)),
      );
    });

    test('wrong-length response is rejected (-1)', () {
      client.buildRequest1();
      expect(
        () => client.parseResponse1(atdrmBytesToHex(List.filled(100, 0))),
        throwsA(
            isA<AtdrmException>().having((e) => e.code, 'code', -1)),
      );
    });

    test('tampered response 2 fails the digest check (-3)', () {
      client.parseResponse1(device.round1(client.buildRequest1()));
      final resp = atdrmHexToBytes(device.round2(client.buildRequest2()));
      resp[60] ^= 0x40;
      expect(
        () => client.parseResponse2(atdrmBytesToHex(resp)),
        throwsA(isA<AtdrmException>()
            .having((e) => e.code, 'code', -3)),
      );
    });
  });
}
