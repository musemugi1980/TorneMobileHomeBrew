import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/ui/epg_header_layout.dart';

void main() {
  group('EpgHeaderLayout.forSize (plan 211)', () {
    test('phone landscape (Galaxy S25 class) is compact', () {
      final layout = EpgHeaderLayout.forSize(const Size(780, 360));
      expect(layout.compact, isTrue);
      expect(layout.appBarHeight, 40);
      expect(layout.daySelectorHeight, 28);
      expect(layout.channelHeaderHeight, lessThan(54));
    });

    test('phone portrait keeps the normal header', () {
      final layout = EpgHeaderLayout.forSize(const Size(360, 780));
      expect(layout.compact, isFalse);
      expect(layout.appBarHeight, isNull);
      expect(layout.channelHeaderHeight, 54);
    });

    test('tablet landscape keeps the normal header', () {
      final layout = EpgHeaderLayout.forSize(const Size(1180, 820));
      expect(layout.compact, isFalse);
    });

    test('short landscape boundary', () {
      expect(EpgHeaderLayout.forSize(const Size(900, 499)).compact, isTrue);
      expect(EpgHeaderLayout.forSize(const Size(900, 500)).compact, isFalse);
      expect(EpgHeaderLayout.forSize(const Size(500, 500)).compact, isFalse);
    });
  });

  group('EpgChromeHider (plan 212)', () {
    test('scrolling down past the threshold hides', () {
      final hider = EpgChromeHider();
      expect(hider.update(compact: true, offset: 100, delta: 30), isFalse);
      expect(hider.hidden, isFalse);
      expect(hider.update(compact: true, offset: 130, delta: 30), isTrue);
      expect(hider.hidden, isTrue);
    });

    test('a short upward swipe brings it back', () {
      final hider = EpgChromeHider();
      hider.update(compact: true, offset: 200, delta: 100);
      expect(hider.hidden, isTrue);
      expect(hider.update(compact: true, offset: 190, delta: -10), isFalse);
      expect(hider.update(compact: true, offset: 160, delta: -30), isTrue);
      expect(hider.hidden, isFalse);
    });

    test('direction change resets the accumulation', () {
      final hider = EpgChromeHider();
      hider.update(compact: true, offset: 100, delta: 40);
      hider.update(compact: true, offset: 90, delta: -10);
      hider.update(compact: true, offset: 130, delta: 40);
      expect(hider.hidden, isFalse);
    });

    test('non-compact never hides and unhides', () {
      final hider = EpgChromeHider();
      hider.update(compact: true, offset: 200, delta: 100);
      expect(hider.hidden, isTrue);
      expect(hider.update(compact: false, offset: 300, delta: 100), isTrue);
      expect(hider.hidden, isFalse);
      expect(hider.update(compact: false, offset: 400, delta: 100), isFalse);
    });

    test('reaching the top always shows', () {
      final hider = EpgChromeHider();
      hider.update(compact: true, offset: 200, delta: 100);
      expect(hider.update(compact: true, offset: 0, delta: -200), isTrue);
      expect(hider.hidden, isFalse);
    });
  });
}
