/// Legacy weekly chains and shared reservation-list helpers.
///
/// Until plan 201 the app had no confirmed recurrence field,
/// so a "weekly reservation" was materialised as a bounded
/// number of one-off reservations created in advance (plan
/// 184). The device-native recurrence (plan 200 / 201,
/// app/recurring_schedule.dart) replaces that flow for new
/// reservations: one entry whose scheduledConditionID carries
/// the rule, rolled forward by the device itself.
///
/// What remains here serves reservations that already exist:
/// the visible-chain inference the list and detail screens
/// still use for batch-created reservations (and the group
/// deletion built on it), plus the whole-list reader, the
/// exact-duplicate test and the device cap constant, which
/// the auto-record checker (plan 192) shares.
library;

import '../core/core.dart';

/// Measured device reservation cap: the 101st reservation is refused.
const maxRecordSchedules = 100;

/// A visible chain of reservations exactly seven days apart with the
/// same channel and recording settings.
///
/// This is an inference from the concrete list items, not a native
/// repeat rule read from the device. Deleting or recording one
/// occurrence can therefore split or shorten the visible chain.
class WeeklyScheduleGroup {
  WeeklyScheduleGroup(List<RecordSchedule> schedules)
    : schedules = List.unmodifiable(schedules);

  final List<RecordSchedule> schedules;

  int get total => schedules.length;

  /// One-based position of [id] in this visible chain, or null when
  /// the reservation is not part of the chain.
  int? occurrenceOf(String id) {
    final index = schedules.indexWhere((s) => s.id == id);
    return index < 0 ? null : index + 1;
  }
}

/// Groups reservations into visible weekly chains, keyed by schedule
/// id. Only chains of at least two occurrences are returned.
///
/// Device-native recurring reservations (plan 201) never join a
/// chain: they are a single self-rolling entry, not one
/// occurrence of a materialised series, however their settings
/// line up with a neighbouring one-off. Entries with an
/// unmeasured condition id are excluded for the same reason
/// (plan 203): grouping one into a chain would offer it for
/// group deletion as if it were a plain one-off.
Map<String, WeeklyScheduleGroup> weeklyScheduleGroups(
  List<RecordSchedule> schedules,
) {
  final byKey = <String, List<RecordSchedule>>{};
  for (final schedule in schedules) {
    if (conditionIdKindOf(schedule.conditionId) != ConditionIdKind.oneOff) {
      continue;
    }
    byKey.putIfAbsent(_groupKey(schedule), () => []).add(schedule);
  }

  final result = <String, WeeklyScheduleGroup>{};
  for (final sameSettings in byKey.values) {
    sameSettings.sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.id.compareTo(b.id);
    });
    final chains = <List<RecordSchedule>>[];
    for (final schedule in sameSettings) {
      List<RecordSchedule>? chain;
      for (final candidate in chains) {
        if (candidate.last.start.add(const Duration(days: 7)) ==
            schedule.start) {
          chain = candidate;
          break;
        }
      }
      if (chain == null) {
        chains.add([schedule]);
      } else {
        chain.add(schedule);
      }
    }
    for (final chain in chains) {
      if (chain.length < 2) continue;
      final group = WeeklyScheduleGroup(chain);
      for (final schedule in chain) {
        result[schedule.id] = group;
      }
    }
  }
  return result;
}

String _groupKey(RecordSchedule s) => [
  s.channel.broadcastingType,
  s.channel.channelType,
  s.channel.serviceId,
  s.durationSeconds,
  s.desiredQualityMode,
  s.priorityFlag,
  s.recordDestinationId,
].join(':');

/// Whether [existing] already covers exactly the same channel, start
/// and duration as [candidate]. Quality and destination are not part
/// of duplicate identity: creating another reservation for the same
/// programme slot would still be a duplicate recording.
bool isExactScheduleDuplicate(
  RecordSchedule existing,
  NewRecordSchedule candidate,
) =>
    existing.channel.broadcastingType == candidate.channel.broadcastingType &&
    existing.channel.channelType == candidate.channel.channelType &&
    existing.channel.serviceId == candidate.channel.serviceId &&
    existing.start == candidate.start &&
    existing.durationSeconds == candidate.durationSeconds;

/// Reads every reservation, paging past the service's 50-item page.
/// Paging stops at a short page or a page adding no new id, matching
/// the reservation-list provider's guard against doubles that ignore
/// paging.
Future<List<RecordSchedule>> listAllSchedules(ScheduleService service) async {
  final all = <RecordSchedule>[];
  final seen = <String>{};
  var index = 0;
  while (true) {
    final page = await service.listSchedules(
      startingIndex: index,
      requestedCount: 50,
    );
    var added = 0;
    for (final schedule in page) {
      if (seen.add(schedule.id)) {
        all.add(schedule);
        added++;
      }
    }
    if (page.length < 50 || added == 0) break;
    index += page.length;
  }
  return all;
}

class WeeklyScheduleDeleteResult {
  const WeeklyScheduleDeleteResult({
    required this.deleted,
    this.failed,
    this.error,
    required this.notAttempted,
  });

  final List<RecordSchedule> deleted;
  final RecordSchedule? failed;
  final NasneError? error;
  final List<RecordSchedule> notAttempted;

  bool get isComplete => failed == null;
}

/// Deletes every visible occurrence in [group], stopping at the
/// first failure and reporting the partial result explicitly.
Future<WeeklyScheduleDeleteResult> deleteWeeklyScheduleGroup(
  ScheduleService service,
  WeeklyScheduleGroup group,
) async {
  final deleted = <RecordSchedule>[];
  for (var i = 0; i < group.schedules.length; i++) {
    final schedule = group.schedules[i];
    try {
      await service.deleteSchedule(schedule.id);
      deleted.add(schedule);
    } on NasneError catch (error) {
      return WeeklyScheduleDeleteResult(
        deleted: List.unmodifiable(deleted),
        failed: schedule,
        error: error,
        notAttempted: List.unmodifiable(group.schedules.sublist(i + 1)),
      );
    }
  }
  return WeeklyScheduleDeleteResult(
    deleted: List.unmodifiable(deleted),
    notAttempted: const [],
  );
}
