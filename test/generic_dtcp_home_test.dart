/// The home of a generic DTCP-IP device
/// (docs/generic-dtcp-live-design.md section 10): cards built
/// from what the device answers, and the routes to its tabs.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/home_screen.dart';

RegisteredGenericDtcp _device({String manufacturer = 'KDDI'}) =>
    RegisteredGenericDtcp(
      host: '192.0.2.30',
      udn: 'uuid:generic-1',
      friendlyName: 'リビングのレコーダー',
      modelName: 'MODEL-1',
      manufacturer: manufacturer,
      descriptionUrl: 'http://192.0.2.30/description.xml',
    );

const _bands = [
  LiveBand(
    containerId: '0/tb',
    title: '地上デジタル',
    channels: [
      LiveChannel(id: 'a', bandId: '0/tb', programTitle: '番組A'),
      LiveChannel(id: 'b', bandId: '0/tb', programTitle: '番組B'),
    ],
  ),
];

const _recordings = [
  DidlItem(
    id: '1',
    parentId: '0/rec',
    title: '新しい録画',
    date: '2026-12-30T21:00:00+09:00',
  ),
  DidlItem(
    id: '2',
    parentId: '0/rec',
    title: '古い録画',
    date: '2026-12-01T21:00:00+09:00',
  ),
  DidlItem(id: '3', parentId: '0/rec', title: '日付なし'),
];

RegzaSchedule _schedule(
  String title,
  Duration fromNow, {
  bool enabled = true,
  bool recording = false,
}) => RegzaSchedule(
  id: title,
  enabled: enabled,
  option: 2,
  title: title,
  network: 0,
  channelNumber: '051',
  repeatMask: 0,
  start: DateTime.now().add(fromNow),
  durationSeconds: 1800,
  recording: recording,
  raw: const {},
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  RegisteredGenericDtcp? device,
  Future<List<DidlItem>> Function()? recordings,
  bool naviCredentials = false,
  Future<List<RegzaSchedule>> Function()? schedules,
}) async {
  tester.view.physicalSize = const Size(390, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        registrationStoreProvider.overrideWithValue(
          InMemoryRegistrationStore(const []),
        ),
        genericDtcpRegistrationStoreProvider.overrideWithValue(
          InMemoryGenericDtcpRegistrationStore([device ?? _device()]),
        ),
        genericLiveChannelsProvider.overrideWith((ref, r) async => _bands),
        genericRecordingsProvider.overrideWith(
          (ref, r) => recordings?.call() ?? Future.value(_recordings),
        ),
        regzaNaviHasCredentialsProvider.overrideWith(
          (ref, r) async => naviCredentials,
        ),
        regzaSchedulesProvider.overrideWith(
          (ref, r) => schedules?.call() ?? Future.value(const []),
        ),
        credentialSummaryProvider.overrideWith((ref) async => null),
        keyValueStoreProvider.overrideWithValue(InMemoryKeyValueStore()),
      ],
      child: const MaterialApp(home: HomeScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
}

void main() {
  testWidgets('the cards show what the device answers', (tester) async {
    await _pump(tester);
    expect(find.text('本体情報'), findsOneWidget);
    expect(find.text('リビングのレコーダー'), findsOneWidget);
    expect(find.text('2 チャンネル'), findsOneWidget);
    expect(find.text('3 件'), findsOneWidget);
    expect(find.textContaining('新しい録画'), findsOneWidget);
    expect(find.textContaining('古い録画'), findsNothing);
    expect(find.text('DTCP-IP 資格情報'), findsOneWidget);
    // ネットdeナビ is a REGZA facility.
    expect(find.text('予約'), findsNothing);
    expect(find.text('ネットdeナビ資格情報'), findsNothing);
  });

  testWidgets('the buttons open the live and titles tabs', (tester) async {
    final container = await _pump(tester);
    await tester.tap(find.widgetWithText(FilledButton, '録画済み'));
    expect(container.read(tabIndexProvider), AppTabs.titles);
    await tester.tap(find.widgetWithText(FilledButton, 'TV視聴'));
    expect(container.read(tabIndexProvider), AppTabs.live);
  });

  testWidgets('a failed fetch stays in its card and refresh refetches', (
    tester,
  ) async {
    var calls = 0;
    final container = await _pump(
      tester,
      recordings: () async {
        calls++;
        if (calls == 1) throw StateError('offline');
        return _recordings;
      },
    );
    expect(find.text('2 チャンネル'), findsOneWidget);
    expect(find.text('3 件'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '録画済み'));
    expect(container.read(tabIndexProvider), AppTabs.titles);
    await tester.tap(find.byTooltip('更新'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('3 件'), findsOneWidget);
  });

  testWidgets('a REGZA without credentials is not asked for reservations', (
    tester,
  ) async {
    var calls = 0;
    await _pump(
      tester,
      device: _device(manufacturer: 'TOSHIBA'),
      schedules: () async {
        calls++;
        return const [];
      },
    );
    expect(find.text('予約にはネットdeナビ資格情報が必要です'), findsOneWidget);
    expect(find.text('ネットdeナビ資格情報'), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('a REGZA shows the running and the next reservation', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      device: _device(manufacturer: 'TOSHIBA'),
      naviCredentials: true,
      schedules: () async => [
        _schedule('録画中の番組', const Duration(minutes: -5), recording: true),
        _schedule('スキップの番組', const Duration(hours: 1), enabled: false),
        _schedule('次の番組', const Duration(hours: 2)),
        _schedule('その次の番組', const Duration(hours: 3)),
      ],
    );
    expect(find.text('4 件'), findsOneWidget);
    expect(find.textContaining('録画中の番組'), findsOneWidget);
    expect(find.textContaining('スキップの番組'), findsNothing);
    expect(find.text('次の予約'), findsOneWidget);
    expect(find.textContaining('その次の番組'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '予約'));
    expect(container.read(tabIndexProvider), AppTabs.schedules);
  });
}
