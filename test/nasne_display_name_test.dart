/// Viewer-chosen nasne display names and the registration
/// list filter (adopted from tak's torne mobile HB KAI):
/// names persist apart from the registration records, a
/// corrupt names value loses only the names, and the filter
/// narrows the shown registrations without touching the
/// selection.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/jikkyo_settings_screen.dart';
import 'package:tmhb/ui/settings_screen.dart';

const regA = RegisteredNasne(
  host: '192.0.2.1',
  udn: 'uuid:00000000-0000-1000-8000-001122334455',
  friendlyName: 'nasne A',
  macAddr: '00:11:22:33:44:55',
);

const regB = RegisteredNasne(
  host: '192.0.2.2',
  udn: '',
  friendlyName: 'nasne B',
  macAddr: '00:11:22:33:44:66',
);

Future<void> flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  group('display name helpers', () {
    test('the key prefers UDN, then MAC, then host', () {
      expect(nasneDisplayNameKey(regA), 'udn:${regA.udn}');
      expect(nasneDisplayNameKey(regB), 'mac:00:11:22:33:44:66');
      const bare = RegisteredNasne(
        host: 'nasne.local',
        udn: '',
        friendlyName: 'nasne',
        macAddr: '',
      );
      expect(nasneDisplayNameKey(bare), 'host:nasne.local');
    });

    test('resolution falls back to the device name', () {
      expect(resolveNasneDisplayName(regA, const {}), 'nasne A');
      expect(
        resolveNasneDisplayName(regA, {nasneDisplayNameKey(regA): '居間'}),
        '居間',
      );
      expect(
        resolveNasneDisplayName(regA, {nasneDisplayNameKey(regA): '  '}),
        'nasne A',
      );
    });

    test('a corrupt stored value parses to no names', () {
      expect(parseNasneDisplayNames(null), isEmpty);
      expect(parseNasneDisplayNames('garbage'), isEmpty);
      expect(parseNasneDisplayNames('[1,2]'), isEmpty);
      expect(parseNasneDisplayNames('{"k": " 居間 ", "x": ""}'), {'k': '居間'});
    });

    test('names normalise and cap', () {
      expect(normalizeNasneDisplayName('  居間  '), '居間');
      expect(
        normalizeNasneDisplayName('あ' * 100).length,
        nasneDisplayNameMaxLength,
      );
    });

    test('the filter matches display name, device name and host', () {
      final names = {nasneDisplayNameKey(regA): '居間'};
      expect(filterRegistrations([regA, regB], names, ''), [regA, regB]);
      expect(filterRegistrations([regA, regB], names, '居間'), [regA]);
      expect(filterRegistrations([regA, regB], names, 'nasne b'), [regB]);
      expect(filterRegistrations([regA, regB], names, '192.0.2.2'), [regB]);
      expect(filterRegistrations([regA, regB], names, '寝室'), isEmpty);
    });
  });

  group('NasneDisplayNamesNotifier', () {
    late InMemoryRegistrationStore registrations;
    late InMemoryKeyValueStore keyValues;

    setUp(() {
      registrations = InMemoryRegistrationStore([regA, regB]);
      keyValues = InMemoryKeyValueStore();
    });

    ProviderContainer makeContainer() {
      final container = ProviderContainer(
        overrides: [
          registrationStoreProvider.overrideWithValue(registrations),
          keyValueStoreProvider.overrideWithValue(keyValues),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('setName persists apart from the registrations', () async {
      final container = makeContainer();
      await container
          .read(nasneDisplayNamesProvider.notifier)
          .setName(regA, ' 居間 ');
      await flush();
      expect(
        resolveNasneDisplayName(
          regA,
          container.read(nasneDisplayNamesProvider),
        ),
        '居間',
      );
      expect(await keyValues.read('nasne_display_names'), isNotNull);
      // The registration record itself is untouched.
      final stored = await registrations.loadAll();
      expect(stored.map((r) => r.host), containsAll([regA.host, regB.host]));
      expect(stored.first.toJson(), isNot(contains('居間')));

      // A fresh container restores the name.
      final restored = makeContainer();
      restored.read(nasneDisplayNamesProvider);
      await flush();
      expect(
        resolveNasneDisplayName(regA, restored.read(nasneDisplayNamesProvider)),
        '居間',
      );
    });

    test('an empty name clears the custom name', () async {
      final container = makeContainer();
      final notifier = container.read(nasneDisplayNamesProvider.notifier);
      await notifier.setName(regA, '居間');
      await notifier.setName(regA, '');
      await flush();
      expect(container.read(nasneDisplayNamesProvider), isEmpty);
      expect(
        resolveNasneDisplayName(
          regA,
          container.read(nasneDisplayNamesProvider),
        ),
        'nasne A',
      );
    });

    test('a corrupt names value never erases registrations', () async {
      await keyValues.write('nasne_display_names', '{broken');
      final container = makeContainer();
      container.read(nasneDisplayNamesProvider);
      await flush();
      expect(container.read(nasneDisplayNamesProvider), isEmpty);
      final stored = await container.read(registrationsProvider.future);
      expect(stored, hasLength(2));
    });
  });

  testWidgets('settings shows display names and filters the list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final keyValues = InMemoryKeyValueStore();
    await keyValues.write(
      'nasne_display_names',
      encodeNasneDisplayNames({nasneDisplayNameKey(regA): '居間'}),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          registrationStoreProvider.overrideWithValue(
            InMemoryRegistrationStore([regA, regB]),
          ),
          keyValueStoreProvider.overrideWithValue(keyValues),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('居間'), findsOneWidget);
    expect(find.text('nasne B'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '登録済み nasne を絞り込む'),
      '居間',
    );
    await tester.pumpAndSettle();
    expect(find.text('居間'), findsWidgets);
    expect(find.text('nasne B'), findsNothing);
  });

  testWidgets('jikkyo settings shows the detailed display controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: JikkyoSettingsScreen())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('不透明度'), findsOneWidget);
    expect(find.text('サイズ微調整'), findsOneWidget);
    expect(find.text('速度微調整'), findsOneWidget);
  });
}
