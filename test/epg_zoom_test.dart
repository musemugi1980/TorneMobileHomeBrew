/// Tests for the guide's pinch zoom math (epg_zoom.dart):
/// the metrics scale and clamp, and the anchored offset
/// keeps the focal point's content in place.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/ui/epg_zoom.dart';

void main() {
  group('computeEpgZoomMetrics', () {
    test('scale 1.0 is the base geometry', () {
      final metrics = computeEpgZoomMetrics(1.0);
      expect(metrics.pxPerMinute, epgBasePxPerMinute);
      expect(metrics.channelWidth, epgBaseChannelWidth);
    });

    test('both units scale with the zoom', () {
      final metrics = computeEpgZoomMetrics(1.5);
      expect(metrics.pxPerMinute, epgBasePxPerMinute * 1.5);
      expect(metrics.channelWidth, epgBaseChannelWidth * 1.5);
      expect(metrics.titleFontSize, 16.5);
      expect(metrics.titleLineHeightPx, 16.5 * 1.42);
    });

    test('the scale clamps to the zoom range', () {
      final low = computeEpgZoomMetrics(0.1);
      expect(low.pxPerMinute, epgBasePxPerMinute * epgMinZoomScale);
      final high = computeEpgZoomMetrics(3.0);
      expect(high.pxPerMinute, epgBasePxPerMinute * epgMaxZoomScale);
      // 172 * 1.65 = 283.8 stays under the column width's
      // own 340 clamp, so the width follows the scale.
      expect(high.channelWidth, epgBaseChannelWidth * epgMaxZoomScale);
    });

    test('font sizes clamp at both ends', () {
      final low = computeEpgZoomMetrics(epgMinZoomScale);
      expect(low.titleFontSize, 9.5);
      expect(low.timeFontSize, 9);
      final high = computeEpgZoomMetrics(epgMaxZoomScale);
      expect(high.timeFontSize, 15);
      expect(high.headerFontSize, 15);
    });
  });

  group('computeZoomAnchoredOffset', () {
    test('the content under the focal point stays put', () {
      // Content coordinate under the focal point before:
      // (200 + 100) / 2 = 150 units; after doubling the
      // unit it sits at 300 px, so the offset must be
      // 300 - 100 = 200... expressed by the formula:
      final offset = computeZoomAnchoredOffset(
        currentOffset: 200,
        focalCoord: 100,
        oldUnit: 2,
        newUnit: 4,
        maxScrollExtent: 10000,
      );
      expect(offset, 500);
      // Check: (500 + 100) / 4 == (200 + 100) / 2 == 150.
      expect((offset + 100) / 4, (200 + 100) / 2);
    });

    test('a moving focal point anchors the original content point', () {
      expect(
        computeZoomAnchoredOffset(
          currentOffset: 100,
          focalCoord: 80,
          focalCoordAtStart: 50,
          oldUnit: 100,
          newUnit: 200,
          maxScrollExtent: 1000,
        ),
        220,
      );
    });

    test('zooming out at the origin stays at zero', () {
      final offset = computeZoomAnchoredOffset(
        currentOffset: 0,
        focalCoord: 0,
        oldUnit: 4,
        newUnit: 2,
        maxScrollExtent: 10000,
      );
      expect(offset, 0);
    });

    test('the result clamps to the scrollable range', () {
      final offset = computeZoomAnchoredOffset(
        currentOffset: 900,
        focalCoord: 100,
        oldUnit: 2,
        newUnit: 4,
        maxScrollExtent: 1200,
      );
      expect(offset, 1200);
    });

    test('a degenerate unit keeps the offset', () {
      final offset = computeZoomAnchoredOffset(
        currentOffset: 42,
        focalCoord: 10,
        oldUnit: 0,
        newUnit: 2,
        maxScrollExtent: 100,
      );
      expect(offset, 42);
    });
  });
}
