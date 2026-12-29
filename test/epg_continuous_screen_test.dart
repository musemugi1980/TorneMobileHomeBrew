/// Continuous programme guide screen (plan 189.3): a
/// midnight-crossing event renders as one tile, and
/// scrolling down crosses into the next day without any
/// day-selector tap.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/epg_screen.dart';

const _channel = Channel(
  broadcastingType: 2,
  networkId: 0x1111,
  transportStreamId: 0x2222,
  serviceId: 0x3333,
  serviceType: 1,
  channelNumber: 1,
  serviceName: 'テスト局',
);

void main() {
  testWidgets(
    'scrolling crosses midnight: the crossing event is one tile '
    'and the next day appears without a tab tap',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const reg = RegisteredNasne(
        host: '192.0.2.1',
        udn: 'uuid:test',
        friendlyName: 'nasne',
        macAddr: '00:11:22:33:44:55',
      );
      // Two full days starting tomorrow (JST), so the
      // initial jump-to-now never interferes.
      final jstNow = DateTime.now().toUtc().add(const Duration(hours: 9));
      final firstDay = DateTime.utc(jstNow.year, jstNow.month, jstNow.day)
          .add(const Duration(days: 1))
          .subtract(const Duration(hours: 9));
      final guide = EpgGuide(
        broadcastingType: 2,
        services: [
          EpgServiceGuide(
            channel: _channel,
            events: [
              // Filler so the guide's range spans both days
              // from the first midnight.
              EpgEvent(
                eventId: 1,
                start: firstDay,
                duration: const Duration(minutes: 30),
                title: '朝番組',
              ),
              EpgEvent(
                eventId: 2,
                start: firstDay.add(
                  const Duration(hours: 23, minutes: 30),
                ),
                duration: const Duration(minutes: 60),
                title: '深夜またぎ番組',
              ),
              EpgEvent(
                eventId: 3,
                start: firstDay.add(
                  const Duration(days: 1, minutes: 30),
                ),
                duration: const Duration(minutes: 30),
                title: '翌日番組',
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            registrationStoreProvider.overrideWithValue(
              InMemoryRegistrationStore(const [reg]),
            ),
            epgGuideProvider.overrideWith((ref, r) async => guide),
            channelLogosProvider.overrideWith(
              (ref, r) async => const <int, List<int>>{},
            ),
          ],
          child: const MaterialApp(home: EpgScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // The vertical scroll position of the grid.
      final hScv = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView &&
            w.scrollDirection == Axis.horizontal,
      );
      expect(hScv, findsOneWidget);
      final vPos = tester
          .stateList<ScrollableState>(
            find.descendant(of: hScv, matching: find.byType(Scrollable)),
          )
          .map((s) => s.position)
          .firstWhere((p) => p.axisDirection == AxisDirection.down);

      // Jump to just before midnight of day one: the
      // crossing event (23:30-00:30) must be on screen as
      // a single tile.
      vPos.jumpTo(23 * 60 * 2.4 - 200);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('深夜またぎ番組'), findsOneWidget);

      // Scroll a little further, across midnight: the
      // next day's event appears with no tab interaction,
      // and the selector highlight has followed to the
      // second day (its chip is the selected one).
      vPos.jumpTo(24 * 60 * 2.4 + 50);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('翌日番組'), findsOneWidget);
      final chips = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .toList();
      expect(chips.length, 2);
      expect(chips[0].selected, isFalse);
      expect(chips[1].selected, isTrue);
    },
  );
}
