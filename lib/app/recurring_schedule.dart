/// Device-native recurring reservations (plan 200 / 201).
///
/// A recurring reservation is a single list entry whose
/// `scheduledConditionID` carries the recurrence rule. The
/// device rolls the entry forward after each broadcast —
/// advancing the start to the next occurrence and re-pointing
/// the desiredMatchingID at that occurrence's event — so the
/// app creates exactly one reservation and never expands
/// future occurrences itself.
///
/// The values were measured from reservations the official
/// torne app created (plan 200): daily is `d`, Monday–Friday
/// is `w15`, Monday–Saturday is `w16`, and weekly is `w1`..`w7`
/// for the programme's weekday, Monday through Sunday. The
/// mapping agrees with the table the KAI author measured while
/// implementing the same feature independently (plan 200.3).
library;

import '../core/core.dart';

/// A recurrence choice for a programme-linked reservation, in
/// the order the official app offers them.
enum ScheduleRecurrence { once, daily, weekdays, mondayToSaturday, weekly }

/// The `scheduledConditionID` a create sends for [recurrence].
///
/// The weekly value follows the weekday of [start] in JST (the
/// device's wall clock), numbered Monday 1 .. Sunday 7 — the
/// same numbering as [DateTime.weekday]. [ScheduleRecurrence.once]
/// yields the empty value a one-off create sends (the device
/// normalises it to "1").
String recurrenceConditionId(ScheduleRecurrence recurrence, DateTime start) {
  return switch (recurrence) {
    ScheduleRecurrence.once => '',
    ScheduleRecurrence.daily => 'd',
    ScheduleRecurrence.weekdays => 'w15',
    ScheduleRecurrence.mondayToSaturday => 'w16',
    ScheduleRecurrence.weekly => 'w${_jstWeekday(start)}',
  };
}

/// The weekday of [instant] on the device's wall clock (JST,
/// UTC+9, no DST), Monday 1 .. Sunday 7.
int _jstWeekday(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 9)).weekday;

/// The recurrence a listed reservation's condition id encodes,
/// or null when the value is not a known recurrence. Null
/// covers both the one-off server default ("1" / empty) and
/// values this app has not measured; the two must not be
/// conflated — use `conditionIdKindOf` (core schedule model,
/// plan 203) to tell an unknown value from a one-off before
/// deleting or rebuilding an entry.
ScheduleRecurrence? recurrenceOfConditionId(String conditionId) {
  switch (conditionId) {
    case 'd':
      return ScheduleRecurrence.daily;
    case 'w15':
      return ScheduleRecurrence.weekdays;
    case 'w16':
      return ScheduleRecurrence.mondayToSaturday;
  }
  if (conditionId.length == 2 && conditionId.startsWith('w')) {
    final day = int.tryParse(conditionId.substring(1));
    if (day != null && day >= 1 && day <= 7) {
      return ScheduleRecurrence.weekly;
    }
  }
  return null;
}

/// Whether [conditionId] marks a device-native recurring
/// reservation.
bool isRecurrenceConditionId(String conditionId) =>
    recurrenceOfConditionId(conditionId) != null;

/// Viewer-facing label of a recurrence choice, as offered by
/// the official app.
String recurrenceLabel(ScheduleRecurrence recurrence) => switch (recurrence) {
  ScheduleRecurrence.once => '一回録画',
  ScheduleRecurrence.daily => '毎日',
  ScheduleRecurrence.weekdays => '月〜金',
  ScheduleRecurrence.mondayToSaturday => '月〜土',
  ScheduleRecurrence.weekly => '毎週',
};

/// Viewer-facing label of the recurrence a listed
/// reservation's condition id encodes: '' for a one-off, the
/// rule name for a known recurrence, and an explicit
/// undetermined marker for a value this app has not measured
/// (plan 203) — an unknown entry must read as unknown, not
/// as an ordinary one-off.
String recurrenceConditionLabel(String conditionId) {
  final recurrence = recurrenceOfConditionId(conditionId);
  if (recurrence != null) return recurrenceLabel(recurrence);
  return isUnknownConditionId(conditionId) ? '条件不明' : '';
}
