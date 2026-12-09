/// Text decoding for the PIXELA EPG database
/// (docs/pixela-support-design.md section 9.2).
///
/// The database's text is ARIB STD-B24 written by an encoder
/// that drops some of the shift bytes the standard assumes.
/// The decoder is a faithful B24 state machine — four graphic
/// sets, locking and single shifts, set designations — plus
/// the compensations the device's writer needs:
///
///  * GL starts on the kanji set, GR on the hiragana set
///    (JIS X 0208 row 4); ESC | invokes the katakana set
///    (row 5) into GR, ESC } the hiragana set, ESC ~ the
///    alphanumeric set (row 3, fullwidth ASCII).
///  * SO/SI are GL-side shifts: the GR invocation persists
///    across them (ニュース７'s ス, ラーメン after a [字]
///    mark — both verified against the official app).
///  * ESC $ ) ; designates G1 to the kanji set, whose rows
///    85+ are the ARIB additional characters: an SO run under
///    that designation carries two-byte additional characters
///    (the [字] mark, ‼, …) instead of fullwidth ASCII.
///  * The writer often omits the LS0 that ends an
///    alphanumeric GL run: the run also ends where a kanji
///    pair plainly resumes — a non-letter byte >= 0x40
///    followed by a byte <= 0x3f forming a valid pair, or a
///    byte in 0x21-0x24 starting two valid pairs in a row
///    after at least two singles (▽最新 after "ZIP!"; with
///    a single-single run the 0x21 is itself the ！ single,
///    as in "！！Ｈ／／ＰＥ" — TBS クーザ ev 5fa1).
///  * Two-byte (GL) characters never change the GR
///    invocation: alphanumeric GR singles stay live across
///    kanji pairs of any row (ＺＥＲＯ…ノーベル賞２０２６,
///    ＡＬＳＯＫ after katakana pairs, ＦＣ東京). A former
///    rule that reset GR on katakana-row (0x25) pairs was
///    removed when the Eテレ capture showed it garbling
///    exactly those spans; no record in the seven captured
///    station files needs it.
///  * A lone 0xAD right after a pair, while the alphanumeric
///    set is invoked, is the hiragana い, not the row-3
///    dash: the span was just a label such as "１分ＰＲ".
///    A 0xAD inside a run of group singles stays the dash
///    (６０－７０).
///  * The writer emits ！ as the bare GR byte 0xA1 without
///    switching the GR set; right after a kanji pair it
///    reads as ！, never as the small kana ぁ/ァ
///    (スタート！, 迫る！, …).
///  * MSZ (0x89) / NSZ (0x8a) are size controls only: the
///    commercial encoder wraps alphanumeric spans in them
///    (ESC ~ 89 ..singles.. 8a) but the GR invocation
///    persists past NSZ — a single after the span is still
///    alphanumeric (祭！ after a ２６ span).
///  * The kana sets end with punctuation singles: FA=。,
///    FB=「, FC=」, FD=、, FE=・ (the shared B24 tables'
///    layout; 『/』 are row-1 pairs, not singles).
///
/// This is a port of the reference decoder written against
/// the real device payload; the fixture test compares its
/// output against the reference over every record of two
/// real captures. Character tables are shared with the
/// standard decoder (arib_b24_tables.dart).
library;

import 'dart:convert';

import '../arib_b24_tables.dart';

/// The JIS X 0208 / ARIB additional-character tables, parsed
/// once from the shared JSON (the same source the standard
/// decoder uses).
class _Tables {
  _Tables._(this._json);

  final Map<String, dynamic> _json;
  static _Tables? _instance;
  static _Tables get instance => _instance ??=
      _Tables._(jsonDecode(aribB24TablesJson) as Map<String, dynamic>);

  late final List<int> kanjiBase = (_json['kanjiBase'] as List).cast<int>();
  late final List<int> plane1High =
      (_json['plane1High'] as String).runes.toList();
  late final List<int> hiragana = (_json['hiragana'] as String).runes.toList();
  late final List<int> katakana = (_json['katakana'] as String).runes.toList();
  late final List<int> ank = (_json['ank'] as String).runes.toList();
  late final Map<int, String> x0213 = {
    for (final e in (_json['x0213'] as Map<String, dynamic>).entries)
      int.parse(e.key): e.value as String,
  };
  late final Map<int, String> gaiji = {
    for (final e in (_json['gaiji'] as Map<String, dynamic>).entries)
      int.parse(e.key): e.value as String,
  };
  late final Map<int, List<int>> plane2 = {
    for (final e in (_json['plane2'] as Map<String, dynamic>).entries)
      int.parse(e.key): (e.value as String).runes.toList(),
  };
}

/// Cells where the WHATWG euc-jp index wins over the JIS
/// X 0213 remapping, keyed by JIS code ((ku + 0x20) << 8 |
/// (cell + 0x20)). The shared kanjiBase table already carries
/// these values, so the kanji path (and the standard decoder,
/// which resolves both paths through that table) yields them
/// as-is; the reference decoder applies the same overrides in
/// both of its paths (its 2026-12-10 fix). Without them, a
/// plane-1-designated span would render 〜 as U+301C where
/// every other path renders U+FF5E, and likewise for the
/// parallel, minus, cent, pound and not signs.
const _whatwgOverrides = {
  0x2141: 0xff5e, // ～ FULLWIDTH TILDE (X 0213: U+301C)
  0x2142: 0x2225, // ∥ PARALLEL TO (X 0213: U+2016)
  0x215d: 0xff0d, // － FULLWIDTH HYPHEN-MINUS (X 0213: U+2212)
  0x2171: 0xffe0, // ￠ FULLWIDTH CENT SIGN
  0x2172: 0xffe1, // ￡ FULLWIDTH POUND SIGN
  0x224c: 0xffe2, // ￢ FULLWIDTH NOT SIGN
};

/// The character at JIS X 0213 plane 1 (ku, cell), both
/// 1-based: the X 0213 difference table wins over the
/// X 0208 base (additions and remapped codepoints alike),
/// except for the WHATWG cells above.
String? _plane1Char(int ku, int cell) {
  if (ku < 1 || cell < 1 || cell > 94) return null;
  final whatwg = _whatwgOverrides[((ku + 0x20) << 8) | (cell + 0x20)];
  if (whatwg != null) return String.fromCharCode(whatwg);
  final t = _Tables.instance;
  final index = (ku - 1) * 94 + (cell - 1);
  final over = t.x0213[index];
  if (over != null) return over;
  final base = index >= 0 && index < t.kanjiBase.length
      ? t.kanjiBase[index]
      : 0;
  return base != 0 ? String.fromCharCode(base) : null;
}

/// The character at JIS X 0213 plane 2 (ku, cell), both
/// 1-based, or null when the row / cell is unmapped.
String? _plane2Char(int ku, int cell) {
  final row = _Tables.instance.plane2[ku];
  if (row == null || cell - 1 < 0 || cell - 1 >= row.length) return null;
  return String.fromCharCode(row[cell - 1]);
}

/// The character at JIS X 0208 (ku, cell), both 1-based, or null
/// when the cell is undecodable (the reference decoder's '?').
/// Rows 85+ are the ARIB additional characters.
String? _jisChar(int ku, int cell) {
  if (ku < 1 || cell < 1 || cell > 94) return null;
  final t = _Tables.instance;
  if (ku >= 85) {
    return t.gaiji[((ku + 0x20) << 8) | (cell + 0x20)];
  }
  final index = (ku - 1) * 94 + (cell - 1);
  final base = index >= 0 && index < t.kanjiBase.length
      ? t.kanjiBase[index]
      : 0;
  if (base != 0) return String.fromCharCode(base);
  return t.x0213[index];
}

bool _validPair(int b1, int b2) =>
    b1 >= 0x21 &&
    b1 <= 0x7e &&
    b2 >= 0x21 &&
    b2 <= 0x7e &&
    _jisChar(b1 - 0x20, b2 - 0x20) != null;

/// Graphic-set kinds, named as in the reference decoder.
const _twoByteKinds = {'kanji', 'plane1', 'plane2', 'blank2'};

/// ESC final byte -> designated graphic-set kind.
const _charsets = {
  0x42: 'kanji',
  0x39: 'plane1',
  0x3a: 'plane2',
  0x3b: 'kanji',
  0x4a: 'alnum',
  0x30: 'hiragana',
  0x31: 'katakana',
  0x49: 'ank',
  0x36: 'alnum',
  0x37: 'hiragana',
  0x38: 'katakana',
  0x32: 'blank',
  0x33: 'blank',
  0x34: 'blank',
  0x35: 'blank',
};

/// ESC locking-shift byte -> (GL set index, GR set index);
/// a null side keeps its invocation.
const _locking = <int, (int?, int?)>{
  0x6e: (2, null), // LS2
  0x6f: (3, null), // LS3
  0x7e: (null, 1), // ESC ~ : GR := G1
  0x7d: (null, 2), // ESC } : GR := G2
  0x7c: (null, 3), // ESC | : GR := G3
};

/// C0 / C1 controls that consume parameter bytes.
const _c0Params = {0x16: 1, 0x1c: 2};
const _c1Params = {
  0x8b: 1,
  0x90: 1,
  0x91: 1,
  0x92: 1,
  0x93: 1,
  0x94: 1,
  0x97: 1,
  0x98: 1,
  0x9d: 2,
};

/// One single-byte graphic character of the given kind;
/// [code] is the 7-bit code (0x21-0x7e).
String _oneByte(int code, String kind) {
  final t = _Tables.instance;
  switch (kind) {
    case 'alnum':
      return String.fromCharCode(code + 0xfee0);
    case 'hiragana':
      if (code >= 0x74 && code <= 0x76) return ''; // reserved cells
      final i = code - 0x21;
      return i >= 0 && i < t.hiragana.length
          ? String.fromCharCode(t.hiragana[i])
          : '';
    case 'katakana':
      final i = code - 0x21;
      return i >= 0 && i < t.katakana.length
          ? String.fromCharCode(t.katakana[i])
          : '';
    case 'ank':
      final i = code - 0x21;
      if (i < 0 || i >= t.ank.length) return '';
      final c = t.ank[i];
      return c == 0xfffd ? '' : String.fromCharCode(c);
    default:
      return ''; // blank / mosaic / DRCS: no text
  }
}

/// One two-byte graphic character; [code] packs the two 7-bit
/// codes. Undecodable cells become '?', as in the reference.
String _twoByte(int code, String kind) {
  final b1 = code >> 8;
  final b2 = code & 0xff;
  final ku = b1 - 0x20;
  if (ku >= 85) {
    // The ARIB additional characters live in rows 85+.
    if (kind == 'plane1') {
      final t = _Tables.instance.plane1High;
      final idx = (ku - 85) * 94 + (b2 - 0x21);
      return idx >= 0 && idx < t.length
          ? String.fromCharCode(t[idx])
          : '?';
    }
    return _jisChar(ku, b2 - 0x20) ?? '?';
  }
  // Rows 1-84: plane 1 is the X 0208 repertoire as remapped
  // by X 0213; plane 2 has its own rows. Both mirror the
  // standard decoder (the reference originally returned '?'
  // for every non-kanji pair here, which garbled titles of
  // stations whose writers designate plane 1 mid-text).
  if (kind == 'plane1') return _plane1Char(ku, b2 - 0x20) ?? '?';
  if (kind == 'plane2') return _plane2Char(ku, b2 - 0x20) ?? '?';
  if (kind != 'kanji') return '?';
  return _jisChar(ku, b2 - 0x20) ?? '?';
}

/// Decodes one side (title or description) of a record's text.
/// Never throws; undecodable cells become '?', as in the
/// reference decoder.
///
/// [trimTrailer] is for fallback-extracted text only: its
/// tail can run into the record trailer, so a few non-text
/// characters at the end are trimmed. Length-exact text is
/// never trimmed — the trim eats real trailing characters
/// (a doubled ！/？, a ！？ ending), as the reference
/// decoder's 2026-12-10 fix established (it trims only on
/// its fallback path). The standard decoder (nasne side)
/// has no such trim at all.
String decodePixelaEpgText(List<int> b, {bool trimTrailer = false}) {
  final out = StringBuffer();
  final g = ['kanji', 'alnum', 'hiragana', 'katakana'];
  var gl = 0;
  var gr = 2;
  int? single; // single-shifted set index (SS2 / SS3)
  var runLen = 0; // GL alphanumeric chars in a row (run-end rule)
  var prevGr = false; // previous token was a GR single (lone-AD rule)
  var prevPair = false; // previous token was a kanji pair (A1 rule)
  var i = 0;
  final n = b.length;
  while (i < n) {
    final c = b[i];
    if (c <= 0x20 || c == 0x7f || c == 0xa0 || c == 0xff) {
      i += 1;
      if (c == 0x0d) {
        out.write('\n');
        if (i < n && b[i] == 0x0a) i += 1;
        runLen = 0;
        prevGr = false;
        prevPair = false;
      } else if (c == 0x0a) {
        out.write('\n');
        runLen = 0;
        prevGr = false;
        prevPair = false;
      } else if (c == 0x20 || c == 0xa0) {
        out.write('　');
        runLen = 0;
        prevGr = false;
        prevPair = false;
      } else if (c == 0x0e) {
        gl = 1; // LS1: GL := G1
        runLen = 0;
      } else if (c == 0x0f) {
        gl = 0; // LS0: GL := G0
        runLen = 0;
      } else if (c == 0x19) {
        single = 2; // SS2
      } else if (c == 0x1d) {
        single = 3; // SS3
      } else if (c == 0x1b) {
        // ESC: locking shifts and set designations.
        if (i >= n) break;
        final e = b[i];
        final locking = _locking[e];
        if (locking != null) {
          if (locking.$1 != null) gl = locking.$1!;
          if (locking.$2 != null) gr = locking.$2!;
          if (e == 0x7e) prevGr = false;
          i += 1;
        } else if (e == 0x24) {
          // ESC $ ...
          if (i + 1 < n && b[i + 1] >= 0x28 && b[i + 1] <= 0x2b) {
            final tgt = b[i + 1] - 0x28;
            if (i + 2 < n && b[i + 2] == 0x20) {
              g[tgt] = 'blank2'; // two-byte DRCS
            } else if (i + 2 < n && _charsets.containsKey(b[i + 2])) {
              g[tgt] = _charsets[b[i + 2]]!;
            }
            i += 3;
          } else {
            if (i + 1 < n && _charsets.containsKey(b[i + 1])) {
              g[0] = _charsets[b[i + 1]]!;
            }
            i += 2;
          }
        } else if (e >= 0x28 && e <= 0x2b) {
          // ESC ( / ) / * / +
          final tgt = e - 0x28;
          if (i + 1 < n && b[i + 1] == 0x20) {
            g[tgt] = 'blank'; // one-byte DRCS
          } else if (i + 1 < n && _charsets.containsKey(b[i + 1])) {
            g[tgt] = _charsets[b[i + 1]]!;
          }
          i += 2;
        } else {
          i += 1; // unknown escape: skip one byte
        }
        runLen = 0;
      } else {
        i += _c0Params[c] ?? 0;
      }
      continue;
    }
    if (c >= 0x80 && c <= 0x9f) {
      // C1 controls.
      i += 1;
      if (c == 0x9b) {
        // CSI: skip to the final byte.
        while (i < n && b[i] < 0x40) {
          i += 1;
        }
        i += 1;
        continue;
      }
      if (c == 0x95) {
        // MACRO: skip to 0x4f.
        while (i < n && b[i] != 0x4f) {
          i += 1;
        }
        i += 1;
        continue;
      }
      // MSZ (0x89) / NSZ (0x8a) are size controls only: they
      // wrap alphanumeric spans but do not change the GR
      // invocation — singles after the span are still
      // alphanumeric until a locking shift.
      var params = _c1Params[c] ?? 0;
      if ((c == 0x90 || c == 0x92) && i < n && b[i] == 0x20) {
        params = 2;
      }
      i += params;
      continue;
    }
    // Graphic characters.
    final area = single ?? (c >= 0xa1 ? gr : gl);
    final viaSingle = single != null;
    single = null;
    final kind = g[area];
    final first = c & 0x7f;
    if (_twoByteKinds.contains(kind)) {
      final second = i + 1 < n ? b[i + 1] & 0x7f : 0;
      i += 2;
      runLen = 0;
      prevGr = false;
      prevPair = second >= 0x21;
      if (second < 0x21 || kind == 'blank2') continue;
      out.write(_twoByte((first << 8) | second, kind));
      // A two-byte (GL) character never touches the GR
      // invocation: writers keep alphanumeric GR singles
      // live across kanji pairs (e.g. ＺＥＲＯ…ノーベル賞
      // ２０２６). An earlier port reset GR on katakana-row
      // pairs, which garbled exactly those spans.
      continue;
    }
    if (kind == 'blank') {
      i += 1;
      runLen = 0;
      prevGr = false;
      prevPair = false;
      continue;
    }
    if (c == 0xa1 &&
        prevPair &&
        (kind == 'hiragana' || kind == 'katakana')) {
      // The writer emits ！ as the GR byte 0xA1 without
      // switching the GR set; right after a kanji pair the
      // kana reading (ぁ/ァ) is never intended.
      out.write('！');
      prevGr = true;
      prevPair = false;
      runLen = 0;
      i += 1;
      continue;
    }
    if (c <= 0x7e && area == gl && !viaSingle && kind == 'alnum') {
      // Dropped-LS0 compensation: the writer often omits the
      // shift back to the kanji set, so an alphanumeric GL
      // run also ends where a kanji pair plainly resumes.
      final isLetter = (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a);
      if (c >= 0x40 &&
          !isLetter &&
          i + 1 < n &&
          b[i + 1] <= 0x3f &&
          _validPair(c, b[i + 1])) {
        gl = 0;
        runLen = 0;
        continue;
      }
      if (c >= 0x21 &&
          c <= 0x24 &&
          runLen >= 2 &&
          i + 3 < n &&
          _validPair(c, b[i + 1]) &&
          _validPair(b[i + 2], b[i + 3])) {
        gl = 0;
        runLen = 0;
        continue;
      }
      out.write(_oneByte(first, kind));
      runLen += 1;
      prevGr = false;
      prevPair = false;
      i += 1;
      continue;
    }
    if (c == 0xad &&
        kind == 'alnum' &&
        !prevGr &&
        (area == gr || viaSingle)) {
      // Lone AD right after a pair: the alphanumeric span was
      // just a label (e.g. "１分ＰＲ") and this byte is the
      // hiragana い, not the alphanumeric dash.
      out.write('い');
      gr = 2;
      prevGr = false;
      prevPair = false;
      i += 1;
      continue;
    }
    out.write(_oneByte(first, kind));
    prevGr = c >= 0xa1;
    prevPair = false;
    runLen = 0;
    i += 1;
  }
  var s = out.toString();
  if (trimTrailer) {
    // Trim the record trailer (a few non-text bytes at the
    // end): lone ASCII junk right after a Japanese character,
    // or a stray fullwidth letter/digit right after 。, ？
    // or ！. Fallback-extracted text only (see the doc above).
    s = s.replaceAll(RegExp("(?<=[^\\x00-\\x7f])[!\"'0-9]{1,3}\$"), '');
    s = s.replaceAll(RegExp('(?<=[。？！])[！-～]{1,3}\$'), '');
  }
  return s;
}
