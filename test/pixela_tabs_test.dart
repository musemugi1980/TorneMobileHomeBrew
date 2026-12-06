/// The tabs under a selected PIXELA tuner (design section
/// 8.4): home shows the tuner's own body, reservations show
/// the tuner's schedule list (Phase 7), and the tabs the
/// tuner does not offer show the unsupported view.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/home_screen.dart';
import 'package:tmhb/ui/schedules_screen.dart';
import 'package:tmhb/ui/titles_screen.dart';

const _pixela = RegisteredPixela(
  host: '192.0.2.20',
  udn: 'uuid:pixela-1',
  friendlyName: 'PIXELA A',
  modelName: 'POE-BR310L-SB1',
);

Future<void> _pump(WidgetTester tester, Widget home) async {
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
        keyValueStoreProvider.overrideWithValue(InMemoryKeyValueStore()),
      ],
      child: MaterialApp(home: home),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}

void main() {
  testWidgets('home shows the PIXELA body', (tester) async {
    await _pump(tester, const HomeScreen());
    expect(find.text('PIXELA A'), findsOneWidget);
    expect(find.text('POE-BR310L-SB1'), findsOneWidget);
    expect(find.text('TV視聴'), findsOneWidget);
    expect(find.text('機器の詳細'), findsOneWidget);
  });

  testWidgets('schedules shows the PIXELA reservations screen',
      (tester) async {
    await _pump(tester, const SchedulesScreen());
    expect(find.text('予約'), findsWidgets);
    expect(find.text('このデバイスでは利用できません'), findsNothing);
  });

  testWidgets('titles shows the unsupported view', (tester) async {
    await _pump(tester, const TitlesScreen());
    expect(find.text('このデバイスでは利用できません'), findsOneWidget);
    expect(find.text('TV視聴を開く'), findsOneWidget);
  });
}
