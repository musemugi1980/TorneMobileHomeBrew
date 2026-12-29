/// Nasuka, the Home assistant Easter egg (plan 166): the
/// speech-suffix templating, the notifiers' persistence, the
/// settings gate that keeps the suffix setting hidden until
/// the assistant has been summoned, and the feature credits
/// list whose first entry Nasuka is.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/feature_credits.dart';
import 'package:tmhb/ui/home_assistant_overlay.dart';
import 'package:tmhb/ui/nasuka_speech_policy.dart';
import 'package:tmhb/ui/settings_screen.dart';

/// Lets the notifiers' asynchronous restore / write-back settle.
Future<void> flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

ProviderContainer containerWith(InMemoryKeyValueStore store) {
  final container = ProviderContainer(
    overrides: [keyValueStoreProvider.overrideWithValue(store)],
  );
  addTearDown(container.dispose);
  return container;
}

const _reg = RegisteredNasne(
  host: '192.168.11.129',
  udn: 'uuid:test',
  friendlyName: 'nasne',
  macAddr: '00:11:22:33:44:55',
);

HddDetail hddWithFreeRatio(double freeRatio) {
  const total = 1000000;
  final free = (total * freeRatio).round();
  return HddDetail(
    const HddEntry(id: 0, internal: true, mounted: true, registered: true),
    HddInfo(
      id: 0,
      internal: true,
      format: 'xfs',
      name: '内蔵',
      usedBytes: total - free,
      freeBytes: free,
      totalBytes: total,
    ),
  );
}

void main() {
  group('speech suffix policy', () {
    test('the default is the fork\'s original ending', () {
      expect(nasukaDefaultSpeechSuffix, 'でゲス');
    });

    test('normalize trims and falls back on empty', () {
      expect(normalizeNasukaSpeechSuffix(' だワン '), 'だワン');
      expect(normalizeNasukaSpeechSuffix(''), nasukaDefaultSpeechSuffix);
      expect(normalizeNasukaSpeechSuffix('   '), nasukaDefaultSpeechSuffix);
      expect(normalizeNasukaSpeechSuffix(null), nasukaDefaultSpeechSuffix);
      expect(parseNasukaSpeechSuffix('でヤス'), 'でヤス');
      expect(parseNasukaSpeechSuffix(null), nasukaDefaultSpeechSuffix);
    });
  });

  group('line building applies the suffix', () {
    test('the entry greeting carries the default suffix', () {
      expect(buildNasukaGreeting(), 'ざっぱーん！オイラはナスカでゲス！よろしくでゲス！');
    });

    test('the entry greeting carries a custom suffix everywhere', () {
      expect(buildNasukaGreeting(suffix: 'だワン'), 'ざっぱーん！オイラはナスカだワン！よろしくだワン！');
    });

    test('a time-of-day line is templated', () {
      final morning = DateTime(2026, 1, 1, 10);
      expect(
        buildNasukaComment(now: morning, seed: 0),
        'おはようございますでゲス！今日も良い番組に出会えるでゲスな〜',
      );
      expect(
        buildNasukaComment(now: morning, seed: 0, suffix: 'でヤス'),
        'おはようございますでヤス！今日も良い番組に出会えるでヤスな〜',
      );
    });

    test('a fixed line is templated', () {
      // Pool with no device data: [greeting, ...6 fixed lines];
      // seed 1 selects the self-introduction.
      expect(
        buildNasukaComment(now: DateTime(2026, 1, 1, 10), seed: 1),
        'オイラはナスカでゲス！よろしくでゲス！',
      );
      expect(
        buildNasukaComment(
          now: DateTime(2026, 1, 1, 10),
          seed: 1,
          suffix: 'だワン',
        ),
        'オイラはナスカだワン！よろしくだワン！',
      );
    });

    test('the HDD pinch line is templated and leaves no default behind', () {
      final line = buildNasukaComment(
        hdds: [hddWithFreeRatio(0.10)],
        seed: 0,
        suffix: 'だワン',
      );
      expect(line, 'HDD の空きがピンチだワン！そろそろ整理するだワンよ…');
      expect(line.contains('ゲス'), isFalse);
    });

    test('the recording-failure line counts and templates', () {
      final line = buildNasukaComment(
        recNg: const [
          RecNgItem(id: '1', raw: {}),
          RecNgItem(id: '2', raw: {}),
        ],
        reg: _reg,
        seed: 0,
        suffix: 'だワン',
      );
      expect(line, '録画失敗が 2 件あるみたいだワン…確認しておくだワン！');
    });
  });

  group('HomeAssistantNotifier', () {
    test('starts hidden and never activated', () async {
      final container = containerWith(InMemoryKeyValueStore());
      final state = container.read(homeAssistantProvider);
      expect(state.enabled, isFalse);
      expect(state.everActivated, isFalse);
      expect(state.stage, HomeAssistantStage.hidden);
      await flush();
      expect(container.read(homeAssistantProvider).everActivated, isFalse);
    });

    test('activation persists enabled and seen', () async {
      final store = InMemoryKeyValueStore();
      final container = containerWith(store);
      await container.read(homeAssistantProvider.notifier).activate();
      final state = container.read(homeAssistantProvider);
      expect(state.enabled, isTrue);
      expect(state.everActivated, isTrue);
      expect(state.stage, HomeAssistantStage.entering);
      expect(await store.read(HomeAssistantNotifier.storageKey), 'true');
      expect(await store.read(HomeAssistantNotifier.seenKey), 'true');
    });

    test('a dismissed assistant still counts as activated', () async {
      final store = InMemoryKeyValueStore();
      final container = containerWith(store);
      final notifier = container.read(homeAssistantProvider.notifier);
      await notifier.activate();
      notifier.markEntered();
      notifier.startDismiss();
      notifier.markExited();
      final state = container.read(homeAssistantProvider);
      expect(state.enabled, isFalse);
      expect(state.stage, HomeAssistantStage.hidden);
      expect(state.everActivated, isTrue);
    });

    test('restore: enabled re-enters and marks activated', () async {
      final store = InMemoryKeyValueStore();
      await store.write(HomeAssistantNotifier.storageKey, 'true');
      final container = containerWith(store);
      container.read(homeAssistantProvider);
      await flush();
      final state = container.read(homeAssistantProvider);
      expect(state.enabled, isTrue);
      expect(state.everActivated, isTrue);
      expect(state.stage, HomeAssistantStage.entering);
    });

    test('restore: seen only marks activated without summoning', () async {
      final store = InMemoryKeyValueStore();
      await store.write(HomeAssistantNotifier.seenKey, 'true');
      final container = containerWith(store);
      container.read(homeAssistantProvider);
      await flush();
      final state = container.read(homeAssistantProvider);
      expect(state.enabled, isFalse);
      expect(state.stage, HomeAssistantStage.hidden);
      expect(state.everActivated, isTrue);
    });
  });

  group('NasukaSpeechSuffixNotifier', () {
    test('defaults to the fork\'s ending', () async {
      final container = containerWith(InMemoryKeyValueStore());
      expect(container.read(nasukaSpeechSuffixProvider), 'でゲス');
      await flush();
      expect(container.read(nasukaSpeechSuffixProvider), 'でゲス');
    });

    test('set persists the normalized suffix', () async {
      final store = InMemoryKeyValueStore();
      final container = containerWith(store);
      await container.read(nasukaSpeechSuffixProvider.notifier).set(' だワン ');
      expect(container.read(nasukaSpeechSuffixProvider), 'だワン');
      expect(await store.read(NasukaSpeechSuffixNotifier.storageKey), 'だワン');
    });

    test('an empty entry restores the default', () async {
      final store = InMemoryKeyValueStore();
      final container = containerWith(store);
      final notifier = container.read(nasukaSpeechSuffixProvider.notifier);
      await notifier.set('だワン');
      await notifier.set('');
      expect(container.read(nasukaSpeechSuffixProvider), 'でゲス');
    });

    test('restore reads the stored suffix', () async {
      final store = InMemoryKeyValueStore();
      await store.write(NasukaSpeechSuffixNotifier.storageKey, 'でヤス');
      final container = containerWith(store);
      container.read(nasukaSpeechSuffixProvider);
      await flush();
      expect(container.read(nasukaSpeechSuffixProvider), 'でヤス');
    });
  });

  group('feature credits', () {
    test('the first entry is Nasuka from nullpon19\'s fork', () {
      expect(featureCredits, isNotEmpty);
      final first = featureCredits.first;
      expect(first.name, contains('ナスカ'));
      expect(first.source, contains('nullpon19'));
    });

    testWidgets('the credits screen lists the entries', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: FeatureCreditsScreen()));
      expect(find.text('取り込み元の機能'), findsOneWidget);
      expect(find.textContaining('ナスカ'), findsWidgets);
      expect(find.textContaining('nullpon19'), findsWidgets);
    });
  });

  group('settings gate', () {
    Future<void> pumpSection(
      WidgetTester tester,
      InMemoryKeyValueStore store,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [keyValueStoreProvider.overrideWithValue(store)],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: AppInfoSection()),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('the suffix setting is hidden before the first summon', (
      tester,
    ) async {
      await pumpSection(tester, InMemoryKeyValueStore());
      expect(find.text('取り込み元の機能'), findsOneWidget);
      expect(find.text('ナスカの語尾'), findsNothing);
    });

    testWidgets('the suffix setting appears while the assistant is summoned', (
      tester,
    ) async {
      final store = InMemoryKeyValueStore();
      await store.write(HomeAssistantNotifier.storageKey, 'true');
      await store.write(HomeAssistantNotifier.seenKey, 'true');
      await pumpSection(tester, store);
      expect(find.text('取り込み元の機能'), findsOneWidget);
      expect(find.text('ナスカの語尾'), findsOneWidget);
    });

    testWidgets('the suffix setting hides again after dismissal', (
      tester,
    ) async {
      final store = InMemoryKeyValueStore();
      await store.write(HomeAssistantNotifier.seenKey, 'true');
      await store.write(NasukaSpeechSuffixNotifier.storageKey, 'だワン');
      await pumpSection(tester, store);
      expect(find.text('取り込み元の機能'), findsOneWidget);
      expect(find.text('ナスカの語尾'), findsNothing);
      expect(await store.read(NasukaSpeechSuffixNotifier.storageKey), 'だワン');
    });

    testWidgets('the credits tile opens the credits screen', (tester) async {
      await pumpSection(tester, InMemoryKeyValueStore());
      await tester.tap(find.text('取り込み元の機能'));
      await tester.pumpAndSettle();
      expect(find.byType(FeatureCreditsScreen), findsOneWidget);
      expect(find.textContaining('nullpon19'), findsWidgets);
    });
  });
}
