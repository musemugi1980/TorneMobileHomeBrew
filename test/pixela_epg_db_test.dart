import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

/// The EPG database parser against real captures from the
/// user's SB-TV06-WRIP (2026-12-06, terrestrial NHK TS
/// 0x7fe0, Eテレ TS 0x7fe1, the commercial 日テレ TS
/// 0x7fe2, and the TBS / テレビ朝日 / テレビ東京 /
/// フジテレビ TSs 0x7fe3-0x7fe6, whose writers use
/// further extended-header shapes, JIS X 0213 plane-1
/// designations mid-text, and alphanumeric GR singles
/// kept live across kanji pairs). The golden
/// files are the reference decoder's output for the same
/// payloads (the Python decoder written against the device,
/// itself verified byte-exact against the device's DIDL for
/// the present event and against the official app for the
/// pinned commercial events); the Dart port must reproduce
/// every record. The goldens were regenerated on 2026-12-10
/// from the reference decoder after its three fixes (record
/// bounds for index-only records, trailer trim only on the
/// fallback path, WHATWG euc-jp values for six JIS X 0208
/// cells in both paths); the Dart decoder was aligned to the
/// same behaviour — for the six cells it now agrees with the
/// standard decoder (nasne side), whose shared tables carry
/// the WHATWG values. Accepted equivalences:
///
///  * JIS X 0208 1-33 (wave dash), 1-34 (parallel) and 1-61
///    (minus) were U+301C / U+2016 / U+2212 in the
///    reference's EUC-JP codec before its 2026-12-10 fix
///    and U+FF5E / U+2225 / U+FF0D in the app's shared
///    character tables; the comparison still normalises
///    the pairs, though both sides now emit the WHATWG
///    values.
///  * The reference renders ARIB programme marks directly
///    as bracketed labels ([字], [手], …) while the Dart
///    decoder emits the mark characters themselves (the
///    app labels them later, in normalizeBroadcastText), so
///    the Dart side is canonicalised through the same label
///    table before comparing.
///  * A '?' in the golden may match a '?' in the Dart
///    output (both decoders failed on the same cell) or
///    one or two real runes (a decoded cell the reference
///    could not decode; ARIB additional characters can
///    expand to two runes, e.g. a kana + combining
///    handakuten). Losing a character the reference
///    decodes is never accepted.
void main() {
  group('PixelaEpgDatabase on the NHK capture', () {
    test('record count and fields match the reference', () {
      _expectCorpusMatches('test/fixtures/pixela_epg_tb_7fe0.bin',
          'test/fixtures/pixela_epg_golden.json', 0x7fe0);
    });

    test('index base time is the measured update time', () {
      final body =
          File('test/fixtures/pixela_epg_tb_7fe0.bin').readAsBytesSync();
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
    // size-wrapped alphanumeric spans the NHK capture barely
    // uses.
    final body =
        File('test/fixtures/pixela_epg_tb_7fe2.bin').readAsBytesSync();

    test('record count and fields match the reference', () {
      _expectCorpusMatches('test/fixtures/pixela_epg_tb_7fe2.bin',
          'test/fixtures/pixela_epg_golden_7fe2.json', 0x7fe2);
    });

    test('the verified events decode as the official app shows them', () {
      final db = PixelaEpgDatabase.parse(body, transportStreamId: 0x7fe2);
      // メシドラ: the title ends at 「４０代の夢」, the kana
      // after the [字] mark are katakana, and the rest of
      // the text is the description.
      final mesidora = db.records.singleWhere(
          (r) => r.serviceId == 0x0410 && r.eventId == 0x2d76);
      expect(mesidora.title,
          'メシドラ🈑山崎育三郎とラーメン爆食スタンプラリーの旅‼人生変えた挫折と４０代の夢');
      expect(
          mesidora.description,
          '山崎育三郎が大好物ラーメンを求めてグルメ旅'
          '豚骨醤油＆ポルチーニ塩ラーメンに驚愕'
          '山田孝之との共演で決意した人生の転機＆１９歳で挑んだ運命のオーディション秘話');
      expect(mesidora.durationSec, 4500);
      // ザ！鉄腕！ＤＡＳＨ！！: MSZ/NSZ are size controls
      // only (the singles after a ２６ span stay
      // alphanumeric, so the span reads ２６年目), and a
      // bare 0xA1 right after a pair is ！, not ぁ.
      final dash = db.records.singleWhere(
          (r) => r.serviceId == 0x0410 && r.eventId == 0x2d7e);
      expect(dash.title,
          'ザ！鉄腕！ＤＡＳＨ！！🈑福島２６年目の大収穫祭！悲願１０年…一等米なるか？');
    });
  });

  group('PixelaEpgDatabase on the TBS capture', () {
    // A third real capture (2026-12-06, the TBS TS, network
    // 0x7fe3): its records carry the all-zero extended
    // header field and designate JIS X 0213 plane 1 for
    // stretches of title text.
    final body =
        File('test/fixtures/pixela_epg_tb_7fe3.bin').readAsBytesSync();

    test('record count and fields match the reference', () {
      _expectCorpusMatches('test/fixtures/pixela_epg_tb_7fe3.bin',
          'test/fixtures/pixela_epg_golden_7fe3.json', 0x7fe3);
    });

    test('the reported garbled events decode cleanly', () {
      final db = PixelaEpgDatabase.parse(body, transportStreamId: 0x7fe3);
      // Ｎスタ (2026-12-06 17:30): the plane-1 stretch is
      // the whole subtitle after the [字] mark.
      final nsta = db.records
          .singleWhere((r) => r.serviceId == 0x0418 && r.eventId == 0xc847);
      expect(nsta.title,
          'Ｎスタ🈑　▽音楽を通じて知ってもらう刑務所の取り組み▽ほか最新ニュース');
      // The ＶＩＶＡＮＴ drama digest (13:30): the extended
      // header's split puts the whole title back together.
      final vivant = db.records
          .singleWhere((r) => r.serviceId == 0x0418 && r.eventId == 0xc840);
      expect(vivant.title,
          '大ヒット公開中！映画『ＶＩＶＡＮＴ』これまでの物語をイチから徹底解説ＳＰ🈑');
    });
  });

  group('PixelaEpgDatabase on the Eテレ capture', () {
    // A fourth real capture (2026-12-06, the Eテレ TS,
    // network 0x7fe1): its writers keep alphanumeric GR
    // singles live across kanji pairs, which a former
    // katakana-row reset rule garbled.
    final body =
        File('test/fixtures/pixela_epg_tb_7fe1.bin').readAsBytesSync();

    test('record count and fields match the reference', () {
      _expectCorpusMatches('test/fixtures/pixela_epg_tb_7fe1.bin',
          'test/fixtures/pixela_epg_golden_7fe1.json', 0x7fe1);
    });

    test('the reported garbled event decodes as the official app shows it',
        () {
      final db = PixelaEpgDatabase.parse(body, transportStreamId: 0x7fe1);
      // サイエンスＺＥＲＯ (2026-12-06 23:30): the year and
      // the SP after the kanji pairs are alphanumeric GR
      // singles, not hiragana.
      final zero = db.records
          .singleWhere((r) => r.serviceId == 0x0408 && r.eventId == 0x67cc);
      expect(zero.title, 'サイエンスＺＥＲＯ　ノーベル賞２０２６　そ合憲三さんＳＰ🈖🈑');
    });
  });

  group('PixelaEpgDatabase on the remaining station captures', () {
    test('テレビ朝日 TS 0x7fe4 matches the reference', () {
      _expectCorpusMatches('test/fixtures/pixela_epg_tb_7fe4.bin',
          'test/fixtures/pixela_epg_golden_7fe4.json', 0x7fe4);
    });

    test('テレビ東京 TS 0x7fe5 matches the reference', () {
      _expectCorpusMatches('test/fixtures/pixela_epg_tb_7fe5.bin',
          'test/fixtures/pixela_epg_golden_7fe5.json', 0x7fe5);
    });

    test('フジテレビ TS 0x7fe6 matches the reference', () {
      _expectCorpusMatches('test/fixtures/pixela_epg_tb_7fe6.bin',
          'test/fixtures/pixela_epg_golden_7fe6.json', 0x7fe6);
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

/// Programme-mark code points -> the bracketed label the
/// reference decoder writes (the marks have no glyph in
/// system fonts; Japanese EPG software writes [字]).
const _markLabels = <int, String>{
  0xe0f8: '[HV]', 0xe0f9: '[SD]', 0xe0fa: '[P]', 0xe0fb: '[W]',
  0xe0fc: '[MV]', 0xe0fd: '[手]', 0xe0fe: '[字]', 0xe0ff: '[双]',
  0xe180: '[デ]', 0xe181: '[S]', 0xe182: '[二]', 0xe183: '[多]',
  0xe184: '[解]', 0xe185: '[SS]', 0xe186: '[B]', 0xe187: '[N]',
  0xe18a: '[天]', 0xe18b: '[交]', 0xe18c: '[映]', 0xe18d: '[無]',
  0xe18e: '[料]', 0xe190: '[前]', 0xe191: '[後]', 0xe192: '[再]',
  0xe193: '[新]', 0xe194: '[初]', 0xe195: '[終]', 0xe196: '[生]',
  0xe197: '[販]', 0xe198: '[声]', 0xe199: '[吹]', 0xe19a: '[PPV]',
  0xe19c: '[ほか]', 0x1f131: '[B]', 0x1f13d: '[N]', 0x1f13f: '[P]',
  0x1f142: '[S]', 0x1f146: '[W]', 0x1f14a: '[HV]', 0x1f14b: '[MV]',
  0x1f14c: '[SD]', 0x1f14d: '[SS]', 0x1f14e: '[PPV]', 0x1f200: '[ほか]',
  0x1f210: '[手]', 0x1f211: '[字]', 0x1f212: '[双]', 0x1f213: '[デ]',
  0x1f214: '[二]', 0x1f215: '[多]', 0x1f216: '[解]', 0x1f217: '[天]',
  0x1f218: '[交]', 0x1f219: '[映]', 0x1f21a: '[無]', 0x1f21b: '[料]',
  0x1f21c: '[前]', 0x1f21d: '[後]', 0x1f21e: '[再]', 0x1f21f: '[新]',
  0x1f220: '[初]', 0x1f221: '[終]', 0x1f222: '[生]', 0x1f223: '[販]',
  0x1f224: '[声]', 0x1f225: '[吹]',
};

/// Runs the full-corpus comparison of one capture against
/// its golden file (see the file comment for the accepted
/// equivalences).
void _expectCorpusMatches(String binPath, String goldenPath, int tsid) {
  final body = File(binPath).readAsBytesSync();
  final golden =
      (jsonDecode(File(goldenPath).readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
  final db = PixelaEpgDatabase.parse(body, transportStreamId: tsid);
  expect(db.records.length, golden.length);
  // Both sides sorted by (service, start, event).
  int naiveOf(DateTime start) =>
      start.millisecondsSinceEpoch ~/ 1000 + 32400;
  String norm(String s) => s
      .replaceAll('〜', '～')
      .replaceAll('∥', '‖')
      .replaceAll('−', '－')
      .runes
      .map((r) => _markLabels[r] ?? String.fromCharCode(r))
      .join();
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
        'title': (g['title'] as String)
            .replaceAll('〜', '～')
            .replaceAll('∥', '‖')
            .replaceAll('−', '－'),
        'desc': (g['desc'] as String)
            .replaceAll('〜', '～')
            .replaceAll('∥', '‖')
            .replaceAll('−', '－'),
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
    // a = Dart output (canonicalised), b = golden. A '?' in
    // the golden matches one or two real runes in the Dart
    // output (a decoded cell the reference could not
    // decode; ARIB additional characters can expand to two
    // runes, e.g. a kana + combining handakuten). Everything
    // else must match exactly.
    final ra = a.runes.toList();
    final rb = b.runes.toList();
    bool walk(int i, int j) {
      if (j == rb.length) return i == ra.length;
      if (rb[j] == 0x3f) {
        return (i < ra.length && ra[i] == 0x3f && walk(i + 1, j + 1)) ||
            (i < ra.length && ra[i] != 0x3f && walk(i + 1, j + 1)) ||
            (i + 1 < ra.length &&
                ra[i] != 0x3f &&
                ra[i + 1] != 0x3f &&
                walk(i + 2, j + 1));
      }
      return i < ra.length && ra[i] == rb[j] && walk(i + 1, j + 1);
    }

    return walk(0, 0);
  }

  bool recordMatches(Map<String, Object?> a, Map<String, Object?> b) {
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
}
