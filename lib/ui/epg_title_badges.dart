/// Broadcast marks as miniature badges (adopted from
/// nullpon19's fork): programme titles carry their ARIB
/// attribute marks as bracketed text — `[字]`, `[二]`,
/// `[再]`, and the premiere / final-episode markers
/// `[新]` / `[終]` / `[初]`. Shown as raw text they cost
/// title characters on every row; separated out, the
/// attributes become small bordered badges and the
/// premiere / final markers become coloured chips at the
/// head of the cleaned title, so a list reads faster and
/// the title itself is shorter.
///
/// The parse is conservative: only bracketed tokens of a
/// few characters are considered, only the marks in the
/// known sets are taken out, and anything else — episode
/// numbers like `[第3話]` in full brackets are longer
/// than the token limit, ratings, a bracketed word that
/// is part of the title — stays in the title untouched.
/// A title whose every character was a mark falls back
/// to the raw title rather than rendering empty.
library;

import 'package:material_ui/material_ui.dart';

/// A premiere / final-episode marker taken out of a
/// title: rendered as a solid coloured chip at the head
/// of the cleaned title instead of as bracketed text.
enum BroadcastInlineMark {
  shin('新'),
  shu('終'),
  hatsu('初');

  const BroadcastInlineMark(this.label);

  /// The single character the chip shows.
  final String label;

  /// The chip's colour: orange for a premiere, blue for
  /// a final episode, teal for a first broadcast.
  Color get accent => switch (this) {
    BroadcastInlineMark.shin => const Color(0xFFE65100),
    BroadcastInlineMark.shu => const Color(0xFF1565C0),
    BroadcastInlineMark.hatsu => const Color(0xFF00695C),
  };
}

/// A programme title with its broadcast marks separated
/// out (see [parseBroadcastTitleBadges]).
class ParsedBroadcastTitle {
  const ParsedBroadcastTitle({
    required this.cleanTitle,
    this.inlineMarks = const [],
    this.attributeMarks = const [],
  });

  /// The title with every recognised mark removed and
  /// the leftover whitespace collapsed.
  final String cleanTitle;

  /// Premiere / final markers, in title order, each at
  /// most once.
  final List<BroadcastInlineMark> inlineMarks;

  /// Attribute marks (`字`, `二`, `再`,...), in title
  /// order, each at most once.
  final List<String> attributeMarks;
}

const Map<String, BroadcastInlineMark> _inlineMarkByLabel = {
  '新': BroadcastInlineMark.shin,
  '終': BroadcastInlineMark.shu,
  '初': BroadcastInlineMark.hatsu,
};

/// The attribute marks the badges cover: the ARIB
/// programme attributes broadcasters actually attach
/// (subtitles, bilingual, data, rerun, live, free,...),
/// plus the video / audio notations (HV, SD, 5.1's `S`
/// family, PPV).
const Set<String> _knownAttributeMarks = {
  '字',
  '二',
  '多',
  '解',
  'デ',
  '再',
  '生',
  '無',
  '料',
  '手',
  '双',
  '吹',
  '声',
  '映',
  '前',
  '後',
  '天',
  '交',
  '販',
  'HV',
  'SD',
  'P',
  'W',
  'MV',
  'S',
  'SS',
  'B',
  'N',
  'PPV',
};

/// One bracketed token: half- or full-width brackets or
/// parentheses around one to six characters.
final RegExp _markTokenPattern = RegExp(
  '[\\[\uFF3B\u3010(\uFF08]'
  '([^\\]\uFF3D\u3011)\uFF09]{1,6})'
  '[\\]\uFF3D\u3011)\uFF09]',
);

/// Separates the broadcast marks out of [rawTitle] (see
/// the library comment for the rules).
/// Bounded memo for [parseBroadcastTitleBadges]: the
/// guide grid re-parses every visible tile title on each
/// scroll rebuild. Keyed by the raw title itself, so it
/// can never serve a stale parse; cleared wholesale when
/// it grows past the bound.
final Map<String, ParsedBroadcastTitle> _parseCache = {};

ParsedBroadcastTitle parseBroadcastTitleBadges(String rawTitle) {
  final cached = _parseCache[rawTitle];
  if (cached != null) return cached;
  final parsed = _parseBroadcastTitleBadgesUncached(rawTitle);
  if (_parseCache.length >= 512) _parseCache.clear();
  _parseCache[rawTitle] = parsed;
  return parsed;
}

ParsedBroadcastTitle _parseBroadcastTitleBadgesUncached(String rawTitle) {
  final inlineMarks = <BroadcastInlineMark>[];
  final attributeMarks = <String>[];
  final inlineSeen = <BroadcastInlineMark>{};
  final attributeSeen = <String>{};
  final stripped = rawTitle.replaceAllMapped(_markTokenPattern, (match) {
    final inner = (match.group(1) ?? '').trim();
    final inline = _inlineMarkByLabel[inner];
    if (inline != null) {
      if (inlineSeen.add(inline)) inlineMarks.add(inline);
      return '';
    }
    if (_knownAttributeMarks.contains(inner)) {
      if (attributeSeen.add(inner)) attributeMarks.add(inner);
      return '';
    }
    return match.group(0) ?? '';
  });
  final collapsed = stripped.replaceAll(RegExp('[\\s\u3000]+'), ' ').trim();
  return ParsedBroadcastTitle(
    cleanTitle: collapsed.isEmpty ? rawTitle.trim() : collapsed,
    inlineMarks: List.unmodifiable(inlineMarks),
    attributeMarks: List.unmodifiable(attributeMarks),
  );
}

/// One attribute mark as a miniature bordered badge.
/// [inverted] renders it for a saturated background (the
/// reserved fill style's red tile): light text and border
/// on a translucent white ground.
class BroadcastMarkBadge extends StatelessWidget {
  const BroadcastMarkBadge({
    super.key,
    required this.label,
    this.inverted = false,
  });

  final String label;
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final Color fg;
    final Color border;
    final Color bg;
    if (inverted) {
      fg = Colors.white;
      border = Colors.white70;
      bg = Colors.white.withValues(alpha: 0.14);
    } else if (label == '生') {
      fg = dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
      border = fg.withValues(alpha: 0.75);
      bg = fg.withValues(alpha: 0.12);
    } else if (label == '再') {
      fg = dark ? const Color(0xFF81D4FA) : const Color(0xFF0277BD);
      border = fg.withValues(alpha: 0.70);
      bg = fg.withValues(alpha: 0.10);
    } else {
      fg = dark ? Colors.white70 : Colors.black87;
      border = dark ? Colors.white38 : Colors.black38;
      bg = dark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.05);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(2.5),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: fg,
          fontSize: 8.5,
          fontWeight: FontWeight.w700,
          height: 1.05,
        ),
      ),
    );
  }
}

/// A premiere / final marker as a small solid chip (see
/// [BroadcastInlineMark]). [inverted] swaps the ground
/// and the letter for a saturated background.
class BroadcastInlineBadge extends StatelessWidget {
  const BroadcastInlineBadge({
    super.key,
    required this.mark,
    this.inverted = false,
  });

  final BroadcastInlineMark mark;
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0.5),
      decoration: BoxDecoration(
        color: inverted ? Colors.white : mark.accent,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        mark.label,
        maxLines: 1,
        style: TextStyle(
          color: inverted ? mark.accent : Colors.white,
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          height: 1.05,
        ),
      ),
    );
  }
}

/// A programme title with its premiere / final markers
/// as chips at the head and the attribute marks taken
/// out of the text (see [BroadcastTitleRow] for the form
/// that also shows the attribute badges). Parses [title]
/// on build; a title without marks renders as the plain
/// text it was.
class BroadcastTitleText extends StatelessWidget {
  const BroadcastTitleText({
    super.key,
    required this.title,
    this.style,
    this.maxLines = 1,
    this.textAlign,
    this.inverted = false,
    this.overflow = TextOverflow.ellipsis,
  });

  /// The raw programme title, marks included.
  final String title;
  final TextStyle? style;
  final int? maxLines;
  final TextAlign? textAlign;

  /// Renders the chips for a saturated background (the
  /// reserved fill style's red tile).
  final bool inverted;
  final TextOverflow overflow;

  @override
  Widget build(BuildContext context) {
    final parsed = parseBroadcastTitleBadges(title);
    if (parsed.inlineMarks.isEmpty) {
      return Text(
        parsed.cleanTitle,
        style: style,
        maxLines: maxLines,
        textAlign: textAlign,
        overflow: overflow,
      );
    }
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          for (final mark in parsed.inlineMarks)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 3),
                child: BroadcastInlineBadge(mark: mark, inverted: inverted),
              ),
            ),
          TextSpan(text: parsed.cleanTitle),
        ],
      ),
      maxLines: maxLines,
      textAlign: textAlign,
      overflow: overflow,
    );
  }
}

/// A programme title for a list row: the cleaned title
/// (with its premiere / final chips) expanding, and the
/// attribute marks as badges at the row's trailing edge.
class BroadcastTitleRow extends StatelessWidget {
  const BroadcastTitleRow({super.key, required this.title, this.style});

  /// The raw programme title, marks included.
  final String title;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final parsed = parseBroadcastTitleBadges(title);
    return Row(
      children: [
        Expanded(
          child: BroadcastTitleText(title: title, style: style),
        ),
        for (final mark in parsed.attributeMarks)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: BroadcastMarkBadge(label: mark),
          ),
      ],
    );
  }
}

/// The attribute badges of a programme title as a wrap
/// of their own, for detail views that show the title
/// large and the marks beneath it. Renders nothing when
/// the title carries no attribute marks.
class BroadcastMarkBadgesRow extends StatelessWidget {
  const BroadcastMarkBadgesRow({super.key, required this.title});

  /// The raw programme title, marks included.
  final String title;

  @override
  Widget build(BuildContext context) {
    final parsed = parseBroadcastTitleBadges(title);
    if (parsed.attributeMarks.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final mark in parsed.attributeMarks)
          BroadcastMarkBadge(label: mark),
      ],
    );
  }
}
