/// atDRM stream wire format (design section 5): header block,
/// rotating-key body decryption and chunked framing, tested
/// against a mirror-image encryptor built on the same measured
/// scheme the Python stream client proved on the real device.
/// All keys and identities are synthetic dummies.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

final _p = List.generate(16, (i) => 0x50 + i);
final _nonce = List.generate(16, (i) => 0x60 + i);
const _target = 'live.TB.557.7fe0.0400.at1&resolution=1280x720';

Uint8List _buildHeaderBlock({
  required int period,
  required List<int> baseKey,
}) {
  final plain = Uint8List(188);
  plain[0] = 0x47;
  plain[8] = 1; // version 01 00 00 00
  final view = ByteData.sublistView(plain);
  view.setUint32(20, period, Endian.big);
  plain.setRange(24, 40, baseKey);
  view.setUint32(40, 0x11223344, Endian.big);
  plain.setRange(172, 188, md5Bytes(plain.sublist(0, 172)));
  final kh = md5Bytes([..._target.codeUnits, ..._p]);
  return Uint8List.fromList([
    ...plain.sublist(0, 12),
    ...atdrmAesCbcEncrypt(kh, _nonce, plain.sublist(12, 188)),
  ]);
}

/// Encrypts [plain] body bytes with the segment scheme: segment
/// keys MD5(baseKey || previous segment's last ciphertext
/// block), IV = nonce at each segment start, CBC inside.
Uint8List _encryptBody(
  List<int> plain,
  List<int> baseKey,
  int period,
  List<int> headerRawTail,
) {
  var key = md5Bytes([...baseKey, ...headerRawTail]);
  var lastBlock = headerRawTail;
  final out = BytesBuilder();
  var offset = 0;
  while (offset < plain.length) {
    final segLen = period == 0
        ? plain.length - offset
        : (plain.length - offset < period ? plain.length - offset : period);
    final seg = plain.sublist(offset, offset + segLen);
    final ct = atdrmAesCbcEncrypt(key, _nonce, seg);
    out.add(ct);
    lastBlock = ct.sublist(ct.length - 16);
    if (period != 0) key = md5Bytes([...baseKey, ...lastBlock]);
    offset += segLen;
  }
  return out.takeBytes();
}

void main() {
  final baseKey = List.generate(16, (i) => 0x90 + i);

  test('header block parses and validates', () {
    final block = _buildHeaderBlock(period: 160, baseKey: baseKey);
    final info = parseAtdrmHeader(block, _target, _p, _nonce);
    expect(info.period, 160);
    expect(info.baseKey, baseKey);
    expect(info.counterSeed, 0x11223344);
    expect(info.rawTail, block.sublist(172, 188));
  });

  test('header parse rejects a different request target', () {
    final block = _buildHeaderBlock(period: 160, baseKey: baseKey);
    expect(
      () => parseAtdrmHeader(block, 'live.TB.551.x', _p, _nonce),
      throwsA(isA<AtdrmException>()
          .having((e) => e.code, 'code', anyOf(-3, -4))),
    );
  });

  test('body decryption round-trips across rotation and split feeds', () {
    const period = 160;
    final block = _buildHeaderBlock(period: period, baseKey: baseKey);
    final info = parseAtdrmHeader(block, _target, _p, _nonce);
    // Two full segments plus a partial one (a multiple of the
    // AES block size, as CBC requires).
    final plain = Uint8List(period * 2 + 176);
    for (var i = 0; i < plain.length; i++) {
      plain[i] = i % 188 == 0 ? 0x47 : (i * 31 + 7) & 0xff;
    }
    final cipher = _encryptBody(plain, baseKey, period, info.rawTail);
    final decryptor = AtdrmStreamDecryptor.fromHeader(info, _nonce);
    final out = BytesBuilder();
    var offset = 0;
    for (final step in [7, 100, 16, 1, 4096]) {
      if (offset >= cipher.length) break;
      final end =
          offset + step > cipher.length ? cipher.length : offset + step;
      out.add(decryptor.decrypt(cipher.sublist(offset, end)));
      offset = end;
    }
    if (offset < cipher.length) {
      out.add(decryptor.decrypt(cipher.sublist(offset)));
    }
    expect(out.takeBytes(), plain);
    expect(decryptor.pendingBytes, 0);
  });

  test('body decryption with period 0 never rotates', () {
    final block = _buildHeaderBlock(period: 0, baseKey: baseKey);
    final info = parseAtdrmHeader(block, _target, _p, _nonce);
    final plain = Uint8List(176 * 3);
    for (var i = 0; i < plain.length; i++) {
      plain[i] = i == 0 ? 0x47 : (i * 17 + 3) & 0xff;
    }
    final cipher = _encryptBody(plain, baseKey, 0, info.rawTail);
    final decryptor = AtdrmStreamDecryptor.fromHeader(info, _nonce);
    final out = BytesBuilder();
    out.add(decryptor.decrypt(cipher.sublist(0, 100)));
    out.add(decryptor.decrypt(cipher.sublist(100)));
    expect(out.takeBytes(), plain);
  });

  test('chunked parser reassembles split chunks and trailers', () {
    final body = List.generate(500, (i) => i & 0xff);
    final wire = BytesBuilder();
    void chunk(List<int> data, [String ext = '']) {
      wire.add('${data.length.toRadixString(16)}$ext\r\n'.codeUnits);
      wire.add(data);
      wire.add('\r\n'.codeUnits);
    }

    chunk(body.sublist(0, 100), ';x=1');
    chunk(body.sublist(100, 300));
    chunk(body.sublist(300));
    wire.add('0\r\nX-Trailer: 1\r\n\r\n'.codeUnits);
    final bytes = wire.takeBytes();

    final parser = ChunkedBodyParser();
    final out = BytesBuilder();
    var offset = 0;
    while (offset < bytes.length) {
      final end = offset + 13 > bytes.length ? bytes.length : offset + 13;
      out.add(parser.feed(bytes.sublist(offset, end)));
      offset = end;
    }
    expect(parser.done, isTrue);
    expect(out.takeBytes(), body);
  });
}
