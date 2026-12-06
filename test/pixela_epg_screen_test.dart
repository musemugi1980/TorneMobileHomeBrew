/// The PIXELA programme guide (design section 9): the grid
/// renders the converted guide, and a tap on an event opens
/// its detail.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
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
}
