/// Explicit playback quality model (fork import: tak's
/// torne mobile HB KAI): DR / 3倍 / モバイル as named
/// choices instead of the original/mobile pair.
///
/// The saved preference is one of these three, but a given
/// live channel or recording only ever offers the resources
/// it actually carries, so the choice a screen may present
/// — and the resource a start may use — is always resolved
/// against that content's res list ([PlaybackQualitySelection]).
/// A preference the content does not offer falls back to the
/// closest offered quality instead of failing or silently
/// picking an unrelated one: an unavailable DR or 3倍 falls
/// to the other original quality, and only a content with
/// no original quality at all falls to モバイル (and the
/// reverse for an unavailable モバイル). That fallback is
/// also what makes the legacy saved value migratable: the
/// old boolean's false meant "the original quality, whichever
/// it is", which the DR preference plus this fallback
/// reproduces exactly on a 3倍-only recording.
library;

import 'models/title.dart';

/// One explicit playback quality. [name] is the DIDL res
/// `quality` query value the nasne advertises for it
/// (measured in plan 11.8) and the persisted form.
enum PlaybackQuality {
  dr('DR'),
  x3('3倍'),
  mobile('モバイル');

  const PlaybackQuality(this.label);

  /// The official display label.
  final String label;

  /// The persisted / res quality value (`dr` / `x3` /
  /// `mobile`).
  String get value => name;
}

/// Parses a persisted quality value; null for anything
/// unrecognised (the caller then applies the legacy value
/// or the variant default).
PlaybackQuality? parsePlaybackQuality(String? value) => switch (value) {
  'dr' => PlaybackQuality.dr,
  'x3' => PlaybackQuality.x3,
  'mobile' => PlaybackQuality.mobile,
  _ => null,
};

/// The quality a legacy `playback_use_mobile` boolean
/// migrates to: true was the mobile transcode, false was
/// the original quality — represented by DR, whose
/// unavailable-fallback lands on 3倍 exactly where the old
/// original choice did. Null for an unparsable value.
PlaybackQuality? playbackQualityFromLegacyUseMobile(String? value) =>
    switch (value) {
      'true' => PlaybackQuality.mobile,
      'false' => PlaybackQuality.dr,
      _ => null,
    };

/// Quality resolution over one content's DIDL res list,
/// shared by live channels and recorded titles (both carry
/// the same dr / x3 / mobile resource family).
extension PlaybackQualitySelection on List<TitleRes> {
  /// The res carrying exactly [quality], or null.
  TitleRes? resForQuality(PlaybackQuality quality) {
    for (final r in this) {
      if (r.quality == quality.value) return r;
    }
    return null;
  }

  /// The first res whose quality is none of the named three
  /// (absent or unrecognised): the content's own original
  /// quality in a form this model does not name. It is
  /// offered under the DR slot — the original-quality slot —
  /// labelled by its raw value, never invented (plan 16.4),
  /// and only when no named original quality is present, so
  /// a named DR/3倍 is never shadowed by it.
  TitleRes? get _unnamedOriginalRes {
    if (resForQuality(PlaybackQuality.dr) != null ||
        resForQuality(PlaybackQuality.x3) != null) {
      return null;
    }
    for (final r in this) {
      if (r.quality != PlaybackQuality.mobile.value) return r;
    }
    return null;
  }

  /// The qualities this content actually offers, in
  /// DR / 3倍 / モバイル order. A screen presents exactly
  /// these — never a quality with no resource behind it.
  /// Empty when the content carries no resource at all.
  List<PlaybackQuality> get availableQualities => [
    if (resForQuality(PlaybackQuality.dr) != null ||
        _unnamedOriginalRes != null)
      PlaybackQuality.dr,
    if (resForQuality(PlaybackQuality.x3) != null) PlaybackQuality.x3,
    if (resForQuality(PlaybackQuality.mobile) != null) PlaybackQuality.mobile,
  ];

  /// The offered quality a [preferred] choice resolves to
  /// on this content (see the library comment for the
  /// fallback order), or null when nothing is offered.
  PlaybackQuality? effectiveQuality(PlaybackQuality preferred) {
    final available = availableQualities;
    if (available.isEmpty) return null;
    if (available.contains(preferred)) return preferred;
    // An unavailable original quality falls to the other
    // original quality before the mobile transcode; an
    // unavailable mobile falls to the original quality.
    const fallbackOrder = [
      PlaybackQuality.dr,
      PlaybackQuality.x3,
      PlaybackQuality.mobile,
    ];
    for (final quality in fallbackOrder) {
      if (available.contains(quality)) return quality;
    }
    return null;
  }

  /// The resource a [preferred] choice starts on this
  /// content: the effective quality's res, or null when the
  /// content carries no resource.
  TitleRes? resForPreferredQuality(PlaybackQuality preferred) {
    final effective = effectiveQuality(preferred);
    if (effective == null) return null;
    return resForQuality(effective) ??
        (effective == PlaybackQuality.dr ? _unnamedOriginalRes : null);
  }

  /// The display label of an offered [quality] on this
  /// content: the official label, except the unnamed
  /// original quality under the DR slot, which keeps its
  /// raw value (or 元画質 when it carries none).
  String qualityLabel(PlaybackQuality quality) {
    if (quality == PlaybackQuality.dr &&
        resForQuality(PlaybackQuality.dr) == null) {
      final unnamed = _unnamedOriginalRes;
      if (unnamed != null) {
        return unnamed.quality == null ? '元画質' : '元画質 (${unnamed.quality})';
      }
    }
    return quality.label;
  }
}
