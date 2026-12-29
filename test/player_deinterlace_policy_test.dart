/// Deinterlace mode (plan 187): whether mpv removes the
/// comb artifacts of interlaced video. These tests pin the
/// policy (the stored form and the mpv `deinterlace` property
/// each mode sets), the notifier's persistence, and the
/// settings wiring, including the picker dialog's TV initial
/// focus (plan 134). The design — why the mpv property and
/// not an explicit filter chain — lives in
/// ui/player_deinterlace_policy.dart.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/variant.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/player_deinterlace_policy.dart';
import 'package:tmhb/ui/settings_screen.dart';

/// Lets the notifier's asynchronous restore / write-back settle.
Future<void> flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

/// Whether the primary focus sits inside the widget [finder]
/// resolves to (the plan-134 test helper's shape).
bool focusIsInside(Finder finder) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final targets = finder.evaluate();
  if (targets.length != 1) return false;
  final target = targets.single;
  var inside = false;
  context.visitAncestorElements((element) {
    if (element == target) {
      inside = true;
      return false;
    }
    return true;
  });
  return inside;
}

void main() {
  group('deinterlace policy', () {
    test('the modes are off, auto and on', () {
      expect(DeinterlaceMode.values, [
        DeinterlaceMode.off,
        DeinterlaceMode.auto,
        DeinterlaceMode.on,
      ]);
    });

    test('parse reads the stored enum name', () {
      expect(parseDeinterlaceMode('off'), DeinterlaceMode.off);
      expect(parseDeinterlaceMode('auto'), DeinterlaceMode.auto);
      expect(parseDeinterlaceMode('on'), DeinterlaceMode.on);
    });

    test('parse falls back to auto for anything unknown', () {
      expect(parseDeinterlaceMode(null), DeinterlaceMode.auto);
      expect(parseDeinterlaceMode(''), DeinterlaceMode.auto);
      expect(parseDeinterlaceMode('yes'), DeinterlaceMode.auto);
      expect(parseDeinterlaceMode('bwdif'), DeinterlaceMode.auto);
      expect(parseDeinterlaceMode('AUTO'), DeinterlaceMode.auto);
    });

    test('every mode sets the deinterlace property explicitly', () {
      expect(deinterlacePropertyFor(DeinterlaceMode.off), 'no');
      expect(deinterlacePropertyFor(DeinterlaceMode.auto), 'auto');
      expect(deinterlacePropertyFor(DeinterlaceMode.on), 'yes');
    });

    test('every mode has a label and a description', () {
      for (final mode in DeinterlaceMode.values) {
        expect(mode.shortLabel, isNotEmpty);
        expect(mode.description, isNotEmpty);
      }
      expect(DeinterlaceMode.off.shortLabel, 'しない');
      expect(DeinterlaceMode.auto.shortLabel, '自動');
      expect(DeinterlaceMode.on.shortLabel, '常時オン');
    });
  });

  group('DeinterlaceModeNotifier persistence', () {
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

    test('nothing stored means auto', () async {
      final container = makeContainer();
      container.read(deinterlaceModeProvider);
      await flush();
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.auto);
    });

    test('a stored mode is restored', () async {
      await keyValues.write('deinterlace_mode', 'on');
      final container = makeContainer();
      container.read(deinterlaceModeProvider);
      await flush();
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.on);
    });

    test('an unknown stored value falls back to auto', () async {
      await keyValues.write('deinterlace_mode', 'bwdif');
      final container = makeContainer();
      container.read(deinterlaceModeProvider);
      await flush();
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.auto);
    });

    test('set writes the mode name through to the store', () async {
      final container = makeContainer();
      final notifier = container.read(deinterlaceModeProvider.notifier);
      await notifier.set(DeinterlaceMode.on);
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.on);
      expect(await keyValues.read('deinterlace_mode'), 'on');

      await notifier.set(DeinterlaceMode.off);
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.off);
      expect(await keyValues.read('deinterlace_mode'), 'off');
    });
  });

  group('settings screen deinterlace setting', () {
    Future<void> pumpSetting(
      WidgetTester tester,
      InMemoryKeyValueStore keyValues, {
      AppVariant variant = AppVariant.standard,
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(keyValues),
            appVariantProvider.overrideWithValue(variant),
          ],
          child: const MaterialApp(home: Scaffold(body: DeinterlaceSetting())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('auto is the default shown', (tester) async {
      await pumpSetting(tester, InMemoryKeyValueStore());
      expect(find.text('インターレース解除'), findsWidgets);
      expect(find.text('自動'), findsOneWidget);
    });

    testWidgets('a saved mode is the one shown', (tester) async {
      final keyValues = InMemoryKeyValueStore();
      await keyValues.write('deinterlace_mode', 'on');
      await pumpSetting(tester, keyValues);
      await tester.pump();
      expect(find.text('常時オン'), findsOneWidget);
    });

    testWidgets('picking a mode in the dialog persists it', (tester) async {
      final keyValues = InMemoryKeyValueStore();
      await pumpSetting(tester, keyValues);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DeinterlaceSetting)),
      );

      await tester.tap(find.text('自動'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text('常時オン').last);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.on);
      expect(await keyValues.read('deinterlace_mode'), 'on');
      expect(find.text('常時オン'), findsOneWidget);
    });

    testWidgets('cancelling the dialog changes nothing', (tester) async {
      final keyValues = InMemoryKeyValueStore();
      await pumpSetting(tester, keyValues);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DeinterlaceSetting)),
      );

      await tester.tap(find.text('自動'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.auto);
      expect(await keyValues.read('deinterlace_mode'), isNull);
    });

    testWidgets('on TV the picker opens with the current mode focused', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1920, 1080);
      await pumpSetting(
        tester,
        InMemoryKeyValueStore(),
        variant: AppVariant.tv,
      );

      await tester.tap(find.text('自動'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      final autoTile = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(ListTile, '自動'),
      );
      expect(autoTile, findsOneWidget);
      expect(focusIsInside(autoTile), isTrue);
    });
  });
}
