/// The PIXELA reservation service (design section 10):
/// `X_ScheduledRecording` over plain SOAP — no pairing, the
/// atDRM session is not involved. Only the actions the
/// firmware implements are used (browse / create / delete);
/// enable, disable and conflicts answer `Invalid Action`
/// on the real tuner and are not called.
library;

import '../atdrm/record_schedule.dart';
import '../errors.dart';
import '../models/device.dart';
import '../models/pixela_schedule.dart';
import '../transport/soap_transport.dart';

/// One SOAP call against the service. The seam for tests;
/// the default goes through [SoapTransport].
typedef PixelaScheduleSoapCall = Future<SoapResponse> Function(
  String action,
  Map<String, String> args,
);

class PixelaScheduleService {
  PixelaScheduleService({
    required this.registration,
    SoapTransport? soap,
    this.soapCall,
  }) : _soap = soap ?? SoapTransport();

  final RegisteredPixela registration;
  final SoapTransport _soap;

  /// The SOAP seam (tests); null uses [_soap].
  final PixelaScheduleSoapCall? soapCall;

  static const String serviceType =
      'urn:schemas-pixela.jp:service:X_ScheduledRecording:1';

  Uri get controlUrl => Uri.parse(
      'http://${registration.host}:49152/upnp/control/X_ScheduledRecording');

  Future<SoapResponse> _call(String action, Map<String, String> args) {
    if (soapCall != null) return soapCall!(action, args);
    return _soap.call(
      controlUrl: controlUrl,
      serviceType: serviceType,
      action: action,
      args: args,
    );
  }

  /// Every reservation on the tuner, in start order. Pages
  /// through `X_BrowseRecordSchedules` until TotalMatches
  /// is collected.
  Future<List<PixelaRecordSchedule>> listSchedules() async {
    final all = <PixelaRecordSchedule>[];
    var start = 0;
    while (true) {
      final resp = await _call('X_BrowseRecordSchedules', {
        'Filter': '*',
        'StartingIndex': '$start',
        'RequestedCount': '100',
        'SortCriteria': '',
      });
      final result = resp.values['Result'];
      if (result == null) {
        throw NasneError.parse('pixela:schedules',
            cause: 'browse response has no Result');
      }
      final page = parsePixelaScheduleResult(result);
      all.addAll(page);
      final total = int.tryParse(resp.values['TotalMatches'] ?? '') ?? all.length;
      start += page.length;
      if (page.isEmpty || start >= total) break;
    }
    all.sort((a, b) => a.start.compareTo(b.start));
    return all;
  }

  /// Creates an event-based reservation (terrestrial) and
  /// returns it as the device stored it (the create Result
  /// echoes the item).
  Future<PixelaRecordSchedule> createEventSchedule({
    required String title,
    required int eventId,
    required int networkId,
    required int transportStreamId,
    required int serviceId,
    required DateTime start,
    required int durationSeconds,
  }) async {
    final elements = buildPixelaScheduleElements(
      title: title,
      eventId: eventId,
      networkId: networkId,
      transportStreamId: transportStreamId,
      serviceId: serviceId,
      objectType: 'tb',
      start: start,
      durationSeconds: durationSeconds,
    );
    final resp = await _call('X_CreateRecordSchedule', {
      'Elements': elements,
    });
    final result = resp.values['Result'];
    if (result != null && result.isNotEmpty) {
      final items = parsePixelaScheduleResult(result);
      if (items.isNotEmpty) return items.first;
    }
    // No echo to parse: fall back to what was sent plus the
    // assigned id.
    return PixelaRecordSchedule(
      id: resp.values['RecordScheduleID'] ?? '',
      title: title,
      label: '',
      scheduleClass: 'epg',
      desiredPriority: 'default',
      desiredRecordQuality: 'AVC-HI-RES',
      eventId: eventId,
      networkId: networkId,
      transportStreamId: transportStreamId,
      serviceId: serviceId,
      objectType: 'tb',
      start: start,
      durationSeconds: durationSeconds,
      totalDesiredRecordCount: 1,
      timeMigration: 1,
      scheduleState: '',
      currentRecordCount: 0,
      failRecordCount: 0,
      failRecordState: '',
      repeatDayOfTheWeek: 1,
    );
  }

  /// Deletes the reservation with the device id ([PixelaRecordSchedule.id]).
  Future<void> deleteSchedule(String id) async {
    await _call('X_DeleteRecordSchedule', {'RecordScheduleID': id});
  }
}
