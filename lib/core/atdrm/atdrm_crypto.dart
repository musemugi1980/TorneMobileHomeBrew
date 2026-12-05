/// atDRM pairing protocol mathematics
/// (docs/pixela-support-design.md section 3.1).
///
/// A port of the hardware-verified pairing implementation: stock
/// AES-128 ECB/CBC with padding disabled, plain MD5, lowercase hex
/// on the wire, big-endian integers. The protocol keys (K_int /
/// K_STORE) are never constants here — every function takes them
/// from the user-imported [AtdrmKeys].
///
/// Error codes mirror the original C return values: a positive
/// code is the device status byte passed through, -1 is bad args /
/// wrong length, -3 is an MD5 integrity-check failure.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

import 'atdrm_key_store.dart';

/// An atDRM protocol failure; [code] mirrors the C return value.
class AtdrmException implements Exception {
  const AtdrmException(this.code, [this.message = '']);

  final int code;
  final String message;

  @override
  String toString() =>
      'AtdrmException($code)${message.isEmpty ? '' : ': $message'}';
}

/// Source of random bytes; injectable for offline tests.
typedef AtdrmRandomBytes = Uint8List Function(int length);

Uint8List secureRandomBytes(int length) {
  final random = Random.secure();
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = random.nextInt(256);
  }
  return out;
}

Uint8List md5Bytes(List<int> data) =>
    pc.MD5Digest().process(Uint8List.fromList(data));

void _checkBlocks(List<int> data) {
  if (data.length % 16 != 0) {
    throw const AtdrmException(-1, 'length must be a multiple of 16');
  }
}

Uint8List _aesBlock(List<int> key, List<int> block, bool encrypt) {
  final engine = pc.AESEngine()
    ..init(encrypt, pc.KeyParameter(Uint8List.fromList(key)));
  final out = Uint8List(16);
  engine.processBlock(Uint8List.fromList(block), 0, out, 0);
  return out;
}

Uint8List atdrmAesEcbEncrypt(List<int> key, List<int> data) {
  _checkBlocks(data);
  final out = Uint8List(data.length);
  for (var i = 0; i < data.length; i += 16) {
    out.setRange(
        i, i + 16, _aesBlock(key, data.sublist(i, i + 16), true));
  }
  return out;
}

Uint8List atdrmAesEcbDecrypt(List<int> key, List<int> data) {
  _checkBlocks(data);
  final out = Uint8List(data.length);
  for (var i = 0; i < data.length; i += 16) {
    out.setRange(
        i, i + 16, _aesBlock(key, data.sublist(i, i + 16), false));
  }
  return out;
}

Uint8List atdrmAesCbcEncrypt(List<int> key, List<int> iv, List<int> data) {
  _checkBlocks(data);
  if (iv.length != 16) {
    throw const AtdrmException(-1, 'IV must be 16 bytes');
  }
  final out = Uint8List(data.length);
  var prev = Uint8List.fromList(iv);
  for (var i = 0; i < data.length; i += 16) {
    final block = Uint8List(16);
    for (var j = 0; j < 16; j++) {
      block[j] = data[i + j] ^ prev[j];
    }
    prev = _aesBlock(key, block, true);
    out.setRange(i, i + 16, prev);
  }
  return out;
}

Uint8List atdrmAesCbcDecrypt(List<int> key, List<int> iv, List<int> data) {
  _checkBlocks(data);
  if (iv.length != 16) {
    throw const AtdrmException(-1, 'IV must be 16 bytes');
  }
  final out = Uint8List(data.length);
  var prev = Uint8List.fromList(iv);
  for (var i = 0; i < data.length; i += 16) {
    final block = data.sublist(i, i + 16);
    final plain = _aesBlock(key, block, false);
    for (var j = 0; j < 16; j++) {
      out[i + j] = plain[j] ^ prev[j];
    }
    prev = Uint8List.fromList(block);
  }
  return out;
}

String atdrmBytesToHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Decodes hex, tolerating an optional `0x` prefix like the
/// original converter. Throws [AtdrmException] (-1) on bad input.
Uint8List atdrmHexToBytes(String text) {
  var s = text.trim();
  if (s.startsWith('0x') || s.startsWith('0X')) s = s.substring(2);
  if (s.length % 2 != 0) {
    throw const AtdrmException(-1, 'odd hex length');
  }
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final v = int.tryParse(s.substring(i * 2, i * 2 + 2), radix: 16);
    if (v == null) throw const AtdrmException(-1, 'invalid hex');
    out[i] = v;
  }
  return out;
}

Uint8List _notField(List<int> raw) {
  if (raw.length > 16) {
    throw const AtdrmException(-1, 'id longer than 16 bytes');
  }
  final field = Uint8List(16);
  field.setRange(0, raw.length, raw);
  for (var i = 0; i < 16; i++) {
    field[i] ^= 0xFF;
  }
  return field;
}

/// The 64-byte device-info block: BE32(0x01000000), BE32(value),
/// bitwise NOT of id1 and id2 (zero-padded to 16 bytes before the
/// NOT), then zeros.
Uint8List buildDeviceInfoBlock(int value, List<int> id1, List<int> id2) {
  final block = Uint8List(64);
  block.setRange(0, 4, [0x01, 0x00, 0x00, 0x00]);
  final v = ByteData(4)..setUint32(0, value & 0xFFFFFFFF, Endian.big);
  block.setRange(4, 8, v.buffer.asUint8List());
  block.setRange(8, 24, _notField(id1));
  block.setRange(24, 40, _notField(id2));
  return block;
}

/// Returns (clientId N, UID blob) for a fresh identity:
/// UID = AES-ECB-ENC(key = MD5(N || K_int), K_caller). The device,
/// knowing N and K_int, decrypts the UID to recover K_caller.
({Uint8List clientId, Uint8List uid}) createClientIdUid(
  AtdrmKeys keys,
  List<int> kCaller, {
  AtdrmRandomBytes rand = secureRandomBytes,
}) {
  if (kCaller.length != 16) {
    throw const AtdrmException(-1, 'K_caller must be 16 bytes');
  }
  final n = rand(16);
  final uid = atdrmAesEcbEncrypt(md5Bytes([...n, ...keys.kInt]), kCaller);
  return (clientId: n, uid: uid);
}

/// token = R4 || AES-ECB-ENC(key = MD5(R4 || K_caller), P).
Uint8List makeToken(
  List<int> p,
  List<int> kCaller, {
  AtdrmRandomBytes rand = secureRandomBytes,
}) {
  if (p.length != 16 || kCaller.length != 16) {
    throw const AtdrmException(-1, 'P and K_caller must be 16 bytes');
  }
  final r4 = rand(16);
  return Uint8List.fromList(
      [...r4, ...atdrmAesEcbEncrypt(md5Bytes([...r4, ...kCaller]), p)]);
}

/// Helper A: recover the wrapped 16-byte value from a token.
Uint8List unwrapToken(List<int> token, List<int> key) {
  if (token.length != 32) {
    throw const AtdrmException(-1, 'token must be 32 bytes');
  }
  return atdrmAesEcbDecrypt(
      md5Bytes([...token.sublist(0, 16), ...key]), token.sublist(16, 32));
}

/// P as persisted by the official app: AES-ECB under K_STORE.
Uint8List encryptPairingInfo(AtdrmKeys keys, List<int> p) {
  if (p.length != 16) {
    throw const AtdrmException(-1, 'P must be 16 bytes');
  }
  return atdrmAesEcbEncrypt(keys.kStore, p);
}

Uint8List decryptPairingInfo(AtdrmKeys keys, List<int> blob) {
  if (blob.length != 16) {
    throw const AtdrmException(-1, 'encrypted pairing info must be 16 bytes');
  }
  return atdrmAesEcbDecrypt(keys.kStore, blob);
}

/// The stateful pairing protocol (both rounds), mirroring the
/// verified client: request builders and response parsers with
/// the device status byte / digest checks intact.
class PairingProtocol {
  PairingProtocol(
    this.keys, {
    required List<int> kCaller,
    required this.value,
    required List<int> id1,
    required List<int> id2,
    this._rand = secureRandomBytes,
  })  : kCaller = Uint8List.fromList(kCaller),
        bOurs = buildDeviceInfoBlock(value, id1, id2) {
    if (kCaller.length != 16) {
      throw const AtdrmException(-1, 'K_caller must be 16 bytes');
    }
  }

  final AtdrmKeys keys;
  final Uint8List kCaller;
  final int value;
  final Uint8List bOurs;
  final AtdrmRandomBytes _rand;

  Uint8List? _r1;
  Uint8List? _r5;

  Uint8List? p;
  Uint8List? token;
  Uint8List? deviceKey;
  Uint8List? bDev;

  /// X_RequestPairing Request argument: 256 lowercase hex chars.
  String buildRequest1() {
    final r1 = _rand(16);
    final r2 = _rand(16);
    _r1 = r1;
    final plain80 = Uint8List.fromList([...kCaller, ...bOurs]);
    final plain96 = Uint8List.fromList(
        [...plain80, ...md5Bytes([...r1, ...r2, ...plain80])]);
    final ct = atdrmAesCbcEncrypt(md5Bytes([...r1, ...keys.kInt]), r2, plain96);
    return atdrmBytesToHex([...r1, ...r2, ...ct]);
  }

  /// Parses the round-1 Response; returns the 32-byte token.
  Uint8List parseResponse1(String respHex) {
    final r1 = _r1;
    if (r1 == null) {
      throw const AtdrmException(-1, 'buildRequest1 has not been called');
    }
    final resp = atdrmHexToBytes(respHex);
    if (resp.length != 148) {
      throw AtdrmException(
          -1, 'round-1 response must be 148 bytes, got ${resp.length}');
    }
    if (resp[0] != 0) {
      final code = resp[0] > 127 ? resp[0] - 256 : resp[0];
      throw AtdrmException(code, 'device status byte ${resp[0]}');
    }
    final r3 = resp.sublist(4, 20);
    final iv = resp.sublist(20, 36);
    final ct = resp.sublist(36, 148);
    final plain =
        atdrmAesCbcDecrypt(md5Bytes([...r1, ...r3, ...keys.kInt]), iv, ct);
    // Integrity: MD5(resp[0..36] || plain[0..96]) — corrected
    // against a real device response (see the Python original).
    if (!_equal(md5Bytes([...resp.sublist(0, 36), ...plain.sublist(0, 96)]),
        plain.sublist(96, 112))) {
      throw const AtdrmException(-3, 'round-1 response digest mismatch');
    }
    deviceKey = plain.sublist(0, 16);
    bDev = plain.sublist(16, 80);
    p = plain.sublist(80, 96);
    token = makeToken(p!, kCaller, rand: _rand);
    return token!;
  }

  /// X_AuthenticatePairing Request argument: 288 lowercase hex
  /// chars. Restores P by unwrapping [token] (helper A) first.
  String buildRequest2([List<int>? tokenArg]) {
    final tok = tokenArg ?? token;
    if (tok == null) {
      throw const AtdrmException(-1, 'no token: run round 1 first');
    }
    p = unwrapToken(tok, kCaller);
    final r5 = _rand(16);
    final r6 = _rand(16);
    _r5 = r5;
    final plain96 = Uint8List.fromList([...kCaller, ...bOurs, ...p!]);
    final plain112 = Uint8List.fromList(
        [...plain96, ...md5Bytes([...r5, ...r6, ...plain96])]);
    final ct = atdrmAesCbcEncrypt(md5Bytes([...r5, ...keys.kInt]), r6, plain112);
    return atdrmBytesToHex([...r5, ...r6, ...ct]);
  }

  /// Parses the round-2 Response; refreshes deviceKey / bDev.
  void parseResponse2(String respHex) {
    final r5 = _r5;
    if (r5 == null) {
      throw const AtdrmException(-1, 'buildRequest2 has not been called');
    }
    final resp = atdrmHexToBytes(respHex);
    if (resp.length != 132) {
      throw AtdrmException(
          -1, 'round-2 response must be 132 bytes, got ${resp.length}');
    }
    if (resp[0] != 0) {
      final code = resp[0] > 127 ? resp[0] - 256 : resp[0];
      throw AtdrmException(code, 'device status byte ${resp[0]}');
    }
    final r7 = resp.sublist(4, 20);
    final iv = resp.sublist(20, 36);
    final ct = resp.sublist(36, 132);
    final plain =
        atdrmAesCbcDecrypt(md5Bytes([...r5, ...r7, ...keys.kInt]), iv, ct);
    if (!_equal(md5Bytes([...resp.sublist(0, 36), ...plain.sublist(0, 80)]),
        plain.sublist(80, 96))) {
      throw const AtdrmException(-3, 'round-2 response digest mismatch');
    }
    deviceKey = plain.sublist(0, 16);
    bDev = plain.sublist(16, 80);
  }

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
