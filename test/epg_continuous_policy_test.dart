/// Continuous programme guide timeline policy
/// (plan 189.3): offset/instant conversion, visible-day
/// tracking, midnight handling and tile geometry for
/// events that cross midnight.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/ui/epg_continuous_policy.dart';

void main() {
  // JST 2026-12-08 00:00 as an absolute instant.
  final start = DateTime.utc(2026, 12, 7, 15);
  const px = 2.4;
  const total = 3 * epgMinutesPerDay;

  group('offset / instant conversion', () {
    test('midnight of day 2 sits exactly one day down the axis', () {
      final day2 = start.add(const Duration(days: 1));
      expect(
        epgTimelineOffsetForInstant(start, day2, px, totalMinutes: total),
        epgMinutesPerDay * px,
      );
      expect(epgTimelineInstantForOffset(start, epgMinutesPerDay * px, px),
          day2);
    });

    test('instants outside the timeline clamp to its ends', () {
      expect(
        epgTimelineOffsetForInstant(
            start, start.subtract(const Duration(hours: 3)), px,
            totalMinutes: total),
        0,
      );
      expect(
        epgTimelineOffsetForInstant(
            start, start.add(const Duration(days: 9)), px,
            totalMinutes: total),
        total * px,
      );
    });
  });

  group('visible day tracking', () {
    test('the day follows the viewport top across midnight', () {
      expect(epgVisibleDayIndex(0, px, dayCount: 3), 0);
      expect(
        epgVisibleDayIndex((epgMinutesPerDay - 1) * px, px, dayCount: 3),
        0,
      );
      expect(
        epgVisibleDayIndex(epgMinutesPerDay * px, px, dayCount: 3),
        1,
      );
      expect(epgVisibleDayIndex(total * px, px, dayCount: 3), 2);
    });

    test('midnight hours are the day boundaries after day one', () {
      expect(epgIsMidnightHour(0), isFalse);
      expect(epgIsMidnightHour(23), isFalse);
      expect(epgIsMidnightHour(24), isTrue);
      expect(epgIsMidnightHour(48), isTrue);
    });
  });

  group('tile geometry', () {
    test('a midnight-crossing event is one unclipped tile', () {
      final eventStart = start.add(const Duration(hours: 23, minutes: 30));
      final eventEnd = start.add(const Duration(days: 1, minutes: 30));
      final g = epgTimelineTileGeometry(
        timelineStart: start,
        eventStart: eventStart,
        eventEnd: eventEnd,
        pxPerMinute: px,
        totalMinutes: total,
      );
      expect(g.topPx, (23 * 60 + 30) * px);
      // Full 60 minutes of height: the day boundary at
      // 1440 minutes does not cut the tile.
      expect(g.heightPx, 60 * px - 1);
    });

    test('an event ending past the timeline end clamps there only', () {
      final g = epgTimelineTileGeometry(
        timelineStart: start,
        eventStart: start.add(const Duration(days: 3, minutes: -30)),
        eventEnd: start.add(const Duration(days: 3, minutes: 30)),
        pxPerMinute: px,
        totalMinutes: total,
      );
      expect(g.topPx, (total - 30) * px);
      expect(g.heightPx, 30 * px - 1);
    });

    test('a very short event keeps the tappable minimum height', () {
      final g = epgTimelineTileGeometry(
        timelineStart: start,
        eventStart: start.add(const Duration(minutes: 60)),
        eventEnd: start.add(const Duration(minutes: 61)),
        pxPerMinute: px,
        totalMinutes: total,
      );
      expect(g.heightPx, 10);
    });
  });
}
