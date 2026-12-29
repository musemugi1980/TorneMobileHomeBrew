import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/auto_record_policy.dart';
import 'package:tmhb/ui/auto_record_screen.dart';

const _reg = RegisteredNasne(
  host: '192.0.2.1',
  udn: 'uuid:test',
  friendlyName: 'nasne',
  macAddr: '00:11:22:33:44:55',
);

void main() {
  testWidgets('stored rules are listed in priority order with state', (
    tester,
  ) async {
    final store = InMemoryKeyValueStore();
    // Both rules disabled, so opening the screen does not start
    // a check (which would need device services).
    await store.write(
      'auto_record_rules',
      encodeAutoRecordRules(const [
        AutoRecordRule(
          id: 'r1',
          name: '映画ルール',
          keyword: '映画',
          genreLevel1: 6,
          enabled: false,
        ),
        AutoRecordRule(
          id: 'r2',
          keyword: 'ニュース',
          onceOnly: true,
          enabled: false,
        ),
      ]),
    );
    await store.write(
      'auto_record_consumed_once',
      encodeAutoRecordConsumed(const {'r2': 'some-event-key'}),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          registrationStoreProvider.overrideWithValue(
            InMemoryRegistrationStore(const [_reg]),
          ),
        ],
        child: const MaterialApp(home: AutoRecordScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('映画ルール'), findsOneWidget);
    expect(find.textContaining('ジャンル: 映画'), findsOneWidget);
    expect(find.text('ニュース'), findsOneWidget);
    expect(find.textContaining('1回だけ (消費済み)'), findsOneWidget);
    expect(find.text('ルールを追加'), findsOneWidget);
  });

  testWidgets('a corrupt stored value is reported, not hidden', (tester) async {
    final store = InMemoryKeyValueStore();
    await store.write('auto_record_rules', 'this is not json');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          registrationStoreProvider.overrideWithValue(
            InMemoryRegistrationStore(const [_reg]),
          ),
        ],
        child: const MaterialApp(home: AutoRecordScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('保存されたルールを読み取れませんでした'), findsOneWidget);
    // The corrupt value itself is still in the store: nothing
    // automatic overwrote it.
    expect(await store.read('auto_record_rules'), 'this is not json');
  });
}
