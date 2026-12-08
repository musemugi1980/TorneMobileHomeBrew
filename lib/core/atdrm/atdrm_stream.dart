/// atDRM live-stream wire format (docs/pixela-support-design.md
/// section 5): the 188-byte header block, the rotating-key body
/// decryption, and the HTTP chunked framing the stream arrives
/// in. A port of the hardware-measured stream client: the header
/// key is Kh = MD5(request target || P) with the pairing nonce
/// as the CBC IV; the body is AES-128-CBC segments of `period`
/// bytes whose keys rotate as MD5(baseKey || last ciphertext
/// block). All state here is byte plumbing — no keys are stored
/// and nothing is logged.
library;

import 'dart:typed_data';

import 'atdrm_crypto.dart';

/// The decrypted stream header (the first 188 body bytes).
class AtdrmHeaderInfo {
  const AtdrmHeaderInfo({
    required this.period,
    required this.baseKey,
    required this.counterSeed,
    required this.rawTail,
    required this.plain,
  });

  /// Body key-rotation period in bytes (0 = no rotation).
  final int period;

  /// The base key the segment keys derive from.
  final Uint8List baseKey;

  /// The mutual-auth counter seed (design section 17):
  /// the keep-alive's counter counts up from this value.
  final int counterSeed;

  /// The last 16 bytes of the RAW (still encrypted) header
  /// block; segment 0's key derives from it.
  final Uint8List rawTail;

  /// The full decrypted header block.
  final Uint8List plain;
}

/// Decrypts and validates one 188-byte header block. [target] is
/// the exact request target sent on the wire — it is the content
/// UID the header key derives from. Checks run in the measured
/// order: sync byte, MD5 trailer, version.
AtdrmHeaderInfo parseAtdrmHeader(
  List<int> block,
  String target,
  List<int> p,
  List<int> nonce,
) {
  if (block.length != 188) {
    throw AtdrmException(
        -1, 'header block must be 188 bytes, got ${block.length}');
  }
  if (p.length != 16 || nonce.length != 16) {
    throw const AtdrmException(-1, 'P and nonce must be 16 bytes');
  }
  final kh = md5Bytes([...target.codeUnits, ...p]);
  final plain = Uint8List.fromList([
    ...block.sublist(0, 12),
    ...atdrmAesCbcDecrypt(kh, nonce, block.sublist(12, 188)),
  ]);
  if (plain[0] != 0x47) {
    throw const AtdrmException(-4, 'header does not start with TS sync 0x47');
  }
  final trailer = md5Bytes(plain.sublist(0, 172));
  if (trailer.join(',') != plain.sublist(172, 188).join(',')) {
    throw const AtdrmException(-3, 'header MD5 trailer mismatch');
  }
  if (plain.sublist(8, 12).join(',') != '1,0,0,0') {
    throw AtdrmException(
        -1, 'bad header version ${atdrmBytesToHex(plain.sublist(8, 12))}');
  }
  final view = ByteData.sublistView(plain);
  return AtdrmHeaderInfo(
    period: view.getUint32(20, Endian.big),
    baseKey: Uint8List.fromList(plain.sublist(24, 40)),
    counterSeed: view.getUint32(40, Endian.big),
    rawTail: Uint8List.fromList(block.sublist(172, 188)),
    plain: plain,
  );
}

/// Streaming body decryption. Feed ciphertext in arbitrary
/// pieces; each call returns the plaintext that became complete.
/// Partial AES blocks are buffered internally.
class AtdrmStreamDecryptor {
  AtdrmStreamDecryptor({
    required List<int> baseKey,
    required this.period,
    required List<int> nonce,
    required List<int> headerRawTail,
  })  : baseKey = Uint8List.fromList(baseKey),
        nonce = Uint8List.fromList(nonce),
        _key = md5Bytes([...baseKey, ...headerRawTail]),
        _lastBlock = Uint8List.fromList(headerRawTail) {
    if (baseKey.length != 16 ||
        nonce.length != 16 ||
        headerRawTail.length != 16) {
      throw const AtdrmException(
          -1, 'baseKey / nonce / header tail must be 16 bytes');
    }
    if (period % 16 != 0) {
      throw AtdrmException(
          -1, 'rotation period $period is not a multiple of 16');
    }
  }

  factory AtdrmStreamDecryptor.fromHeader(
          AtdrmHeaderInfo info, List<int> nonce) =>
      AtdrmStreamDecryptor(
        baseKey: info.baseKey,
        period: info.period,
        nonce: nonce,
        headerRawTail: info.rawTail,
      );

  final Uint8List baseKey;
  final int period;
  final Uint8List nonce;

  Uint8List _key;
  Uint8List _lastBlock;

  /// Offset within the current segment; -1 latches the
  /// period==0 "first block done" state (the C counter wraps to
  /// 0xFFFFFFFF after the first call).
  int _counter = 0;
  final BytesBuilder _pending = BytesBuilder();
  bool _checkedFirst = false;

  /// Ciphertext bytes buffered, not yet decryptable.
  int get pendingBytes => _pending.length;

  Uint8List decrypt(List<int> data) {
    _pending.add(data);
    final buffered = _pending.takeBytes();
    final out = BytesBuilder();
    var offset = 0;
    while (true) {
      final avail = (buffered.length - offset) ~/ 16 * 16;
      if (avail == 0) break;
      final int take;
      final bool segFirst;
      if (period == 0) {
        take = avail;
        segFirst = _counter == 0;
      } else {
        take = avail < period - _counter ? avail : period - _counter;
        if (take == 0) break;
        segFirst = _counter == 0;
      }
      final ct = buffered.sublist(offset, offset + take);
      offset += take;
      final iv = segFirst ? nonce : _lastBlock;
      final pt = atdrmAesCbcDecrypt(_key, iv, ct);
      _lastBlock = Uint8List.fromList(ct.sublist(ct.length - 16));
      out.add(pt);
      if (period == 0) {
        _counter = -1;
      } else {
        _counter += take;
        if (_counter == period) {
          _key = md5Bytes([...baseKey, ..._lastBlock]);
          _counter = 0;
        }
      }
    }
    if (offset < buffered.length) {
      _pending.add(buffered.sublist(offset));
    }
    final plain = out.takeBytes();
    if (plain.isNotEmpty && !_checkedFirst) {
      _checkedFirst = true;
      if (plain[0] != 0x47) {
        throw const AtdrmException(
            -4, 'body does not start with TS sync 0x47');
      }
    }
    return plain;
  }
}

/// Incremental HTTP/1.1 chunked transfer decoder: TCP segment
/// boundaries and chunk boundaries are independent, so feed
/// wire bytes in any pieces and read completed body bytes back.
class ChunkedBodyParser {
  final BytesBuilder _buf = BytesBuilder();
  String _state = 'size';
  int _remaining = 0;
  bool done = false;

  /// Consumes wire bytes; returns the body bytes they complete.
  Uint8List feed(List<int> data) {
    _buf.add(data);
    var buffered = _buf.takeBytes();
    final out = BytesBuilder();
    var offset = 0;

    List<int>? takeLine() {
      for (var i = offset; i + 1 < buffered.length; i++) {
        if (buffered[i] == 0x0d && buffered[i + 1] == 0x0a) {
          final line = buffered.sublist(offset, i);
          offset = i + 2;
          return line;
        }
      }
      return null;
    }

    while (!done) {
      switch (_state) {
        case 'size':
          final line = takeLine();
          if (line == null) {
            _buf.add(buffered.sublist(offset));
            return out.takeBytes();
          }
          final text = String.fromCharCodes(line).split(';').first.trim();
          final size = int.parse(text.isEmpty ? '0' : text, radix: 16);
          if (size == 0) {
            _state = 'trailers';
          } else {
            _remaining = size;
            _state = 'data';
          }
        case 'data':
          if (offset >= buffered.length) {
            _buf.add(buffered.sublist(offset));
            return out.takeBytes();
          }
          final avail = buffered.length - offset;
          final take = avail < _remaining ? avail : _remaining;
          out.add(buffered.sublist(offset, offset + take));
          offset += take;
          _remaining -= take;
          if (_remaining == 0) _state = 'crlf';
        case 'crlf':
          if (buffered.length - offset < 2) {
            _buf.add(buffered.sublist(offset));
            return out.takeBytes();
          }
          if (buffered[offset] != 0x0d || buffered[offset + 1] != 0x0a) {
            throw const FormatException('chunk not followed by CRLF');
          }
          offset += 2;
          _state = 'size';
        case 'trailers':
          final line = takeLine();
          if (line == null) {
            _buf.add(buffered.sublist(offset));
            return out.takeBytes();
          }
          if (line.isEmpty) {
            _state = 'done';
            done = true;
          }
      }
    }
    if (offset < buffered.length) _buf.add(buffered.sublist(offset));
    return out.takeBytes();
  }
}
