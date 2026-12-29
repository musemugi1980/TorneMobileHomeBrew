/// Fork import (nullpon19 mod.16): list identity badges,
/// anamorphic thumbnail detection, EPG viewport
/// virtualisation / cache invalidation, and the Fire TV
/// select long-press / menu key handling.
library;

import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/app/variant.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/channel_badge.dart';
import 'package:tmhb/ui/epg_grid_cache.dart';
import 'package:tmhb/ui/tv_long_press.dart';

EpgEvent _event(int id, int startHour, int minutes) => EpgEvent(
  eventId: id,
  start: DateTime.utc(2026, 12, 6, startHour),
  duration: Duration(minutes: minutes),
  title: '番組$id',
);

void main() {
  group('channel number badge', () {
    test('formats 3 digits and rejects unusable numbers', () {
      expect(formatChannelNumber3(31), '031');
      expect(formatChannelNumber3(101), '101');
      expect(formatChannelNumber3(296), '296');
      expect(formatChannelNumber3(null), isNull);
      expect(formatChannelNumber3(0), isNull);
      expect(formatChannelNumber3(1000), isNull);
    });

    testWidgets('logo plate adds no padding around the image', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChannelLogoPlate(
              bytes: Uint8List.fromList([1, 2, 3]),
              width: 40,
              height: 22,
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(ChannelLogoPlate)), const Size(40, 22));
    });

    testWidgets('identity resolves logo and number for a channel', (
      tester,
    ) async {
      const reg = RegisteredNasne(
        host: '192.0.2.1',
        udn: 'uuid:test',
        friendlyName: 'nasne',
        macAddr: '00:11:22:33:44:55',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            channelsProvider.overrideWith(
              (ref, reg) async => const [
                Channel(
                  broadcastingType: 2,
                  networkId: 1,
                  transportStreamId: 1,
                  serviceId: 0xde00,
                  serviceType: 1,
                  channelNumber: 31,
                  serviceName: 'テスト局',
                ),
              ],
            ),
            channelLogosProvider.overrideWith(
              (ref, reg) async => {
                0xde00: [1, 2, 3],
              },
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: ChannelIdentity(
                reg: reg,
                channel: ScheduleChannel(
                  broadcastingType: 2,
                  channelType: 0,
                  serviceId: 0xde00,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ChannelLogoPlate), findsOneWidget);
      expect(find.text('031'), findsOneWidget);
    });
  });

  group('anamorphic thumbnail', () {
    Uint8List bmp(int width, int height) {
      final bytes = Uint8List(54);
      bytes[0] = 0x42;
      bytes[1] = 0x4D;
      final head = ByteData.sublistView(bytes);
      head.setInt32(18, width, Endian.little);
      head.setInt32(22, height, Endian.little);
      return bytes;
    }

    test('detects the 360x240 nasne frame only', () {
      expect(isNasneAnamorphicThumbnailBmp(bmp(360, 240)), isTrue);
      expect(isNasneAnamorphicThumbnailBmp(bmp(360, -240)), isTrue);
      expect(isNasneAnamorphicThumbnailBmp(bmp(640, 360)), isFalse);
      expect(isNasneAnamorphicThumbnailBmp([0xFF, 0xD8, 0xFF]), isFalse);
      expect(isNasneAnamorphicThumbnailBmp(const []), isFalse);
    });
  });

  group('epg virtualisation', () {
    test('column range covers the viewport plus overscan, clamped', () {
      expect(
        epgVisibleColumnRange(
          offset: 0,
          viewportWidth: 400,
          columnWidth: 100,
          columnCount: 50,
        ),
        const EpgIndexRange(0, 5),
      );
      expect(
        epgVisibleColumnRange(
          offset: 1000,
          viewportWidth: 400,
          columnWidth: 100,
          columnCount: 50,
        ),
        const EpgIndexRange(9, 15),
      );
      expect(
        epgVisibleColumnRange(
          offset: 4900,
          viewportWidth: 400,
          columnWidth: 100,
          columnCount: 50,
        ),
        const EpgIndexRange(48, 50),
      );
      expect(
        epgVisibleColumnRange(
          offset: 0,
          viewportWidth: 400,
          columnWidth: 100,
          columnCount: 0,
        ),
        const EpgIndexRange(0, 0),
      );
    });

    test('visible events include the one spanning the window start', () {
      final events = [_event(1, 8, 120), _event(2, 10, 60), _event(3, 11, 60)];
      final visible = epgVisibleEvents(
        events,
        DateTime.utc(2026, 12, 6, 9, 30),
        DateTime.utc(2026, 12, 6, 11),
      );
      expect(visible.map((e) => e.eventId), [1, 2]);
      expect(
        epgVisibleEvents(
          events,
          DateTime.utc(2026, 12, 6, 20),
          DateTime.utc(2026, 12, 6, 21),
        ),
        isEmpty,
      );
    });

    test('cache invalidates on a new guide, day, or logo map', () {
      const channel = Channel(
        broadcastingType: 3,
        networkId: 1,
        transportStreamId: 1,
        serviceId: 101,
        serviceType: 1,
        channelNumber: 101,
        serviceName: 'BSテスト',
      );
      final day = DateTime.utc(2026, 12, 6);
      final guide1 = EpgGuide(
        broadcastingType: 3,
        services: [
          EpgServiceGuide(channel: channel, events: [_event(1, 10, 60)]),
        ],
      );
      final guide2 = EpgGuide(
        broadcastingType: 3,
        services: [
          EpgServiceGuide(channel: channel, events: [_event(2, 10, 60)]),
        ],
      );
      final cache = EpgGridCache();
      expect(
        cache.eventsFor(guide1, 0, guide1.services[0], day).single.eventId,
        1,
      );
      // Same guide and day: memoised instance.
      expect(
        identical(
          cache.eventsFor(guide1, 0, guide1.services[0], day),
          cache.eventsFor(guide1, 0, guide1.services[0], day),
        ),
        isTrue,
      );
      // Refreshed guide: never the stale slice.
      expect(
        cache.eventsFor(guide2, 0, guide2.services[0], day).single.eventId,
        2,
      );
      // Another day: recomputed (empty here).
      expect(
        cache.eventsFor(
          guide2,
          0,
          guide2.services[0],
          day.add(const Duration(days: 1)),
        ),
        isEmpty,
      );

      final logos1 = {
        101: [1, 2, 3],
      };
      final logos2 = {
        101: [4, 5],
      };
      expect(cache.logoBytes(logos1, 101), [1, 2, 3]);
      expect(cache.logoBytes(logos2, 101), [4, 5]);
      expect(cache.logoBytes(logos2, 999), isNull);
    });
  });

  group('tv long press menu', () {
    Future<void> pumpRow(
      WidgetTester tester, {
      required VoidCallback onActivate,
      required VoidCallback onMenu,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appVariantProvider.overrideWithValue(AppVariant.tv)],
          child: MaterialApp(
            home: Scaffold(
              body: TvLongPressMenu(
                onActivate: onActivate,
                onMenu: onMenu,
                child: ListTile(
                  autofocus: true,
                  title: const Text('行'),
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('short select activates on release, no menu', (tester) async {
      var activated = 0;
      var menu = 0;
      await pumpRow(
        tester,
        onActivate: () => activated++,
        onMenu: () => menu++,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 100));
      expect(activated, 0);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(activated, 1);
      expect(menu, 0);
    });

    testWidgets('450ms hold opens the menu and swallows the release', (
      tester,
    ) async {
      var activated = 0;
      var menu = 0;
      await pumpRow(
        tester,
        onActivate: () => activated++,
        onMenu: () => menu++,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 449));
      expect(menu, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(menu, 1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(activated, 0);
      expect(menu, 1);
    });

    testWidgets('menu key opens the menu', (tester) async {
      var activated = 0;
      var menu = 0;
      await pumpRow(
        tester,
        onActivate: () => activated++,
        onMenu: () => menu++,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pump();
      expect(menu, 1);
      expect(activated, 0);
    });
  });
}
