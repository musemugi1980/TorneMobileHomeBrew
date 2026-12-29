/// ScheduleService implementation over UPnP SOAP XSRS (plan 12.3).
library;

import '../diagnostics.dart';
import '../endpoints.dart';
import '../errors.dart';
import '../models/schedule.dart';
import '../parsing/xsrs.dart';
import '../transport/soap_transport.dart';
import 'interfaces.dart';

/// The event id element of a listed reservation's
/// desiredMatchingID, or null when the value does not parse.
/// The listed form is the server-normalised four elements
/// (`0x<network>,0x<ts>,0x<service>,0x<event>`); the send form
/// (`,,0x<network>,0x<event>`) ends in the same element, so the
/// last element decides in both shapes.
int? scheduleEventIdOf(String desiredMatchingId) {
  final last = desiredMatchingId.split(',').last.trim();
  if (last.isEmpty) return null;
  try {
    return last.startsWith('0x') || last.startsWith('0X')
        ? int.parse(last.substring(2), radix: 16)
        : int.parse(last);
  } on FormatException {
    return null;
  }
}

/// Ids of the manual-reservation zombies in [schedules]
/// (plan 74.7 / 194): a manual reservation (event id 0) stays
/// listed after its broadcast ends, and while one remains the
/// device answers every X_CreateRecordSchedule with Fault 830.
/// EPG-linked reservations are removed by the device itself,
/// and a manual reservation that is still airing or in the
/// future is a live reservation, not a zombie — neither is
/// ever returned here.
///
/// Only known one-off entries are eligible (plan 203): a
/// recurring entry is rolled forward by the device, and an
/// entry whose condition id this app has not measured may be
/// a series in disguise — automatic cleanup must never delete
/// either, even when the listed instance looks ended (a
/// recurring entry whose target programme was not found can
/// sit past its listed end, plan 202.4).
List<String> expiredManualScheduleIds(
  List<RecordSchedule> schedules,
  DateTime now,
) => [
  for (final s in schedules)
    if (conditionIdKindOf(s.conditionId) == ConditionIdKind.oneOff &&
        scheduleEventIdOf(s.desiredMatchingId) == 0 &&
        !s.end.isAfter(now))
      s.id,
];

/// The event id a manual (eventId = 0) candidate is sent with
/// (plan 197). The device keys its duplicate detection on
/// (serviceId, eventId) (plan 196), so a fixed 0 makes every
/// manual reservation on one service share a single key and
/// the second one is refused with Fault 830 however far apart
/// the times are. The assigned value starts from the
/// candidate's start instant (Unix seconds modulo 0xFFFF,
/// folded into 1..0xFFFF) and probes upward, wrapping at
/// 0xFFFF, until it is unused by any listed reservation on
/// the same service — so the value actually sent is unique
/// among the reservations the device currently holds for
/// that service, deterministically given the start and the
/// list. The probe start folds into 1..0xFFFE and probing
/// covers the whole 1..0xFFFF range; 0 is never assigned,
/// as it is the shared manual key itself.
int uniqueManualEventId(
  NewRecordSchedule candidate,
  List<RecordSchedule> listed,
) {
  final used = <int>{
    for (final s in listed)
      if (s.channel.serviceId == candidate.channel.serviceId)
        ?scheduleEventIdOf(s.desiredMatchingId),
  };
  var value = candidate.start.millisecondsSinceEpoch ~/ 1000 % 0xFFFF;
  if (value == 0) value = 1;
  while (used.contains(value)) {
    value = value >= 0xFFFF ? 1 : value + 1;
  }
  return value;
}

/// Ids of the ended reservations a Fault 830 retry may remove
/// (plan 194 / 197): the ended manual reservations of
/// [expiredManualScheduleIds], plus any ended reservation
/// carrying the candidate's exact (serviceId, eventId) key —
/// the entry the device's duplicate detection is refusing on,
/// which since plan 197 can also be an ended reservation whose
/// assigned unique event id a later create re-uses (an EPG
/// event id among them). Live reservations are never returned,
/// and neither are ended reservations with a different key:
/// nothing here deletes a reservation that is not both ended
/// and either manual-form or the candidate's own key holder.
/// Recurring and unknown-condition entries are excluded from
/// both paths (plan 203): the retry must not cancel a series
/// to make room for one create.
List<String> expiredBlockingScheduleIds(
  List<RecordSchedule> schedules,
  NewRecordSchedule candidate,
  DateTime now,
) {
  final ids = expiredManualScheduleIds(schedules, now).toSet();
  for (final s in schedules) {
    if (conditionIdKindOf(s.conditionId) == ConditionIdKind.oneOff &&
        !s.end.isAfter(now) &&
        s.channel.serviceId == candidate.channel.serviceId &&
        scheduleEventIdOf(s.desiredMatchingId) == candidate.eventId) {
      ids.add(s.id);
    }
  }
  return [
    for (final s in schedules)
      if (ids.contains(s.id)) s.id,
  ];
}

class SoapScheduleService implements ScheduleService {
  SoapScheduleService({
    required this._soap,
    required this._controlUrl,
    DiagLog? diagLog,
  }) : _diag = diagLog ?? const DiagLog.none();

  final SoapTransport _soap;
  final Uri _controlUrl;
  final DiagLog _diag;

  static const String _serviceType =
      'urn:schemas-xsrs-org:service:X_ScheduledRecording:2';

  Future<SoapResponse> _call(String action,
      [Map<String, String> args = const {}]) {
    SoapServices.scheduledRecording.action(action); // validates the name
    return _soap.call(
      controlUrl: _controlUrl,
      serviceType: _serviceType,
      action: action,
      args: args,
    );
  }

  Map<String, String> _listArgs(int startingIndex, int requestedCount) => {
        'SearchCriteria': '',
        'Filter': '*',
        'StartingIndex': '$startingIndex',
        'RequestedCount': '$requestedCount',
        'SortCriteria': '',
      };

  @override
  Future<List<RecordSchedule>> listSchedules({
    int startingIndex = 0,
    int requestedCount = 50,
  }) async {
    final resp = await _call(
        'X_GetRecordScheduleList', _listArgs(startingIndex, requestedCount));
    final result = resp.result;
    if (result == null) {
      throw NasneError.parse('soap:X_GetRecordScheduleList',
          cause: 'missing Result');
    }
    return [
      for (final item in parseXsrsItems(result, 'soap:X_GetRecordScheduleList'))
        recordScheduleFromXsrs(item, source: 'soap:X_GetRecordScheduleList'),
    ];
  }

  /// One-line diagnostic summary of a create candidate's
  /// device-visible identity (plan 195): the desiredMatchingID
  /// key the device's duplicate detection uses (plan 196),
  /// plus the time range.
  static String _candidateSummary(NewRecordSchedule s) =>
      'service=0x${s.channel.serviceId.toRadixString(16)} '
      'network=0x${s.networkId.toRadixString(16)} '
      'eventId=0x${s.eventId.toRadixString(16)} '
      'start=${s.start.toIso8601String()} '
      'duration=${s.durationSeconds}s';

  /// One-line diagnostic summary of a listed reservation in
  /// the same terms as [_candidateSummary], with the relations
  /// that matter for a blocked create (plan 195): whether it
  /// carries the candidate's (service, eventId) key, whether
  /// its time range overlaps the candidate's, and whether it
  /// is an ended manual reservation (the plan 194 zombie
  /// class).
  static String _listedSummary(
    RecordSchedule s,
    NewRecordSchedule candidate,
    DateTime now,
  ) {
    final eventId = scheduleEventIdOf(s.desiredMatchingId);
    final sameKey = eventId == candidate.eventId &&
        s.channel.serviceId == candidate.channel.serviceId;
    final candidateEnd =
        candidate.start.add(Duration(seconds: candidate.durationSeconds));
    final overlaps =
        s.start.isBefore(candidateEnd) && candidate.start.isBefore(s.end);
    final zombie = eventId == 0 && !s.end.isAfter(now);
    return 'id=${s.id} service=0x${s.channel.serviceId.toRadixString(16)} '
        'eventId=${eventId == null ? '?' : '0x${eventId.toRadixString(16)}'} '
        'start=${s.start.toIso8601String()} end=${s.end.toIso8601String()} '
        'sameKey=$sameKey overlaps=$overlaps expiredManual=$zombie';
  }

  @override
  Future<String> createSchedule(NewRecordSchedule schedule) async {
    // A manual candidate (eventId 0) is sent with an assigned
    // unique event id (plan 197): with the fixed 0 every manual
    // reservation on a service shares the device's duplicate
    // key (serviceId, 0), and a second one faults 830 however
    // far apart the times are (plan 196). The assignment reads
    // the current list first, so the value sent is unique
    // among what the device holds for that service now.
    var effective = schedule;
    if (schedule.eventId == 0) {
      final assigned = uniqueManualEventId(
        schedule,
        await _listAllSchedules(),
      );
      effective = schedule.copyWith(eventId: assigned);
      _diag(
        DiagCategory.reservation,
        'create: manual candidate assigned eventId '
        '0x${assigned.toRadixString(16)} '
        '(service=0x${schedule.channel.serviceId.toRadixString(16)})',
      );
    }
    try {
      return await _createOnce(effective);
    } on NasneError catch (e) {
      // Every create failure is logged with its fault code
      // and the candidate's key (plan 195): the user-facing
      // message for a SOAP fault is generic, so without this
      // line a real-device report cannot say which fault
      // actually fired.
      _diag(
        DiagCategory.reservation,
        'create failed: category=${e.category.name} code=${e.code} '
        'candidate ${_candidateSummary(effective)}',
      );
      // Fault 830 with an ended reservation still listed is
      // the blocking-leftover rule (plan 74.7 / 194 / 196):
      // an ended manual reservation keeps its (serviceId, 0)
      // key, and an ended reservation of any form keeps the
      // candidate's own key, until deleted. Remove exactly
      // those leftovers and retry once. An 830 with no such
      // leftover listed is a different failure and propagates
      // unchanged, as does any other fault.
      if (e.category != NasneErrorCategory.soapFault || e.code != '830') {
        rethrow;
      }
      final listed = await _listAllSchedules();
      // The full list in candidate terms (plan 195), so a
      // real-device log identifies the blocking entry.
      final now = DateTime.now();
      for (final s in listed) {
        _diag(
          DiagCategory.reservation,
          'create blocked by Fault 830; listed: '
          '${_listedSummary(s, effective, now)}',
        );
      }
      final blockers = expiredBlockingScheduleIds(listed, effective, now);
      if (blockers.isEmpty) rethrow;
      for (final id in blockers) {
        await deleteSchedule(id);
      }
      _diag(
        DiagCategory.reservation,
        'create blocked by Fault 830; removed ended blocking '
        'reservations ${blockers.join(',')} and retrying',
      );
      try {
        return await _createOnce(effective);
      } on NasneError catch (retryError) {
        _diag(
          DiagCategory.reservation,
          'create retry after blocking-reservation removal failed: '
          'category=${retryError.category.name} code=${retryError.code} '
          'candidate ${_candidateSummary(effective)}',
        );
        rethrow;
      }
    }
  }

  Future<String> _createOnce(NewRecordSchedule schedule) async {
    final elements = buildXsrsDocument(buildCreateItemXml(schedule));
    final resp = await _call('X_CreateRecordSchedule', {'Elements': elements});
    final rawId = resp.values['RecordScheduleID'];
    if (rawId == null || rawId.isEmpty) {
      throw NasneError.parse('soap:X_CreateRecordSchedule',
          cause: 'missing RecordScheduleID in response');
    }
    // The response form carries a literal "0x" prefix over the decimal
    // list id and fails deletion with 803 (plan 11.7); keep only the
    // normalised form.
    return normalizeScheduleId(rawId);
  }

  /// The whole schedule list, paging past the 50-item page the
  /// single call returns (the device holds up to 100). The
  /// paging stop rules mirror schedulesProvider (plan 120): a
  /// short page, or a page adding no new id, ends the walk.
  Future<List<RecordSchedule>> _listAllSchedules() async {
    final all = <RecordSchedule>[];
    final seen = <String>{};
    var index = 0;
    while (true) {
      final page = await listSchedules(
        startingIndex: index,
        requestedCount: 50,
      );
      var added = 0;
      for (final s in page) {
        if (seen.add(s.id)) {
          all.add(s);
          added++;
        }
      }
      if (page.length < 50 || added == 0) break;
      index += page.length;
    }
    return all;
  }

  @override
  Future<void> updateSchedule(ScheduleUpdate update) async {
    if (!update.hasChangeField) {
      // Measured rule (phase 1 update matrix): the device faults
      // priorityFlag-only updates with 853 and updates without
      // priorityFlag with 402, so require the mandatory priorityFlag
      // (in the model) plus at least one change field, client-side.
      throw NasneError.validation('soap:X_UpdateRecordSchedule',
          'update needs priorityFlag plus at least one change field');
    }
    final elements = buildXsrsDocument(buildUpdateItemXml(update));
    await _call('X_UpdateRecordSchedule', {'Elements': elements});
  }

  @override
  Future<void> deleteSchedule(String id) async {
    await _call('X_DeleteRecordSchedule', {'RecordScheduleID': id});
  }

  @override
  Future<List<RecordSchedule>> checkConflicts(
      NewRecordSchedule candidate) async {
    // Phase 1 re-confirmation (plan 13): the phase 0 Fault from this
    // action was NOT a reservation-count quirk. A variant matrix on
    // the real device isolated the cause: the phase 0 candidate used
    // the compact +0900 datetime notation, which the xsrs write-side
    // actions reject (Fault 402 without an item id attribute, 803
    // with id=""); the colon form +09:00 succeeds at any reservation
    // count, including zero. A Fault here is therefore a genuine
    // request-shape error and propagates unchanged.
    final elements = buildXsrsDocument(buildCreateItemXml(candidate));
    final resp = await _call('X_GetConflictList', {'Elements': elements});
    final result = resp.result;
    if (result == null) return const [];
    return [
      for (final item in parseXsrsItems(result, 'soap:X_GetConflictList'))
        recordScheduleFromXsrs(item, source: 'soap:X_GetConflictList'),
    ];
  }
}
