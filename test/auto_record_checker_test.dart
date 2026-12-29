import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/auto_record_checker.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/auto_record_policy.dart';

const _channel = Channel(
  broadcastingType: 2,
  networkId: 32736,
  transportStreamId: 32736,
  serviceId: 1024,
  serviceType: 1,
  channelNumber: 1,
  serviceName: 'テスト放送',
);

const _scheduleChannel = ScheduleChannel(
  broadcastingType: 2,
  channelType: 2,
  serviceId: 1024,
);

final _now = DateTime.utc(2026, 12, 7, 0);

EpgEvent _event(
  String title, {
  int hoursFromNow = 2,
  int minutesFromNow = 0,
  int eventId = 1,
  int durationMinutes = 60,
}) => EpgEvent(
  eventId: eventId,
  start: _now.add(Duration(hours: hoursFromNow, minutes: minutesFromNow)),
  duration: Duration(minutes: durationMinutes),
  title: title,
);

EpgGuide _guide(List<EpgEvent> events) => EpgGuide(
  broadcastingType: 2,
  services: [EpgServiceGuide(channel: _channel, events: events)],
);

RecordSchedule _existing(
  String id,
  DateTime start, {
  int durationSeconds = 3600,
  String desiredMatchingId = '0x0,0x0,0x400,0x0',
}) => RecordSchedule(
  id: id,
  start: start,
  durationSeconds: durationSeconds,
  conditionId: '1',
  channel: _scheduleChannel,
  desiredQualityMode: 100,
  desiredMatchingId: desiredMatchingId,
  reservationCreatorId: '2000',
  priorityFlag: 0,
  recordDestinationId: 'HDD',
);

class _FakeSchedules implements ScheduleService {
  _FakeSchedules([List<RecordSchedule>? initial]) : items = [...?initial];

  final List<RecordSchedule> items;
  final List<NewRecordSchedule> created = [];
  final Map<DateTime, List<RecordSchedule>> conflictsByStart = {};
  final Set<DateTime> failCreateAt = {};
  final Map<DateTime, String> failCreateCodeAt = {};
  bool failList = false;
  int _nextId = 900;

  @override
  Future<List<RecordSchedule>> listSchedules({
    int startingIndex = 0,
    int requestedCount = 50,
  }) async {
    if (failList) {
      throw NasneError.soapFault(errorCode: '500', source: 'soap:list');
    }
    if (startingIndex >= items.length) return const [];
    final end = startingIndex + requestedCount;
    return items.sublist(
      startingIndex,
      end > items.length ? items.length : end,
    );
  }

  @override
  Future<String> createSchedule(NewRecordSchedule schedule) async {
    if (failCreateAt.contains(schedule.start)) {
      throw NasneError.soapFault(errorCode: '500', source: 'soap:create');
    }
    final failCode = failCreateCodeAt[schedule.start];
    if (failCode != null) {
      throw NasneError.soapFault(errorCode: failCode, source: 'soap:create');
    }
    created.add(schedule);
    items.add(_existing('${_nextId++}', schedule.start));
    return '$_nextId';
  }

  @override
  Future<void> updateSchedule(ScheduleUpdate update) async {}

  @override
  Future<void> deleteSchedule(String id) async {}

  @override
  Future<List<RecordSchedule>> checkConflicts(
    NewRecordSchedule candidate,
  ) async => conflictsByStart[candidate.start] ?? const [];
}

AutoRecordRule _rule(String id, String keyword, {bool onceOnly = false}) =>
    AutoRecordRule(id: id, keyword: keyword, onceOnly: onceOnly);

AutoRecordTarget _target(
  _FakeSchedules service,
  List<EpgEvent> events, {
  String host = '192.168.0.10',
}) => AutoRecordTarget(
  reg: RegisteredNasne(
    host: host,
    udn: 'uuid:test',
    friendlyName: 'test',
    macAddr: '00:11:22:33:44:55',
  ),
  guides: [_guide(events)],
  schedules: service,
);

void main() {
  group('checker', () {
    test('creates reservations for matches on the device', () async {
      final service = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(service, [_event('映画A'), _event('ドラマB', hoursFromNow: 3)]),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.created.single.title, '映画A');
      expect(service.created.single.eventId, 1);
      expect(result.hasFailures, isFalse);
    });

    test('ended programmes are never matched', () async {
      final service = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(service, [_event('映画A', hoursFromNow: -2)]),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
    });

    test('two rules matching one programme create one reservation', () async {
      final service = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画'), _rule('r2', '映画')],
        consumedOnce: const {},
        targets: [
          _target(service, [_event('映画A')]),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.skippedDuplicates, 1);
    });

    test('an existing exact reservation is skipped as a duplicate', () async {
      final start = _now.add(const Duration(hours: 2));
      final service = _FakeSchedules([_existing('1', start)]);
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(service, [_event('映画A')]),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
      expect(result.skippedDuplicates, 1);
    });

    test(
      'once-only rule is consumed by a creation and by a duplicate',
      () async {
        final service = _FakeSchedules();
        final first = await runAutoRecordCheck(
          rules: [_rule('r1', '映画', onceOnly: true)],
          consumedOnce: const {},
          targets: [
            _target(service, [
              _event('映画A'),
              _event('映画B', hoursFromNow: 4, eventId: 2),
            ]),
          ],
          now: _now,
        );
        expect(first.createdCount, 1);
        expect(first.consumedOnce.keys, ['r1']);

        // A second run with the consumed record creates nothing.
        final second = await runAutoRecordCheck(
          rules: [_rule('r1', '映画', onceOnly: true)],
          consumedOnce: first.consumedOnce,
          targets: [
            _target(service, [_event('映画C', hoursFromNow: 6, eventId: 3)]),
          ],
          now: _now,
        );
        expect(second.createdCount, 0);
      },
    );

    test('a failed creation does not consume a once-only rule', () async {
      final service = _FakeSchedules();
      service.failCreateAt.add(_now.add(const Duration(hours: 2)));
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画', onceOnly: true)],
        consumedOnce: const {},
        targets: [
          _target(service, [_event('映画A')]),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
      expect(result.failures, hasLength(1));
      expect(result.consumedOnce, isEmpty);
    });

    test('one failure does not stop later programmes', () async {
      final service = _FakeSchedules();
      service.failCreateAt.add(_now.add(const Duration(hours: 2)));
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(service, [
            _event('映画A'),
            _event('映画B', hoursFromNow: 4, eventId: 2),
          ]),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.failures, hasLength(1));
      expect(result.summary, contains('失敗1件'));
    });

    test('a conflict-list hit skips instead of failing', () async {
      final service = _FakeSchedules();
      final start = _now.add(const Duration(hours: 2));
      service.conflictsByStart[start] = [
        _existing('7', start.add(const Duration(minutes: 30))),
      ];
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(service, [_event('映画A')]),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
      expect(result.skippedConflicts, 1);
      expect(result.failures, isEmpty);
      expect(result.summary, contains('時間帯重なり1件をスキップ'));
    });

    test('the device cap stops creation before it is exceeded', () async {
      final service = _FakeSchedules([
        for (var i = 0; i < 100; i++)
          _existing('$i', _now.add(Duration(days: 30, hours: i % 24))),
      ]);
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(service, [_event('映画A')]),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
      expect(result.capReached, isTrue);
    });

    test('the same programme on two devices is created once', () async {
      final first = _FakeSchedules();
      final second = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', 'ニュース')],
        consumedOnce: const {},
        targets: [
          _target(first, [_event('ニュースA')], host: '192.168.0.10'),
          _target(second, [_event('ニュースA')], host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.created.single.host, '192.168.0.10');
      expect(first.created, hasLength(1));
      expect(second.created, isEmpty);
      expect(result.failures, isEmpty);
    });

    test(
      'a reservation on the other device suppresses creation everywhere',
      () async {
        final start = _now.add(const Duration(hours: 2));
        final first = _FakeSchedules();
        final second = _FakeSchedules([_existing('1', start)]);
        final result = await runAutoRecordCheck(
          rules: [_rule('r1', 'ニュース', onceOnly: true)],
          consumedOnce: const {},
          targets: [
            _target(first, [_event('ニュースA')], host: '192.168.0.10'),
            _target(second, [_event('ニュースA')], host: '192.168.0.11'),
          ],
          now: _now,
        );
        expect(result.createdCount, 0);
        expect(result.skippedDuplicates, 1);
        expect(first.created, isEmpty);
        expect(second.created, isEmpty);
        expect(result.consumedOnce.keys, ['r1']);
      },
    );

    test('event identity suppresses even when durations differ', () async {
      final start = _now.add(const Duration(hours: 2));
      final first = _FakeSchedules();
      final second = _FakeSchedules([
        _existing(
          '1',
          start,
          durationSeconds: 1800,
          desiredMatchingId: '0x0,0x0,0x400,0x1',
        ),
      ]);
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', 'ニュース')],
        consumedOnce: const {},
        targets: [
          _target(first, [_event('ニュースA')], host: '192.168.0.10'),
          _target(second, [_event('ニュースA')], host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
      expect(result.skippedDuplicates, 1);
    });

    test('overlapping programmes spread across devices, then skip', () async {
      final first = _FakeSchedules();
      final second = _FakeSchedules();
      final events = [
        _event('映画A', eventId: 1),
        _event('映画B', minutesFromNow: 15, eventId: 2),
        _event('映画C', minutesFromNow: 30, eventId: 3),
      ];
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(first, events, host: '192.168.0.10'),
          _target(second, events, host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 2);
      expect(result.created.map((c) => c.host), [
        '192.168.0.10',
        '192.168.0.11',
      ]);
      expect(result.skippedConflicts, 1);
      expect(result.failures, isEmpty);
    });

    test('an existing overlap moves the candidate to a free device', () async {
      final start = _now.add(const Duration(hours: 2));
      final first = _FakeSchedules([
        _existing('1', start.add(const Duration(minutes: 30))),
      ]);
      final second = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(first, [_event('映画A')], host: '192.168.0.10'),
          _target(second, [_event('映画A')], host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.created.single.host, '192.168.0.11');
      expect(result.skippedConflicts, 0);
      expect(result.failures, isEmpty);
    });

    test('overlap on every device is a skip, not a failure', () async {
      final start = _now.add(const Duration(hours: 2));
      final busy = start.add(const Duration(minutes: 30));
      final first = _FakeSchedules([_existing('1', busy)]);
      final second = _FakeSchedules([_existing('2', busy)]);
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画', onceOnly: true)],
        consumedOnce: const {},
        targets: [
          _target(first, [_event('映画A')], host: '192.168.0.10'),
          _target(second, [_event('映画A')], host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
      expect(result.skippedConflicts, 1);
      expect(result.failures, isEmpty);
      expect(result.consumedOnce, isEmpty);
    });

    test('Fault 830 on one device retries on the next', () async {
      final start = _now.add(const Duration(hours: 2));
      final first = _FakeSchedules()..failCreateCodeAt[start] = '830';
      final second = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(first, [_event('映画A')], host: '192.168.0.10'),
          _target(second, [_event('映画A')], host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.created.single.host, '192.168.0.11');
      expect(result.failures, isEmpty);
    });

    test('Fault 830 on every device is an overlap skip', () async {
      final start = _now.add(const Duration(hours: 2));
      final first = _FakeSchedules()..failCreateCodeAt[start] = '830';
      final second = _FakeSchedules()..failCreateCodeAt[start] = '830';
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(first, [_event('映画A')], host: '192.168.0.10'),
          _target(second, [_event('映画A')], host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 0);
      expect(result.skippedConflicts, 1);
      expect(result.failures, isEmpty);
    });

    test('the cap on one device moves the candidate to the next', () async {
      final first = _FakeSchedules([
        for (var i = 0; i < 100; i++)
          _existing('$i', _now.add(Duration(days: 30, hours: i % 24))),
      ]);
      final second = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(first, [_event('映画A')], host: '192.168.0.10'),
          _target(second, [_event('映画A')], host: '192.168.0.11'),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.created.single.host, '192.168.0.11');
      expect(result.capReached, isTrue);
    });

    test('a device-level failure is isolated to that device', () async {
      final bad = _FakeSchedules()..failList = true;
      final good = _FakeSchedules();
      final result = await runAutoRecordCheck(
        rules: [_rule('r1', '映画')],
        consumedOnce: const {},
        targets: [
          _target(bad, [_event('映画A')]),
          _target(good, [_event('映画A')]),
        ],
        now: _now,
      );
      expect(result.createdCount, 1);
      expect(result.devices.first.error, isNotNull);
      expect(result.devices.last.error, isNull);
    });
  });
}
