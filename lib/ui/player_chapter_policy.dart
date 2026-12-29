/// Player chapter policy (plan 112): how the recorded
/// playback screen moves between a title's chapter
/// points, and where the seek bar's chapter ticks sit.
///
/// The points are the unit's own silence-cut chapters
/// (see the core chapter parsing; plan 110 measured
/// them against the unit's chapter file to the
/// millisecond), so navigation is between real cuts,
/// never an even interval grid: a title without
/// validated points gets no chapter controls at all,
/// and the ±10 s skips (player_seek_policy) stay the
/// only interval movement, unchanged.
///
/// The seek bar is media_kit's, built inside its
/// controls with no slot for markers, so the ticks are
/// an overlay aligned to the bar from the same theme
/// values the controls themselves lay the bar out
/// with. The geometry functions below take those
/// values as inputs, so the alignment follows the
/// app's theming instead of duplicating constants —
/// the only media_kit-internal number they encode is
/// the desktop seek bar's downward translation over
/// its bottom button bar, which the theme does not
/// carry.
library;

import 'package:flutter/widgets.dart';

/// How far past a chapter point the previous-chapter
/// button still counts as "at" that point: within
/// this window it goes to the point before, past it
/// it returns to the point itself — the behaviour
/// viewers know from chaptered players, so a mistimed
/// press just after a cut does not need a second one
/// to undo.
const Duration chapterPreviousWindow = Duration(seconds: 2);

/// The chapter point the next-chapter button seeks
/// to: the first point strictly after [position], or
/// null when the position is at or past the last
/// point (or there are no points).
Duration? nextChapterTarget({
  required List<Duration> chapters,
  required Duration position,
}) {
  for (final point in chapters) {
    if (point > position) return point;
  }
  return null;
}

/// The chapter point the previous-chapter button
/// seeks to: the last point before [position] minus
/// [chapterPreviousWindow], or null when no point is
/// that far back. Standing exactly on a point, or
/// within the window after it, therefore lands on
/// the point before it; standing further into a
/// chapter lands on its own start.
Duration? previousChapterTarget({
  required List<Duration> chapters,
  required Duration position,
}) {
  final threshold = position - chapterPreviousWindow;
  Duration? target;
  for (final point in chapters) {
    if (point >= threshold) break;
    target = point;
  }
  return target;
}

/// The position of each chapter point as a fraction
/// of [duration] (0..1), for the seek bar ticks.
/// Empty when the duration is not (yet) known or
/// there are no chapters; a point past the duration
/// clamps to the bar's end.
List<double> chapterTickFractions({
  required List<Duration> chapters,
  required Duration duration,
}) {
  if (duration <= Duration.zero) return const [];
  return [
    for (final point in chapters)
      (point.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0),
  ];
}

/// Where the Material controls' seek bar line sits
/// inside the video area, as the chapter ticks need
/// it: the bar's horizontal extent and the line's
/// vertical centre.
///
/// media_kit's Material seek bar is a container
/// carrying [seekBarMargin] whose line ([seekBarHeight]
/// tall) is aligned to the container's bottom, and
/// the container sits at the bottom of the controls
/// column, which is padded by [columnPadding] (the
/// theme padding, or the fullscreen safe-area padding
/// media_kit substitutes for it). The line's bottom
/// edge is therefore [columnPadding.bottom] +
/// [seekBarMargin.bottom] above the area's bottom
/// edge, and its span runs between the side margins.
({double left, double right, double centerY}) materialChapterSeekBarLine({
  required double areaWidth,
  required double areaHeight,
  required EdgeInsets columnPadding,
  required EdgeInsets seekBarMargin,
  required double seekBarHeight,
}) {
  return (
    left: columnPadding.left + seekBarMargin.left,
    right: areaWidth - columnPadding.right - seekBarMargin.right,
    centerY:
        areaHeight -
        columnPadding.bottom -
        seekBarMargin.bottom -
        seekBarHeight / 2,
  );
}

/// How far media_kit's desktop controls translate
/// their seek bar down over the bottom button bar
/// when the bar is present (media_kit_video 2.0.1's
/// layout; the theme carries no value for it).
const double desktopSeekBarTranslateWithButtonBar = 16.0;

/// Where the desktop controls' seek bar line sits
/// inside the video area, as the chapter ticks need
/// it.
///
/// The desktop bar centres its line inside the seek
/// bar container ([seekBarContainerHeight] tall,
/// carrying [seekBarMargin]), and the container sits
/// in the controls column directly above the bottom
/// button bar — whose total extent in the column is
/// [buttonBarExtent] (its height plus its vertical
/// margins) — translated down by [seekBarTranslate]
/// over that bar. The column is padded by
/// [columnPadding], as in the Material case.
({double left, double right, double centerY}) desktopChapterSeekBarLine({
  required double areaWidth,
  required double areaHeight,
  required EdgeInsets columnPadding,
  required EdgeInsets seekBarMargin,
  required double seekBarContainerHeight,
  required double buttonBarExtent,
  required double seekBarTranslate,
}) {
  final containerBottom =
      columnPadding.bottom +
      buttonBarExtent -
      seekBarTranslate +
      seekBarMargin.bottom;
  return (
    left: columnPadding.left + seekBarMargin.left,
    right: areaWidth - columnPadding.right - seekBarMargin.right,
    centerY: areaHeight - containerBottom - seekBarContainerHeight / 2,
  );
}

/// Fast chapter movement (fork import: tak's torne mobile
/// HB KAI), reworked for this app's proxy playback: the
/// fork's speed came partly from an mpv disk cache, which
/// this app does not use — a chapter seek here is served
/// by the loopback proxy, and a target outside the proxy's
/// window costs an upstream re-establishment. The two
/// savings that carry over without that premise are below:
/// coalescing a burst of presses into the one seek the
/// viewer finally asked for, and keeping the next chapter
/// point inside the demuxer's in-memory read-ahead so the
/// common single step forward needs no proxy round trip
/// at all. Neither adds a disk cache or a second copy of
/// the stream; the demuxer byte caps the player screen
/// already sets stay the memory limit.

/// How long a chapter press waits for a following press
/// before its seek is issued. Long enough to gather a
/// deliberate double/triple press (each intermediate seek
/// would otherwise supersede the previous one mid-flight
/// and re-establish the proxy's upstream producer for a
/// position nobody watches), short enough that a single
/// press still feels immediate against a seek that itself
/// takes far longer.
const Duration chapterSeekCoalesceDelay = Duration(milliseconds: 80);

/// Gathers chapter presses into one seek: while a press is
/// waiting out [chapterSeekCoalesceDelay], a further press
/// replaces its target and restarts the wait, so only the
/// final target is ever sought to. The pending target is
/// also the base the next press computes from — the
/// player's reported position still shows the old chapter
/// until the seek lands, so computing from it would send a
/// double press to the same chapter twice.
class ChapterSeekCoalescer {
  ChapterSeekCoalescer(this._onSeek, {this.delay = chapterSeekCoalesceDelay});

  final void Function(Duration target) _onSeek;

  /// The coalescing wait; injectable for tests.
  final Duration delay;

  Duration? _pendingTarget;
  Object? _timerToken;

  /// The target waiting to be sought to, or null. The
  /// screen computes the next press from this when set.
  Duration? get pendingTarget => _pendingTarget;

  /// Registers a press landing on [target], replacing any
  /// target still waiting.
  void request(Duration target) {
    _pendingTarget = target;
    final token = Object();
    _timerToken = token;
    Future<void>.delayed(delay, () {
      if (_timerToken != token) return;
      _timerToken = null;
      final pending = _pendingTarget;
      _pendingTarget = null;
      if (pending != null) _onSeek(pending);
    });
  }

  /// Drops a waiting press without seeking (the screen is
  /// leaving, or another seek took over).
  void cancel() {
    _timerToken = null;
    _pendingTarget = null;
  }
}

/// The demuxer read-ahead (mpv's `demuxer-readahead-secs`)
/// a recording runs with so the next chapter point stays
/// inside the in-memory cache the player already keeps:
/// when the next point is past the normal read-ahead but
/// within [chapterReadAheadMaxSeconds], the read-ahead
/// stretches to cover it; otherwise the normal value
/// stands. The demuxer byte caps remain the effective
/// memory limit, so a high-bitrate title simply caches as
/// much of the stretch as the caps allow.
const int chapterReadAheadMaxSeconds = 55;

int chapterReadAheadSeconds({
  required List<Duration> chapters,
  required Duration position,
  required int normalSeconds,
}) {
  for (final point in chapters) {
    final distance = point - position;
    if (distance <= Duration.zero) continue;
    if (distance.inMilliseconds > normalSeconds * 1000 &&
        distance.inSeconds <= chapterReadAheadMaxSeconds) {
      return chapterReadAheadMaxSeconds;
    }
    break;
  }
  return normalSeconds;
}
