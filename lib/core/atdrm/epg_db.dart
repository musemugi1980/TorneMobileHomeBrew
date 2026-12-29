/// The PIXELA tuner's EPG database (docs/pixela-support-design.md
/// section 9.2): the binary payload of
/// `GET http://<host>:49152/epg/<wave>/0x<networkId>`, one file
/// per transport stream, fetched without pairing.
///
/// The payload is obfuscated by XOR chaining (byte i XOR byte
/// i-16 of the file; the first 16 bytes are the seed) — not
/// encryption, not compression. After dechaining: magic
/// `aaaaaaaa`, a TS index of 12-byte records, separator
/// `bbbbbbbb`, per-service index tables of 12-byte records,
/// then a detail section after the `cccccccc` marker holding
/// one variable-length record per event. All u32 timestamps
/// are JST wall-clock seconds stored as a naive epoch.
///
/// The record walk mirrors the reference decoder written
/// against the real payload; the fixture test compares the
/// parse of a real capture record by record.
library;

import 'dart:typed_data';

import 'epg_text.dart';

/// One event of the database, text already decoded.
class PixelaEpgRecord {
  const PixelaEpgRecord({
    required this.serviceId,
    required this.eventId,
    required this.start,
    required this.durationSec,
    required this.title,
    required this.description,
    this.genreSlots = const [],
  });

  final int serviceId;
  final int eventId;

  /// Absolute start instant (the stored value is the JST wall
  /// clock as a naive epoch; converted here).
  final DateTime start;
  final int durationSec;
  final String title;

  /// Empty when the record carries no description.
  final String description;

  /// The ARIB genre slots (g1, g2, g3) from the record
  /// trailer; each slot is (level-1 << 4) | level-2 and 0xff
  /// marks an empty slot. Empty when the record has no
  /// readable trailer. The last slot is the primary genre —
  /// the one the device's DIDL exposes as its genreCode.
  final List<int> genreSlots;

  /// The primary genre slot (g3), or null when no genre is
  /// recorded.
  int? get primaryGenre {
    if (genreSlots.length < 3) return null;
    final g = genreSlots[2];
    return g == 0xff ? null : g;
  }

  DateTime get end => start.add(Duration(seconds: durationSec));
}

/// A parsed EPG database file (one transport stream).
class PixelaEpgDatabase {
  PixelaEpgDatabase._({
    required this.indexBaseTime,
    required this.records,
  });

  /// The TS index's base time for the requested TS (the
  /// device's last EPG update for it), as an absolute instant;
  /// null when the index does not list the TS.
  final DateTime? indexBaseTime;

  /// Detail records for the requested TS's services, sorted by
  /// (serviceId, start) and deduplicated.
  final List<PixelaEpgRecord> records;

  static int _u16(ByteData d, int at) => d.getUint16(at, Endian.big);
  static int _u32(ByteData d, int at) => d.getUint32(at, Endian.big);

  static DateTime _instant(int naiveEpochSec) =>
      DateTime.fromMillisecondsSinceEpoch(naiveEpochSec * 1000, isUtc: true)
          .subtract(const Duration(hours: 9));

  /// Parses [body] (the raw response bytes) for the transport
  /// stream [transportStreamId]. Throws [FormatException] when
  /// the payload does not have the measured shape.
  static PixelaEpgDatabase parse(List<int> body,
      {required int transportStreamId}) {
    if (body.length < 32) {
      throw const FormatException('pixela epg: payload too short');
    }
    // Undo the XOR chaining: plain[i] = body[i] XOR body[i-16],
    // where the chain runs over the file bytes themselves.
    final plain = Uint8List(body.length - 16);
    for (var i = 16; i < body.length; i++) {
      plain[i - 16] = body[i] ^ body[i - 16];
    }
    final d = ByteData.sublistView(plain);
    if (plain[0] != 0xaa ||
        plain[1] != 0xaa ||
        plain[2] != 0xaa ||
        plain[3] != 0xaa) {
      throw const FormatException('pixela epg: bad magic');
    }
    // TS index: 12-byte records until the bbbbbbbb separator.
    final baseByTs = <int, int>{};
    var off = 4;
    while (off + 12 <= plain.length) {
      final zero = plain[off];
      final tsid = _u16(d, off + 2);
      final base = _u32(d, off + 4);
      final tail = _u32(d, off + 8);
      if (zero != 0 || tail != 0) break;
      baseByTs[tsid] = base;
      off += 12;
      if (off + 4 <= plain.length &&
          plain[off] == 0xbb &&
          plain[off + 1] == 0xbb &&
          plain[off + 2] == 0xbb &&
          plain[off + 3] == 0xbb) {
        off += 4;
        break;
      }
    }
    final base = baseByTs[transportStreamId];
    // Per-service index tables (12-byte records: u16, tsid,
    // service id, u16 zero, u32 time) up to the cccccccc
    // marker: the services this TS carries.
    final detailAt = _indexOfMarker(plain, 0xcc, off);
    final services = <int>{};
    if (detailAt > off) {
      for (var at = off; at + 12 <= detailAt; at += 12) {
        if (_u16(d, at + 2) == transportStreamId) {
          services.add(_u16(d, at + 4));
        }
      }
    }
    if (detailAt < 0) {
      throw const FormatException('pixela epg: no detail section');
    }
    // Detail section: a sequence of full records (header,
    // flags, linkage pairs, descriptor blocks, text, 0xff
    // padding) and 26-byte stub records for simulcast events
    // (header, stub flags 02 02 00 01 00..., one linkage pair
    // naming the partner service/event whose full record holds
    // the text). There is no length field to walk by, so the
    // parse scans for plausible headers and bounds each full
    // record by the next candidate header, as the reference
    // decoder does; a full record's text follows the last
    // language block in its bounds (see the extraction below), and
    // the 2 bytes right before it carry the title/description
    // lengths the text is split by.
    // Plausibility window around the index base time (the
    // measured guide spans the update day and ~8 days ahead).
    final baseSec =
        base ?? (baseByTs.values.isEmpty ? 0 : baseByTs.values.first);
    final windowLo = baseSec - 2 * 86400;
    final windowHi = baseSec + 12 * 86400;
    ({int start, int dur, int svc, int ev, bool stub})? candidate(int i) {
      if (i + 24 > plain.length) return null;
      final start = _u32(d, i);
      final dur = _u32(d, i + 4);
      final svc = _u16(d, i + 8);
      final ev = _u16(d, i + 10);
      if (start < windowLo || start > windowHi) return null;
      if (dur == 0 || dur > 43200) return null;
      if (plain[i + 12] != 0x02 || plain[i + 13] != 0x02) return null;
      if (services.isNotEmpty && !services.contains(svc)) return null;
      const stubFlags = [0x02, 0x02, 0x00, 0x01, 0, 0, 0, 0, 0, 0];
      var stub = true;
      for (var k = 0; k < stubFlags.length; k++) {
        if (plain[i + 12 + k] != stubFlags[k]) {
          stub = false;
          break;
        }
      }
      return (start: start, dur: dur, svc: svc, ev: ev, stub: stub);
    }

    final offsets = <int>[];
    final candidates = <({int start, int dur, int svc, int ev, bool stub})>[];
    for (var i = detailAt; i + 24 <= plain.length; i++) {
      final c = candidate(i);
      if (c != null) {
        offsets.add(i);
        candidates.add(c);
      }
    }
    final full = <(int, int, int), PixelaEpgRecord>{};
    final stubs =
        <({int svc, int ev, int start, int dur, int linkSvc, int linkEv})>[];
    for (var n = 0; n < candidates.length; n++) {
      final c = candidates[n];
      final i = offsets[n];
      if (c.stub) {
        stubs.add((
          svc: c.svc,
          ev: c.ev,
          start: c.start,
          dur: c.dur,
          linkSvc: _u16(d, i + 22),
          linkEv: _u16(d, i + 24),
        ));
        continue;
      }
      final segEnd = n + 1 < offsets.length ? offsets[n + 1] : plain.length;
      // The text follows the last language block within the
      // record's bounds: bilingual records carry a second
      // block ('eng' or 'kor') after the 'jpn' one, and the
      // text follows that last block — anchoring on 'jpn'
      // alone reads the length bytes out of the second
      // block's header and the record decodes to a single
      // stray kanji (measured on TOKYO MX and on TV Tokyo's
      // Korean-drama records, 2026-12-29). The tag itself,
      // 3 zero bytes and 2 length bytes precede the text in
      // the plain form; records with the extended header
      // (40 03, then an 8-byte per-record field) carry 10
      // more bytes before the same 2 length bytes. The
      // field's content is not a fixed pattern (01 00 ..,
      // all zeros, a second 'jpn', event-id-like values);
      // the 40 03 marker alone decides, as in the reference
      // decoder.
      const langTags = [
        [0x6a, 0x70, 0x6e], // jpn
        [0x65, 0x6e, 0x67], // eng
        [0x6b, 0x6f, 0x72], // kor
      ];
      var jpn = -1;
      for (var j = segEnd - 4; j >= i; j--) {
        if (plain[j + 3] != 0x00) continue;
        var isTag = false;
        for (final tag in langTags) {
          if (plain[j] == tag[0] &&
              plain[j + 1] == tag[1] &&
              plain[j + 2] == tag[2]) {
            isTag = true;
            break;
          }
        }
        if (isTag) {
          jpn = j;
          break;
        }
      }
      if (jpn < 0 || jpn + 9 > segEnd) continue;
      var textStart = jpn + 9;
      if (jpn + 19 <= segEnd &&
          plain[jpn + 7] == 0x40 &&
          plain[jpn + 8] == 0x03) {
        textStart = jpn + 19;
      }
      // The 2 bytes right before the text are the title and
      // description lengths in bytes (their sum is the text
      // length on every measured record).
      final titleLen = plain[textStart - 2];
      final descLen = plain[textStart - 1];
      final List<int> titleBytes;
      final List<int> descBytes;
      // Length-exact extraction: the two length bytes delimit
      // the text, so every byte inside them is real text.
      final exact = titleLen + descLen > 0 &&
          textStart + titleLen + descLen <= segEnd;
      if (exact) {
        titleBytes = plain.sublist(textStart, textStart + titleLen);
        descBytes = _joinDescItems(plain.sublist(
            textStart + titleLen, textStart + titleLen + descLen));
      } else {
        // Unmeasured shape: fall back to the text up to the
        // first 0xff, split at the ESC $ ; separator.
        var textEnd = segEnd;
        for (var j = textStart; j < segEnd; j++) {
          if (plain[j] == 0xff) {
            textEnd = j;
            break;
          }
        }
        final parts = _splitAtSeparator(plain.sublist(textStart, textEnd));
        titleBytes = parts.$1;
        descBytes = _joinDescItems(parts.$2);
      }
      // Raw decoded text: display normalisation is the guide
      // builder's job, so this layer stays equivalent to the
      // reference decoder (the fixture test pins that).
      full[(c.svc, c.ev, c.start)] = PixelaEpgRecord(
        serviceId: c.svc,
        eventId: c.ev,
        start: _instant(c.start),
        durationSec: c.dur,
        title: decodePixelaEpgText(titleBytes, trimTrailer: !exact),
        description: decodePixelaEpgText(descBytes, trimTrailer: !exact),
        genreSlots: _genreAt(plain, i, segEnd),
      );
    }
    final records = [...full.values];
    for (final s in stubs) {
      // A full record for the same event wins over its stub.
      if (full.containsKey((s.svc, s.ev, s.start))) continue;
      final partner = full[(s.linkSvc, s.linkEv, s.start)];
      records.add(PixelaEpgRecord(
        serviceId: s.svc,
        eventId: s.ev,
        start: _instant(s.start),
        durationSec: s.dur,
        title: partner?.title ?? '',
        description: partner?.description ?? '',
        genreSlots: partner?.genreSlots ?? const [],
      ));
    }
    records.sort((a, b) {
      final byService = a.serviceId.compareTo(b.serviceId);
      return byService != 0 ? byService : a.start.compareTo(b.start);
    });
    return PixelaEpgDatabase._(
      indexBaseTime: base == null ? null : _instant(base),
      records: records,
    );
  }

  /// The genre slots of the full record at [from]: the record
  /// trailer is a 7-byte field right before the closing
  /// `01 02 01 00` that follows the text's 0xff padding — the
  /// ARIB genre slots as a little-endian u24 (g3, g2, g1),
  /// 0xff-filled. Returns (g1, g2, g3), or an empty list when
  /// the trailer does not have the measured shape. Mirrors
  /// the reference decoder's extraction.
  static List<int> _genreAt(Uint8List plain, int from, int to) {
    var run = -1;
    for (var j = from; j + 2 < to && j + 2 < plain.length; j++) {
      if (plain[j] == 0xff && plain[j + 1] == 0xff && plain[j + 2] == 0xff) {
        run = j;
        break;
      }
    }
    if (run < 0) return const [];
    var pad = 0;
    while (run + pad < plain.length && plain[run + pad] == 0xff) {
      pad++;
    }
    if (pad < 3) return const [];
    final end = run + pad;
    if (end + 4 > plain.length || end - 7 < 0) return const [];
    if (plain[end] != 0x01 ||
        plain[end + 1] != 0x02 ||
        plain[end + 2] != 0x01 ||
        plain[end + 3] != 0x00) {
      return const [];
    }
    return [plain[end - 5], plain[end - 6], plain[end - 7]];
  }

  /// The fallback title/description split for records whose
  /// length bytes do not fit (unmeasured shape): split at the
  /// first ESC $ ; separator. Mirrors the reference decoder.
  static (List<int>, List<int>) _splitAtSeparator(List<int> text) {
    for (var i = 0; i + 2 < text.length; i++) {
      if (text[i] == 0x1b && text[i + 1] == 0x24 && text[i + 2] == 0x3b) {
        return (text.sublist(0, i), text.sublist(i + 3));
      }
    }
    return (text, const []);
  }

  /// The description is a sequence of items separated by
  /// ESC $ ; bytes; each item's non-text head is stripped
  /// (see [_stripItemHead]) and the items are joined without
  /// the separators. Applies to the description side of both
  /// the length split and the fallback split, as in the
  /// reference decoder.
  static List<int> _joinDescItems(List<int> desc) {
    final out = <int>[];
    var start = 0;
    var i = 0;
    while (i + 2 < desc.length) {
      if (desc[i] == 0x1b && desc[i + 1] == 0x24 && desc[i + 2] == 0x3b) {
        out.addAll(_stripItemHead(desc.sublist(start, i)));
        i += 3;
        start = i;
      } else {
        i += 1;
      }
    }
    out.addAll(_stripItemHead(desc.sublist(start)));
    return out;
  }

  /// Strips one description item's non-text head, if it has
  /// one. Item heads look like: SI/SO bytes, one attribute
  /// pair (first byte 0x75-0x7e — the same pair, (75 40),
  /// heads most items), an optional set designation, and
  /// SI/SO bytes again. A head without the attribute pair is
  /// left untouched. Mirrors the reference decoder.
  static List<int> _stripItemHead(List<int> part) {
    var i = 0;
    while (i < part.length && (part[i] == 0x0e || part[i] == 0x0f)) {
      i += 1;
    }
    if (!(i + 1 < part.length &&
        part[i] >= 0x75 &&
        part[i] <= 0x7e &&
        part[i + 1] >= 0x21 &&
        part[i + 1] <= 0x7e)) {
      return part;
    }
    i += 2;
    while (i + 2 < part.length && part[i] == 0x1b && part[i + 1] == 0x24) {
      i += (part[i + 2] >= 0x28 && part[i + 2] <= 0x2b) ? 4 : 3;
    }
    while (i < part.length && (part[i] == 0x0e || part[i] == 0x0f)) {
      i += 1;
    }
    return part.sublist(i);
  }

  static int _indexOfMarker(Uint8List plain, int byte, int from) {
    for (var i = from; i + 4 <= plain.length; i++) {
      if (plain[i] == byte &&
          plain[i + 1] == byte &&
          plain[i + 2] == byte &&
          plain[i + 3] == byte) {
        return i;
      }
    }
    return -1;
  }
}
