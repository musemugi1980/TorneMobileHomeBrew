/// "おまかせ録画" (auto record) rules: the viewer's standing
/// recording rules, re-implemented in this app's own style from
/// the feature survey of the marukomemaster fork (plan 192).
///
/// A rule says: programmes whose title / description matches a
/// keyword (and none of the exclusion keywords), optionally
/// narrowed by genre, channel, weekday and a time-of-day window,
/// are reserved automatically on one of the registered nasne
/// (the checker allocates across devices; plan 216). Rules
/// are evaluated in list order — the list order *is* the priority
/// order. A "once only" rule fires a single time and is then
/// consumed (see the consumed record in app/auto_record_checker).
///
/// This file is the pure policy layer: the rule model, its
/// JSON persistence shape, and the matching / candidate logic.
/// Persistence lives in the key-value store under its own keys,
/// apart from the registration records and apart from the
/// volatile run state (consumed-once record, last result), so a
/// corrupt rule value can never be overwritten by a checker run
/// and a corrupt run state can never erase a rule: the rules key
/// is written only by an explicit viewer edit, and a value that
/// does not parse is reported as corrupt instead of degrading
/// silently (see [tryParseAutoRecordRules]).
library;

import 'dart:convert';

import '../core/core.dart';
import 'schedule_channel_selection.dart';

/// One auto-record rule. [id] is a stable local identifier
/// (created by the editor); the consumed-once record keys on it,
/// so an edit keeps the id and a delete + recreate is a new rule.
class AutoRecordRule {
  const AutoRecordRule({
    required this.id,
    this.name = '',
    this.enabled = true,
    this.keyword = '',
    this.excludeKeywords = const [],
    this.genreLevel1,
    this.channelKey,
    this.channelLabel,
    this.weekdays = const {},
    this.startMinutes,
    this.endMinutes,
    this.onceOnly = false,
    this.qualityMode = 100,
  });

  final String id;

  /// Viewer-facing name; empty means "show the keyword".
  final String name;
  final bool enabled;

  /// Substring matched case-insensitively against the title,
  /// short text, description, cast and channel name (the EPG
  /// search's field set). Empty matches every programme (a
  /// genre- or channel-only rule).
  final String keyword;

  /// Any hit rejects the programme, even when [keyword] hits.
  final List<String> excludeKeywords;

  /// ARIB genre level-1, or null for any genre.
  final int? genreLevel1;

  /// Channel identity in [scheduleChannelKey] form
  /// (band:network:TS:service), or null for any channel. The key
  /// is device-independent: the same service on another nasne
  /// has the same key, which is what lets one rule apply to
  /// every registered unit.
  final String? channelKey;

  /// Display name of the channel at pick time (the key alone
  /// does not carry it). Cosmetic only; matching uses the key.
  final String? channelLabel;

  /// JST weekdays (1 = Monday .. 7 = Sunday, [DateTime.weekday]
  /// numbering) of the programme's start. Empty means any day.
  final Set<int> weekdays;

  /// JST time-of-day window of the programme's start, in
  /// minutes since midnight. Both null means any time. When
  /// [endMinutes] <= [startMinutes] the window wraps midnight
  /// (e.g. 23:00–01:00); equal bounds mean the whole day.
  final int? startMinutes;
  final int? endMinutes;

  /// Fire once, then never again (the consumed record decides).
  final bool onceOnly;

  /// desiredQualityMode of created reservations (100 = DR,
  /// 230 = 3x, the form's measured values).
  final int qualityMode;

  String get displayName =>
      name.trim().isNotEmpty ? name.trim() : keyword.trim();

  AutoRecordRule copyWith({
    String? name,
    bool? enabled,
    String? keyword,
    List<String>? excludeKeywords,
    int? genreLevel1,
    bool clearGenre = false,
    String? channelKey,
    bool clearChannel = false,
    String? channelLabel,
    Set<int>? weekdays,
    int? startMinutes,
    bool clearStartMinutes = false,
    int? endMinutes,
    bool clearEndMinutes = false,
    bool? onceOnly,
    int? qualityMode,
  }) => AutoRecordRule(
    id: id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    keyword: keyword ?? this.keyword,
    excludeKeywords: excludeKeywords ?? this.excludeKeywords,
    genreLevel1: clearGenre ? null : (genreLevel1 ?? this.genreLevel1),
    channelKey: clearChannel ? null : (channelKey ?? this.channelKey),
    channelLabel: clearChannel
        ? null
        : (channelLabel ?? (clearChannel ? null : this.channelLabel)),
    weekdays: weekdays ?? this.weekdays,
    startMinutes: clearStartMinutes
        ? null
        : (startMinutes ?? this.startMinutes),
    endMinutes: clearEndMinutes ? null : (endMinutes ?? this.endMinutes),
    onceOnly: onceOnly ?? this.onceOnly,
    qualityMode: qualityMode ?? this.qualityMode,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'keyword': keyword,
    'excludeKeywords': excludeKeywords,
    if (genreLevel1 != null) 'genreLevel1': genreLevel1,
    if (channelKey != null) 'channelKey': channelKey,
    if (channelLabel != null) 'channelLabel': channelLabel,
    'weekdays': weekdays.toList()..sort(),
    if (startMinutes != null) 'startMinutes': startMinutes,
    if (endMinutes != null) 'endMinutes': endMinutes,
    'onceOnly': onceOnly,
    'qualityMode': qualityMode,
  };

  /// Parses one stored rule; null when the entry cannot be a
  /// rule (no usable id). Unknown / out-of-range fields degrade
  /// to the defaults rather than sinking the whole list.
  static AutoRecordRule? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    int? minutes(Object? v) {
      final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
      return (n != null && n >= 0 && n <= 1439) ? n : null;
    }

    final genre = value['genreLevel1'];
    final quality = value['qualityMode'];
    final weekdays = <int>{};
    for (final e in (value['weekdays'] as List? ?? const [])) {
      final n = e is num ? e.toInt() : int.tryParse('$e');
      if (n != null && n >= 1 && n <= 7) weekdays.add(n);
    }
    return AutoRecordRule(
      id: id,
      name: value['name']?.toString() ?? '',
      enabled: value['enabled'] != false,
      keyword: value['keyword']?.toString() ?? '',
      excludeKeywords: [
        for (final e in (value['excludeKeywords'] as List? ?? const []))
          if (e.toString().trim().isNotEmpty) e.toString().trim(),
      ],
      genreLevel1: genre is num
          ? genre.toInt()
          : int.tryParse('${genre ?? ''}'),
      channelKey: (value['channelKey']?.toString().isNotEmpty ?? false)
          ? value['channelKey'].toString()
          : null,
      channelLabel: value['channelLabel']?.toString(),
      weekdays: weekdays,
      startMinutes: minutes(value['startMinutes']),
      endMinutes: minutes(value['endMinutes']),
      onceOnly: value['onceOnly'] == true,
      qualityMode: (quality is num ? quality.toInt() : 100) == 230 ? 230 : 100,
    );
  }
}

/// Serializes the rule list for the key-value store.
String encodeAutoRecordRules(List<AutoRecordRule> rules) =>
    jsonEncode([for (final r in rules) r.toJson()]);

/// Parses the stored rule list, or null when [raw] holds a
/// non-empty value that is not a rule list at all. The null is
/// the corrupt signal: callers must not overwrite a corrupt
/// value with an empty list (the data-preservation rule), so
/// this is kept distinct from "no rules stored" (null / empty
/// input, which parses to an empty list).
List<AutoRecordRule>? tryParseAutoRecordRules(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    return List.unmodifiable([
      for (final e in decoded) ?AutoRecordRule.fromJson(e),
    ]);
  } catch (_) {
    return null;
  }
}

/// The consumed-once record: rule id -> the event key the rule
/// fired on. Kept in its own key-value entry, apart from the
/// rules themselves (fixed data and volatile run state are
/// stored separately).
Map<String, String> parseAutoRecordConsumed(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const {};
    return Map.unmodifiable({
      for (final e in decoded.entries)
        if (e.key.toString().isNotEmpty && e.value.toString().isNotEmpty)
          e.key.toString(): e.value.toString(),
    });
  } catch (_) {
    return const {};
  }
}

String encodeAutoRecordConsumed(Map<String, String> consumed) =>
    jsonEncode(consumed);

/// Identity of one EPG event for duplicate / consumed purposes:
/// the channel key plus the event id and its start instant. The
/// same broadcast carries the same identity on every nasne.
String autoRecordEventKey(Channel channel, EpgEvent event) =>
    '${scheduleChannelKey(channel)}:${event.eventId}:'
    '${event.start.toUtc().toIso8601String()}';

/// The JST wall clock of [instant] (fields only), matching
/// ui/format.dart's convention without importing it here.
DateTime _jstWall(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 9));

/// Whether [event] on [channel] matches [rule] at all (the
/// once-only consumption and the ended-programme cut are the
/// checker's concerns, not the match's).
bool autoRecordRuleMatches(
  AutoRecordRule rule,
  Channel channel,
  EpgEvent event,
) {
  if (rule.channelKey != null &&
      rule.channelKey != scheduleChannelKey(channel)) {
    return false;
  }
  if (rule.genreLevel1 != null && event.genreLevel1 != rule.genreLevel1) {
    return false;
  }
  final wall = _jstWall(event.start);
  if (rule.weekdays.isNotEmpty && !rule.weekdays.contains(wall.weekday)) {
    return false;
  }
  final start = rule.startMinutes;
  final end = rule.endMinutes;
  if (start != null && end != null && start != end) {
    final minute = wall.hour * 60 + wall.minute;
    final inside = start < end
        ? (minute >= start && minute < end)
        : (minute >= start || minute < end);
    if (!inside) return false;
  }
  final haystack = [
    event.title,
    event.shortText,
    event.description,
    event.cast,
    channel.serviceName,
  ].whereType<String>().join('\n').toLowerCase();
  for (final excluded in rule.excludeKeywords) {
    final needle = excluded.trim().toLowerCase();
    if (needle.isNotEmpty && haystack.contains(needle)) return false;
  }
  final keyword = rule.keyword.trim().toLowerCase();
  if (keyword.isNotEmpty && !haystack.contains(keyword)) return false;
  return true;
}

/// The reservation a match creates, through the existing XSRS
/// create path's input shape — the same construction the
/// reservation form uses (channelType follows broadcastingType,
/// the event id is carried into desiredMatchingID).
NewRecordSchedule autoRecordCandidate(
  AutoRecordRule rule,
  Channel channel,
  EpgEvent event,
) => NewRecordSchedule(
  start: event.start,
  durationSeconds: event.duration.inSeconds,
  channel: ScheduleChannel(
    broadcastingType: channel.broadcastingType,
    channelType: channel.broadcastingType,
    serviceId: channel.serviceId,
  ),
  networkId: channel.networkId,
  eventId: event.eventId,
  desiredQualityMode: rule.qualityMode,
);
