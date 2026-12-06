import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

/// The EPG database parser against a real capture from the
/// user's SB-TV06-WRIP (2026-12-06, terrestrial NHK TS,
/// network 0x7fe0). The golden file is the reference decoder's
/// output for the same payload (the Python decoder written
/// against the device, itself verified byte-exact against the
/// device's DIDL for the present event); the Dart port must
/// reproduce every record. One equivalence is allowed: JIS X
/// 0208 1-33 (wave dash) is U+301C in the reference's EUC-JP
/// codec and U+FF5E in the app's shared character tables (the
/// nasne guide renders the same glyph U+FF5E), so the two are
/// normalised before comparing. The other accepted difference
/// is one-directional: a '?' in the golden whose counterpart
/// the Dart side decodes to a real character (the app's tables
/// cover a few JIS X 0213 / ARIB additional cells the
/// reference's EUC-JP codec cannot). Losing a character the
/// reference decodes is never accepted.
void main() {
  group('PixelaEpgDatabase on the real capture', () {
    final body =
        File('test/fixtures/pixela_epg_tb_7fe0.bin').readAsBytesSync();
    final golden = (jsonDecode(
            File('test/fixtures/pixela_epg_golden.json')
                .readAsStringSync()) as List)
        .cast<Map<String, dynamic>>();

    test('record count and fields match the reference', () {
      final db = PixelaEpgDatabase.parse(body, transportStreamId: 0x7fe0);
      expect(db.records.length, golden.length);
      // Both sides sorted by (service, start, event).
      int naiveOf(DateTime start) =>
          start.millisecondsSinceEpoch ~/ 1000 + 32400;
      String norm(String s) => s.replaceAll('〜', '～');
      final mine = [
        for (final r in db.records)
          {
            'svc': r.serviceId,
            'ev': r.eventId,
            'start': naiveOf(r.start),
            'dur': r.durationSec,
            'title': norm(r.title),
            'desc': norm(r.description),
            'genre': r.genreSlots.join(','),
          },
      ];
      final want = [
        for (final g in golden)
          {
            'svc': g['svc'],
            'ev': g['ev'],
            'start': g['start'],
            'dur': g['dur'],
            'title': norm(g['title'] as String),
            'desc': norm(g['desc'] as String),
            'genre': ((g['genre'] as List?) ?? const []).join(','),
          },
      ];
      int cmp(Map<String, Object?> a, Map<String, Object?> b) {
        for (final k in ['svc', 'start', 'ev']) {
          final c = (a[k] as int).compareTo(b[k] as int);
          if (c != 0) return c;
        }
        return 0;
      }

      mine.sort(cmp);
      want.sort(cmp);
      bool textMatches(String a, String b) {
        // a = Dart output, b = golden. A '?' in the golden
        // matches one or two real runes in the Dart output (a
        // decoded cell the reference could not decode; ARIB
        // additional characters can expand to two runes, e.g.
        // a kana + combining handakuten). Everything else must
        // match exactly.
        final ra = a.runes.toList();
        final rb = b.runes.toList();
        bool walk(int i, int j) {
          if (j == rb.length) return i == ra.length;
          if (rb[j] == 0x3f) {
            return (i < ra.length && ra[i] != 0x3f && walk(i + 1, j + 1)) ||
                (i + 1 < ra.length &&
                    ra[i] != 0x3f &&
                    ra[i + 1] != 0x3f &&
                    walk(i + 2, j + 1));
          }
          return i < ra.length && ra[i] == rb[j] && walk(i + 1, j + 1);
        }

        return walk(0, 0);
      }

      bool recordMatches(
          Map<String, Object?> a, Map<String, Object?> b) {
        for (final k in ['svc', 'ev', 'start', 'dur', 'genre']) {
          if (a[k] != b[k]) return false;
        }
        return textMatches(a['title'] as String, b['title'] as String) &&
            textMatches(a['desc'] as String, b['desc'] as String);
      }

      var mismatches = 0;
      for (var i = 0; i < want.length; i++) {
        if (!recordMatches(mine[i], want[i])) {
          mismatches++;
          if (mismatches <= 3) {
            // ignore: avoid_print
            print('MISMATCH #$i\n  mine: ${jsonEncode(mine[i])}\n'
                '  want: ${jsonEncode(want[i])}');
          }
        }
      }
      expect(mismatches, 0,
          reason: '$mismatches of ${want.length} records differ');
    });

    test('index base time is the measured update time', () {
      final db = PixelaEpgDatabase.parse(body, transportStreamId: 0x7fe0);
      // 2026-12-05 17:04 JST wall clock.
      final base = db.indexBaseTime!;
      expect(base.isUtc, isTrue);
      final wall = base.add(const Duration(hours: 9));
      expect([wall.month, wall.day, wall.hour, wall.minute],
          [12, 5, 17, 4]);
    });
  });

  group('PixelaEpgDatabase on the commercial-station capture', () {
    // A second real capture (2026-12-06, the 日テレ TS,
    // network 0x7fe2): commercial records carry the extended
    // header, the additional-character designations and the
    // size-wrapped row-3 groups the NHK capture barely uses.
    // The pinned event is the one verified against the
    // official app: the title ends at 「４０代の夢」, the
    // kana after the [字] mark are katakana, and the rest of
    // the text is the description.
    final body =
        File('test/fixtures/pixela_epg_tb_7fe2.bin').readAsBytesSync();

    test('the verified event decodes as the official app shows it', () {
      final db = PixelaEpgDatabase.parse(body, transportStreamId: 0x7fe2);
      final rec = db.records.singleWhere(
          (r) => r.serviceId == 0x0410 && r.eventId == 0x2d76);
      expect(rec.title,
          'メシドラ🈑山崎育三郎とラーメン爆食スタンプラリーの旅‼人生変えた挫折と４０代の夢');
      expect(
          rec.description,
          '山崎育三郎が大好物ラーメンを求めてグルメ旅'
          '豚骨醤油＆ポルチーニ塩ラーメンに驚愕'
          '山田孝之との共演で決意した人生の転機＆１９歳で挑んだ運命のオーディション秘話');
      expect(rec.durationSec, 4500);
    });
  });

  group('PixelaEpgDatabase rejects non-payloads', () {
    test('short body', () {
      expect(
          () => PixelaEpgDatabase.parse([1, 2, 3],
              transportStreamId: 0x7fe0),
          throwsFormatException);
    });

    test('bad magic after dechaining', () {
      final junk = List<int>.filled(4096, 0x55);
      expect(
          () => PixelaEpgDatabase.parse(junk, transportStreamId: 0x7fe0),
          throwsFormatException);
    });
  });
}
