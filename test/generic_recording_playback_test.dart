/// Recording playback on generic DTCP-IP devices
/// (docs/generic-dtcp-live-design.md section 9): which resource
/// plays, when the time-only seek applies, and the tap that
/// starts playback from the list.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/generic_titles_screen.dart';

const _registration = RegisteredGenericDtcp(
  host: '192.0.2.30',
  udn: 'uuid:generic-1',
  friendlyName: 'REGZA',
  modelName: 'DBR-T1007',
  manufacturer: 'TOSHIBA',
  descriptionUrl: 'http://192.0.2.30/description.xml',
);

TitleRes _res({
  String type = 'application/x-dtcp1',
  String extra = '',
  Duration? duration = const Duration(minutes: 30),
  int? cleartextSize,
  String? quality,
}) => TitleRes(
  url: 'http://192.0.2.30:50000/rec/1',
  protocolInfo: 'http-get:*:$type;DTCP1HOST=192.0.2.30;DTCP1PORT=50001:$extra',
  duration: duration,
  cleartextSize: cleartextSize,
  quality: quality,
);

DidlItem _item(List<TitleRes> res) =>
    DidlItem(id: 'rec/1', parentId: 'all', title: '録画した番組', res: res);

class _Engine implements PlaybackEngine {
  final starts = <TitleRes>[];
  final gate = Completer<void>();

  @override
  bool get isSupported => true;

  @override
  Future<PlaybackSession> startPlayback(
    RecordedTitle title,
    TitleRes res,
  ) async {
    starts.add(res);
    await gate.future;
    throw NasneError.validation('test', 'テスト用の検証エラー');
  }

  @override
  Future<PlaybackSession> startLivePlayback(
    LiveChannel channel,
    TitleRes res,
  ) => throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, _Engine engine, DidlItem item) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackEngineProvider.overrideWithValue(engine),
          keyValueStoreProvider.overrideWithValue(InMemoryKeyValueStore()),
          genericRecordingsProvider.overrideWith((ref, reg) async => [item]),
          genericRecordingsFolderProvider.overrideWith(
            (ref, key) async => key.$2 == genericRecordingsRootId
                ? const DidlDocument(
                    containers: [
                      DidlContainer(id: 'series', parentId: '0', title: '番組名'),
                    ],
                    items: [],
                  )
                : DidlDocument(containers: const [], items: [item]),
          ),
        ],
        child: const MaterialApp(
          home: GenericTitlesScreen(registration: _registration),
        ),
      ),
    );

void main() {
  test('the original DTCP-IP resource is the one that plays', () {
    final original = _res();
    expect(
      genericRecordingRes(
        _item([_res(type: 'video/mpeg'), _res(quality: 'mobile1'), original]),
      ),
      same(original),
    );
    expect(genericRecordingRes(_item([_res(type: 'video/mpeg')])), isNull);
    expect(genericRecordingRes(_item(const [])), isNull);
  });

  test('the time-only seek needs the advertised operation and a length', () {
    const length = Duration(minutes: 30);
    expect(genericTimeSeekDuration(_res(extra: 'DLNA.ORG_OP=10')), length);
    expect(genericTimeSeekDuration(_res(extra: 'DLNA.ORG_OP=11')), length);
    expect(genericTimeSeekDuration(_res(extra: 'DLNA.ORG_OP=01')), isNull);
    expect(genericTimeSeekDuration(_res()), isNull);
    expect(
      genericTimeSeekDuration(_res(extra: 'DLNA.ORG_OP=10', duration: null)),
      isNull,
    );
    // With a size the byte-based seek applies instead.
    expect(
      genericTimeSeekDuration(
        _res(extra: 'DLNA.ORG_OP=10', cleartextSize: 1000),
      ),
      isNull,
    );
  });

  testWidgets('a tap starts playback once while the start is in flight', (
    tester,
  ) async {
    final engine = _Engine();
    final res = _res();
    await _pump(tester, engine, _item([res]));
    await tester.pump();
    await tester.tap(find.text('録画した番組'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.text('録画した番組'));
    await tester.pump();
    expect(engine.starts, [same(res)]);
    engine.gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('資格情報が必要です'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a recording plays from inside a folder', (tester) async {
    final engine = _Engine()..gate.complete();
    await _pump(tester, engine, _item([_res()]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('フォルダ'));
    await tester.pumpAndSettle();
    expect(find.text('録画した番組'), findsNothing);
    await tester.tap(find.text('番組名'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '番組名'), findsOneWidget);
    await tester.tap(find.text('録画した番組'));
    await tester.pumpAndSettle();
    expect(engine.starts, hasLength(1));
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('番組名'), findsOneWidget);
  });

  testWidgets('a recording without a DTCP-IP resource says so', (tester) async {
    final engine = _Engine();
    await _pump(tester, engine, _item([_res(type: 'video/mpeg')]));
    await tester.pump();
    await tester.tap(find.text('録画した番組'));
    await tester.pump();
    expect(engine.starts, isEmpty);
    expect(find.text('再生可能なコンテンツがありません'), findsOneWidget);
  });
}
