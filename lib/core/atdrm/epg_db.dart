/// The PIXELA tuner's EPG database (docs/pixela-support-design.md
/// section 9.2): the binary payload of
/// `GET http://<host>:49152/epg/<wave>/0x<networkId>`, one file
/// per transport stream, fetched without pairing.
///
/// The payload is obfuscated by XOR chaining (byte i XOR byte
/// i-16 of the file; the first 16 bytes are the seed) — not
/// encryption, not compression. After dechaining: magic
/// `aaaaaaaa`, a TS index of 12-byte records, separator
/// `bbbbbbbb`, per-service index tables of 14-byte records,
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
    // decoder does; a full record's text runs from 9 bytes
    // after the last 'jpn\0' in its bounds to the first 0xff.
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
      // Text starts 9 bytes after the last 'jpn\0' within the
      // record's bounds (jpn\0 itself, 3 zero bytes and 2
      // unidentified bytes precede it).
      var jpn = -1;
      for (var j = segEnd - 4; j >= i; j--) {
        if (plain[j] == 0x6a &&
            plain[j + 1] == 0x70 &&
            plain[j + 2] == 0x6e &&
            plain[j + 3] == 0x00) {
          jpn = j;
          break;
        }
      }
      if (jpn < 0 || jpn + 9 > segEnd) continue;
      var textEnd = segEnd;
      for (var j = jpn + 9; j < segEnd; j++) {
        if (plain[j] == 0xff) {
          textEnd = j;
          break;
        }
      }
      final parts =
          splitPixelaEpgText(plain.sublist(jpn + 9, textEnd));
      // Raw decoded text: display normalisation is the guide
      // builder's job, so this layer stays equivalent to the
      // reference decoder (the fixture test pins that).
      full[(c.svc, c.ev, c.start)] = PixelaEpgRecord(
        serviceId: c.svc,
        eventId: c.ev,
        start: _instant(c.start),
        durationSec: c.dur,
        title: decodePixelaEpgText(parts.title),
        description: decodePixelaEpgText(parts.description),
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
