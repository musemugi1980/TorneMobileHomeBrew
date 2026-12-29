/// Continuous (seamless) programme guide timeline
/// (plan 189.3): the geometry that lets the guide scroll
/// across midnight without a day break.
///
/// The guide's vertical axis is one continuous timeline
/// from the JST midnight of the first data day to the JST
/// midnight after the last data day (at most eight days).
/// An offset and an instant are related linearly through
/// the pixels per minute, exactly as the one-day grid
/// related them through the day start, so the free pan
/// (+61) and the pinch-zoom anchoring keep working with
/// their existing formulae: both only ever use the linear
/// relation, never the day structure.
///
/// Days survive as navigation, not as slicing: the day
/// selector jumps to a day and highlights the day the
/// viewport's top currently belongs to. The day boundary
/// is the JST calendar midnight — the same day the tabs
/// have always named, and the unit the EPG segments are
/// organised in. An event that runs across midnight is a
/// single tile on the axis, attributed to the day it
/// starts on; it is never split at the boundary, so its
/// tap target stays one tile.
library;

/// Minutes in one guide day.
const int epgMinutesPerDay = 24 * 60;

/// The scroll offset (pixels) of [instant] on a timeline
/// starting at [timelineStart], at [pxPerMinute]. Instants
/// outside the timeline clamp to its ends; [totalMinutes]
/// is the timeline's length (days * [epgMinutesPerDay]).
double epgTimelineOffsetForInstant(
  DateTime timelineStart,
  DateTime instant,
  double pxPerMinute, {
  required int totalMinutes,
}) {
  final minutes = instant.difference(timelineStart).inMinutes;
  final clamped = minutes.clamp(0, totalMinutes);
  return clamped * pxPerMinute;
}

/// The instant at scroll [offset] on the timeline (the
/// inverse of [epgTimelineOffsetForInstant], at minute
/// resolution).
DateTime epgTimelineInstantForOffset(
  DateTime timelineStart,
  double offset,
  double pxPerMinute,
) {
  if (pxPerMinute <= 0) return timelineStart;
  return timelineStart.add(Duration(minutes: (offset / pxPerMinute).floor()));
}

/// The index of the day the viewport's top (scroll
/// [offset]) belongs to, clamped to `[0, dayCount)`.
int epgVisibleDayIndex(
  double offset,
  double pxPerMinute, {
  required int dayCount,
}) {
  if (pxPerMinute <= 0 || dayCount <= 0) return 0;
  final minutes = offset / pxPerMinute;
  final index = (minutes / epgMinutesPerDay).floor();
  return index.clamp(0, dayCount - 1);
}

/// Whether the timeline hour [hourIndex] (hours since the
/// timeline start) is a day boundary (a JST midnight after
/// the first day's start).
bool epgIsMidnightHour(int hourIndex) => hourIndex > 0 && hourIndex % 24 == 0;

/// A tile's vertical placement on the continuous axis:
/// [topPx] from the timeline start and [heightPx] tall.
/// The event is clamped to the timeline's ends only —
/// never to a day boundary — so a midnight-crossing event
/// keeps its full height. The minimum height matches the
/// one-day grid's tile floor so short events stay tappable.
({double topPx, double heightPx}) epgTimelineTileGeometry({
  required DateTime timelineStart,
  required DateTime eventStart,
  required DateTime eventEnd,
  required double pxPerMinute,
  required int totalMinutes,
}) {
  var startMin = eventStart.difference(timelineStart).inMinutes;
  var endMin = eventEnd.difference(timelineStart).inMinutes;
  if (startMin < 0) startMin = 0;
  if (endMin > totalMinutes) endMin = totalMinutes;
  if (endMin < startMin) endMin = startMin;
  final top = startMin * pxPerMinute;
  final rawHeight = (endMin - startMin) * pxPerMinute - 1;
  return (topPx: top, heightPx: rawHeight < 10 ? 10.0 : rawHeight);
}
