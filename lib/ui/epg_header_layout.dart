/// Programme-guide header sizing (plan 211).
///
/// A phone held sideways (Galaxy S25 report, 2026-12-14)
/// leaves only ~360dp of height, and the guide's stacked
/// chrome — app bar, band switch, day selector, channel
/// header — took over half of it, squeezing the grid.
/// When the window is landscape and short, every header
/// row shrinks; portrait phones and larger landscape
/// windows (tablets, desktop) keep the standard sizes.
library;

import 'dart:ui' show Size;

/// Heights of the guide's header rows for one window size.
class EpgHeaderLayout {
  const EpgHeaderLayout._({
    required this.compact,
    required this.appBarHeight,
    required this.bandVerticalPadding,
    required this.daySelectorHeight,
    required this.channelHeaderHeight,
    required this.channelLogoHeight,
  });

  /// The standard layout: portrait, and landscape windows
  /// tall enough that the chrome is not in the way.
  static const EpgHeaderLayout normal = EpgHeaderLayout._(
    compact: false,
    appBarHeight: null,
    bandVerticalPadding: 8,
    daySelectorHeight: 48,
    channelHeaderHeight: 54,
    channelLogoHeight: 24,
  );

  /// The short-landscape layout. Together the rows give
  /// back about 50dp to the grid on a phone held sideways.
  static const EpgHeaderLayout compactLayout = EpgHeaderLayout._(
    compact: true,
    appBarHeight: 40,
    bandVerticalPadding: 4,
    daySelectorHeight: 28,
    channelHeaderHeight: 44,
    channelLogoHeight: 16,
  );

  /// Landscape windows shorter than this use the compact
  /// header. Phone landscape heights sit around
  /// 360-430dp; small tablets in landscape are ~600dp.
  static const double compactMaxHeight = 500;

  factory EpgHeaderLayout.forSize(Size size) =>
      size.width > size.height && size.height < compactMaxHeight
      ? compactLayout
      : normal;

  final bool compact;

  /// AppBar toolbar height; null keeps the platform
  /// default in the normal layout.
  final double? appBarHeight;
  final double bandVerticalPadding;
  final double daySelectorHeight;
  final double channelHeaderHeight;
  final double channelLogoHeight;
}

/// Scroll-driven hiding of the title bar and band switch
/// in the compact layout (plan 212). Scrolling down into
/// the grid (offset growing) past [hideThreshold] hides
/// them; scrolling back up past the smaller
/// [showThreshold] brings them back, so the band switch
/// is never more than a short upward swipe away. The
/// day selector stays, shrunk, so the day is always
/// visible and changeable. Non-compact layouts never
/// hide, and reaching the top always shows.
class EpgChromeHider {
  static const double hideThreshold = 48;
  static const double showThreshold = 24;

  bool hidden = false;
  double _accumulated = 0;

  /// Feeds one scroll movement. [delta] is the offset
  /// change (positive = scrolling down into the grid);
  /// only user-driven movement should be fed, so jumps
  /// (scroll-to-now, day tab) do not hide the chrome.
  /// Returns whether [hidden] changed.
  bool update({
    required bool compact,
    required double offset,
    required double delta,
  }) {
    if (!compact || offset <= 0) {
      _accumulated = 0;
      if (!hidden) return false;
      hidden = false;
      return true;
    }
    if (delta == 0) return false;
    // A direction change starts a fresh accumulation.
    if ((_accumulated > 0) != (delta > 0)) _accumulated = 0;
    _accumulated += delta;
    if (!hidden && _accumulated > hideThreshold) {
      hidden = true;
      _accumulated = 0;
      return true;
    }
    if (hidden && _accumulated < -showThreshold) {
      hidden = false;
      _accumulated = 0;
      return true;
    }
    return false;
  }
}
