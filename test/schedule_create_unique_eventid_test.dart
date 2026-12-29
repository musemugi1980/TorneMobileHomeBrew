/// Regression tests for plan 197, built on the device rules
/// measured in plan 196:
///
///  * the device keys duplicate detection on (serviceId,
///    eventId): a second create with the same key faults 830
///    even at a non-overlapping time. Manual reservations all
///    carried eventId 0, so a second manual reservation on
///    one channel always faulted (feedback (a));
///  * an overlapping create faults 830 too, unless it carries
///    priorityFlag 1 (feedback (b));
///  * a non-existent unique eventId in manual form is
///    accepted with start / duration / title kept as sent.
///
/// The fake below implements exactly those rules over the
/// real SOAP transport and records what was sent, so the
/// tests assert the fixed behaviour: manual candidates go
/// out with an assigned unique event id, an ended reservation
/// holding the candidate's key is removed before a retry,
/// and a priorityFlag 1 candidate passes an overlap.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

const _serviceType = 'urn:schemas-xsrs-org:service:X_ScheduledRecording:2';
final _controlUrl = Uri.parse('http://192.0.2.1:64230/XSRS');

String _fault(String code) =>
    '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
    's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><s:Fault>'
    '<faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail>'
    '<UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
    '<errorCode>$code</errorCode><errorDescription>Action Failed</errorDescription>'
    '</UPnPError></detail></s:Fault></s:Body></s:Envelope>';

String _ok(String action, [String inner = '']) =>
    '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
    '<s:Body><u:${action}Response xmlns:u="$_serviceType">$inner'
    '</u:${action}Response></s:Body></s:Envelope>';

String _escape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _itemXml({
  required String id,
  required String start,
  required int durationSeconds,
  required int serviceId,
  required int eventId,
}) {
  String hex(int v) => '0x${v.toRadixString(16).padLeft(4, '0')}';
  return '<item id="$id">'
      '<scheduledStartDateTime>$start</scheduledStartDateTime>'
      '<scheduledDuration>$durationSeconds</scheduledDuration>'
      '<scheduledConditionID>1</scheduledConditionID>'
      '<scheduledChannelID broadcastingType="2" channelType="2">${hex(serviceId)}</scheduledChannelID>'
      '<desiredMatchingID type="SI_PROGRAMID">0x7880,0x7880,${hex(serviceId)},${hex(eventId)}</desiredMatchingID>'
      '<desiredQualityMode>100</desiredQualityMode>'
      '<reservationCreatorID>2000</reservationCreatorID>'
      '<priorityFlag>0</priorityFlag>'
      '<recordDestinationID>HDD</recordDestinationID>'
      '</item>';
}

class _Entry {
  _Entry({
    required this.id,
    required this.serviceId,
    required this.eventId,
    required this.start,
    required this.durationSeconds,
  });

  final String id;
  final int serviceId;
  final int eventId;
  final DateTime start;
  final int durationSeconds;

  DateTime get end => start.add(Duration(seconds: durationSeconds));

  String get xml => _itemXml(
        id: id,
        start: _deviceTime(start),
        durationSeconds: durationSeconds,
        serviceId: serviceId,
        eventId: eventId,
      );
}

/// The device's datetime form in list items (`+0900`, no colon).
String _deviceTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)}T'
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}+0900';
}

class _SentCreate {
  _SentCreate(this.serviceId, this.eventId, this.priorityFlag);
  final int serviceId;
  final int eventId;
  final int priorityFlag;
}

/// A fake device implementing the plan 196 rules: same
/// (serviceId, eventId) key → 830; overlap without
/// priorityFlag 1 → 830; anything else is created and joins
/// the list (as the device would list it afterwards).
class _FakeDevice {
  _FakeDevice(List<_Entry> initial) : entries = [...initial];

  final List<_Entry> entries;
  final List<String> deletedIds = [];
  final List<_SentCreate> sentCreates = [];
  int _nextId = 900;

  MockClient get client => MockClient((request) async {
        final rawBody = request.body;
        // The xsrs document rides inside the SOAP Elements
        // argument XML-escaped; decode a copy for the field
        // regexes below.
        final body = rawBody
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll('&quot;', '"')
            .replaceAll('&amp;', '&');
        if (rawBody.contains('<u:X_CreateRecordSchedule ')) {
          String field(String name) => RegExp('<$name>([^<]+)</$name>')
              .firstMatch(body)!
              .group(1)!;
          final serviceHex = RegExp(
            r'<scheduledChannelID[^>]*>(0x[0-9a-fA-F]+)</scheduledChannelID>',
          ).firstMatch(body)!.group(1)!;
          final serviceId = int.parse(serviceHex.substring(2), radix: 16);
          final matching = RegExp(
            r'<desiredMatchingID[^>]*>,,0x[0-9a-fA-F]+,0x([0-9a-fA-F]+)</desiredMatchingID>',
          ).firstMatch(body)!.group(1)!;
          final eventId = int.parse(matching, radix: 16);
          final priorityFlag = int.parse(field('priorityFlag'));
          final start = DateTime.parse(field('scheduledStartDateTime'));
          final durationSeconds = int.parse(field('scheduledDuration'));
          final end = start.add(Duration(seconds: durationSeconds));
          sentCreates.add(_SentCreate(serviceId, eventId, priorityFlag));
          final sameKey = entries.any(
            (e) => e.serviceId == serviceId && e.eventId == eventId,
          );
          final overlaps = entries.any(
            (e) => start.isBefore(e.end) && e.start.isBefore(end),
          );
          if (sameKey || (overlaps && priorityFlag != 1)) {
            return http.Response(_fault('830'), 500);
          }
          final id = '${_nextId++}';
          entries.add(_Entry(
            id: id,
            serviceId: serviceId,
            eventId: eventId,
            start: start,
            durationSeconds: durationSeconds,
          ));
          return http.Response(
            _ok('X_CreateRecordSchedule',
                '<RecordScheduleID>0x$id</RecordScheduleID>'),
            200,
          );
        }
        if (rawBody.contains('<u:X_GetRecordScheduleList ')) {
          final doc =
              '<?xml version="1.0"?><xsrs xmlns="urn:schemas-xsrs-org:metadata-1-0/x_srs/">'
              '${entries.map((e) => e.xml).join()}'
              '</xsrs>';
          return http.Response(
            _ok(
              'X_GetRecordScheduleList',
              '<Result>${_escape(doc)}</Result>'
              '<NumberReturned>${entries.length}</NumberReturned>'
              '<TotalMatches>${entries.length}</TotalMatches>',
            ),
            200,
          );
        }
        if (rawBody.contains('<u:X_DeleteRecordSchedule ')) {
          final id = RegExp(r'<RecordScheduleID>([^<]+)</RecordScheduleID>')
                  .firstMatch(rawBody)
                  ?.group(1) ??
              '';
          deletedIds.add(id);
          entries.removeWhere((e) => e.id == id);
          return http.Response(_ok('X_DeleteRecordSchedule'), 200);
        }
        return http.Response('no route', 500);
      });

  SoapScheduleService get service => SoapScheduleService(
        soap: SoapTransport(client: client),
        controlUrl: _controlUrl,
      );
}

NewRecordSchedule _candidate({
  required String start,
  int serviceId = 0xDE00,
  int eventId = 0,
  int durationSeconds = 1800,
  int priorityFlag = 0,
}) =>
    NewRecordSchedule(
      start: DateTime.parse(start),
      durationSeconds: durationSeconds,
      channel: ScheduleChannel(
        broadcastingType: 2,
        channelType: 2,
        serviceId: serviceId,
      ),
      networkId: 0x7880,
      eventId: eventId,
      priorityFlag: priorityFlag,
    );

_Entry _existing({
  required String id,
  required String start,
  int serviceId = 0xDE00,
  int eventId = 0,
  int durationSeconds = 1800,
}) =>
    _Entry(
      id: id,
      serviceId: serviceId,
      eventId: eventId,
      start: DateTime.parse(start),
      durationSeconds: durationSeconds,
    );

void main() {
  group('(a) manual reservations on one service (plan 196 key rule)', () {
    test('a second manual reservation on the same channel at a different '
        'time succeeds, sent with a unique non-zero event id', () async {
      final device = _FakeDevice([
        _existing(id: '11', start: '2999-01-01T04:00:00+09:00'),
      ]);
      final id = await device.service.createSchedule(
        _candidate(start: '2999-01-02T04:00:00+09:00'),
      );
      expect(id, isNotEmpty);
      expect(device.sentCreates, hasLength(1));
      expect(device.sentCreates.single.serviceId, 0xDE00);
      expect(device.sentCreates.single.eventId, isNot(0));
      // The live future reservation is never deleted to get
      // there: deleting it would lose a valid reservation.
      expect(device.deletedIds, isEmpty);
      expect(device.entries, hasLength(2));
    });

    test('two manual reservations created in sequence on one service '
        'receive different event ids', () async {
      final device = _FakeDevice(const []);
      await device.service.createSchedule(
        _candidate(start: '2999-01-01T04:00:00+09:00'),
      );
      await device.service.createSchedule(
        _candidate(start: '2999-01-02T04:00:00+09:00'),
      );
      final sent = device.sentCreates.map((c) => c.eventId).toList();
      expect(sent, hasLength(2));
      expect(sent.toSet(), hasLength(2), reason: 'assigned ids differ');
      expect(sent, isNot(contains(0)));
    });

    test('a manual reservation coexists with an EPG reservation on the '
        'same service', () async {
      final device = _FakeDevice([
        _existing(
          id: '12',
          start: '2999-01-01T04:00:00+09:00',
          eventId: 0x1234,
        ),
      ]);
      await device.service.createSchedule(
        _candidate(start: '2999-01-02T04:00:00+09:00'),
      );
      expect(device.entries, hasLength(2));
      expect(device.deletedIds, isEmpty);
    });
  });

  group('uniqueManualEventId', () {
    RecordSchedule listed({required int serviceId, required int eventId}) =>
        RecordSchedule(
          id: 'x',
          start: DateTime.parse('2999-01-01T00:00:00+09:00'),
          durationSeconds: 60,
          conditionId: '1',
          channel: ScheduleChannel(
            broadcastingType: 2,
            channelType: 2,
            serviceId: serviceId,
          ),
          desiredQualityMode: 100,
          desiredMatchingId:
              '0x7880,0x7880,0x${serviceId.toRadixString(16)},0x${eventId.toRadixString(16)}',
          reservationCreatorId: '2000',
          priorityFlag: 0,
          recordDestinationId: 'HDD',
        );

    test('skips ids used on the same service and ignores other services',
        () {
      // The candidate starts at the epoch: raw seed 0, folded
      // to 1. Whatever the seed, listed entries holding it (or
      // the next values) on the same service must be skipped.
      final candidate = _candidate(start: '1970-01-01T09:00:00+09:00');
      final seed = uniqueManualEventId(candidate, const []);
      expect(seed, 1);
      final value = uniqueManualEventId(candidate, [
        listed(serviceId: 0xDE00, eventId: seed),
        listed(serviceId: 0xDE00, eventId: seed + 1),
        listed(serviceId: 0xDE01, eventId: seed + 2),
      ]);
      expect(value, seed + 2,
          reason: 'same-service ids are skipped, the other '
              'service\'s id does not block seed + 2');
      expect(value, isNot(0));
    });

    test('never returns 0 and wraps at 0xFFFF', () {
      // Epoch second 0xFFFE → probe start 0xFFFE (seconds are
      // taken modulo 0xFFFF, so the start folds into
      // 1..0xFFFE). Probing steps up through 0xFFFF and then
      // wraps to 1.
      final start =
          DateTime.fromMillisecondsSinceEpoch(0xFFFE * 1000, isUtc: true);
      final candidate = NewRecordSchedule(
        start: start,
        durationSeconds: 60,
        channel: const ScheduleChannel(
          broadcastingType: 2,
          channelType: 2,
          serviceId: 0xDE00,
        ),
        networkId: 0x7880,
      );
      expect(uniqueManualEventId(candidate, const []), 0xFFFE);
      expect(
        uniqueManualEventId(candidate, [
          listed(serviceId: 0xDE00, eventId: 0xFFFE),
        ]),
        0xFFFF,
      );
      expect(
        uniqueManualEventId(candidate, [
          listed(serviceId: 0xDE00, eventId: 0xFFFE),
          listed(serviceId: 0xDE00, eventId: 0xFFFF),
        ]),
        1,
      );
      // Epoch second 0 → the raw seed is 0, folded to 1.
      final epoch = NewRecordSchedule(
        start: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        durationSeconds: 60,
        channel: const ScheduleChannel(
          broadcastingType: 2,
          channelType: 2,
          serviceId: 0xDE00,
        ),
        networkId: 0x7880,
      );
      expect(uniqueManualEventId(epoch, const []), 1);
    });
  });

  group('(b) overlapping creates and priorityFlag (plan 196)', () {
    test('an overlapping create with priorityFlag 1 succeeds', () async {
      final device = _FakeDevice([
        _existing(
          id: '13',
          start: '2999-01-01T04:00:00+09:00',
          serviceId: 0xDE01,
          eventId: 0x1111,
          durationSeconds: 3600,
        ),
      ]);
      final id = await device.service.createSchedule(
        _candidate(
          start: '2999-01-01T04:30:00+09:00',
          serviceId: 0xDE01,
          eventId: 0x2222,
          priorityFlag: 1,
        ),
      );
      expect(id, isNotEmpty);
      expect(device.sentCreates.single.priorityFlag, 1);
      expect(device.deletedIds, isEmpty);
    });

    test('the same overlapping create without priorityFlag faults 830',
        () async {
      final device = _FakeDevice([
        _existing(
          id: '13',
          start: '2999-01-01T04:00:00+09:00',
          serviceId: 0xDE01,
          eventId: 0x1111,
          durationSeconds: 3600,
        ),
      ]);
      await expectLater(
        device.service.createSchedule(
          _candidate(
            start: '2999-01-01T04:30:00+09:00',
            serviceId: 0xDE01,
            eventId: 0x2222,
          ),
        ),
        throwsA(isA<NasneError>().having((e) => e.code, 'code', '830')),
      );
      expect(device.deletedIds, isEmpty);
    });
  });

  group('ended reservations holding the candidate key (plan 197)', () {
    test('an ended reservation with the candidate\'s key is removed and '
        'the create retried; other ended reservations stay', () async {
      final device = _FakeDevice([
        // Ended, holding the candidate's (service, eventId)
        // key: the blocker.
        _existing(
          id: '21',
          start: '2020-01-01T04:00:00+09:00',
          eventId: 0x1234,
        ),
        // Ended, different key, not manual-form: not ours to
        // remove.
        _existing(
          id: '22',
          start: '2020-01-01T05:00:00+09:00',
          eventId: 0x9999,
        ),
        // Live, different key.
        _existing(id: '23', start: '2999-01-01T04:00:00+09:00'),
      ]);
      final id = await device.service.createSchedule(
        _candidate(start: '2999-01-02T04:00:00+09:00', eventId: 0x1234),
      );
      expect(id, isNotEmpty);
      expect(device.deletedIds, ['21']);
      expect(
        device.entries.map((e) => e.id),
        containsAll(['22', '23']),
      );
    });

    test('a live reservation holding the candidate\'s key is never '
        'deleted; the 830 propagates', () async {
      final device = _FakeDevice([
        _existing(
          id: '24',
          start: '2999-01-01T04:00:00+09:00',
          eventId: 0x1234,
        ),
      ]);
      await expectLater(
        device.service.createSchedule(
          _candidate(start: '2999-01-02T04:00:00+09:00', eventId: 0x1234),
        ),
        throwsA(isA<NasneError>().having((e) => e.code, 'code', '830')),
      );
      expect(device.deletedIds, isEmpty);
      expect(device.entries, hasLength(1));
    });
  });
}
