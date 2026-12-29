/// Reserved-programme marking for the programme guide
/// (backlog 2026-11-22, plan 120): the guide grid frames
/// every event that already has a recording reservation
/// in red, so a reserved programme reads at a glance
/// while the tile keeps its genre tint — the frame is
/// painted over the tile, the tint underneath is
/// untouched, and both readings survive.
///
/// The match between a reservation and a guide event
/// uses the two identities a reservation can carry:
///  * an event reservation (created from the guide or
///    by the official app) names its programme in the
///    server-normalised desiredMatchingID — the 4th
///    element is the EIT event id — so (broadcastingType,
///    serviceId, eventId) identifies the event exactly,
///    whatever start the device normalised the
///    reservation to;
///  * a manual (time-based) reservation is matched by
///    (broadcastingType, serviceId, start instant). It
///    carried event id 0 up to plan 196; since plan 197 it
///    carries an assigned unique event id instead, so an
///    event-id match alone no longer proves a reservation
///    belongs to the event — [EpgReservedIndex.scheduleFor]
///    additionally requires the reservation's time range
///    to overlap the event's, which a genuine event
///    reservation (normalised by the device to the
///    programme's range) always does, and an assigned id
///    that merely collides with an unrelated event's id
///    at another time does not.
/// A device-native recurring reservation (plan 201; this
/// app creates them too) appears in the schedule list
/// only as the concrete instance the device lists — its
/// next occurrence. The repeat rule in its condition id
/// is not expanded here, so only the listed instance is
/// marked; later occurrences carry no mark until the
/// device rolls the entry forward to them.
///
/// When the device cannot find a recurring reservation's
/// target programme for that week, the listed instance
/// carries the special event id 65536 instead of a real
/// one (plan 202.4). That value names no programme, so
/// such an entry is excluded from both indexes below:
/// it must not frame the tile that merely shares its
/// listed start (plan 203).
library;

import 'package:material_ui/material_ui.dart';

import '../core/core.dart';
import 'epg_reserved_style.dart';

/// The colour of the frame painted around a reserved
/// event's tile: a saturated red that stays legible over
/// every genre tint and in both themes.
const Color epgReservedFrameColor = Color(0xFFD32F2F);

/// The frame width: thick enough to read at grid scale,
/// thin enough to leave the tile's own content alone.
const double epgReservedFrameWidth = 2.5;

/// Parses the event id (4th element) out of a
/// desiredMatchingID value. Accepts both the
/// server-normalised list form
/// (`0x7880,0x7880,0xDE00,0x1234`) and the create form
/// (`,,0x7880,0x1234`); returns null when the value does
/// not have four elements or the event element is empty
/// or unparseable. An event id of 0 means "no event"
/// (a manual reservation) and is returned as 0.
int? desiredMatchingEventId(String desiredMatchingId) {
  final parts = desiredMatchingId.split(',');
  if (parts.length != 4) return null;
  final text = parts[3].trim();
  if (text.isEmpty) return null;
  try {
    return ScheduleChannel.parseServiceId(text);
  } on FormatException {
    return null;
  }
}

/// The decoration framing a reserved tile, or null for
/// an unreserved one. Used as the foreground decoration
/// of a box around the tile, so it paints over the
/// tile's edge without touching the genre tint inside.
BoxDecoration? epgReservedFrame(bool reserved) => reserved
    ? BoxDecoration(
        border: Border.all(
          color: epgReservedFrameColor,
          width: epgReservedFrameWidth,
        ),
        borderRadius: BorderRadius.circular(3),
      )
    : null;

/// The foreground decoration a reserved tile carries
/// under the viewer's chosen style (epg_reserved_style):
/// the red frame for the frame and frame-with-dot styles,
/// nothing for the fill style — the fill paints the tile
/// itself instead of framing it. Null for an unreserved
/// tile under every style.
BoxDecoration? epgReservedForegroundDecoration(
  EpgReservedStyle style,
  bool reserved,
) => switch (style) {
  EpgReservedStyle.fill => null,
  EpgReservedStyle.frame ||
  EpgReservedStyle.frameDot => epgReservedFrame(reserved),
};

/// Whether the tile paints its whole surface in the
/// reserved red under [style]: only the fill style does,
/// and only for a reserved tile.
bool epgReservedFillsTile(EpgReservedStyle style, bool reserved) =>
    reserved && style == EpgReservedStyle.fill;

/// Whether the tile carries the corner dot under
/// [style]: only the frame-with-dot style does, and only
/// for a reserved tile.
bool epgReservedShowsDot(EpgReservedStyle style, bool reserved) =>
    reserved && style == EpgReservedStyle.frameDot;

/// The dot the frame-with-dot style adds at a reserved
/// tile's top-right corner: the reserved red with a thin
/// light outline, so it stays readable over every genre
/// tint and over the frame it sits inside.
class EpgReservedDot extends StatelessWidget {
  const EpgReservedDot({super.key});

  /// The dot's diameter: small against a tile, large
  /// enough to read at grid scale.
  static const double diameter = 9;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        color: epgReservedFrameColor,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.2),
      ),
    );
  }
}

/// The set of guide events covered by a reservation
/// list, as lookup keys for the guide grid.
class EpgReservedIndex {
  EpgReservedIndex.fromSchedules(List<RecordSchedule> schedules) {
    for (final s in schedules) {
      final bt = s.channel.broadcastingType;
      final sid = s.channel.serviceId;
      final eventId = desiredMatchingEventId(s.desiredMatchingId);
      // 65536 is the device's "target programme not found
      // this week" marker for a recurring reservation
      // (plan 202.4 / 203), not a programme identity: it
      // joins neither index, so the tile that happens to
      // share the listed start is not framed as reserved.
      if (eventId == weeklyTargetNotFoundEventId) continue;
      _byStart.putIfAbsent((bt, sid, s.start.millisecondsSinceEpoch), () => s);
      if (eventId != null && eventId != 0) {
        _byEvent.putIfAbsent((bt, sid, eventId), () => s);
      }
    }
  }

  /// (broadcastingType, serviceId, eventId) of every
  /// event reservation, with the reservation itself.
  final Map<(int, int, int), RecordSchedule> _byEvent = {};

  /// (broadcastingType, serviceId, start epoch ms) of
  /// every reservation, event and manual alike, with the
  /// reservation itself.
  final Map<(int, int, int), RecordSchedule> _byStart = {};

  bool get isEmpty => _byEvent.isEmpty && _byStart.isEmpty;

  /// Whether [event] on [channel] already has a
  /// reservation.
  bool isReserved(Channel channel, EpgEvent event) =>
      scheduleFor(channel, event) != null;

  /// The reservation covering [event] on [channel], or
  /// null when the event is not reserved. An event
  /// reservation matches by event id and wins over a
  /// start-time match: the event id is the exact identity,
  /// while a start match could belong to a manual
  /// reservation that merely begins with the event. Since
  /// plan 197 a manual reservation carries an assigned
  /// unique event id, so the event match is accepted only
  /// when the reservation's time range overlaps the
  /// event's — a genuine event reservation is normalised
  /// by the device to the programme's range and always
  /// overlaps it, while an assigned id colliding with an
  /// unrelated event's id does not claim that event's
  /// tile. The returned reservation is the concrete listed
  /// instance, so deleting it deletes exactly what the
  /// guide marked (plan 124).
  RecordSchedule? scheduleFor(Channel channel, EpgEvent event) {
    final byEvent =
        _byEvent[(channel.broadcastingType, channel.serviceId, event.eventId)];
    if (byEvent != null &&
        byEvent.start.isBefore(event.end) &&
        event.start.isBefore(byEvent.end)) {
      return byEvent;
    }
    return _byStart[(
      channel.broadcastingType,
      channel.serviceId,
      event.start.millisecondsSinceEpoch,
    )];
  }
}
