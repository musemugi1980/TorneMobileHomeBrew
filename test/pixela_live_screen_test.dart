/// PIXELA live viewing in the TV tab (design section 8.4):
/// with a PIXELA tuner as the selected device, the TV tab
/// shows its channels in the nasne frame and a tap opens the
/// channel detail.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/live_screen.dart';

const _pixela = RegisteredPixela(
  host: '192.0.2.20',
  udn: 'uuid:pixela-1',
  friendlyName: 'PIXELA A',
  modelName: 'POE-BR310L-SB1',
);

const _nasne = RegisteredNasne(
  host: '192.0.2.10',
  udn: 'uuid:nasne-1',
  friendlyName: 'nasne A',
  macAddr: '00:11:22:33:44:55',
);

final _bands = [
  LiveBand(
    containerId: '10',
    title: '地上デジタル',
    channels: [
      LiveChannel(
        id: 'tb-1',
        bandId: '10',
        channelName: 'テスト局',
        programTitle: 'テスト番組',
        res: [
          TitleRes(
            url: 'http://192.0.2.20:50125/live.TB.557.x.at1',
            protocolInfo: 'http-get:*:video/X-atd1:*',
          ),
        ],
      ),
      const LiveChannel(
        id: 'tb-2',
        bandId: '10',
        channelName: 'サブ局',
        programTitle: 'サブ番組',
      ),
    ],
  ),
];

Future<void> _pumpLive(
  WidgetTester tester, {
  bool withNasne = false,
  InMemoryKeyValueStore? keyValues,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        registrationStoreProvider.overrideWithValue(
          InMemoryRegistrationStore(withNasne ? const [_nasne] : const []),
        ),
        pixelaRegistrationStoreProvider.overrideWithValue(
          InMemoryPixelaRegistrationStore(const [_pixela]),
        ),
        pixelaLiveChannelsProvider.overrideWith(
          (ref, r) async => _bands,
        ),
        keyValueStoreProvider.overrideWithValue(
          keyValues ?? InMemoryKeyValueStore(),
        ),
      ],
      child: const MaterialApp(home: LiveScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}

void main() {
  testWidgets('a PIXELA alone fills the TV tab with its channels',
      (tester) async {
    await _pumpLive(tester);
    expect(find.text('TV視聴'), findsOneWidget);
    expect(find.text('テスト局'), findsOneWidget);
    expect(find.text('サブ局'), findsOneWidget);
  });

  testWidgets('the selected kind picks the PIXELA over a nasne',
      (tester) async {
    final keyValues = InMemoryKeyValueStore();
    await keyValues.write('selected_device_kind', 'pixela');
    await _pumpLive(tester, withNasne: true, keyValues: keyValues);
    expect(find.text('テスト局'), findsOneWidget);
  });

  testWidgets('a tap opens the channel detail with the watch action',
      (tester) async {
    await _pumpLive(tester);
    await tester.tap(find.text('テスト局'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('チャンネルの詳細'), findsOneWidget);
    expect(find.text('視聴'), findsOneWidget);
    expect(
      find.text('視聴には PIXELA 資格情報が必要です (設定画面からインポートできます)。'),
      findsOneWidget,
    );
  });

  testWidgets('an empty fetch offers a reload that refetches',
      (tester) async {
    var calls = 0;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          registrationStoreProvider.overrideWithValue(
            InMemoryRegistrationStore(const []),
          ),
          pixelaRegistrationStoreProvider.overrideWithValue(
            InMemoryPixelaRegistrationStore(const [_pixela]),
          ),
          pixelaLiveChannelsProvider.overrideWith((ref, r) async {
            calls++;
            return calls == 1
                ? const [
                    LiveBand(
                      containerId: '10',
                      title: '地上デジタル',
                      channels: [],
                    ),
                  ]
                : _bands;
          }),
          keyValueStoreProvider.overrideWithValue(InMemoryKeyValueStore()),
        ],
        child: const MaterialApp(home: LiveScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('視聴可能なチャンネルがありません'), findsOneWidget);
    expect(find.text('再読み込み'), findsOneWidget);

    await tester.tap(find.text('再読み込み'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('テスト局'), findsOneWidget);
    expect(calls, greaterThan(1));
  });
}
