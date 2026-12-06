/// One PIXELA recording reservation (design section 10), as
/// listed by `X_BrowseRecordSchedules`.
///
/// The PIXELA item shape differs from the nasne xsrs items
/// ([RecordSchedule]): ids keep the device's `0x........` form
/// (that form is what delete takes), times arrive as JST
/// wall-clock text and are stored here as true instants, and
/// the duration is plain seconds.
library;

class PixelaRecordSchedule {
  const PixelaRecordSchedule({
    required this.id,
    required this.title,
    required this.label,
    required this.scheduleClass,
    required this.desiredPriority,
    required this.desiredRecordQuality,
    required this.start,
    required this.durationSeconds,
    required this.totalDesiredRecordCount,
    required this.timeMigration,
    required this.scheduleState,
    required this.currentRecordCount,
    required this.failRecordCount,
    required this.failRecordState,
    required this.repeatDayOfTheWeek,
    this.eventId,
    this.networkId,
    this.transportStreamId,
    this.serviceId,
    this.objectType,
  });

  /// The device-assigned id, in the returned `0x........`
  /// form.
  final String id;
  final String title;
  final String label;

  /// `epg` for an event-based reservation (the only class
  /// the app creates).
  final String scheduleClass;
  final String desiredPriority;

  /// The device's quality token (measured value:
  /// `AVC-HI-RES`).
  final String desiredRecordQuality;

  /// The reserved event's ids; null on items that do not
  /// carry them (e.g. a manual reservation).
  final int? eventId;
  final int? networkId;
  final int? transportStreamId;
  final int? serviceId;

  /// The broadcast wave token (`tb` for terrestrial).
  final String? objectType;

  /// Start as a true instant (the device text is JST wall
  /// clock).
  final DateTime start;
  final int durationSeconds;
  final int totalDesiredRecordCount;

  /// 1 when the reservation follows programme time changes.
  final int timeMigration;

  /// Device state text (`idle` while waiting).
  final String scheduleState;
  final int currentRecordCount;
  final int failRecordCount;
  final String failRecordState;

  /// Repeat bitmask as returned; the bit meanings are
  /// unmeasured (design section 10.1).
  final int repeatDayOfTheWeek;

  DateTime get end => start.add(Duration(seconds: durationSeconds));

  bool get isEventBased => scheduleClass == 'epg';

  /// Whether this reservation is the one for the given guide
  /// event: the full id set plus the start instant.
  bool matchesEvent({
    required int networkId,
    required int transportStreamId,
    required int serviceId,
    required int eventId,
    required DateTime start,
  }) {
    return this.networkId == networkId &&
        this.transportStreamId == transportStreamId &&
        this.serviceId == serviceId &&
        this.eventId == eventId &&
        this.start.isAtSameMomentAs(start);
  }
}
