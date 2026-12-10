/// Generic DTCP-IP live viewing in the TV tab
/// (docs/generic-dtcp-live-design.md section 6): with a
/// generic device as the selected device, the TV tab shows
/// its channels, band tabs switch, and a tap opens the
/// channel detail with the quality choice and watch action.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/live_screen.dart';

const _generic = RegisteredGenericDtcp(
  host: '192.0.2.30',
  udn: 'uuid:generic-1',
  friendlyName: 'J:COM LINK XA401',
  modelName: 'XA401',
  manufacturer: 'KDDI',
  descriptionUrl: 'http://192.0.2.30/description.xml',
);

TitleRes _res(String? quality) => TitleRes(
      url: quality == null
          ? 'http://192.0.2.30/web/video/tb/ch?nid=7fe0'
          : 'http://192.0.2.30/web/video/tb/ch?nid=7fe0&quality=$quality',
      protocolInfo:
          'http-get:*:application/x-dtcp1;DTCP1HOST=192.0.2.30;DTCP1PORT=50000',
      dtcpHost: '192.0.2.30',
      dtcpPort: 50000,
      quality: quality,
    );

final _bands = [
  LiveBand(
    containerId: '0/tb',
    title: '地上デジタル',
    channels: [
      LiveChannel(
        id: '0/tb/ch?nid=7fe0_tsid=7fe0_svid=400',
        bandId: '0/tb',
        channelName: 'ＮＨＫ総合１・東京',
        programTitle: 'ニュース７',
        genre: 'ニュース／報道',
        res: [_res(null), _res('mobile1'), _res('mobile2')],
      ),
      const LiveChannel(
        id: '0/tb/ch?nid=7fe1_tsid=7fe1_svid=408',
        bandId: '0/tb',
        channelName: 'Ｅテレ',
        programTitle: '趣味の園芸',
      ),
    ],
  ),
  const LiveBand(
    containerId: '0/bs',
    title: 'ＢＳデジタル',
    channels: [
      LiveChannel(
        id: '0/bs/ch?nid=4_svid=101',
        bandId: '0/bs',
        channelName: 'ＢＳ１',
        programTitle: 'ＢＳニュース',
      ),
    ],
  ),
];

Future<void> _pumpLive(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        registrationStoreProvider.overrideWithValue(
          InMemoryRegistrationStore(const []),
        ),
        genericDtcpRegistrationStoreProvider.overrideWithValue(
          InMemoryGenericDtcpRegistrationStore(const [_generic]),
        ),
        genericLiveChannelsProvider.overrideWith((ref, r) async => _bands),
        keyValueStoreProvider.overrideWithValue(InMemoryKeyValueStore()),
      ],
      child: const MaterialApp(home: LiveScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}

void main() {
  testWidgets('a generic device fills the TV tab with its channels',
      (tester) async {
    await _pumpLive(tester);
    expect(find.text('TV視聴'), findsOneWidget);
    expect(find.text('ＮＨＫ総合１・東京'), findsOneWidget);
    expect(find.text('Ｅテレ'), findsOneWidget);
    // The BS band is behind its tab.
    expect(find.text('ＢＳ１'), findsNothing);
  });

  testWidgets('the band tab switches to the BS channels', (tester) async {
    await _pumpLive(tester);
    await tester.tap(find.text('ＢＳデジタル'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('ＢＳ１'), findsOneWidget);
    expect(find.text('ＮＨＫ総合１・東京'), findsNothing);
  });

  testWidgets('a tap opens the detail with quality choice and watch action',
      (tester) async {
    await _pumpLive(tester);
    await tester.tap(find.text('ＮＨＫ総合１・東京'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('チャンネルの詳細'), findsOneWidget);
    // The programme title heads the detail and also remains
    // in the list tile's subtitle behind the pushed page.
    expect(find.text('ニュース７'), findsWidgets);
    expect(find.text('視聴'), findsOneWidget);
    // The XA401 family offers original + mobile transcodes.
    expect(find.text('再生画質'), findsOneWidget);
    expect(find.text('元画質'), findsOneWidget);
    expect(find.text('モバイル'), findsOneWidget);
    // No programme times are advertised, so no time row.
    expect(find.text('放送時間'), findsNothing);
    expect(
      find.text('視聴には DTCP-IP の資格情報が必要です (設定画面からインポートできます)。'),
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
          genericDtcpRegistrationStoreProvider.overrideWithValue(
            InMemoryGenericDtcpRegistrationStore(const [_generic]),
          ),
          genericLiveChannelsProvider.overrideWith((ref, r) async {
            calls++;
            return calls == 1
                ? const [
                    LiveBand(
                      containerId: '0/tb',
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
    await tester.tap(find.text('再読み込み'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('ＮＨＫ総合１・東京'), findsOneWidget);
  });
}
