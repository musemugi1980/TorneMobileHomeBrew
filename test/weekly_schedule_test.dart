import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/weekly_schedule.dart';
import 'package:tmhb/core/core.dart';

const _channel = ScheduleChannel(
  broadcastingType: 2,
  channelType: 2,
  serviceId: 1234,
);

RecordSchedule _schedule(
  String id,
  DateTime start, {
  int durationSeconds = 1800,
  int quality = 100,
  String destination = 'HDD',
  String conditionId = '1',
}) => RecordSchedule(
  id: id,
  start: start,
  durationSeconds: durationSeconds,
  conditionId: conditionId,
  channel: _channel,
  desiredQualityMode: quality,
  desiredMatchingId: '0x0,0x0,0x1234,0x0',
  reservationCreatorId: '2000',
  priorityFlag: 0,
  recordDestinationId: destination,
);

class _FakeSchedules implements ScheduleService {
  _FakeSchedules([List<RecordSchedule>? initial]) : items = [...?initial];

  final List<RecordSchedule> items;
  final List<NewRecordSchedule> created = [];
  final List<String> deleted = [];
  final Map<DateTime, List<RecordSchedule>> conflicts = {};
  DateTime? failCreateAt;
  String? failDeleteId;
  int _nextId = 500;

  @override
  Future<List<RecordSchedule>> listSchedules({
    int startingIndex = 0,
    int requestedCount = 50,
  }) async {
    if (startingIndex >= items.length) return const [];
    final end = startingIndex + requestedCount;
    return items.sublist(
      startingIndex,
      end > items.length ? items.length : end,
    );
  }

  @override
  Future<String> createSchedule(NewRecordSchedule schedule) async {
    if (schedule.start == failCreateAt) {
      throw NasneError.soapFault(
        errorCode: '500',
        source: 'soap:X_CreateRecordSchedule',
      );
    }
    created.add(schedule);
    final id = '${_nextId++}';
    items.add(
      _schedule(
        id,
        schedule.start,
        durationSeconds: schedule.durationSeconds,
        quality: schedule.desiredQualityMode,
        destination: schedule.recordDestinationId,
      ),
    );
    return id;
  }

  @override
  Future<void> updateSchedule(ScheduleUpdate update) async {}

  @override
  Future<void> deleteSchedule(String id) async {
    if (id == failDeleteId) {
      throw NasneError.soapFault(
        errorCode: '500',
        source: 'soap:X_DeleteRecordSchedule',
      );
    }
    deleted.add(id);
    items.removeWhere((s) => s.id == id);
  }

  @override
  Future<List<RecordSchedule>> checkConflicts(
    NewRecordSchedule candidate,
  ) async => conflicts[candidate.start] ?? const [];
}

void main() {
  final first = DateTime.utc(2026, 12, 7, 12);

  // The chain inference remains for reservations the pre-201
  // batch flow materialised (plan 184); new reservations use
  // the device-native recurrence (plan 201) and are covered by
  // recurring_schedule_test.dart. The batch-creation tests that
  // used to live here were removed with that flow.
  group('weekly groups', () {
    test('groups an exact seven-day chain with the same settings', () {
      final groups = weeklyScheduleGroups([
        _schedule('3', first.add(const Duration(days: 14))),
        _schedule('1', first),
        _schedule('2', first.add(const Duration(days: 7))),
        _schedule('other', first.add(const Duration(days: 7)), quality: 230),
      ]);

      expect(groups.keys, containsAll(['1', '2', '3']));
      expect(groups.containsKey('other'), isFalse);
      expect(groups['2']!.occurrenceOf('2'), 2);
      expect(groups['2']!.total, 3);
    });

    test('a missing week splits the visible chain', () {
      final groups = weeklyScheduleGroups([
        _schedule('1', first),
        _schedule('2', first.add(const Duration(days: 7))),
        _schedule('4', first.add(const Duration(days: 21))),
        _schedule('5', first.add(const Duration(days: 28))),
      ]);

      expect(groups['1']!.total, 2);
      expect(groups['4']!.total, 2);
      expect(groups['5']!.occurrenceOf('5'), 2);
    });

    test('a native recurring entry never joins a chain (plan 201)', () {
      // A device-native weekly entry (conditionId w1 for this
      // Monday start) sitting seven days before a same-settings
      // one-off must not turn the pair into a legacy chain: the
      // recurring entry is a single self-rolling reservation,
      // not an occurrence of a materialised series.
      final groups = weeklyScheduleGroups([
        _schedule('1', first, conditionId: 'w1'),
        _schedule('2', first.add(const Duration(days: 7))),
        _schedule('3', first.add(const Duration(days: 14))),
      ]);

      expect(groups.containsKey('1'), isFalse);
      expect(groups['2']!.total, 2);
      expect(groups['3']!.occurrenceOf('3'), 2);
    });
  });

  group('weekly deletion', () {
    test('reports a partial group deletion', () async {
      final schedules = [
        _schedule('1', first),
        _schedule('2', first.add(const Duration(days: 7))),
        _schedule('3', first.add(const Duration(days: 14))),
      ];
      final service = _FakeSchedules(schedules)..failDeleteId = '2';
      final group = weeklyScheduleGroups(schedules)['1']!;

      final result = await deleteWeeklyScheduleGroup(service, group);

      expect(result.isComplete, isFalse);
      expect(result.deleted.map((s) => s.id), ['1']);
      expect(result.failed!.id, '2');
      expect(result.notAttempted.map((s) => s.id), ['3']);
      expect(service.items.map((s) => s.id), ['2', '3']);
    });
  });
}
