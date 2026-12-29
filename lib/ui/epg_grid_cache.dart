/// Viewport virtualisation and caching for the programme
/// guide grid (adopted from nullpon19's fork mod.16).
///
/// BS / CS carry far more services than the terrestrial
/// band, and building every event tile of every column
/// for the whole day made the grid heavy exactly where
/// it is widest. The grid now builds only the columns
/// and the time window near the viewport (plus a small
/// overscan), while the scroll extents stay the full
/// day's, so the free pan and the pinch zoom anchoring
/// keep working on the same geometry.
///
/// Cell placement is O(1) per tile (column index times
/// the column width, start offset times px-per-minute)
/// and finding the visible slice of a service is a
/// binary search over its day events, which
/// [EpgGridCache] memoises per (guide, day). The cache
/// is keyed by object identity: a refreshed guide, a
/// different day, or a replaced logo map invalidates it
/// wholesale, so a stale entry can never pin the display
/// to old data.
library;

import 'dart:typed_data';

import '../core/core.dart';

/// A half-open index range `[first, lastExclusive)`.
class EpgIndexRange {
  const EpgIndexRange(this.first, this.lastExclusive);

  final int first;
  final int lastExclusive;

  bool get isEmpty => lastExclusive <= first;
  int get length => isEmpty ? 0 : lastExclusive - first;

  @override
  bool operator ==(Object other) =>
      other is EpgIndexRange &&
      other.first == first &&
      other.lastExclusive == lastExclusive;

  @override
  int get hashCode => Object.hash(first, lastExclusive);

  @override
  String toString() => 'EpgIndexRange($first, $lastExclusive)';
}

/// The columns to build for a horizontal scroll [offset]
/// and [viewportWidth]: the visible columns plus
/// [overscanColumns] on each side, clamped to
/// `[0, columnCount)`. A non-positive viewport (not laid
/// out yet) builds from the offset column with overscan
/// only; the first real layout rebuilds with the true
/// width.
EpgIndexRange epgVisibleColumnRange({
  required double offset,
  required double viewportWidth,
  required double columnWidth,
  required int columnCount,
  int overscanColumns = 1,
}) {
  if (columnCount <= 0 || columnWidth <= 0) {
    return const EpgIndexRange(0, 0);
  }
  final firstVisible = (offset / columnWidth).floor();
  final lastVisible = viewportWidth > 0
      ? ((offset + viewportWidth) / columnWidth).ceil()
      : firstVisible + 1;
  final first = (firstVisible - overscanColumns).clamp(0, columnCount);
  final last = (lastVisible + overscanColumns).clamp(first, columnCount);
  return EpgIndexRange(first, last);
}

/// The slice of [dayEvents] (one service's events for the
/// shown day, sorted by start, non-overlapping as the
/// guide serves them) intersecting the time window
/// `[windowStart, windowEnd)`, found by binary search on
/// event end times. An event that starts before the
/// window but ends inside it is included.
List<EpgEvent> epgVisibleEvents(
  List<EpgEvent> dayEvents,
  DateTime windowStart,
  DateTime windowEnd,
) {
  if (dayEvents.isEmpty || !windowEnd.isAfter(windowStart)) {
    return const [];
  }
  // First event ending after windowStart.
  var lo = 0;
  var hi = dayEvents.length;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (dayEvents[mid].end.isAfter(windowStart)) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  final result = <EpgEvent>[];
  for (var i = lo; i < dayEvents.length; i++) {
    final event = dayEvents[i];
    if (!event.start.isBefore(windowEnd)) break;
    result.add(event);
  }
  return result;
}

/// Memoised per-day slices and logo bytes for one guide
/// view. Identity-keyed invalidation: [eventsFor] drops
/// everything when the guide object or the day changes,
/// [logoBytes] when the logo map object changes. A
/// refresh always produces new objects, so nothing stale
/// survives one.
class EpgGridCache {
  EpgGuide? _guide;
  DateTime? _dayStart;
  final Map<int, List<EpgEvent>> _dayEvents = {};

  Map<int, List<int>>? _logos;
  final Map<int, Uint8List> _logoBytes = {};

  /// [service]'s events overlapping the day starting at
  /// [dayStart] (24 hours), sorted by start. The guide's
  /// own order is kept when it is already sorted; the
  /// sort is stable and cheap at guide scale, and the
  /// binary search in [epgVisibleEvents] relies on it.
  List<EpgEvent> eventsFor(
    EpgGuide guide,
    int serviceIndex,
    EpgServiceGuide service,
    DateTime dayStart,
  ) {
    if (!identical(_guide, guide) || _dayStart != dayStart) {
      _guide = guide;
      _dayStart = dayStart;
      _dayEvents.clear();
    }
    return _dayEvents.putIfAbsent(serviceIndex, () {
      final dayEnd = dayStart.add(const Duration(days: 1));
      final events = [
        for (final event in service.events)
          if (event.end.isAfter(dayStart) && event.start.isBefore(dayEnd))
            event,
      ]..sort((a, b) => a.start.compareTo(b.start));
      return events;
    });
  }

  DateTime? _timelineStart;
  DateTime? _timelineEnd;
  final Map<int, List<EpgEvent>> _timelineEvents = {};

  /// [service]'s events overlapping the continuous
  /// timeline `[timelineStart, timelineEnd)` (plan 189.3),
  /// sorted by start. Memoised separately from the per-day
  /// slices so the two slicings never evict each other.
  List<EpgEvent> timelineEventsFor(
    EpgGuide guide,
    int serviceIndex,
    EpgServiceGuide service,
    DateTime timelineStart,
    DateTime timelineEnd,
  ) {
    if (!identical(_guide, guide) ||
        _timelineStart != timelineStart ||
        _timelineEnd != timelineEnd) {
      _guide = guide;
      _timelineStart = timelineStart;
      _timelineEnd = timelineEnd;
      _timelineEvents.clear();
    }
    return _timelineEvents.putIfAbsent(serviceIndex, () {
      final events = [
        for (final event in service.events)
          if (event.end.isAfter(timelineStart) &&
              event.start.isBefore(timelineEnd))
            event,
      ]..sort((a, b) => a.start.compareTo(b.start));
      return events;
    });
  }

  /// The logo bytes for [serviceId] as a [Uint8List],
  /// converted once per logo map instead of on every
  /// header rebuild.
  Uint8List? logoBytes(Map<int, List<int>> logos, int serviceId) {
    if (!identical(_logos, logos)) {
      _logos = logos;
      _logoBytes.clear();
    }
    final raw = logos[serviceId];
    if (raw == null) return null;
    return _logoBytes.putIfAbsent(
      serviceId,
      () => raw is Uint8List ? raw : Uint8List.fromList(raw),
    );
  }

  /// Drops every memoised entry. Called when the view's
  /// inputs change identity in ways the per-entry checks
  /// do not cover (a new reservation index, say).
  void invalidate() {
    _guide = null;
    _dayStart = null;
    _dayEvents.clear();
    _timelineStart = null;
    _timelineEnd = null;
    _timelineEvents.clear();
    _logos = null;
    _logoBytes.clear();
  }
}
