/// Text decoding for the PIXELA EPG database
/// (docs/pixela-support-design.md section 9.2).
///
/// The database's text is an ARIB STD-B24 dialect that the
/// standard decoder ([decodeAribB24]) does not cover: GL pairs
/// are JIS X 0208, GR bytes are single characters whose row is
/// selected by state (row 4 hiragana by default, ESC | switches
/// to row 5 katakana, ESC } back to row 4), SO starts a
/// fullwidth alphanumeric run that the encoder often leaves
/// unterminated (it ends when a kanji pair plainly resumes),
/// and ESC ~ opens a row-3 (fullwidth ASCII) group that ends
/// when its parentheses balance, at NSZ in the size-wrapped
/// form, or when plain text plainly resumes (a lone 0xAD right
/// after a pair also ends it: that byte is the hiragana い,
/// not the row-3 dash).
///
/// SO/SI are GL-side shifts: the GR row persists across them
/// (ニュース７'s ス, ラーメン after a [字] mark — both verified
/// against the official app). ESC $ ) ; designates G1 to the
/// ARIB additional character set for the rest of the text: an
/// SO run under that designation carries two-byte additional
/// characters (the [字] mark, ‼, …) instead of fullwidth
/// ASCII. Without the designation, (0x7a, xx) / (0x7d, xx)
/// pairs at segment boundaries are attributes, not text, and
/// are skipped; inside the description the same pairs follow
/// its ESC $ ; item separators.
///
/// This is a port of the reference decoder written against the
/// real device payload; the fixture test compares its output
/// against the reference over every record of a real capture.
/// Character tables are shared with the standard decoder
/// (arib_b24_tables.dart).
library;

import 'dart:convert';

import '../arib_b24_tables.dart';

/// GR bytes that are punctuation regardless of the current row.
const _special = {
  0xfa: '。',
  0xfb: '『',
  0xfc: '』',
  0xfd: '、',
  0xfe: '・',
};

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
  late final Map<int, String> x0213 = {
    for (final e in (_json['x0213'] as Map<String, dynamic>).entries)
      int.parse(e.key): e.value as String,
  };
  late final Map<int, String> gaiji = {
    for (final e in (_json['gaiji'] as Map<String, dynamic>).entries)
      int.parse(e.key): e.value as String,
  };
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

/// Decodes one side (title or description) of a record's text.
/// Never throws; undecodable cells become '?', as in the
/// reference decoder.
String decodePixelaEpgText(List<int> b) {
  final out = StringBuffer();
  var i = 0;
  var single = false; // inside a SO run
  var gaijiRun = false; // the SO run carries additional characters
  var g1Gaiji = false; // G1 designated to the additional set
  var row = 4; // GR row: 4 hiragana, 5 katakana, 3 fullwidth ASCII
  var inG3 = false; // inside an ESC ~ group (row 3)
  var g3Depth = 0; // parenthesis depth inside the group
  var g3Prev = false; // previous token was a GR single of the group
  var boundary = true; // at a segment boundary: (0x7a, xx) /
  // (0x7d, xx) pairs here are attributes, not text
  var runLen = 0; // characters emitted for the current SO run
  while (i < b.length) {
    final c = b[i];
    if (c == 0x1b) {
      // ESC sequences.
      final n1 = i + 1 < b.length ? b[i + 1] : 0;
      boundary = true;
      if (n1 == 0x24) {
        // ESC $ X — a designation. ESC $ ) X designates G1
        // (4 bytes): X == ';' selects the ARIB additional
        // character set. Other ESC $ forms are 3 bytes; the
        // description's ESC $ ; item separator is one of them
        // and is simply skipped here (the split by length has
        // already happened in the parser).
        if (i + 2 < b.length && b[i + 2] == 0x29) {
          g1Gaiji = i + 3 < b.length && b[i + 3] == 0x3b;
          i += 4;
        } else {
          i += 3;
        }
        continue;
      }
      if (n1 == 0x28 || n1 == 0x29) {
        // ESC ( X / ESC ) X — a designation, no text.
        i += 3;
        continue;
      }
      if (n1 == 0x7c) {
        // ESC | — katakana row.
        row = 5;
        inG3 = false;
        i += 2;
        continue;
      }
      if (n1 == 0x7e) {
        // ESC ~ — row-3 group.
        row = 3;
        inG3 = true;
        g3Depth = 0;
        g3Prev = false;
        i += 2;
        continue;
      }
      if (n1 == 0x7d) {
        // ESC } — back to the hiragana row.
        row = 4;
        inG3 = false;
        i += 2;
        continue;
      }
      i += 2;
      continue;
    }
    if (c == 0x0e) {
      // SO — a GL-side shift: an alphanumeric run, or
      // additional-character pairs when G1 is so designated.
      // The GR row persists across SO/SI.
      single = true;
      gaijiRun = g1Gaiji;
      boundary = true;
      runLen = 0;
      i += 1;
      continue;
    }
    if (c == 0x0f) {
      // SI — run ends; the GR row still persists.
      single = false;
      gaijiRun = false;
      boundary = true;
      i += 1;
      continue;
    }
    if (c == 0x8a && inG3) {
      // NSZ — closes a size-wrapped row-3 group
      // (ESC ~, MSZ, singles, NSZ).
      inG3 = false;
      row = 4;
      i += 1;
      continue;
    }
    if (boundary && !gaijiRun && (c == 0x7a || c == 0x7d)) {
      // Attribute pairs at a segment boundary: a run of
      // (0x7a|0x7d, xx) pairs terminated by SI / ESC / a GR
      // byte / a space / the end of the text is not text. A
      // run opened by SO that holds only such pairs is
      // dropped whole.
      var j = i;
      while (j + 1 < b.length &&
          (b[j] == 0x7a || b[j] == 0x7d) &&
          b[j + 1] >= 0x21 &&
          b[j + 1] <= 0x7e) {
        j += 2;
      }
      if (j > i &&
          (j >= b.length ||
              b[j] == 0x0f ||
              b[j] == 0x1b ||
              b[j] >= 0xa1 ||
              b[j] == 0x20)) {
        if (j < b.length && b[j] == 0x0f) j += 1;
        single = false;
        i = j;
        continue;
      }
      boundary = false;
    }
    if (c == 0x20) {
      out.write('　');
      g3Prev = false;
      boundary = false;
      i += 1;
      continue;
    }
    if (c >= 0x21 && c <= 0x7e) {
      // GL range.
      if (single && gaijiRun) {
        // A pair from the ARIB additional character set.
        if (i + 1 < b.length && b[i + 1] >= 0x21 && b[i + 1] <= 0x7e) {
          out.write(_jisChar(c - 0x20, b[i + 1] - 0x20) ?? '?');
          boundary = false;
          i += 2;
        } else {
          i += 1;
        }
        continue;
      }
      if (single) {
        // The encoder often omits SI: a non-letter byte >= 0x40
        // followed by a byte <= 0x3f that forms a valid kanji
        // pair means the run is over. A byte in 0x21-0x24 that
        // starts two valid pairs in a row (e.g. ▽最新 after
        // "ZIP!") also ends the run.
        final runEnds = (c >= 0x40 &&
                !(c >= 0x41 && c <= 0x5a) &&
                !(c >= 0x61 && c <= 0x7a) &&
                i + 1 < b.length &&
                b[i + 1] <= 0x3f &&
                _validPair(c, b[i + 1])) ||
            (c >= 0x21 &&
                c <= 0x24 &&
                runLen >= 1 &&
                i + 3 < b.length &&
                _validPair(c, b[i + 1]) &&
                _validPair(b[i + 2], b[i + 3]));
        if (!runEnds) {
          out.writeCharCode(0xff01 + c - 0x21);
          boundary = false;
          runLen += 1;
          i += 1;
          continue;
        }
        single = false;
      }
      if (i + 1 < b.length && b[i + 1] >= 0x21 && b[i + 1] <= 0x7e) {
        out.write(_jisChar(c - 0x20, b[i + 1] - 0x20) ?? '?');
        g3Prev = false;
        boundary = false;
        if (inG3 && g3Depth == 0 && c == 0x25) {
          // A katakana-row pair outside parentheses: the
          // writer is back to plain text, the group is over.
          // Hiragana-row pairs (0x24) do not end the group.
          inG3 = false;
          row = 4;
        }
        i += 2;
        continue;
      }
      g3Prev = false;
      i += 1; // lone GL byte: part of the record trailer
      continue;
    }
    if (c >= 0xa1) {
      // GR single character.
      boundary = false;
      final punct = _special[c];
      if (punct != null) {
        single = false; // punctuation ends an alphanumeric run
        gaijiRun = false;
        out.write(punct);
        g3Prev = false;
      } else if (row == 3) {
        if (inG3 && c == 0xad && !g3Prev) {
          // A lone 0xAD right after a pair: the alphanumeric
          // span is over (it was just "１分ＰＲ") and this byte
          // is the hiragana い, not the row-3 dash.
          inG3 = false;
          row = 4;
          out.write(_jisChar(4, c - 0xa0) ?? '?');
        } else {
          out.writeCharCode(c - 0xa0 + 0x20 + 0xfee0);
          g3Prev = true;
          if (inG3) {
            if (c == 0xa8) {
              g3Depth += 1; // （
            } else if (c == 0xa9) {
              // ）
              g3Depth -= 1;
              if (g3Depth <= 0) {
                inG3 = false;
                row = 4;
              }
            }
          }
        }
      } else {
        out.write(_jisChar(row, c - 0xa0) ?? '?');
      }
      i += 1;
      continue;
    }
    i += 1; // other control bytes: skip
  }
  var s = out.toString();
  // Trim the record trailer (a few non-text bytes at the end):
  // lone ASCII junk right after a Japanese character, or a stray
  // fullwidth letter/digit right after 。 or ？.
  s = s.replaceAll(RegExp("(?<=[^\\x00-\\x7f])[!\"'0-9]{1,3}\$"), '');
  s = s.replaceAll(RegExp('(?<=[。？！])[！-～]{1,3}\$'), '');
  return s;
}
