/// Widget tests for the recorded titles' quick menu and
/// the multi-selection flows: the long press opens the
/// menu (it no longer deletes directly), the selection
/// mode excludes recording titles (protected titles join
/// the selection — protection guards deletion only, and
/// the deletion excludes them at execution, reported as
/// skipped; plan 190), the selection bar offers both the
/// bulk deletion and continuous playback, and the
/// deletion runs only after a confirmation that names
/// its target.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/titles_screen.dart';

const _reg = RegisteredNasne(
  host: '192.0.2.1',
  udn: 'uuid:test',
  friendlyName: 'nasne',
  macAddr: '00:11:22:33:44:55',
);

const _titles = [
  RecordedTitle(id: '1', title: '番組A', channelName: 'テスト放送'),
  RecordedTitle(id: '2', title: '番組B', channelName: 'テスト放送', protectFlag: true),
  RecordedTitle(
    id: '3',
    title: '番組C',
    channelName: 'テスト放送',
    recordingFlag: true,
  ),
];

class _StaticTitlesNotifier extends TitlesNotifier {
  _StaticTitlesNotifier(super.reg);

  @override
  Stream<TitleListProgress> build() =>
      Stream.value(const TitleListProgress(_titles, complete: true));
}

/// The rest of the device bundle is never touched here.
class _Unused {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('not used by this test');
}

class _UnusedDeviceInfo extends _Unused implements DeviceInfoService {}

class _UnusedSettings extends _Unused implements SettingsService {}

class _UnusedSchedules extends _Unused implements ScheduleService {}

class _UnusedMetadata extends _Unused implements MetadataService {}

class _UnusedLive extends _Unused implements LiveCatalogService {}

/// The title catalog whose deletion this flow drives:
/// only deleteTitle is real, and it records its calls.
class _FakeTitles extends _Unused implements TitleCatalogService {
  final List<String> deletedIds = [];

  @override
  Future<void> deleteTitle(String id) async {
    deletedIds.add(id);
  }
}

Future<_FakeTitles> _pumpTitles(WidgetTester tester) async {
  final titles = _FakeTitles();
  final bundle = DeviceServices(
    deviceInfo: _UnusedDeviceInfo(),
    settings: _UnusedSettings(),
    schedules: _UnusedSchedules(),
    titles: titles,
    metadata: _UnusedMetadata(),
    live: _UnusedLive(),
    playback: const UnsupportedPlaybackEngine(),
  );
  tester.view.physicalSize = const Size(500, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        registrationStoreProvider.overrideWithValue(
          InMemoryRegistrationStore(const [_reg]),
        ),
        titlesProvider.overrideWith2((reg) => _StaticTitlesNotifier(reg)),
        titleCountsProvider.overrideWith(
          (ref, reg) async => const TitleCounts(3, 3000),
        ),
        channelsProvider.overrideWith((ref, reg) async => <Channel>[]),
        titleThumbnailProvider.overrideWith((ref, key) async => null),
        credentialSummaryProvider.overrideWith((ref) async => null),
        deviceServicesProvider.overrideWith((ref, r) => bundle),
      ],
      child: const MaterialApp(home: TitlesScreen()),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('番組A'), findsOneWidget);
  return titles;
}

void main() {
  testWidgets('the long press opens the quick menu instead of deleting', (
    tester,
  ) async {
    final titles = await _pumpTitles(tester);
    await tester.longPress(find.text('番組A'));
    await tester.pumpAndSettle();
    expect(find.text('削除'), findsOneWidget);
    expect(find.text('複数選択'), findsOneWidget);
    expect(find.text('保護する'), findsOneWidget);
    // Nothing was deleted by opening the menu.
    expect(titles.deletedIds, isEmpty);
  });

  testWidgets('bulk deletion: a recording title stays out of the '
      'selection, a protected title joins it and is skipped at '
      'execution, and the confirmation names the target', (
    tester,
  ) async {
    final titles = await _pumpTitles(tester);
    await tester.longPress(find.text('番組A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('複数選択'));
    await tester.pumpAndSettle();

    // Selection mode: 番組A is pre-selected. The protected
    // title's checkbox is enabled (it can be selected for
    // continuous playback); the recording title's is not.
    expect(find.text('1 件を選択中'), findsOneWidget);
    final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
    expect(boxes, hasLength(3));
    expect(boxes[0].value, isTrue);
    expect(boxes[0].onChanged, isNotNull);
    expect(boxes[1].onChanged, isNotNull);
    expect(boxes[2].onChanged, isNull);

    // The selection bar carries the continuous-play entry
    // beside the deletion.
    expect(find.widgetWithText(OutlinedButton, '連続再生'), findsOneWidget);

    // Tapping the recording title answers with the
    // reason and selects nothing.
    await tester.tap(find.text('番組C'));
    await tester.pumpAndSettle();
    expect(find.text('録画中のタイトルは選択できません'), findsOneWidget);
    expect(find.text('1 件を選択中'), findsOneWidget);

    // "Select all in view" takes the plain and the
    // protected title, never the recording one.
    await tester.tap(find.text('表示中を全選択'));
    await tester.pumpAndSettle();
    expect(find.text('2 件を選択中'), findsOneWidget);

    // The confirmation names only the deletable target:
    // the protected title is not a deletion target.
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();
    expect(find.textContaining('次の 1 件を削除しますか？'), findsOneWidget);
    expect(find.textContaining('・番組A'), findsOneWidget);
    expect(find.textContaining('・番組B'), findsNothing);
    expect(titles.deletedIds, isEmpty);

    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('削除')),
    );
    await tester.pumpAndSettle();
    expect(titles.deletedIds, ['1']);
    // The closing report counts the deletion and names the
    // protected title it skipped, with the reason.
    expect(find.text('一括削除の結果'), findsOneWidget);
    expect(find.textContaining('1 件を削除しました。'), findsOneWidget);
    expect(find.textContaining('・番組B'), findsOneWidget);
    expect(
      find.textContaining('保護されているタイトルは一括削除の対象外です'),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    // Selection mode is over.
    expect(find.text('2 件を選択中'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('continuous playback: the selection bar entry runs '
      'the playlist start (unsupported engine shows its notice)', (
    tester,
  ) async {
    await _pumpTitles(tester);
    await tester.longPress(find.text('番組A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('複数選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '連続再生'));
    await tester.pumpAndSettle();
    // The fake bundle's engine is the unsupported one, so
    // the start stops at its notice — proof the entry is
    // wired to a playback start, not a placeholder.
    expect(find.text('再生は未実装です'), findsOneWidget);
  });
}
