import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

/// Builds one 188-byte TS packet carrying [payload] (padded
/// with 0xFF stuffing), adaptation-field-free.
Uint8List packet(int pid, List<int> payload, {bool pusi = false}) {
  final out = Uint8List(188);
  out[0] = 0x47;
  out[1] = (pusi ? 0x40 : 0x00) | ((pid >> 8) & 0x1f);
  out[2] = pid & 0xff;
  out[3] = 0x10;
  for (var i = 0; i < 184; i++) {
    out[4 + i] = i < payload.length ? payload[i] : 0xff;
  }
  return out;
}

Uint8List sectionPacketPayload(List<int> section) =>
    Uint8List.fromList([0x00, ...section]);

/// A PAT section: program 0x0400 on PMT PID 0x01F0.
List<int> patSection() {
  final body = <int>[
    0x00, // table id
    0x00, 0x00, // length placeholder
    0x7f, 0xe0, // ts id
    0xd9, 0x00, 0x00,
    0x00, 0x00, 0xe0, 0x10, // program 0 -> NIT 0x10
    0x04, 0x00, 0xe1, 0xf0, // program 0x400 -> PMT 0x1F0
  ];
  final length = body.length - 3 + 4;
  body[1] = 0xb0 | ((length >> 8) & 0x0f);
  body[2] = length & 0xff;
  final crc = crc32Mpeg(body);
  return [
    ...body,
    (crc >> 24) & 0xff, (crc >> 16) & 0xff, (crc >> 8) & 0xff, crc & 0xff,
  ];
}

/// A PMT section in the measured (mismatched) shape: video
/// declared on 0x100, LATM audio on 0x110, while the stream
/// carries them on PIDs 2 and 3. [programInfo] pads the
/// section (e.g. to force it across two packets).
List<int> pmtSection({List<int> programInfo = const []}) {
  final entries = <int>[
    0x1b, 0xe1, 0x00, 0xf0, 0x00, // H.264 @ 0x100
    0x11, 0xe1, 0x10, 0xf0, 0x00, // AAC LATM @ 0x110
    0x06, 0xe1, 0x30, 0xf0, 0x00, // private @ 0x130 (caption)
    0x0d, 0xe1, 0x40, 0xf0, 0x00, // DSM-CC @ 0x140
  ];
  final body = <int>[
    0x02, // table id
    0x00, 0x00, // length placeholder
    0x04, 0x00, // program 0x400
    0xe1, 0x00, 0x00,
    0xe1, 0xff, // PCR PID 0x1FF
    0xf0, programInfo.length, // program info length
    ...programInfo,
    ...entries,
  ];
  final length = body.length - 3 + 4;
  body[1] = 0xb0 | ((length >> 8) & 0x0f);
  body[2] = length & 0xff;
  final crc = crc32Mpeg(body);
  return [
    ...body,
    (crc >> 24) & 0xff, (crc >> 16) & 0xff, (crc >> 8) & 0xff, crc & 0xff,
  ];
}

/// A PES packet header for [streamId], with a 5-byte PTS block
/// so the elementary stream starts at offset 14 of the payload.
Uint8List pesPacket(int pid, int streamId, List<int> esBytes) {
  final payload = <int>[
    0x00, 0x00, 0x01, streamId,
    0x00, 0x00, // PES length (ignored here)
    0x81, 0x80, 0x05, // flags + header data length
    0x21, 0x00, 0x00, 0x00, 0x00, // PTS bytes
    ...esBytes,
  ];
  return packet(pid, payload, pusi: true);
}

/// Parses the first PMT section found in [stream] and returns
/// its entries as (streamType, pid) pairs plus the PCR PID.
({int pcrPid, List<(int, int)> entries}) parsePmt(Uint8List stream) {
  for (var off = 0; off + 188 <= stream.length; off += 188) {
    final p = Uint8List.sublistView(stream, off, off + 188);
    final pid = ((p[1] & 0x1f) << 8) | p[2];
    if (pid != 0x1f0 || (p[1] & 0x40) == 0) continue;
    final payload = Uint8List.sublistView(p, 4);
    final section = Uint8List.sublistView(payload, 1 + payload[0]);
    final sectionLength = ((section[1] & 0x0f) << 8) | section[2];
    // Reassemble across packets when the section spans.
    final full = BytesBuilder()..add(section);
    var next = off + 188;
    while (full.length < 3 + sectionLength &&
        next + 188 <= stream.length) {
      final q = Uint8List.sublistView(stream, next, next + 188);
      full.add(Uint8List.sublistView(q, 4));
      next += 188;
    }
    final s = full.takeBytes();
    expect(crc32Mpeg(Uint8List.sublistView(s, 0, 3 + sectionLength)), 0,
        reason: 'patched PMT CRC must validate (residue 0)');
    final pcrPid = ((s[8] & 0x1f) << 8) | s[9];
    final infoLength = ((s[10] & 0x0f) << 8) | s[11];
    final entries = <(int, int)>[];
    var i = 12 + infoLength;
    final end = 3 + sectionLength - 4;
    while (i + 5 <= end) {
      entries.add((s[i], ((s[i + 1] & 0x1f) << 8) | s[i + 2]));
      i += 5 + (((s[i + 3] & 0x0f) << 8) | s[i + 4]);
    }
    return (pcrPid: pcrPid, entries: entries);
  }
  throw StateError('no PMT in stream');
}

void main() {
  group('crc32Mpeg', () {
    test('matches the CRC-32/MPEG-2 check value', () {
      expect(crc32Mpeg('123456789'.codeUnits), 0x0376e6e7);
    });
  });

  group('TsTablePatcher', () {
    final videoPes = pesPacket(2, 0xe0, [0x00, 0x00, 0x00, 0x01, 0x09, 0x10]);
    final audioPes = pesPacket(3, 0xc0, [
      // ADTS header: sync FFF1, then frame bytes.
      0xff, 0xf1, 0x4c, 0x80, 0x02, 0x80, 0x9c, 0x21,
    ]);

    test('rewrites the PMT to the PIDs the stream actually uses',
        () {
      final patcher = TsTablePatcher();
      final out = BytesBuilder();
      out.add(patcher.feed(packet(0, sectionPacketPayload(patSection()),
          pusi: true)));
      // The first PMT arrives before any PES: it must be held,
      // not emitted with the wrong PIDs.
      final heldOut =
          patcher.feed(packet(0x1f0, sectionPacketPayload(pmtSection()),
              pusi: true));
      expect(heldOut, isEmpty);
      out.add(patcher.feed(videoPes));
      out.add(patcher.feed(audioPes));
      // The next PMT repetition releases the held one (patched)
      // and is itself patched.
      out.add(patcher.feed(packet(0x1f0, sectionPacketPayload(pmtSection()),
          pusi: true)));
      final stream = out.takeBytes();
      expect(stream.length % 188, 0);
      final pmt = parsePmt(stream);
      expect(pmt.pcrPid, 0x1ff, reason: 'PCR PID stays as declared');
      expect(pmt.entries, [
        (0x1b, 0x0002), // video moved to the real PID
        (0x0f, 0x0003), // audio moved, type corrected to ADTS
        (0x06, 0x0130), // untouched
        (0x0d, 0x0140), // untouched
      ]);
      expect(patcher.patchSummary, isNotNull);
    });

    test('patches a PMT section spanning two packets', () {
      final patcher = TsTablePatcher();
      final programInfo = List<int>.filled(160, 0xab);
      final section = pmtSection(programInfo: programInfo);
      // Split the section across two packets at the payload
      // boundary: first carries pointer + 183 bytes.
      final firstPayload = sectionPacketPayload(section);
      final first = BytesBuilder()..add(firstPayload.sublist(0, 184));
      final second = BytesBuilder()
        ..add(section.sublist(183));
      final out = BytesBuilder();
      out.add(patcher.feed(packet(0, sectionPacketPayload(patSection()),
          pusi: true)));
      out.add(patcher.feed(videoPes));
      out.add(patcher.feed(audioPes));
      out.add(patcher.feed(packet(0x1f0, first.takeBytes(), pusi: true)));
      // Nothing of the PMT is emitted until the section ends.
      final before = out.length;
      expect(before % 188, 0);
      out.add(patcher.feed(packet(0x1f0, second.takeBytes())));
      final stream = out.takeBytes();
      final pmt = parsePmt(stream);
      expect(pmt.entries.first, (0x1b, 0x0002));
      expect(pmt.entries[1], (0x0f, 0x0003));
    });

    test('passes a matching PMT through unchanged', () {
      // Build a PMT that already declares PIDs 2 and 3 by
      // patching the fixture's section bytes by hand.
      final section = pmtSection();
      // entries start at 12: video entry pid bytes at 13..14,
      // audio at 18..19 (type at 17).
      section[13] = 0xe0;
      section[14] = 0x02;
      section[17] = 0x0f;
      section[18] = 0xe0;
      section[19] = 0x03;
      // Fix the CRC over the modified section.
      final body = section.sublist(0, section.length - 4);
      final crc = crc32Mpeg(body);
      section[section.length - 4] = (crc >> 24) & 0xff;
      section[section.length - 3] = (crc >> 16) & 0xff;
      section[section.length - 2] = (crc >> 8) & 0xff;
      section[section.length - 1] = crc & 0xff;
      final original = packet(0x1f0, sectionPacketPayload(section),
          pusi: true);
      final patcher = TsTablePatcher();
      final out = BytesBuilder();
      out.add(patcher.feed(packet(0, sectionPacketPayload(patSection()),
          pusi: true)));
      out.add(patcher.feed(videoPes));
      out.add(patcher.feed(audioPes));
      out.add(patcher.feed(original));
      final stream = out.takeBytes();
      // The PMT packet in the output equals the input packet.
      var found = false;
      for (var off = 0; off + 188 <= stream.length; off += 188) {
        final p = Uint8List.sublistView(stream, off, off + 188);
        if (((p[1] & 0x1f) << 8 | p[2]) == 0x1f0) {
          expect(p, original);
          found = true;
        }
      }
      expect(found, isTrue);
      expect(patcher.patchSummary, isNull);
    });

    test('handles arbitrarily chunked feeds', () {
      final patcher = TsTablePatcher();
      final all = BytesBuilder()
        ..add(packet(0, sectionPacketPayload(patSection()), pusi: true))
        ..add(packet(0x1f0, sectionPacketPayload(pmtSection()),
            pusi: true))
        ..add(videoPes)
        ..add(audioPes)
        ..add(packet(0x1f0, sectionPacketPayload(pmtSection()),
            pusi: true));
      final bytes = all.takeBytes();
      final out = BytesBuilder();
      for (var i = 0; i < bytes.length; i += 37) {
        final end = i + 37 > bytes.length ? bytes.length : i + 37;
        out.add(patcher.feed(Uint8List.sublistView(bytes, i, end)));
      }
      final pmt = parsePmt(out.takeBytes());
      expect(pmt.entries.first, (0x1b, 0x0002));
    });
  });
}
