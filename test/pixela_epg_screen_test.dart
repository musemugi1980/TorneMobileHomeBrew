/// The PIXELA programme guide (design section 9): the grid
/// renders the converted guide, and a tap on an event opens
/// its detail.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/epg_reserved.dart';
import 'package:tmhb/ui/format.dart';
import 'package:tmhb/ui/pixela_epg_screen.dart';

const _pixela = RegisteredPixela(
  host: '192.0.2.20',
  udn: 'uuid:pixela-1',
  friendlyName: 'PIXELA A',
  modelName: 'POE-BR310L-SB1',
);

/// Today's JST day-start instant.
DateTime _todayStart() {
  final wall = jstWallClock(DateTime.now());
  return DateTime.utc(wall.year, wall.month, wall.day)
      .subtract(const Duration(hours: 9));
}

EpgGuide _guide() {
  final day = _todayStart();
  const channel = Channel(
    broadcastingType: 2,
    networkId: 0x7fe0,
    transportStreamId: 0x7fe0,
    serviceId: 0x0400,
    serviceType: 1,
    channelNumber: 1,
    serviceName: 'テスト局',
  );
  return EpgGuide(
    broadcastingType: 2,
    services: [
      EpgServiceGuide(
        channel: channel,
        events: [
          EpgEvent(
            eventId: 101,
            start: day.add(const Duration(hours: 10)),
            duration: const Duration(minutes: 30),
            title: '午前の番組',
            description: '午前の説明文',
          ),
          EpgEvent(
            eventId: 102,
            start: day.add(const Duration(hours: 10, minutes: 30)),
            duration: const Duration(minutes: 30),
            title: '次の番組',
          ),
        ],
      ),
    ],
  );
}

const _bands = [
  LiveBand(
    containerId: '10',
    title: '地上デジタル',
    channels: [
      LiveChannel(
        id: 'tb-1',
        bandId: '10',
        networkId: 0x7fe0,
        transportStreamId: 0x7fe0,
        serviceId: 0x0400,
        channelName: 'テスト局',
        programTitle: '午前の番組',
      ),
    ],
  ),
];

Future<void> _pumpGuide(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        pixelaEpgGuideProvider(_pixela).overrideWith((ref) async => _guide()),
        pixelaLiveChannelsProvider(_pixela)
            .overrideWith((ref) async => _bands),
      ],
      child: const MaterialApp(home: PixelaEpgScreen(registration: _pixela)),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('the grid shows the day\'s events', (tester) async {
    await _pumpGuide(tester);
    expect(find.text('テスト局'), findsWidgets);
    expect(find.text('午前の番組'), findsOneWidget);
    expect(find.text('次の番組'), findsOneWidget);
  });

  testWidgets('a reserved event tile carries the reserved frame',
      (tester) async {
    final start = _todayStart().add(const Duration(hours: 10));
    final reserved = PixelaRecordSchedule(
      id: '0x00000009',
      title: '午前の番組',
      label: '',
      scheduleClass: 'epg',
      desiredPriority: 'default',
      desiredRecordQuality: 'AVC-HI-RES',
      eventId: 101,
      networkId: 0x7fe0,
      transportStreamId: 0x7fe0,
      serviceId: 0x0400,
      objectType: 'tb',
      start: start,
      durationSeconds: 1800,
      totalDesiredRecordCount: 1,
      timeMigration: 1,
      scheduleState: 'idle',
      currentRecordCount: 0,
      failRecordCount: 0,
      failRecordState: '0x00000000',
      repeatDayOfTheWeek: 1,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pixelaEpgGuideProvider(_pixela)
              .overrideWith((ref) async => _guide()),
          pixelaLiveChannelsProvider(_pixela)
              .overrideWith((ref) async => _bands),
          pixelaSchedulesProvider(_pixela)
              .overrideWith((ref) async => [reserved]),
        ],
        child:
            const MaterialApp(home: PixelaEpgScreen(registration: _pixela)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    Decoration? tileForeground(String title) {
      final container = tester.widget<Container>(
        find
            .ancestor(of: find.text(title), matching: find.byType(Container))
            .first,
      );
      return container.foregroundDecoration;
    }

    final reservedDecoration =
        tileForeground('午前の番組') as BoxDecoration?;
    expect(reservedDecoration?.border?.top.color, epgReservedFrameColor);
    expect(tileForeground('次の番組'), isNull);
  });

  testWidgets('tapping an event opens its detail', (tester) async {
    await _pumpGuide(tester);
    await tester.ensureVisible(find.text('午前の番組'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('午前の番組'));
    await tester.pumpAndSettle();
    expect(find.text('番組の詳細'), findsOneWidget);
    expect(find.text('午前の説明文'), findsOneWidget);
    // Not on air (the event is placed by JST wall time, the
    // test runs at an arbitrary hour): no viewing action is
    // asserted here.
  });

  testWidgets('a future event offers reserving', (tester) async {
    await _pumpDetail(tester, const <PixelaRecordSchedule>[]);
    expect(find.text('予約する'), findsOneWidget);
    expect(find.text('予約済み'), findsNothing);
  });

  testWidgets('tapping 予約する creates the reservation', (tester) async {
    final calls = <(String, Map<String, String>)>[];
    await _pumpDetail(tester, const <PixelaRecordSchedule>[],
        soapCall: (action, args) async {
      calls.add((action, args));
      return const SoapResponse({
        'RecordScheduleID': '0x00000002',
        'Result': _createEcho,
        'UpdateID': '4',
      });
    });
    await tester.tap(find.text('予約する'));
    await tester.pumpAndSettle();
    expect(calls.length, 1);
    expect(calls[0].$1, 'X_CreateRecordSchedule');
    expect(calls[0].$2['Elements'], contains('<title>明日の番組</title>'));
    expect(calls[0].$2['Elements'],
        contains('<scheduledEventID>0x0065</scheduledEventID>'));
    expect(find.text('予約しました'), findsOneWidget);
  });

  testWidgets('a reserved event offers cancelling', (tester) async {
    final calls = <(String, Map<String, String>)>[];
    await _pumpDetail(tester, [_reserved()], soapCall: (action, args) async {
      calls.add((action, args));
      return const SoapResponse({});
    });
    expect(find.text('予約済み'), findsOneWidget);
    expect(find.text('予約を取り消す'), findsOneWidget);
    await tester.tap(find.text('予約を取り消す'));
    await tester.pumpAndSettle();
    expect(find.text('予約を削除'), findsOneWidget);
    await tester.tap(find.text('削除').last);
    await tester.pumpAndSettle();
    expect(calls.length, 1);
    expect(calls[0].$1, 'X_DeleteRecordSchedule');
    expect(calls[0].$2['RecordScheduleID'], '0x00000002');
    expect(find.text('予約を削除しました'), findsOneWidget);
  });
}

/// The reservation the fake service lists for the future
/// event below (tomorrow 10:00 JST, 30 minutes).
PixelaRecordSchedule _reserved() {
  final start = _todayStart().add(const Duration(days: 1, hours: 10));
  return PixelaRecordSchedule(
    id: '0x00000002',
    title: '明日の番組',
    label: '',
    scheduleClass: 'epg',
    desiredPriority: 'default',
    desiredRecordQuality: 'AVC-HI-RES',
    eventId: 101,
    networkId: 0x7fe0,
    transportStreamId: 0x7fe0,
    serviceId: 0x0400,
    objectType: 'tb',
    start: start,
    durationSeconds: 1800,
    totalDesiredRecordCount: 1,
    timeMigration: 1,
    scheduleState: 'idle',
    currentRecordCount: 0,
    failRecordCount: 0,
    failRecordState: '0x00000000',
    repeatDayOfTheWeek: 1,
  );
}

/// Pumps the guide (with the future event), switches to
/// tomorrow's day chip, opens the future event's detail,
/// and leaves the reservation list and service faked.
Future<void> _pumpDetail(WidgetTester tester,
    List<PixelaRecordSchedule> schedules,
    {PixelaScheduleSoapCall? soapCall}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        pixelaEpgGuideProvider(_pixela)
            .overrideWith((ref) async => _futureGuide()),
        pixelaLiveChannelsProvider(_pixela)
            .overrideWith((ref) async => _bands),
        pixelaSchedulesProvider(_pixela)
            .overrideWith((ref) async => schedules),
        pixelaScheduleServiceProvider(_pixela).overrideWithValue(
          PixelaScheduleService(registration: _pixela, soapCall: soapCall),
        ),
      ],
      child: const MaterialApp(home: PixelaEpgScreen(registration: _pixela)),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  final tomorrow = _todayStart().add(const Duration(days: 1));
  final wall = tomorrow.add(const Duration(hours: 9));
  await tester.tap(find.text(
      '${wall.month}/${wall.day} ${formatWeekdayJst(tomorrow)}'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('明日の番組'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('明日の番組'));
  await tester.pumpAndSettle();
  expect(find.text('番組の詳細'), findsOneWidget);
}

/// The guide gains a future event (tomorrow 10:00 JST) so
/// the detail page's reservation section is active.
EpgGuide _futureGuide() {
  final guide = _guide();
  final day = _todayStart().add(const Duration(days: 1));
  const channel = Channel(
    broadcastingType: 2,
    networkId: 0x7fe0,
    transportStreamId: 0x7fe0,
    serviceId: 0x0400,
    serviceType: 1,
    channelNumber: 1,
    serviceName: 'テスト局',
  );
  return EpgGuide(
    broadcastingType: 2,
    services: [
      EpgServiceGuide(
        channel: channel,
        events: [
          ...guide.services.first.events,
          EpgEvent(
            eventId: 101,
            start: day.add(const Duration(hours: 10)),
            duration: const Duration(minutes: 30),
            title: '明日の番組',
            description: '明日の説明文',
          ),
        ],
      ),
    ],
  );
}

/// The create echo for the future event (root `<srs>`).
const _createEcho = '''
<srs>
<item id="0x00000002">
<title>明日の番組</title>
<label></label>
<class>epg</class>
<desiredPriority>default</desiredPriority>
<desiredRecordQuality>AVC-HI-RES</desiredRecordQuality>
<scheduledEventID>0x0065</scheduledEventID>
<scheduledNetworkID>0x7fe0</scheduledNetworkID>
<scheduledTransportStreamID>0x7fe0</scheduledTransportStreamID>
<scheduledServiceID>0x0400</scheduledServiceID>
<arib:objectType>tb</arib:objectType>
<scheduledStartDateTime>2026-12-07T10:00:00</scheduledStartDateTime>
<scheduledDuration>1800</scheduledDuration>
<totalDesiredRecordCount>1</totalDesiredRecordCount>
<timeMigration>1</timeMigration>
<scheduleState>idle</scheduleState>
<currentRecordCount>0</currentRecordCount>
<failRecordCount>0</failRecordCount>
<failRecordState>0x00000000</failRecordState>
<repeatDayOfTheWeek>0x00000001</repeatDayOfTheWeek>
</item>
</srs>''';
