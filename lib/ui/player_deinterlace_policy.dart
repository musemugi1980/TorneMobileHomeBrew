/// The viewer's deinterlace mode (plan 187): whether mpv
/// removes the comb artifacts of interlaced video (terrestrial
/// / BS original quality — MPEG-2 1080i) during playback.
///
/// Why mpv's `deinterlace` property, and not a hand-built
/// filter chain:
///
///  * The bundled libmpv is mpv 0.38 on every platform. Its
///    `deinterlace` property (yes / no / auto) lets mpv itself
///    insert its deinterlacing filter — yadif in the bundled
///    builds — or lets the video output deinterlace where it
///    supports that. Setting it needs no filter name from us,
///    so it behaves the same on every platform.
///  * The obvious alternative, an explicit `vf=bwdif`, is not
///    portable here: bwdif exists in the desktop (Linux)
///    bundle's libavfilter but is absent from the Android
///    bundle's libmpv (checked in the shipped binaries), so
///    the same setting would silently do nothing — or fail —
///    exactly on the phones and Fire TV sticks that asked for
///    this. mpv's manual also warns that the `deinterlace`
///    property conflicts with manually inserted deinterlacing
///    filters, so the two approaches must not be mixed.
///  * The KAI fork's survey (Discord, 2026-12-07) tried the
///    automatic deinterlacer, YADIF and BWDIF in its own stack
///    and found none of them a clear win; that is a report
///    about that stack, not a measurement of this one. On this
///    build's bundled libmpv (Linux bundle, software decode,
///    a synthetic interlaced MPEG-2 TS), `deinterlace=auto`
///    and `=yes` both doubled the output frame rate
///    (estimated-vf-fps 30 -> 60), i.e. the filter does engage
///    on flagged interlaced frames here.
///
/// The modes:
///
///  * [DeinterlaceMode.off]: `deinterlace=no`. Nothing is
///    deinterlaced — the behaviour from before this setting
///    existed.
///  * [DeinterlaceMode.auto] (the default): `deinterlace=auto`.
///    mpv deinterlaces only frames flagged interlaced, so
///    progressive video — the mobile quality (H.264) and the
///    3x mode — is untouched, and the cost lands only on the
///    interlaced original-quality streams that show the comb
///    artifacts. The default changed behaviour is bounded to
///    exactly the content the feature exists for.
///  * [DeinterlaceMode.on]: `deinterlace=yes`. The filter is
///    always in the chain. The escape hatch for interlaced
///    content whose frames are not flagged as such (where
///    auto never engages), at the price of processing — and
///    possibly softening — progressive video too.
///
/// Hardware decoding interacts with this: a video filter can
/// only run on frames in system memory, so with a hardware
/// decoder in charge mpv may copy frames back or skip the
/// filter depending on the platform's hwdec path. Whether the
/// filter truly engages under each hwdec mode is a field
/// question (see the deinterlace diagnostics log, which
/// records hwdec-current beside the filter state); the
/// software decode modes of the decode-mode setting
/// (player_hwdec_policy.dart) are the combination where the
/// filter is guaranteed frames it can work on.
///
/// The stored value defaults to auto, and the player screen
/// snapshots the mode as it opens, so a change applies from
/// the next playback — the same rule as the decode mode.
library;

/// How interlaced video is handled for a playback (see the
/// library comment). The stored form is the value's [name].
enum DeinterlaceMode {
  off,
  auto,
  on;

  /// The short label the settings screen shows for this mode.
  String get shortLabel => switch (this) {
    DeinterlaceMode.off => 'しない',
    DeinterlaceMode.auto => '自動',
    DeinterlaceMode.on => '常時オン',
  };

  /// What choosing this mode does, in viewer terms: the
  /// settings screen's explanation and the picker dialog's
  /// per-mode subtitle.
  String get description => switch (this) {
    DeinterlaceMode.off => 'インターレース解除を行いません。従来どおりの表示です。',
    DeinterlaceMode.auto =>
      'インターレース映像のときだけ解除します。'
          'モバイル画質のようなプログレッシブ映像には適用されません。',
    DeinterlaceMode.on =>
      '映像の形式にかかわらず常に解除します。'
          '「自動」で効かない映像向けです。プログレッシブ映像も処理するため、'
          '端末によっては動作が重くなります。',
  };
}

/// Parses the stored form of the setting (the mode's name,
/// as written by the settings notifier). Null, and any name
/// this build does not know, read as [DeinterlaceMode.auto],
/// the default, never as an unreviewed processing path.
DeinterlaceMode parseDeinterlaceMode(String? raw) {
  for (final mode in DeinterlaceMode.values) {
    if (mode.name == raw) return mode;
  }
  return DeinterlaceMode.auto;
}

/// The mpv `deinterlace` property value for [mode], set
/// before open. Every mode sets the property explicitly —
/// including off — so the value in force never depends on
/// what a previous playback in the same process left behind.
String deinterlacePropertyFor(DeinterlaceMode mode) => switch (mode) {
  DeinterlaceMode.off => 'no',
  DeinterlaceMode.auto => 'auto',
  DeinterlaceMode.on => 'yes',
};
