import 'dart:typed_data';

import '../parsing/epg.dart' show crc32Mpeg;

/// Rewrites the PMT of the decrypted tuner stream so its
/// elementary-stream PIDs match the PIDs that actually carry
/// data.
///
/// Measured on the SB-TV06-WRIP (2026-12-05): the delivered TS
/// keeps the broadcast PAT/PMT, whose PMT declares the H.264
/// video on PID 0x100 and the AAC audio on PID 0x110 — but no
/// packets ever arrive on those PIDs. The video PES (stream id
/// 0xE0) is on PID 0x0002 and the audio PES (stream id 0xC0,
/// ADTS AAC) is on PID 0x0003, which no table references, so
/// PMT-driven players (ffmpeg / mpv) never find the video. The
/// audio entry's stream type is wrong too: 0x11 (LATM) while
/// the payload is ADTS (type 0x0f).
///
/// The patcher learns the real PIDs from the PES start codes
/// in the stream itself, then rewrites the first video and
/// first audio entries of the PMT (PID fields, plus the audio
/// stream type when the payload proves to be ADTS) and fixes
/// the section CRC. Everything else — including the PAT, the
/// PCR PID (0x1FF, consistent in the measured stream) and all
/// other entries — passes through byte-identical. PMT packets
/// are held back only until both PIDs are learned (or a packet
/// budget runs out), so the player sees a consistent PMT from
/// the start.
class TsTablePatcher {
  TsTablePatcher({this.holdBudgetPackets = 1024});

  /// How many packets to hold PMT packets for while the real
  /// ES PIDs are still unknown. Generous versus the measured
  /// stream, where both PES types appear within a few packets.
  final int holdBudgetPackets;

  /// Set once the PMT has been rewritten; describes the patch
  /// for diagnostics (PIDs and types only).
  String? patchSummary;

  static const _videoTypes = {0x01, 0x02, 0x10, 0x1b, 0x24, 0x42, 0xea};
  static const _audioTypes = {0x03, 0x04, 0x0f, 0x11};

  final BytesBuilder _pending = BytesBuilder();
  final List<Uint8List> _held = [];
  int? _pmtPid;
  int? _videoPid;
  int? _audioPid;
  bool _audioIsAdts = false;
  int _seenPackets = 0;
  bool _released = false;

  /// PMT section being reassembled (packets of the PMT PID).
  final List<Uint8List> _pmtPackets = [];
  final BytesBuilder _pmtPayload = BytesBuilder();
  int _pmtSectionLength = -1;

  /// Feeds decrypted TS bytes (188-aligned from the stream
  /// start); returns the bytes to forward now.
  Uint8List feed(Uint8List data) {
    _pending.add(data);
    final buffered = _pending.takeBytes();
    final out = BytesBuilder();
    var offset = 0;
    while (buffered.length - offset >= 188) {
      final packet = Uint8List.sublistView(buffered, offset, offset + 188);
      offset += 188;
      _seenPackets++;
      for (final ready in _processPacket(packet)) {
        out.add(ready);
      }
    }
    if (offset < buffered.length) {
      _pending.add(buffered.sublist(offset));
    }
    return out.takeBytes();
  }

  Iterable<Uint8List> _processPacket(Uint8List packet) sync* {
    final pid = ((packet[1] & 0x1f) << 8) | packet[2];
    final pusi = (packet[1] & 0x40) != 0;
    final payload = _payloadOf(packet);

    if (pid == 0 && pusi) {
      _learnPmtPid(payload);
      yield packet;
      return;
    }
    if (_videoPid == null || _audioPid == null) {
      _learnEsPids(pid, pusi, payload);
    }

    if (_pmtPid != null && pid == _pmtPid) {
      if (!_released &&
          (_videoPid == null || _audioPid == null) &&
          _seenPackets <= holdBudgetPackets) {
        _held.add(Uint8List.fromList(packet));
        return;
      }
      if (!_released) {
        _released = true;
        // Held packets first, in order: they may hold the
        // start of the very section this packet continues.
        yield* _flushHeld();
      }
      yield* _patchPmtPacket(packet, pusi, payload);
      return;
    }
    yield packet;
  }

  Iterable<Uint8List> _flushHeld() sync* {
    final held = List<Uint8List>.from(_held);
    _held.clear();
    for (final packet in held) {
      final pusi = (packet[1] & 0x40) != 0;
      yield* _patchPmtPacket(packet, pusi, _payloadOf(packet));
    }
  }

  /// The payload bytes of one TS packet (after the header and
  /// any adaptation field). Empty for adaptation-only packets.
  Uint8List _payloadOf(Uint8List packet) {
    final afc = (packet[3] >> 4) & 0x3;
    if (afc == 2) return Uint8List(0);
    var off = 4;
    if (afc == 3) off += 1 + packet[4];
    if (off >= 188) return Uint8List(0);
    return Uint8List.sublistView(packet, off, 188);
  }

  void _learnPmtPid(Uint8List payload) {
    if (_pmtPid != null || payload.isEmpty) return;
    final pointer = payload[0];
    if (payload.length < 1 + pointer + 8) return;
    final section = Uint8List.sublistView(payload, 1 + pointer);
    if (section[0] != 0x00) return; // PAT table id
    final sectionLength = ((section[1] & 0x0f) << 8) | section[2];
    final total = 3 + sectionLength;
    // Only trust a PAT that fits in this packet and whose CRC
    // validates: arbitrary payload bytes on PID 0 must never
    // be mistaken for a table.
    if (total > section.length) return;
    if (crc32Mpeg(Uint8List.sublistView(section, 0, total)) != 0) return;
    final end = total - 4; // before CRC
    for (var i = 8; i + 4 <= end; i += 4) {
      final program = (section[i] << 8) | section[i + 1];
      if (program != 0) {
        _pmtPid = ((section[i + 2] & 0x1f) << 8) | section[i + 3];
        return;
      }
    }
  }

  void _learnEsPids(int pid, bool pusi, Uint8List payload) {
    if (!pusi || payload.length < 9) return;
    if (payload[0] != 0x00 || payload[1] != 0x00 || payload[2] != 0x01) {
      return;
    }
    final streamId = payload[3];
    if (_videoPid == null && streamId >= 0xe0 && streamId <= 0xef) {
      _videoPid = pid;
    }
    if (_audioPid == null && streamId >= 0xc0 && streamId <= 0xdf) {
      _audioPid = pid;
      // ES starts after the PES header: 6 fixed bytes + the
      // 3-byte flags/length + header_data_length.
      final headerDataLength = payload[8];
      final esStart = 9 + headerDataLength;
      if (payload.length >= esStart + 2) {
        final b0 = payload[esStart];
        final b1 = payload[esStart + 1];
        // ADTS sync: 12 bits of 1s, layer bits 00.
        _audioIsAdts = b0 == 0xff && (b1 & 0xf6) == 0xf0;
      }
    }
  }

  /// Collects one PMT section across its packets, patches the
  /// completed section and re-emits the packets with the
  /// patched payload bytes written back into the same slots.
  Iterable<Uint8List> _patchPmtPacket(
      Uint8List packet, bool pusi, Uint8List payload) sync* {
    if (pusi) {
      _pmtPackets.clear();
      _pmtPayload.clear();
      _pmtSectionLength = -1;
    }
    if (_pmtPackets.isEmpty && !pusi) {
      // A continuation without a start (joined mid-section):
      // pass it through unpatched; the next repetition is
      // handled whole.
      yield packet;
      return;
    }
    _pmtPackets.add(Uint8List.fromList(packet));
    _pmtPayload.add(payload);
    final bytes = _pmtPayload.toBytes();
    if (_pmtSectionLength < 0 && bytes.length >= 3) {
      final pointer = pusi ? bytes[0] : 0;
      if (bytes.length >= pointer + 4) {
        // Buffer span of the section: the pointer field byte,
        // the skipped pointer bytes, then the section itself
        // (3 header bytes + section_length).
        _pmtSectionLength = 1 +
            pointer +
            3 +
            (((bytes[pointer + 2] & 0x0f) << 8) | bytes[pointer + 3]);
      }
    }
    if (_pmtSectionLength < 0 || bytes.length < _pmtSectionLength) {
      if (bytes.length > 4096) {
        // Safety valve: the length never resolved (a section
        // layout this patcher does not understand). Emit the
        // collected packets unpatched instead of holding the
        // PMT back forever.
        yield* _pmtPackets;
        _pmtPackets.clear();
        _pmtPayload.clear();
        _pmtSectionLength = -1;
      }
      return; // section incomplete: emit with the last packet
    }
    final section = Uint8List.sublistView(bytes, 0, _pmtSectionLength);
    final patched = _patchSection(section);
    // Write the (possibly patched) section back across the
    // collected packets' payload areas, in order.
    var pos = 0;
    for (final p in _pmtPackets) {
      final pl = _payloadOf(p);
      if (pl.isEmpty) {
        yield p;
        continue;
      }
      final rewritten = Uint8List.fromList(p);
      final target = _payloadOf(rewritten);
      final take =
          pl.length < patched.length - pos ? pl.length : patched.length - pos;
      if (take > 0) {
        target.setRange(0, take, patched, pos);
        pos += take;
      }
      yield rewritten;
    }
    _pmtPackets.clear();
    _pmtPayload.clear();
    _pmtSectionLength = -1;
  }

  /// Patches one complete PMT section. The buffer starts with
  /// the pointer field of the section's first packet; returns
  /// the full buffer with a fixed CRC when anything changed.
  Uint8List _patchSection(Uint8List buffer) {
    final out = Uint8List.fromList(buffer);
    final start = out[0] + 1;
    if (start + 12 > out.length || out[start] != 0x02) return out;
    final sectionLength =
        ((out[start + 1] & 0x0f) << 8) | out[start + 2];
    final sectionEnd = start + 3 + sectionLength; // includes CRC
    if (sectionEnd > out.length) return out;
    // Only patch a section whose CRC validates as received.
    if (crc32Mpeg(Uint8List.sublistView(out, start, sectionEnd)) != 0) {
      return out;
    }
    final programInfoLength =
        ((out[start + 10] & 0x0f) << 8) | out[start + 11];
    var i = start + 12 + programInfoLength;
    final entriesEnd = sectionEnd - 4;
    var videoDone = false;
    var audioDone = false;
    String? videoNote;
    String? audioNote;
    while (i + 5 <= entriesEnd) {
      final type = out[i];
      final entryPid = ((out[i + 1] & 0x1f) << 8) | out[i + 2];
      final infoLength = ((out[i + 3] & 0x0f) << 8) | out[i + 4];
      if (!videoDone && _videoTypes.contains(type) && _videoPid != null) {
        videoDone = true;
        if (entryPid != _videoPid) {
          out[i + 1] = (out[i + 1] & 0xe0) | ((_videoPid! >> 8) & 0x1f);
          out[i + 2] = _videoPid! & 0xff;
          videoNote = 'video 0x${entryPid.toRadixString(16)}'
              '->0x${_videoPid!.toRadixString(16)}';
        }
      } else if (!audioDone &&
          _audioTypes.contains(type) &&
          _audioPid != null) {
        audioDone = true;
        if (entryPid != _audioPid) {
          out[i + 1] = (out[i + 1] & 0xe0) | ((_audioPid! >> 8) & 0x1f);
          out[i + 2] = _audioPid! & 0xff;
          audioNote = 'audio 0x${entryPid.toRadixString(16)}'
              '->0x${_audioPid!.toRadixString(16)}';
        }
        if (type == 0x11 && _audioIsAdts) {
          out[i] = 0x0f;
          audioNote = '${audioNote ?? 'audio'} type 0x11->0x0f (ADTS)';
        }
      }
      i += 5 + infoLength;
    }
    if (videoNote == null && audioNote == null) return out;
    patchSummary ??=
        'ts patch: ${[videoNote, audioNote].whereType<String>().join(', ')}';
    final crc = crc32Mpeg(Uint8List.sublistView(out, start, sectionEnd - 4));
    out[sectionEnd - 4] = (crc >> 24) & 0xff;
    out[sectionEnd - 3] = (crc >> 16) & 0xff;
    out[sectionEnd - 2] = (crc >> 8) & 0xff;
    out[sectionEnd - 1] = crc & 0xff;
    return out;
  }
}
