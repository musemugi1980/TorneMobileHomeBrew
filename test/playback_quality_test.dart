/// Saved playback quality (Discord request, 2026-11-21;
/// explicit DR / 3倍 / モバイル model from the KAI fork
/// import): one value in the key-value store is both the
/// settings screen's default and the starting choice of the
/// live / title detail screens, and a change on any of them
/// writes back to it. Unset means DR. The legacy boolean
/// migrates, and each content presents only the qualities
/// it actually offers.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/live_screen.dart';
import 'package:tmhb/ui/settings_screen.dart';

/// Lets the notifier's asynchronous restore / write-back settle.
Future<void> flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

const _reg = RegisteredNasne(
  host: '192.0.2.1',
  udn: 'uuid:test',
  friendlyName: 'nasne',
  macAddr: '00:11:22:33:44:55',
);

void main() {
  group('PlaybackQualityNotifier persistence', () {
    late InMemoryKeyValueStore keyValues;

    setUp(() {
      keyValues = InMemoryKeyValueStore();
    });

    ProviderContainer makeContainer() {
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(keyValues)],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('nothing stored means the original quality', () async {
      final container = makeContainer();
      container.read(playbackQualityProvider);
      await flush();
      expect(container.read(playbackQualityProvider), PlaybackQuality.dr);
    });

    test('a stored mobile choice is restored', () async {
      await keyValues.write('playback_use_mobile', 'true');
      final container = makeContainer();
      container.read(playbackQualityProvider);
      await flush();
      expect(container.read(playbackQualityProvider), PlaybackQuality.mobile);
    });

    test('a stored original choice is restored', () async {
      await keyValues.write('playback_use_mobile', 'false');
      final container = makeContainer();
      container.read(playbackQualityProvider);
      await flush();
      expect(container.read(playbackQualityProvider), PlaybackQuality.dr);
    });

    test('an unparsable stored value falls back to the original', () async {
      await keyValues.write('playback_use_mobile', 'yes');
      final container = makeContainer();
      container.read(playbackQualityProvider);
      await flush();
      expect(container.read(playbackQualityProvider), PlaybackQuality.dr);
    });

    test('set writes the value through to the store', () async {
      final container = makeContainer();
      final notifier = container.read(playbackQualityProvider.notifier);
      await notifier.set(PlaybackQuality.mobile);
      expect(container.read(playbackQualityProvider), PlaybackQuality.mobile);
      expect(await keyValues.read('playback_quality'), 'mobile');
      // The legacy boolean is kept in step for downgrades.
      expect(await keyValues.read('playback_use_mobile'), 'true');

      await notifier.set(PlaybackQuality.x3);
      expect(container.read(playbackQualityProvider), PlaybackQuality.x3);
      expect(await keyValues.read('playback_quality'), 'x3');
      expect(await keyValues.read('playback_use_mobile'), 'false');
    });

    test('a stored explicit quality wins over the legacy boolean', () async {
      await keyValues.write('playback_quality', 'x3');
      await keyValues.write('playback_use_mobile', 'true');
      final container = makeContainer();
      container.read(playbackQualityProvider);
      await flush();
      expect(container.read(playbackQualityProvider), PlaybackQuality.x3);
    });

    test('an unparsable explicit value falls back to the legacy one', () async {
      await keyValues.write('playback_quality', 'ultra');
      await keyValues.write('playback_use_mobile', 'true');
      final container = makeContainer();
      container.read(playbackQualityProvider);
      await flush();
      expect(container.read(playbackQualityProvider), PlaybackQuality.mobile);
    });
  });

  group('settings screen playback quality', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      InMemoryKeyValueStore keyValues,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            registrationStoreProvider.overrideWithValue(
              InMemoryRegistrationStore(const []),
            ),
            keyValueStoreProvider.overrideWithValue(keyValues),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.scrollUntilVisible(
        find.text('再生画質'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
    }

    Set<PlaybackQuality> selectedOf(WidgetTester tester) => tester
        .widget<SegmentedButton<PlaybackQuality>>(
          find.byType(SegmentedButton<PlaybackQuality>),
        )
        .selected;

    testWidgets('DR is the default shown, with 3倍 offered', (tester) async {
      final keyValues = InMemoryKeyValueStore();
      await pumpSettings(tester, keyValues);
      expect(find.text('DR'), findsOneWidget);
      expect(find.text('3倍'), findsOneWidget);
      expect(find.text('モバイル'), findsOneWidget);
      expect(selectedOf(tester), {PlaybackQuality.dr});
    });

    testWidgets('choosing mobile persists as the saved quality', (
      tester,
    ) async {
      final keyValues = InMemoryKeyValueStore();
      await pumpSettings(tester, keyValues);
      final container = ProviderScope.containerOf(
        tester.element(find.text('再生画質')),
      );

      await tester.tap(find.text('モバイル'));
      await tester.pump();
      expect(selectedOf(tester), {PlaybackQuality.mobile});
      expect(container.read(playbackQualityProvider), PlaybackQuality.mobile);
      expect(await keyValues.read('playback_quality'), 'mobile');
      expect(await keyValues.read('playback_use_mobile'), 'true');
    });

    testWidgets('a saved mobile choice is the one shown', (tester) async {
      final keyValues = InMemoryKeyValueStore();
      await keyValues.write('playback_use_mobile', 'true');
      await pumpSettings(tester, keyValues);
      await tester.pump();
      expect(selectedOf(tester), {PlaybackQuality.mobile});
    });
  });

  group('live detail playback quality', () {
    const channel = LiveChannel(
      id: '0/video/LiveTuner/DTTB/ch?nid=1&tsid=1&svid=1',
      bandId: '0/video/LiveTuner/DTTB',
      channelName: 'テスト放送',
      programTitle: 'テスト番組',
      res: [
        TitleRes(
          url: 'http://192.0.2.10:58890/web/video/ch?quality=dr',
          protocolInfo: 'http-get:*:application/x-dtcp1:*',
          cleartextSize: 200000000,
          quality: 'dr',
        ),
        TitleRes(
          url: 'http://192.0.2.10:58890/web/video/ch?quality=x3',
          protocolInfo: 'http-get:*:application/x-dtcp1:*',
          cleartextSize: 70000000,
          quality: 'x3',
        ),
        TitleRes(
          url: 'http://192.0.2.10:58890/web/video/ch?quality=mobile',
          protocolInfo: 'http-get:*:application/x-dtcp1:*',
          cleartextSize: 20000000,
          quality: 'mobile',
        ),
      ],
    );

    Future<void> pumpDetail(
      WidgetTester tester,
      InMemoryKeyValueStore keyValues,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [keyValueStoreProvider.overrideWithValue(keyValues)],
          child: const MaterialApp(
            home: Scaffold(
              body: LiveChannelDetailView(reg: _reg, channel: channel),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
    }

    Set<PlaybackQuality> selectedOf(WidgetTester tester) => tester
        .widget<SegmentedButton<PlaybackQuality>>(
          find.byType(SegmentedButton<PlaybackQuality>),
        )
        .selected;

    testWidgets('starts on DR when nothing is saved, offering all three', (
      tester,
    ) async {
      await pumpDetail(tester, InMemoryKeyValueStore());
      expect(find.text('DR'), findsOneWidget);
      expect(find.text('3倍'), findsOneWidget);
      expect(find.text('モバイル'), findsOneWidget);
      expect(selectedOf(tester), {PlaybackQuality.dr});
    });

    testWidgets('choosing 3倍 writes it back as the saved quality', (
      tester,
    ) async {
      final keyValues = InMemoryKeyValueStore();
      await pumpDetail(tester, keyValues);
      await tester.tap(find.text('3倍'));
      await tester.pump();
      expect(selectedOf(tester), {PlaybackQuality.x3});
      expect(await keyValues.read('playback_quality'), 'x3');
    });

    testWidgets('starts from the saved quality and writes changes back', (
      tester,
    ) async {
      final keyValues = InMemoryKeyValueStore();
      await keyValues.write('playback_use_mobile', 'true');
      await pumpDetail(tester, keyValues);
      expect(selectedOf(tester), {PlaybackQuality.mobile});

      await tester.tap(find.text('DR'));
      await tester.pump();
      expect(selectedOf(tester), {PlaybackQuality.dr});
      expect(await keyValues.read('playback_quality'), 'dr');
      expect(await keyValues.read('playback_use_mobile'), 'false');
    });
  });

  group('explicit quality model over a res list', () {
    TitleRes res(String? quality) => TitleRes(
      url: 'http://192.0.2.10:58890/web/video/pvr?quality=$quality',
      protocolInfo: 'http-get:*:application/x-dtcp1:*',
      quality: quality,
    );

    test('available qualities are exactly the offered resources', () {
      expect([res('dr'), res('x3'), res('mobile')].availableQualities, [
        PlaybackQuality.dr,
        PlaybackQuality.x3,
        PlaybackQuality.mobile,
      ]);
      expect([res('x3'), res('mobile')].availableQualities, [
        PlaybackQuality.x3,
        PlaybackQuality.mobile,
      ]);
      expect([res('dr')].availableQualities, [PlaybackQuality.dr]);
      expect(<TitleRes>[].availableQualities, isEmpty);
    });

    test('an unavailable original falls to the other original', () {
      // A 3倍 recording with a DR preference (including the
      // migrated legacy false) plays at 3倍, as the old
      // original choice did; never at mobile.
      final x3Recording = [res('x3'), res('mobile')];
      expect(
        x3Recording.effectiveQuality(PlaybackQuality.dr),
        PlaybackQuality.x3,
      );
      expect(
        x3Recording.resForPreferredQuality(PlaybackQuality.dr)?.quality,
        'x3',
      );
      final drLive = [res('dr'), res('mobile')];
      expect(drLive.effectiveQuality(PlaybackQuality.x3), PlaybackQuality.dr);
    });

    test('an unavailable mobile falls to the original', () {
      expect(
        [res('dr')].effectiveQuality(PlaybackQuality.mobile),
        PlaybackQuality.dr,
      );
      expect(
        [res('mobile')].effectiveQuality(PlaybackQuality.dr),
        PlaybackQuality.mobile,
      );
      expect(<TitleRes>[].effectiveQuality(PlaybackQuality.dr), isNull);
    });

    test('an unnamed original keeps its raw label under the DR slot', () {
      final unnamed = [res(null), res('mobile')];
      expect(unnamed.availableQualities, [
        PlaybackQuality.dr,
        PlaybackQuality.mobile,
      ]);
      expect(unnamed.qualityLabel(PlaybackQuality.dr), '元画質');
      expect(
        unnamed.resForPreferredQuality(PlaybackQuality.dr)?.quality,
        isNull,
      );
      final unknown = [res('hd'), res('mobile')];
      expect(unknown.qualityLabel(PlaybackQuality.dr), '元画質 (hd)');
      // A named original is never shadowed by an unnamed res.
      final named = [res(null), res('x3'), res('mobile')];
      expect(named.availableQualities, [
        PlaybackQuality.x3,
        PlaybackQuality.mobile,
      ]);
    });

    test('legacy boolean migration values', () {
      expect(
        playbackQualityFromLegacyUseMobile('true'),
        PlaybackQuality.mobile,
      );
      expect(playbackQualityFromLegacyUseMobile('false'), PlaybackQuality.dr);
      expect(playbackQualityFromLegacyUseMobile('yes'), isNull);
      expect(playbackQualityFromLegacyUseMobile(null), isNull);
      expect(parsePlaybackQuality('x3'), PlaybackQuality.x3);
      expect(parsePlaybackQuality('ultra'), isNull);
    });
  });
}
