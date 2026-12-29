/// The おまかせ録画 (auto record) checker (plan 192, revised
/// plan 216): evaluates the viewer's rules, in priority (list)
/// order, against the merged EPG of every registered nasne and
/// creates each matching programme on exactly one device.
///
/// The allocation is cross-device, not per device: the same
/// broadcast seen in several devices' guides is one candidate,
/// a reservation for it already held by any device suppresses
/// creation everywhere, and a candidate whose time range
/// overlaps a reservation on one device is offered to the next
/// device (registration order) instead of being created into a
/// one-tuner conflict. Only when every usable device is busy
/// for that time range is the candidate skipped as an overlap;
/// an overlap is an expected outcome of a broad rule, not a
/// failure. Fault 830 from a create is treated the same way
/// (the device refused for a conflict the pre-checks did not
/// surface, e.g. a recurring entry's later occurrence): the
/// next device is tried, and if none can take it the candidate
/// is an overlap skip, never a counted failure.
///
/// Per device the checker reuses the shared reservation-list
/// helpers (app/weekly_schedule.dart): the whole reservation
/// list is read (paging included) before any creation, and the
/// 100-reservation device cap is checked before each creation,
/// never after. A device whose list cannot be read is not used
/// for creation (its existing reservations are unknown, so
/// creating there could duplicate), but the other devices
/// still run. One candidate's failure does not stop the run:
/// a failure is recorded per programme and the run goes on.
///
/// A once-only rule is consumed when it fires: when its
/// reservation is created, or when the programme it matches is
/// already reserved on some device (the rule's intent is
/// satisfied either way). An overlap skip, a cap skip and a
/// failed creation do not consume it, so the next run retries.
/// Consumption is returned in the result; the caller persists
/// it (the checker itself writes nothing).
library;

import '../core/core.dart';
import '../ui/auto_record_policy.dart';
import 'weekly_schedule.dart';

/// One device to check: its registration (identity / display),
/// the guides already fetched for it (any bands), and its
/// schedule service.
class AutoRecordTarget {
  const AutoRecordTarget({
    required this.reg,
    required this.guides,
    required this.schedules,
  });

  final RegisteredNasne reg;
  final List<EpgGuide> guides;
  final ScheduleService schedules;
}

class AutoRecordCreated {
  const AutoRecordCreated({
    required this.host,
    required this.rule,
    required this.title,
    required this.start,
    required this.channelName,
  });

  final String host;
  final AutoRecordRule rule;
  final String? title;
  final DateTime start;
  final String channelName;
}

class AutoRecordFailure {
  const AutoRecordFailure({
    required this.host,
    required this.message,
    this.ruleName,
    this.title,
  });

  final String host;
  final String? ruleName;
  final String? title;
  final String message;
}

class AutoRecordDeviceResult {
  const AutoRecordDeviceResult({
    required this.host,
    required this.created,
    required this.capReached,
    this.error,
  });

  final String host;
  final int created;
  final bool capReached;

  /// Device-level failure (guide / reservation list), if any.
  final String? error;
}

class AutoRecordRunResult {
  const AutoRecordRunResult({
    required this.startedAt,
    required this.created,
    required this.failures,
    required this.devices,
    required this.consumedOnce,
    required this.skippedDuplicates,
    required this.skippedConflicts,
  });

  final DateTime startedAt;
  final List<AutoRecordCreated> created;
  final List<AutoRecordFailure> failures;
  final List<AutoRecordDeviceResult> devices;

  /// The full consumed-once record after this run (input plus
  /// what this run consumed). The caller persists this map.
  final Map<String, String> consumedOnce;

  /// Programmes skipped because a reservation for the same
  /// programme already existed on some device (or was created
  /// earlier in this run for an earlier rule).
  final int skippedDuplicates;

  /// Programmes skipped because every usable device already
  /// held an overlapping reservation for their time range.
  final int skippedConflicts;

  int get createdCount => created.length;
  bool get capReached => devices.any((d) => d.capReached);
  bool get hasFailures =>
      failures.isNotEmpty || devices.any((d) => d.error != null);

  /// One-line summary for a snack / the screen's result area.
  String get summary {
    final parts = <String>['$createdCount件を予約'];
    if (skippedDuplicates > 0) parts.add('重複$skippedDuplicates件をスキップ');
    if (skippedConflicts > 0) {
      parts.add('時間帯重なり$skippedConflicts件をスキップ');
    }
    if (capReached) parts.add('予約上限に到達した機体あり');
    if (failures.isNotEmpty) parts.add('失敗${failures.length}件');
    final deviceErrors = devices.where((d) => d.error != null).length;
    if (deviceErrors > 0) parts.add('取得失敗$deviceErrors台');
    return parts.join('、');
  }
}

/// Per-device state for one run. A null [existing] marks a
/// device whose reservation list could not be read; such a
/// device takes no creations.
class _TargetState {
  _TargetState(this.target, this.existing, this.error);

  final AutoRecordTarget target;
  final List<RecordSchedule>? existing;
  final String? error;
  final List<NewRecordSchedule> planned = [];
  var created = 0;
  var capReached = false;

  String get host => target.reg.host;
  bool get usable => existing != null;
  bool get atCap =>
      usable && existing!.length + planned.length >= maxRecordSchedules;
}

enum _Outcome { created, duplicate, conflict, cap, failed }

bool _overlaps(
  DateTime aStart,
  DateTime aEnd,
  DateTime bStart,
  DateTime bEnd,
) => aStart.isBefore(bEnd) && bStart.isBefore(aEnd);

/// Whether [existing] is a reservation for the same programme
/// as [candidate]: the exact-slot identity of
/// [isExactScheduleDuplicate], or the event identity
/// (broadcastingType, serviceId, eventId from the
/// desiredMatchingID) with overlapping time ranges — the same
/// two identities the guide's reserved marking uses
/// (ui/epg_reserved.dart). The overlap requirement keeps an
/// assigned manual-reservation event id that merely collides
/// with this event's id at another time from claiming the
/// programme, and the 65536 recurring-target-not-found marker
/// names no programme at all.
bool _isSameProgramme(RecordSchedule existing, NewRecordSchedule candidate) {
  if (isExactScheduleDuplicate(existing, candidate)) return true;
  if (candidate.eventId == 0 ||
      candidate.eventId == weeklyTargetNotFoundEventId) {
    return false;
  }
  final eventId = scheduleEventIdOf(existing.desiredMatchingId);
  if (eventId == null ||
      eventId == 0 ||
      eventId == weeklyTargetNotFoundEventId ||
      eventId != candidate.eventId ||
      existing.channel.broadcastingType != candidate.channel.broadcastingType ||
      existing.channel.serviceId != candidate.channel.serviceId) {
    return false;
  }
  return _overlaps(
    existing.start,
    existing.end,
    candidate.start,
    candidate.start.add(Duration(seconds: candidate.durationSeconds)),
  );
}

/// Whether [candidate]'s time range overlaps a reservation the
/// device already holds or one planned earlier in this run.
/// One tuner records one programme at a time, so the channel
/// does not matter. A recurring entry is listed only as its
/// next occurrence, so this local check cannot see its later
/// occurrences; the device's own conflict list (checked by the
/// caller) covers those.
bool _busyFor(_TargetState state, NewRecordSchedule candidate, DateTime now) {
  final start = candidate.start;
  final end = start.add(Duration(seconds: candidate.durationSeconds));
  for (final s in state.existing!) {
    // An already-ended entry (a manual-reservation zombie the
    // create path cleans up on Fault 830) holds no tuner.
    if (!s.end.isAfter(now)) continue;
    if (_overlaps(s.start, s.end, start, end)) return true;
  }
  for (final p in state.planned) {
    if (_overlaps(
      p.start,
      p.start.add(Duration(seconds: p.durationSeconds)),
      start,
      end,
    )) {
      return true;
    }
  }
  return false;
}

/// Runs one check over [targets]. [consumedOnce] is the record
/// as persisted before the run; the result carries the updated
/// record. Programmes that have already ended at [now] are
/// never matched; programmes on air now still are (the EPG
/// search's rule).
Future<AutoRecordRunResult> runAutoRecordCheck({
  required List<AutoRecordRule> rules,
  required Map<String, String> consumedOnce,
  required List<AutoRecordTarget> targets,
  required DateTime now,
  DiagLog diag = const DiagLog.none(),
}) async {
  final consumed = {...consumedOnce};
  final createdAll = <AutoRecordCreated>[];
  final failures = <AutoRecordFailure>[];
  var skippedDuplicates = 0;
  var skippedConflicts = 0;

  // Read every device's reservation list before creating
  // anything: cross-device duplicate suppression needs the
  // whole picture, and a device whose list fails is excluded
  // from creation rather than guessed about.
  final states = <_TargetState>[];
  for (final target in targets) {
    try {
      states.add(
        _TargetState(target, await listAllSchedules(target.schedules), null),
      );
    } on NasneError catch (e) {
      diag(
        DiagCategory.autoRecord,
        'list failed: host=${target.reg.host} error=$e',
      );
      states.add(_TargetState(target, null, '$e'));
    }
  }
  final usable = [
    for (final s in states)
      if (s.usable) s,
  ];

  // Merge every usable device's guide into one candidate pool:
  // the same broadcast (channel key + event id + start) seen on
  // several devices is a single candidate, taken from the
  // first device in registration order that lists it.
  final eventsByKey = <String, (Channel, EpgEvent)>{};
  for (final state in usable) {
    for (final guide in state.target.guides) {
      for (final service in guide.services) {
        for (final event in service.events) {
          if (!event.end.isAfter(now)) continue;
          eventsByKey.putIfAbsent(
            autoRecordEventKey(service.channel, event),
            () => (service.channel, event),
          );
        }
      }
    }
  }
  final events = eventsByKey.values.toList()
    ..sort((a, b) {
      final byStart = a.$2.start.compareTo(b.$2.start);
      if (byStart != 0) return byStart;
      return autoRecordEventKey(
        a.$1,
        a.$2,
      ).compareTo(autoRecordEventKey(b.$1, b.$2));
    });

  final enabledRules = [
    for (final rule in rules)
      if (rule.enabled && !consumed.containsKey(rule.id)) rule,
  ];

  // Outcome per programme already evaluated in this run, so a
  // second rule matching the same programme does not retry it:
  // a created / already-reserved programme counts as a
  // duplicate for the later rule, an overlap / cap / failure
  // is simply left as the first rule left it.
  final handled = <String, _Outcome>{};

  for (final rule in enabledRules) {
    if (consumed.containsKey(rule.id)) continue;
    for (final (channel, event) in events) {
      if (!autoRecordRuleMatches(rule, channel, event)) continue;
      final key = autoRecordEventKey(channel, event);
      final prior = handled[key];
      if (prior != null) {
        if (prior == _Outcome.created || prior == _Outcome.duplicate) {
          skippedDuplicates++;
          if (rule.onceOnly) {
            consumed[rule.id] = key;
            break;
          }
        }
        continue;
      }
      final candidate = autoRecordCandidate(rule, channel, event);

      // Already reserved on any device: suppress everywhere.
      if (usable.any(
        (s) => s.existing!.any((e) => _isSameProgramme(e, candidate)),
      )) {
        handled[key] = _Outcome.duplicate;
        skippedDuplicates++;
        diag(
          DiagCategory.autoRecord,
          'duplicate skipped: rule=${rule.id} title=${event.title ?? ''}',
        );
        if (rule.onceOnly) {
          consumed[rule.id] = key;
          diag(
            DiagCategory.autoRecord,
            'once rule consumed by existing reservation: rule=${rule.id}',
          );
          break;
        }
        continue;
      }

      // Offer the candidate to each usable device in
      // registration order until one takes it.
      var sawBusy = false;
      var sawCap = false;
      NasneError? lastError;
      String? lastErrorHost;
      var placed = false;
      for (final state in usable) {
        if (state.atCap) {
          if (!state.capReached) {
            state.capReached = true;
            diag(
              DiagCategory.autoRecord,
              'reservation cap reached: host=${state.host}',
            );
          }
          sawCap = true;
          continue;
        }
        if (_busyFor(state, candidate, now)) {
          sawBusy = true;
          continue;
        }
        try {
          final conflicts = await state.target.schedules.checkConflicts(
            candidate,
          );
          // A conflict entry that is the candidate itself is a
          // reservation for this programme the list did not
          // surface: the programme is already reserved, so no
          // other device may take it either.
          if (conflicts.any((s) => _isSameProgramme(s, candidate))) {
            handled[key] = _Outcome.duplicate;
            skippedDuplicates++;
            placed = true; // resolved without a creation
            diag(
              DiagCategory.autoRecord,
              'duplicate skipped via conflict list: host=${state.host} '
              'rule=${rule.id} title=${event.title ?? ''}',
            );
            if (rule.onceOnly) consumed[rule.id] = key;
            break;
          }
          if (conflicts.isNotEmpty) {
            // The device's own conflict list sees what the
            // local list cannot (a recurring entry's later
            // occurrence): this device is busy for the slot.
            sawBusy = true;
            continue;
          }
          await state.target.schedules.createSchedule(candidate);
        } on NasneError catch (e) {
          if (e.code == '830') {
            // Refused for a conflict the pre-checks did not
            // surface. Not a failure: try the next device.
            sawBusy = true;
            diag(
              DiagCategory.autoRecord,
              'create refused as conflict (830): host=${state.host} '
              'rule=${rule.id} title=${event.title ?? ''}',
            );
            continue;
          }
          lastError = e;
          lastErrorHost = state.host;
          diag(
            DiagCategory.autoRecord,
            'create failed: host=${state.host} rule=${rule.id} error=$e',
          );
          continue;
        }
        state.planned.add(candidate);
        state.created++;
        createdAll.add(
          AutoRecordCreated(
            host: state.host,
            rule: rule,
            title: event.title,
            start: event.start,
            channelName: channel.serviceName,
          ),
        );
        diag(
          DiagCategory.autoRecord,
          'created: host=${state.host} rule=${rule.id} '
          'title=${event.title ?? ''}',
        );
        handled[key] = _Outcome.created;
        placed = true;
        if (rule.onceOnly) consumed[rule.id] = key;
        break;
      }
      if (placed) {
        if (rule.onceOnly && consumed.containsKey(rule.id)) break;
        continue;
      }

      // No device took it. An overlap everywhere is a skip; a
      // cap everywhere is reported through the cap flag; a real
      // error on some device is a failure (once per programme,
      // however many devices were tried).
      if (lastError != null) {
        handled[key] = _Outcome.failed;
        failures.add(
          AutoRecordFailure(
            host: lastErrorHost ?? '',
            ruleName: rule.displayName,
            title: event.title,
            message: '$lastError',
          ),
        );
      } else if (sawBusy) {
        handled[key] = _Outcome.conflict;
        skippedConflicts++;
        diag(
          DiagCategory.autoRecord,
          'overlap skipped: rule=${rule.id} title=${event.title ?? ''}',
        );
      } else if (sawCap) {
        handled[key] = _Outcome.cap;
      } else {
        // No usable device at all; the device errors already
        // carry the reason.
        handled[key] = _Outcome.failed;
      }
    }
  }

  diag(
    DiagCategory.autoRecord,
    'check done: created=${createdAll.length} '
    'duplicates=$skippedDuplicates conflicts=$skippedConflicts '
    'failures=${failures.length} devices=${states.length}',
  );
  return AutoRecordRunResult(
    startedAt: now,
    created: List.unmodifiable(createdAll),
    failures: List.unmodifiable(failures),
    devices: List.unmodifiable([
      for (final s in states)
        AutoRecordDeviceResult(
          host: s.host,
          created: s.created,
          capReached: s.capReached,
          error: s.error,
        ),
    ]),
    consumedOnce: Map.unmodifiable(consumed),
    skippedDuplicates: skippedDuplicates,
    skippedConflicts: skippedConflicts,
  );
}
