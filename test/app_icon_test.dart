/// Selectable app icons (plan 173): the choice ids and their
/// fallback, the persisted provider (including restore in a
/// fresh container), the method-channel switcher, the picker
/// screen, and the settings tile that is shown unconditionally
/// (unlike the Nasuka suffix setting next to it).
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/app_icon.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/app_icon_screen.dart';
import 'package:tmhb/ui/feature_credits.dart';
import 'package:tmhb/ui/settings_screen.dart';

/// Lets the notifiers' asynchronous restore / write-back settle.
Future<void> flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class FakeAppIconSwitcher implements AppIconSwitcher {
  FakeAppIconSwitcher({
    this.supported = true,
    this.applyResult = true,
    this.reconcile = false,
    this.platformState,
  });

  final bool supported;
  bool applyResult;
  final bool reconcile;
  AppIconPlatformState? platformState;
  final List<AppIconChoice> applied = [];

  @override
  bool get isSupported => supported;

  @override
  bool get supportsStartupReconcile => reconcile;

  @override
  Future<bool> apply(AppIconChoice choice) async {
    applied.add(choice);
    return applyResult;
  }

  @override
  Future<AppIconPlatformState?> currentState() async => platformState;
}

ProviderContainer containerWith(
  InMemoryKeyValueStore store,
  AppIconSwitcher switcher,
) {
  final container = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(store),
      appIconSwitcherProvider.overrideWithValue(switcher),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('choice ids', () {
    test('round-trip through storage ids', () {
      for (final choice in AppIconChoice.values) {
        expect(AppIconChoice.fromId(choice.id), choice);
      }
    });

    test('unknown and missing ids fall back to the default', () {
      expect(AppIconChoice.fromId(null), AppIconChoice.newIcon);
      expect(AppIconChoice.fromId(''), AppIconChoice.newIcon);
      expect(AppIconChoice.fromId('bogus'), AppIconChoice.newIcon);
    });
  });

  group('Android adaptive icon resources', () {
    test('default foreground is the new icon, not the legacy art', () async {
      final bytes = await File(
        'android/app/src/main/res/drawable-xxxhdpi/'
        'ic_launcher_foreground.png',
      ).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      expect(data, isNotNull);
      final pixels = data!.buffer.asUint8List();
      final width = frame.image.width;
      List<int> pixelAt(int x, int y) {
        final offset = (y * width + x) * 4;
        return pixels.sublist(offset, offset + 4);
      }

      // The new icon's upper-left field is light lavender. The
      // legacy art that an alternate-icon generation run once
      // left in this file is dark navy there, while the plain
      // mipmap PNG still showed the new icon.
      final corner = pixelAt(30, 30);
      expect(corner[0], greaterThan(120), reason: 'red channel: $corner');
      expect(corner[2], greaterThan(180), reason: 'blue channel: $corner');
      frame.image.dispose();
      codec.dispose();
    });
  });

  group('choice provider', () {
    test('defaults to the new icon and persists a change', () async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher();
      final container = containerWith(store, switcher);
      expect(container.read(appIconChoiceProvider), AppIconChoice.newIcon);

      final applied = await container
          .read(appIconChoiceProvider.notifier)
          .set(AppIconChoice.legacy);
      expect(applied, isTrue);
      expect(container.read(appIconChoiceProvider), AppIconChoice.legacy);
      expect(await store.read(AppIconChoiceNotifier.storageKey), 'legacy');
      expect(switcher.applied, [AppIconChoice.legacy]);
    });

    test('a stored choice is restored in a fresh container', () async {
      final store = InMemoryKeyValueStore();
      await store.write(AppIconChoiceNotifier.storageKey, 'illustration');
      final container = containerWith(store, FakeAppIconSwitcher());
      container.read(appIconChoiceProvider);
      await flush();
      expect(container.read(appIconChoiceProvider), AppIconChoice.illustration);
    });

    test('a refused switch rolls the choice back', () async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher(applyResult: false);
      final container = containerWith(store, switcher);

      final applied = await container
          .read(appIconChoiceProvider.notifier)
          .set(AppIconChoice.legacy);
      expect(applied, isFalse);
      expect(switcher.applied, [AppIconChoice.legacy]);
      expect(container.read(appIconChoiceProvider), AppIconChoice.newIcon);
      expect(await store.read(AppIconChoiceNotifier.storageKey), 'new');
    });

    test('a refused switch rolls back to the choice in force', () async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher();
      final container = containerWith(store, switcher);
      expect(
        await container
            .read(appIconChoiceProvider.notifier)
            .set(AppIconChoice.illustration),
        isTrue,
      );
      switcher.applyResult = false;
      final applied = await container
          .read(appIconChoiceProvider.notifier)
          .set(AppIconChoice.legacy);
      expect(applied, isFalse);
      expect(container.read(appIconChoiceProvider), AppIconChoice.illustration);
      expect(
        await store.read(AppIconChoiceNotifier.storageKey),
        'illustration',
      );
    });

    test('startup repairs a legacy alias when nothing is stored', () async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher(
        reconcile: true,
        platformState: const AppIconPlatformState([AppIconChoice.legacy]),
      );
      final container = containerWith(store, switcher);
      container.read(appIconChoiceProvider);
      await flush();
      expect(switcher.applied, [AppIconChoice.newIcon]);
      expect(container.read(appIconChoiceProvider), AppIconChoice.newIcon);
      expect(await store.read(AppIconChoiceNotifier.storageKey), 'new');
    });

    test('startup repairs multiple or missing enabled aliases', () async {
      for (final enabled in <List<AppIconChoice>>[
        [AppIconChoice.newIcon, AppIconChoice.legacy],
        <AppIconChoice>[],
      ]) {
        final store = InMemoryKeyValueStore();
        await store.write(AppIconChoiceNotifier.storageKey, 'illustration');
        final switcher = FakeAppIconSwitcher(
          reconcile: true,
          platformState: AppIconPlatformState(enabled),
        );
        final container = containerWith(store, switcher);
        container.read(appIconChoiceProvider);
        await flush();
        expect(switcher.applied, [AppIconChoice.illustration]);
        expect(
          container.read(appIconChoiceProvider),
          AppIconChoice.illustration,
        );
        expect(
          await store.read(AppIconChoiceNotifier.storageKey),
          'illustration',
        );
      }
    });

    test('startup does not reapply a matching alias', () async {
      final store = InMemoryKeyValueStore();
      await store.write(AppIconChoiceNotifier.storageKey, 'legacy');
      final switcher = FakeAppIconSwitcher(
        reconcile: true,
        platformState: const AppIconPlatformState([AppIconChoice.legacy]),
      );
      final container = containerWith(store, switcher);
      container.read(appIconChoiceProvider);
      await flush();
      expect(switcher.applied, isEmpty);
      expect(container.read(appIconChoiceProvider), AppIconChoice.legacy);
    });

    test('failed startup repair syncs to the single actual alias', () async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher(
        applyResult: false,
        reconcile: true,
        platformState: const AppIconPlatformState([AppIconChoice.legacy]),
      );
      final container = containerWith(store, switcher);
      container.read(appIconChoiceProvider);
      await flush();
      expect(switcher.applied, [AppIconChoice.newIcon]);
      expect(container.read(appIconChoiceProvider), AppIconChoice.legacy);
      expect(await store.read(AppIconChoiceNotifier.storageKey), 'legacy');
    });

    test('an unsupported platform records the choice as before', () async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher(
        supported: false,
        applyResult: false,
      );
      final container = containerWith(store, switcher);
      final applied = await container
          .read(appIconChoiceProvider.notifier)
          .set(AppIconChoice.legacy);
      // Nothing was applied, but with no switch there is no
      // failure to roll back from: the choice stays recorded.
      expect(applied, isFalse);
      expect(container.read(appIconChoiceProvider), AppIconChoice.legacy);
      expect(await store.read(AppIconChoiceNotifier.storageKey), 'legacy');
    });
  });

  group('method channel switcher', () {
    const channel = MethodChannel('test/app_icon');

    test('hands the choice id to the platform side', () async {
      MethodCall? seen;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            seen = call;
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final switcher = MethodChannelAppIconSwitcher(
        channel: channel,
        isAndroid: true,
        isIOS: false,
      );
      expect(switcher.isSupported, isTrue);
      expect(await switcher.apply(AppIconChoice.illustration), isTrue);
      expect(seen?.method, 'setIcon');
      expect(seen?.arguments, 'illustration');
    });

    test('reads the enabled Android aliases from the platform', () async {
      MethodCall? seen;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            seen = call;
            return ['legacy', 'bogus', 'new'];
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final switcher = MethodChannelAppIconSwitcher(
        channel: channel,
        isAndroid: true,
        isIOS: false,
      );
      expect(switcher.supportsStartupReconcile, isTrue);
      final state = await switcher.currentState();
      expect(seen?.method, 'getIconState');
      expect(state?.enabledChoices, [
        AppIconChoice.legacy,
        AppIconChoice.newIcon,
      ]);
    });

    test('iOS does not use startup reconcile', () async {
      final switcher = MethodChannelAppIconSwitcher(
        channel: channel,
        isAndroid: false,
        isIOS: true,
      );
      expect(switcher.isSupported, isTrue);
      expect(switcher.supportsStartupReconcile, isFalse);
      expect(await switcher.currentState(), isNull);
    });

    test('an unanswered channel reads as not applied', () async {
      final switcher = MethodChannelAppIconSwitcher(
        channel: channel,
        isAndroid: false,
        isIOS: true,
      );
      expect(await switcher.apply(AppIconChoice.newIcon), isFalse);
    });

    test('desktop platforms never touch the channel', () async {
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls++;
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final switcher = MethodChannelAppIconSwitcher(
        channel: channel,
        isAndroid: false,
        isIOS: false,
      );
      expect(switcher.isSupported, isFalse);
      expect(await switcher.apply(AppIconChoice.legacy), isFalse);
      expect(calls, 0);
    });
  });

  group('picker screen', () {
    testWidgets('shows all three icons and applies a tap', (tester) async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher();
      final container = containerWith(store, switcher);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: AppIconScreen()),
        ),
      );
      await tester.pump();
      for (final choice in AppIconChoice.values) {
        expect(find.text(choice.label), findsOneWidget);
      }
      await tester.tap(find.text(AppIconChoice.legacy.label));
      // No flush() here: inside testWidgets the fake clock only
      // advances through pumps, and the notifier's write-back
      // chain is microtasks, which a pump settles.
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(container.read(appIconChoiceProvider), AppIconChoice.legacy);
      expect(await store.read(AppIconChoiceNotifier.storageKey), 'legacy');
      expect(switcher.applied, [AppIconChoice.legacy]);
    });

    testWidgets('a refused switch keeps the check on the current icon', (
      tester,
    ) async {
      final store = InMemoryKeyValueStore();
      final switcher = FakeAppIconSwitcher(applyResult: false);
      final container = containerWith(store, switcher);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: AppIconScreen()),
        ),
      );
      await tester.pump();
      await tester.tap(find.text(AppIconChoice.legacy.label));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('アイコンを変更できませんでした'), findsOneWidget);
      expect(container.read(appIconChoiceProvider), AppIconChoice.newIcon);
      expect(await store.read(AppIconChoiceNotifier.storageKey), 'new');
      final checkedTile = find.ancestor(
        of: find.byIcon(Icons.check),
        matching: find.byType(ListTile),
      );
      expect(checkedTile, findsOneWidget);
      expect(
        find.descendant(
          of: checkedTile,
          matching: find.text(AppIconChoice.newIcon.label),
        ),
        findsOneWidget,
      );
    });
  });

  group('settings section', () {
    testWidgets('the icon tile is shown without the Easter egg', (
      tester,
    ) async {
      final container = containerWith(
        InMemoryKeyValueStore(),
        FakeAppIconSwitcher(),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: AppInfoSection()),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('アプリアイコン'), findsOneWidget);
      expect(find.text('取り込み元の機能'), findsOneWidget);
      // The suffix tile stays hidden until Nasuka is summoned;
      // the icon tile is not part of the egg.
      expect(find.text('ナスカの語尾'), findsNothing);
    });
  });

  group('feature credits', () {
    test('the icon is credited and Nasuka stays first', () {
      expect(featureCredits.first.name, contains('ナスカ'));
      expect(
        featureCredits.any((credit) => credit.name.contains('アプリアイコン')),
        isTrue,
      );
    });
  });
}
