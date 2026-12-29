/// Niconico Jikkyo (ニコニコ実況) comment models, the NX-Jikkyo
/// channel catalogue, the niconico chat / mail-command parser,
/// and the persisted viewer settings for the comment overlay
/// (plan 176).
///
/// Adopted from nullpon19's fork (see the feature credits list),
/// which built the same feature against the third-party
/// NX-Jikkyo mirror service. The comment source is not Dwango's
/// NDGR feed directly: NX-Jikkyo (operated by tsukumijima)
/// mirrors the official Jikkyo channels behind the old
/// WebSocket / JSON API shape, and its companion Kakolog API
/// serves the archived comments a recording's playback syncs
/// against. Nothing here talks to the nasne or to Sony's
/// backend — the key is only "channel + broadcast time".
library;

import 'dart:convert';

/// The channel-override value that turns comments off for one
/// channel.
const String kJikkyoDisabledId = 'off';

enum JikkyoChannelCategory { terrestrial, bs, cs, special }

class JikkyoChannelDef {
  const JikkyoChannelDef({
    required this.id,
    required this.name,
    required this.category,
    this.serviceId,
  });

  /// The NX-Jikkyo channel id (`jk1`, `jk101`, ...).
  final String id;
  final String name;
  final JikkyoChannelCategory category;

  /// The BS / CS service id this channel mirrors, when the
  /// channel is a satellite one.
  final int? serviceId;

  String get displayLabel => '$id $name';
}

/// The channel list NX-Jikkyo serves (`/api/v1/channels`): the
/// Tokyo key-station terrestrial set, the prefectural
/// independents NX-Jikkyo carries, the BS / CS channels with a
/// Jikkyo presence, and the special event channels. Regional
/// affiliates have no channel of their own — their network's
/// key-station channel is what their programmes are commented
/// on (the same arrangement as the official torne feature).
const List<JikkyoChannelDef> kJikkyoChannels = [
  // Terrestrial
  JikkyoChannelDef(
    id: 'jk1',
    name: 'NHK総合',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk2',
    name: 'NHK Eテレ',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk4',
    name: '日本テレビ',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk5',
    name: 'テレビ朝日',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk6',
    name: 'TBSテレビ',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk7',
    name: 'テレビ東京',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk8',
    name: 'フジテレビ',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk9',
    name: 'TOKYO MX',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk10',
    name: 'テレ玉',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk11',
    name: 'tvk',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk12',
    name: 'チバテレビ',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk13',
    name: 'サンテレビ',
    category: JikkyoChannelCategory.terrestrial,
  ),
  JikkyoChannelDef(
    id: 'jk14',
    name: 'KBS京都',
    category: JikkyoChannelCategory.terrestrial,
  ),
  // BS
  JikkyoChannelDef(
    id: 'jk101',
    name: 'NHK BS',
    category: JikkyoChannelCategory.bs,
    serviceId: 101,
  ),
  JikkyoChannelDef(
    id: 'jk103',
    name: 'NHK BSプレミアム4K',
    category: JikkyoChannelCategory.bs,
    serviceId: 103,
  ),
  JikkyoChannelDef(
    id: 'jk141',
    name: 'BS日テレ',
    category: JikkyoChannelCategory.bs,
    serviceId: 141,
  ),
  JikkyoChannelDef(
    id: 'jk151',
    name: 'BS朝日',
    category: JikkyoChannelCategory.bs,
    serviceId: 151,
  ),
  JikkyoChannelDef(
    id: 'jk161',
    name: 'BS-TBS',
    category: JikkyoChannelCategory.bs,
    serviceId: 161,
  ),
  JikkyoChannelDef(
    id: 'jk171',
    name: 'BSテレ東',
    category: JikkyoChannelCategory.bs,
    serviceId: 171,
  ),
  JikkyoChannelDef(
    id: 'jk181',
    name: 'BSフジ',
    category: JikkyoChannelCategory.bs,
    serviceId: 181,
  ),
  JikkyoChannelDef(
    id: 'jk191',
    name: 'WOWOW PRIME',
    category: JikkyoChannelCategory.bs,
    serviceId: 191,
  ),
  JikkyoChannelDef(
    id: 'jk192',
    name: 'WOWOW LIVE',
    category: JikkyoChannelCategory.bs,
    serviceId: 192,
  ),
  JikkyoChannelDef(
    id: 'jk193',
    name: 'WOWOW CINEMA',
    category: JikkyoChannelCategory.bs,
    serviceId: 193,
  ),
  JikkyoChannelDef(
    id: 'jk200',
    name: 'BS10',
    category: JikkyoChannelCategory.bs,
    serviceId: 200,
  ),
  JikkyoChannelDef(
    id: 'jk201',
    name: 'BS10スターチャンネル',
    category: JikkyoChannelCategory.bs,
    serviceId: 201,
  ),
  JikkyoChannelDef(
    id: 'jk211',
    name: 'BS11',
    category: JikkyoChannelCategory.bs,
    serviceId: 211,
  ),
  JikkyoChannelDef(
    id: 'jk222',
    name: 'BS12',
    category: JikkyoChannelCategory.bs,
    serviceId: 222,
  ),
  JikkyoChannelDef(
    id: 'jk236',
    name: 'BSアニマックス',
    category: JikkyoChannelCategory.bs,
    serviceId: 236,
  ),
  JikkyoChannelDef(
    id: 'jk252',
    name: 'WOWOW PLUS',
    category: JikkyoChannelCategory.bs,
    serviceId: 252,
  ),
  JikkyoChannelDef(
    id: 'jk260',
    name: 'J:COM BS',
    category: JikkyoChannelCategory.bs,
    serviceId: 260,
  ),
  JikkyoChannelDef(
    id: 'jk263',
    name: 'BSJapanext',
    category: JikkyoChannelCategory.bs,
    serviceId: 263,
  ),
  JikkyoChannelDef(
    id: 'jk265',
    name: 'BSよしもと',
    category: JikkyoChannelCategory.bs,
    serviceId: 265,
  ),
  // CS
  JikkyoChannelDef(
    id: 'jk333',
    name: 'AT-X',
    category: JikkyoChannelCategory.cs,
    serviceId: 333,
  ),
  // Special
  JikkyoChannelDef(
    id: 'jk991',
    name: 'WBC特設',
    category: JikkyoChannelCategory.special,
    serviceId: 991,
  ),
  JikkyoChannelDef(
    id: 'jk992',
    name: 'W杯特設',
    category: JikkyoChannelCategory.special,
    serviceId: 992,
  ),
];

final Map<String, JikkyoChannelDef> _channelByIdMap = {
  for (final ch in kJikkyoChannels) ch.id: ch,
};

JikkyoChannelDef? jikkyoChannelById(String? id) {
  if (id == null || id.isEmpty) return null;
  return _channelByIdMap[id];
}

enum JikkyoCommentPosition { naka, ue, shita }

enum JikkyoCommentSize { small, medium, big }

/// The named colours of the niconico mail-command vocabulary,
/// as ARGB values (the premium / user colours included).
const Map<String, int> _nicoNamedColors = {
  'white': 0xFFFFFFFF,
  'red': 0xFFFF0000,
  'pink': 0xFFFF8080,
  'orange': 0xFFFFCC00,
  'yellow': 0xFFFFFF00,
  'green': 0xFF00FF00,
  'cyan': 0xFF00FFFF,
  'blue': 0xFF0000FF,
  'purple': 0xFFC000FF,
  'black': 0xFF000000,
  'white2': 0xFFCCCC99,
  'niconicowhite': 0xFFCCCC99,
  'red2': 0xFFCC0033,
  'truered': 0xFFCC0033,
  'pink2': 0xFFFF33CC,
  'orange2': 0xFFFF6600,
  'passionorange': 0xFFFF6600,
  'yellow2': 0xFF999900,
  'madyellow': 0xFF999900,
  'green2': 0xFF00CC66,
  'elementalgreen': 0xFF00CC66,
  'cyan2': 0xFF00CCCC,
  'blue2': 0xFF3399FF,
  'marineblue': 0xFF3399FF,
  'purple2': 0xFF6633CC,
  'nobleviolet': 0xFF6633CC,
  'black2': 0xFF666666,
};

/// Parses a niconico `mail` command string (position, size and
/// colour directives) into the overlay's terms. Anything
/// unrecognised is ignored, so an odd command degrades to a
/// plain flowing white comment.
({
  JikkyoCommentPosition position,
  JikkyoCommentSize size,
  int colorValue,
  bool hasPosterColor,
})
parseJikkyoMailCommand(String? mail) {
  var pos = JikkyoCommentPosition.naka;
  var size = JikkyoCommentSize.medium;
  var color = 0xFFFFFFFF;
  var hasPosterColor = false;
  if (mail == null || mail.trim().isEmpty) {
    return (
      position: pos,
      size: size,
      colorValue: color,
      hasPosterColor: hasPosterColor,
    );
  }
  for (final rawToken in mail.trim().split(RegExp(r'\s+'))) {
    final token = rawToken.toLowerCase();
    switch (token) {
      case 'ue':
        pos = JikkyoCommentPosition.ue;
      case 'shita':
        pos = JikkyoCommentPosition.shita;
      case 'naka':
        pos = JikkyoCommentPosition.naka;
      case 'big':
        size = JikkyoCommentSize.big;
      case 'small':
        size = JikkyoCommentSize.small;
      case 'medium':
        size = JikkyoCommentSize.medium;
      default:
        final named = _nicoNamedColors[token];
        if (named != null) {
          color = named;
          hasPosterColor = true;
        } else if (token.startsWith('#') && token.length == 7) {
          final parsed = int.tryParse(token.substring(1), radix: 16);
          if (parsed != null) {
            color = 0xFF000000 | parsed;
            hasPosterColor = true;
          }
        }
    }
  }
  return (
    position: pos,
    size: size,
    colorValue: color,
    hasPosterColor: hasPosterColor,
  );
}

int? _parseFlexInt(Object? raw) {
  if (raw == null) return null;
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString().trim());
}

DateTime? _parseIsoDateTime(Object? raw) {
  if (raw == null) return null;
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}

/// One Jikkyo comment, in the overlay's terms: when it was
/// posted (wall-clock milliseconds), what it says, and how its
/// mail command asked for it to be shown.
class JikkyoComment {
  const JikkyoComment({
    this.no,
    required this.timestampMs,
    required this.text,
    this.colorValue = 0xFFFFFFFF,
    this.position = JikkyoCommentPosition.naka,
    this.size = JikkyoCommentSize.medium,
    bool? hasPosterColor,
  }) : hasPosterColor = hasPosterColor ?? colorValue != 0xFFFFFFFF;

  /// The comment number within its thread, when the source
  /// carries one.
  final int? no;
  final int timestampMs;
  final String text;
  final int colorValue;

  /// Whether the poster explicitly named a colour. A plain
  /// comment also carries white in [colorValue], so the base
  /// colour setting needs this to tell the two apart.
  final bool hasPosterColor;
  final JikkyoCommentPosition position;
  final JikkyoCommentSize size;

  /// Parses one niconico `chat` object (the shape both the
  /// live message server and the Kakolog archive use). System
  /// / operator commands (texts starting with `/`) are not
  /// comments and answer null, as do entries without a usable
  /// timestamp.
  static JikkyoComment? fromChatJson(Map<String, dynamic> chat) {
    final rawContent = chat['content']?.toString() ?? '';
    final cleaned = rawContent.replaceAll('\r', '').trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.startsWith('/')) {
      // Filter Niconico system/operator commands (/nicoad, /info, /gift, etc.).
      return null;
    }
    final dateSec = _parseFlexInt(chat['date']);
    if (dateSec == null || dateSec <= 0) return null;
    final dateUsec = _parseFlexInt(chat['date_usec']) ?? 0;
    final timestampMs = dateSec * 1000 + (dateUsec ~/ 1000);
    final no = _parseFlexInt(chat['no']);
    final mail = parseJikkyoMailCommand(chat['mail']?.toString());
    return JikkyoComment(
      no: no,
      timestampMs: timestampMs,
      text: cleaned,
      colorValue: mail.colorValue,
      hasPosterColor: mail.hasPosterColor,
      position: mail.position,
      size: mail.size,
    );
  }
}

/// The programme NX-Jikkyo says is on a channel (from the
/// channels catalogue): the title the mismatch check compares
/// the nasne's own programme title against.
class JikkyoProgramInfo {
  const JikkyoProgramInfo({
    required this.title,
    this.startAt,
    this.endAt,
    this.durationSeconds,
    this.genre,
  });

  final String title;
  final DateTime? startAt;
  final DateTime? endAt;
  final int? durationSeconds;
  final String? genre;

  static JikkyoProgramInfo? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final title = (json['title']?.toString() ?? '').trim();
    if (title.isEmpty) return null;
    return JikkyoProgramInfo(
      title: title,
      startAt: _parseIsoDateTime(json['start_at']),
      endAt: _parseIsoDateTime(json['end_at']),
      durationSeconds: _parseFlexInt(json['duration']),
      genre: json['genre']?.toString(),
    );
  }
}

/// One channel's entry in the NX-Jikkyo catalogue: the
/// programmes around now and the channel's comment momentum
/// (`jikkyo_force`, comments per minute as the service
/// reports it).
class JikkyoChannelLiveInfo {
  const JikkyoChannelLiveInfo({
    required this.id,
    required this.name,
    this.programPresent,
    this.programFollowing,
    this.jikkyoForce = 0,
  });

  final String id;
  final String name;
  final JikkyoProgramInfo? programPresent;
  final JikkyoProgramInfo? programFollowing;
  final int jikkyoForce;

  static JikkyoChannelLiveInfo? fromJson(Map<String, dynamic> json) {
    final id = (json['id']?.toString() ?? '').trim();
    if (id.isEmpty) return null;
    final name = (json['name']?.toString() ?? id).trim();
    var force = 0;
    final threads = json['threads'];
    if (threads is List) {
      for (final item in threads) {
        if (item is Map<String, dynamic>) {
          final status = item['status']?.toString();
          final f = _parseFlexInt(item['jikkyo_force']) ?? 0;
          if (status == 'ACTIVE' || force == 0) {
            force = f;
            if (status == 'ACTIVE') break;
          }
        }
      }
    }
    final presentRaw = json['program_present'];
    final followingRaw = json['program_following'];
    return JikkyoChannelLiveInfo(
      id: id,
      name: name,
      programPresent: presentRaw is Map
          ? JikkyoProgramInfo.fromJson(presentRaw.cast<String, dynamic>())
          : null,
      programFollowing: followingRaw is Map
          ? JikkyoProgramInfo.fromJson(followingRaw.cast<String, dynamic>())
          : null,
      jikkyoForce: force,
    );
  }
}

enum JikkyoTextSizePreset {
  small('小', 0.052),
  normal('標準', 0.066),
  large('大', 0.082);

  const JikkyoTextSizePreset(this.label, this.viewportHeightFactor);
  final String label;

  /// Comment height as a fraction of the video height.
  final double viewportHeightFactor;
}

enum JikkyoSpeedPreset {
  slow('遅い', 6.5),
  normal('標準', 5.0),
  fast('速い', 3.8);

  const JikkyoSpeedPreset(this.label, this.durationSeconds);
  final String label;

  /// How long a flowing comment takes to cross the screen.
  final double durationSeconds;
}

const List<int> jikkyoOpacityOptions = [30, 50, 70, 80, 90, 100];
const List<int> jikkyoMaxConcurrentOptions = [20, 40, 60];

/// Bounds of the detailed display settings (adopted from tak's
/// torne mobile HB KAI). The defaults sit inside them at the
/// values that reproduce the historical rendering exactly, so
/// a viewer who never opens the detailed controls sees no
/// change.
const int jikkyoFontSizePercentMin = 50;
const int jikkyoFontSizePercentMax = 200;
const int jikkyoSpeedPercentMin = 50;
const int jikkyoSpeedPercentMax = 200;
const int jikkyoMaxConcurrentMin = 10;
const int jikkyoMaxConcurrentMax = 100;
const int jikkyoMaxPerSecondMax = 30;

/// [JikkyoSettings.outlineWidthTenths] value meaning "derive
/// the outline width from the font size", as before.
const int jikkyoOutlineWidthAuto = -1;
const int jikkyoOutlineWidthTenthsMax = 100;

/// The colour choices offered for the base text colour and
/// the outline colour.
const List<({String label, int value})> jikkyoColorPalette = [
  (label: '白', value: 0xFFFFFFFF),
  (label: '黒', value: 0xFF000000),
  (label: '赤', value: 0xFFFF0000),
  (label: '黄', value: 0xFFFFFF00),
  (label: '緑', value: 0xFF00FF00),
  (label: '青', value: 0xFF0000FF),
  (label: '水色', value: 0xFF00FFFF),
  (label: 'ピンク', value: 0xFFFF80B0),
];

/// Admits at most [JikkyoSettings.maxPerSecond] comments in
/// any rolling second; excess arrivals are dropped, never
/// queued, so a burst cannot replay late. A limit of 0 (the
/// default) admits everything, as before.
class JikkyoPerSecondLimiter {
  final List<int> _admittedAtMs = [];

  void clear() => _admittedAtMs.clear();

  bool admit(JikkyoSettings settings, int nowMs) {
    final limit = settings.maxPerSecond;
    if (limit <= 0) {
      clear();
      return true;
    }
    _admittedAtMs.removeWhere((t) => t > nowMs || nowMs - t >= 1000);
    if (_admittedAtMs.length >= limit) return false;
    _admittedAtMs.add(nowMs);
    return true;
  }
}

const List<int> jikkyoLiveDelayOptions = [0, 3, 5, 8, 10, 12, 15];

/// The bounds of the manual sync offset (seconds either way):
/// enough to absorb a recording whose listed start and the
/// archive's clock disagree, small enough that a stray value
/// cannot push comments wholly off the programme.
const int jikkyoManualOffsetMinSeconds = -120;
const int jikkyoManualOffsetMaxSeconds = 120;

int clampJikkyoManualOffset(int seconds) =>
    seconds.clamp(jikkyoManualOffsetMinSeconds, jikkyoManualOffsetMaxSeconds);

/// The viewer's Jikkyo display and mapping settings,
/// persisted as one JSON value in the key-value store (see
/// app/providers.dart). The master on/off switch is separate
/// (it is the player's own toggle as much as a setting); this
/// object is everything else.
class JikkyoSettings {
  const JikkyoSettings({
    this.opacityPercent = 80,
    this.textSize = JikkyoTextSizePreset.normal,
    this.speed = JikkyoSpeedPreset.normal,
    this.maxConcurrentComments = 40,
    this.avoidSubtitleArea = false,
    this.liveDelaySeconds = 5,
    this.manualOffsetSeconds = 0,
    this.forceWhiteText = false,
    this.hideFixedComments = false,
    this.fontSizePercent = 100,
    this.speedPercent = 100,
    this.baseColorValue = 0xFFFFFFFF,
    this.outlineColorValue = 0xFF000000,
    this.outlineWidthTenths = jikkyoOutlineWidthAuto,
    this.maxPerSecond = 0,
    this.usePosterSize = true,
    this.usePosterPosition = true,
    this.ngWords = const [],
    this.channelOverrides = const {},
    this.channelOverrideLabels = const {},
  });

  static const defaults = JikkyoSettings();

  final int opacityPercent;
  final JikkyoTextSizePreset textSize;
  final JikkyoSpeedPreset speed;
  final int maxConcurrentComments;

  /// Keep flowing comments out of the bottom band where the
  /// player's captions render.
  final bool avoidSubtitleArea;

  /// Extra seconds live comments are held back beyond the
  /// playback path's own lag (see ui/jikkyo_policy.dart for
  /// how the total live delay is composed).
  final int liveDelaySeconds;

  /// The viewer's own sync correction, in seconds, applied
  /// to live and recorded playback alike: a positive value
  /// moves comments earlier against the picture. (The fork
  /// kept this as player-session state; here it is a setting,
  /// adjusted from the settings screen — plan 176.)
  final int manualOffsetSeconds;

  /// Show every comment in white, dropping the mail-command
  /// colours.
  final bool forceWhiteText;

  /// Drop fixed (ue / shita) comments.
  final bool hideFixedComments;

  /// Fine adjustment of the comment size, as a percentage of
  /// the [textSize] preset (100 = the preset as-is).
  final int fontSizePercent;

  /// Fine adjustment of the scroll speed, as a percentage of
  /// the [speed] preset (100 = the preset as-is; higher is
  /// faster).
  final int speedPercent;

  /// Colour of comments whose poster named none — and of
  /// every comment while [forceWhiteText] drops the poster
  /// colours. White by default, as before.
  final int baseColorValue;

  /// Colour of the text outline. Black by default, as before.
  final int outlineColorValue;

  /// Outline width in tenths of a logical pixel, or
  /// [jikkyoOutlineWidthAuto] to derive it from the font size
  /// (the historical rendering).
  final int outlineWidthTenths;

  /// Cap on comments admitted per second; 0 is unlimited.
  final int maxPerSecond;

  /// Honour the poster's size command (big / small).
  final bool usePosterSize;

  /// Honour the poster's position command (ue / shita);
  /// off makes every comment flow.
  final bool usePosterPosition;

  /// How long a flowing comment takes to cross the screen,
  /// preset and fine adjustment composed.
  double get scrollDurationSeconds =>
      speed.durationSeconds * 100 / speedPercent;

  /// The colour [comment] renders in under these settings.
  int effectiveColorValue(JikkyoComment comment) =>
      (forceWhiteText || !comment.hasPosterColor)
      ? baseColorValue
      : comment.colorValue;

  /// The size [comment] renders at under these settings.
  JikkyoCommentSize effectiveSize(JikkyoComment comment) =>
      usePosterSize ? comment.size : JikkyoCommentSize.medium;

  /// The position [comment] renders at under these settings.
  JikkyoCommentPosition effectivePosition(JikkyoComment comment) =>
      usePosterPosition ? comment.position : JikkyoCommentPosition.naka;

  /// The outline stroke width for a comment rendered at
  /// [fontSize]: the viewer's fixed width, or the historical
  /// font-derived one while automatic.
  double outlineStrokeWidth(double fontSize) =>
      outlineWidthTenths == jikkyoOutlineWidthAuto
      ? (fontSize * 0.14).clamp(1.8, 6.8).toDouble()
      : outlineWidthTenths.clamp(0, jikkyoOutlineWidthTenthsMax) / 10.0;

  /// These settings with every display choice back at its
  /// default, keeping the timing corrections, the NG words,
  /// the fixed-comment switch and the channel mappings.
  JikkyoSettings resetDisplay() => copyWith(
    opacityPercent: defaults.opacityPercent,
    textSize: defaults.textSize,
    speed: defaults.speed,
    maxConcurrentComments: defaults.maxConcurrentComments,
    avoidSubtitleArea: defaults.avoidSubtitleArea,
    forceWhiteText: defaults.forceWhiteText,
    fontSizePercent: defaults.fontSizePercent,
    speedPercent: defaults.speedPercent,
    baseColorValue: defaults.baseColorValue,
    outlineColorValue: defaults.outlineColorValue,
    outlineWidthTenths: defaults.outlineWidthTenths,
    maxPerSecond: defaults.maxPerSecond,
    usePosterSize: defaults.usePosterSize,
    usePosterPosition: defaults.usePosterPosition,
  );

  /// Words whose comments are never shown.
  final List<String> ngWords;

  /// Per-channel mapping corrections, keyed by the mapper's
  /// override key (`sid:<serviceId>` or `name:<normalised
  /// station name>`): a jk channel id, or
  /// [kJikkyoDisabledId] for "no comments on this channel".
  final Map<String, String> channelOverrides;

  /// The display label captured when each override was set,
  /// so the settings screen can name the channel the key
  /// belongs to.
  final Map<String, String> channelOverrideLabels;

  bool get hasActiveFilters =>
      forceWhiteText || hideFixedComments || ngWords.isNotEmpty;

  String get summaryLabel {
    final sizeNote = fontSizePercent != 100 ? '$fontSizePercent%' : '';
    final speedNote = speedPercent != 100 ? '$speedPercent%' : '';
    final base =
        '文字${textSize.label}$sizeNote・透過$opacityPercent%・速度${speed.label}$speedNote・遅延+$liveDelaySeconds秒';
    final offset = manualOffsetSeconds != 0
        ? '・オフセット${manualOffsetSeconds > 0 ? '+' : ''}$manualOffsetSeconds秒'
        : '';
    return hasActiveFilters ? '$base$offset・フィルタ' : '$base$offset';
  }

  /// The comparison form for NG-word matching: full-width
  /// ASCII folds to half-width, ideographic space to a plain
  /// space, and case is dropped — the shapes the same word
  /// arrives in.
  static String _foldForFilter(String raw) {
    final sb = StringBuffer();
    for (final rune in raw.runes) {
      if (rune == 0x3000) {
        sb.writeCharCode(0x20);
      } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
        sb.writeCharCode(rune - 0xFEE0);
      } else {
        sb.writeCharCode(rune);
      }
    }
    return sb.toString().toLowerCase();
  }

  /// Whether [comment] passes the viewer's filters (the
  /// white-text choice is a rendering matter and is not
  /// tested here).
  bool matchesFilter(JikkyoComment comment) {
    if (hideFixedComments &&
        effectivePosition(comment) != JikkyoCommentPosition.naka) {
      return false;
    }
    if (ngWords.isNotEmpty) {
      final foldedText = _foldForFilter(comment.text);
      for (final rawWord in ngWords) {
        final w = _foldForFilter(rawWord).trim();
        if (w.isNotEmpty && foldedText.contains(w)) {
          return false;
        }
      }
    }
    return true;
  }

  JikkyoSettings copyWith({
    int? opacityPercent,
    JikkyoTextSizePreset? textSize,
    JikkyoSpeedPreset? speed,
    int? maxConcurrentComments,
    bool? avoidSubtitleArea,
    int? liveDelaySeconds,
    int? manualOffsetSeconds,
    bool? forceWhiteText,
    bool? hideFixedComments,
    int? fontSizePercent,
    int? speedPercent,
    int? baseColorValue,
    int? outlineColorValue,
    int? outlineWidthTenths,
    int? maxPerSecond,
    bool? usePosterSize,
    bool? usePosterPosition,
    List<String>? ngWords,
    Map<String, String>? channelOverrides,
    Map<String, String>? channelOverrideLabels,
  }) {
    return JikkyoSettings(
      opacityPercent: opacityPercent ?? this.opacityPercent,
      textSize: textSize ?? this.textSize,
      speed: speed ?? this.speed,
      maxConcurrentComments:
          maxConcurrentComments ?? this.maxConcurrentComments,
      avoidSubtitleArea: avoidSubtitleArea ?? this.avoidSubtitleArea,
      liveDelaySeconds: liveDelaySeconds ?? this.liveDelaySeconds,
      manualOffsetSeconds: manualOffsetSeconds ?? this.manualOffsetSeconds,
      forceWhiteText: forceWhiteText ?? this.forceWhiteText,
      hideFixedComments: hideFixedComments ?? this.hideFixedComments,
      fontSizePercent: fontSizePercent ?? this.fontSizePercent,
      speedPercent: speedPercent ?? this.speedPercent,
      baseColorValue: baseColorValue ?? this.baseColorValue,
      outlineColorValue: outlineColorValue ?? this.outlineColorValue,
      outlineWidthTenths: outlineWidthTenths ?? this.outlineWidthTenths,
      maxPerSecond: maxPerSecond ?? this.maxPerSecond,
      usePosterSize: usePosterSize ?? this.usePosterSize,
      usePosterPosition: usePosterPosition ?? this.usePosterPosition,
      ngWords: ngWords ?? this.ngWords,
      channelOverrides: channelOverrides ?? this.channelOverrides,
      channelOverrideLabels:
          channelOverrideLabels ?? this.channelOverrideLabels,
    );
  }

  JikkyoSettings withAddedNgWord(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return this;
    final foldedNew = _foldForFilter(trimmed);
    for (final existing in ngWords) {
      if (_foldForFilter(existing) == foldedNew) return this;
    }
    final next = <String>[...ngWords, trimmed];
    if (next.length > 50) {
      next.removeRange(0, next.length - 50);
    }
    return copyWith(ngWords: List.unmodifiable(next));
  }

  JikkyoSettings withoutNgWord(String word) {
    final next = [
      for (final existing in ngWords)
        if (existing != word) existing,
    ];
    if (next.length == ngWords.length) return this;
    return copyWith(ngWords: List.unmodifiable(next));
  }

  JikkyoSettings withoutAllNgWords() =>
      ngWords.isEmpty ? this : copyWith(ngWords: const []);

  JikkyoSettings withChannelOverride(
    String key,
    String jkIdOrOff, {
    String? label,
  }) {
    final nextOverrides = Map<String, String>.from(channelOverrides);
    nextOverrides[key] = jkIdOrOff;
    final nextLabels = Map<String, String>.from(channelOverrideLabels);
    if (label != null && label.trim().isNotEmpty) {
      nextLabels[key] = label.trim();
    }
    return copyWith(
      channelOverrides: Map.unmodifiable(nextOverrides),
      channelOverrideLabels: Map.unmodifiable(nextLabels),
    );
  }

  JikkyoSettings withoutChannelOverride(String key) {
    final nextOverrides = Map<String, String>.from(channelOverrides)
      ..remove(key);
    final nextLabels = Map<String, String>.from(channelOverrideLabels)
      ..remove(key);
    return copyWith(
      channelOverrides: Map.unmodifiable(nextOverrides),
      channelOverrideLabels: Map.unmodifiable(nextLabels),
    );
  }

  JikkyoSettings withoutAllChannelOverrides() =>
      copyWith(channelOverrides: const {}, channelOverrideLabels: const {});

  String toJsonString() => jsonEncode({
    'opacityPercent': opacityPercent,
    'textSize': textSize.name,
    'speed': speed.name,
    'maxConcurrentComments': maxConcurrentComments,
    'avoidSubtitleArea': avoidSubtitleArea,
    'liveDelaySeconds': liveDelaySeconds,
    'manualOffsetSeconds': manualOffsetSeconds,
    'forceWhiteText': forceWhiteText,
    'hideFixedComments': hideFixedComments,
    'fontSizePercent': fontSizePercent,
    'speedPercent': speedPercent,
    'baseColorValue': baseColorValue,
    'outlineColorValue': outlineColorValue,
    'outlineWidthTenths': outlineWidthTenths,
    'maxPerSecond': maxPerSecond,
    'usePosterSize': usePosterSize,
    'usePosterPosition': usePosterPosition,
    'ngWords': ngWords,
    'channelOverrides': channelOverrides,
    'channelOverrideLabels': channelOverrideLabels,
  });

  /// Restores a settings value. Every field validates against
  /// its option set and falls back to the default on its own,
  /// so a value written by a different build — or a corrupt
  /// one — degrades field by field instead of failing whole.
  static JikkyoSettings fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return defaults;
      final opacity = _parseFlexInt(decoded['opacityPercent']);
      final maxConc = _parseFlexInt(decoded['maxConcurrentComments']);
      final delay = _parseFlexInt(decoded['liveDelaySeconds']);
      final offset = _parseFlexInt(decoded['manualOffsetSeconds']);
      final sizeName = decoded['textSize']?.toString();
      final speedName = decoded['speed']?.toString();
      final avoidSub = decoded['avoidSubtitleArea'];
      final forceWhite = decoded['forceWhiteText'];
      final hideFixed = decoded['hideFixedComments'];
      final fontSizePercent = _parseFlexInt(decoded['fontSizePercent']);
      final speedPercent = _parseFlexInt(decoded['speedPercent']);
      final baseColor = _parseFlexInt(decoded['baseColorValue']);
      final outlineColor = _parseFlexInt(decoded['outlineColorValue']);
      final outlineWidth = _parseFlexInt(decoded['outlineWidthTenths']);
      final maxPerSecond = _parseFlexInt(decoded['maxPerSecond']);
      final usePosterSize = decoded['usePosterSize'];
      final usePosterPosition = decoded['usePosterPosition'];

      int bounded(int? value, int min, int max, int fallback) =>
          (value != null && value >= min && value <= max) ? value : fallback;
      int argb(int? value, int fallback) =>
          value == null ? fallback : 0xFF000000 | (value & 0x00FFFFFF);

      final rawNgWords = decoded['ngWords'];
      final ngWords = <String>[];
      if (rawNgWords is List) {
        final seen = <String>{};
        for (final entry in rawNgWords) {
          final w = entry.toString().trim();
          if (w.isNotEmpty && seen.add(_foldForFilter(w))) {
            ngWords.add(w);
          }
        }
      }

      final rawOverrides = decoded['channelOverrides'];
      final overrides = <String, String>{};
      if (rawOverrides is Map) {
        for (final entry in rawOverrides.entries) {
          final k = entry.key.toString();
          final v = entry.value.toString();
          if (k.isNotEmpty &&
              (v == kJikkyoDisabledId || jikkyoChannelById(v) != null)) {
            overrides[k] = v;
          }
        }
      }

      final rawLabels = decoded['channelOverrideLabels'];
      final labels = <String, String>{};
      if (rawLabels is Map) {
        for (final entry in rawLabels.entries) {
          final k = entry.key.toString();
          final v = entry.value.toString().trim();
          if (k.isNotEmpty && v.isNotEmpty && overrides.containsKey(k)) {
            labels[k] = v;
          }
        }
      }

      return JikkyoSettings(
        opacityPercent: bounded(opacity, 0, 100, defaults.opacityPercent),
        textSize: JikkyoTextSizePreset.values.firstWhere(
          (e) => e.name == sizeName,
          orElse: () => defaults.textSize,
        ),
        speed: JikkyoSpeedPreset.values.firstWhere(
          (e) => e.name == speedName,
          orElse: () => defaults.speed,
        ),
        maxConcurrentComments: bounded(
          maxConc,
          jikkyoMaxConcurrentMin,
          jikkyoMaxConcurrentMax,
          defaults.maxConcurrentComments,
        ),
        avoidSubtitleArea: avoidSub is bool
            ? avoidSub
            : defaults.avoidSubtitleArea,
        liveDelaySeconds:
            (delay != null && jikkyoLiveDelayOptions.contains(delay))
            ? delay
            : defaults.liveDelaySeconds,
        manualOffsetSeconds: offset != null
            ? clampJikkyoManualOffset(offset)
            : defaults.manualOffsetSeconds,
        forceWhiteText: forceWhite is bool
            ? forceWhite
            : defaults.forceWhiteText,
        hideFixedComments: hideFixed is bool
            ? hideFixed
            : defaults.hideFixedComments,
        fontSizePercent: bounded(
          fontSizePercent,
          jikkyoFontSizePercentMin,
          jikkyoFontSizePercentMax,
          defaults.fontSizePercent,
        ),
        speedPercent: bounded(
          speedPercent,
          jikkyoSpeedPercentMin,
          jikkyoSpeedPercentMax,
          defaults.speedPercent,
        ),
        baseColorValue: argb(baseColor, defaults.baseColorValue),
        outlineColorValue: argb(outlineColor, defaults.outlineColorValue),
        outlineWidthTenths: bounded(
          outlineWidth,
          jikkyoOutlineWidthAuto,
          jikkyoOutlineWidthTenthsMax,
          defaults.outlineWidthTenths,
        ),
        maxPerSecond: bounded(
          maxPerSecond,
          0,
          jikkyoMaxPerSecondMax,
          defaults.maxPerSecond,
        ),
        usePosterSize: usePosterSize is bool
            ? usePosterSize
            : defaults.usePosterSize,
        usePosterPosition: usePosterPosition is bool
            ? usePosterPosition
            : defaults.usePosterPosition,
        ngWords: List.unmodifiable(ngWords),
        channelOverrides: Map.unmodifiable(overrides),
        channelOverrideLabels: Map.unmodifiable(labels),
      );
    } catch (_) {
      return defaults;
    }
  }

  static bool _mapEquals(Map<String, String> a, Map<String, String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is JikkyoSettings &&
            other.opacityPercent == opacityPercent &&
            other.textSize == textSize &&
            other.speed == speed &&
            other.maxConcurrentComments == maxConcurrentComments &&
            other.avoidSubtitleArea == avoidSubtitleArea &&
            other.liveDelaySeconds == liveDelaySeconds &&
            other.manualOffsetSeconds == manualOffsetSeconds &&
            other.forceWhiteText == forceWhiteText &&
            other.hideFixedComments == hideFixedComments &&
            other.fontSizePercent == fontSizePercent &&
            other.speedPercent == speedPercent &&
            other.baseColorValue == baseColorValue &&
            other.outlineColorValue == outlineColorValue &&
            other.outlineWidthTenths == outlineWidthTenths &&
            other.maxPerSecond == maxPerSecond &&
            other.usePosterSize == usePosterSize &&
            other.usePosterPosition == usePosterPosition &&
            _listEquals(other.ngWords, ngWords) &&
            _mapEquals(other.channelOverrides, channelOverrides) &&
            _mapEquals(other.channelOverrideLabels, channelOverrideLabels));
  }

  @override
  int get hashCode => Object.hash(
    opacityPercent,
    textSize,
    speed,
    maxConcurrentComments,
    avoidSubtitleArea,
    liveDelaySeconds,
    manualOffsetSeconds,
    forceWhiteText,
    hideFixedComments,
    fontSizePercent,
    speedPercent,
    baseColorValue,
    outlineColorValue,
    outlineWidthTenths,
    maxPerSecond,
    usePosterSize,
    usePosterPosition,
    Object.hashAll(ngWords),
    Object.hashAllUnordered(
      channelOverrides.entries.map((e) => '${e.key}=${e.value}'),
    ),
  );
}
