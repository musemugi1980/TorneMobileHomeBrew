/// Regression tests for the manual-reservation zombie rule
/// (plan 194, measured in plan 74.7): a manual reservation
/// (eventId = 0) stays in the device's schedule list after its
/// broadcast ends, and while such an entry remains the device
/// answers X_CreateRecordSchedule with Fault 830. Deleting the
/// leftover entry makes creation pass again; EPG-linked
/// reservations disappear by themselves.
///
/// The fake below reproduces that device behaviour over the
/// real SOAP transport: creation faults 830 while the zombie is
/// listed, and succeeds once it is deleted.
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
  required String matchingId,
}) =>
    '<item id="$id">'
    '<scheduledStartDateTime>$start</scheduledStartDateTime>'
    '<scheduledDuration>$durationSeconds</scheduledDuration>'
    '<scheduledConditionID>1</scheduledConditionID>'
    '<scheduledChannelID broadcastingType="2" channelType="2">0xde00</scheduledChannelID>'
    '<desiredMatchingID type="SI_PROGRAMID">$matchingId</desiredMatchingID>'
    '<desiredQualityMode>100</desiredQualityMode>'
    '<reservationCreatorID>2000</reservationCreatorID>'
    '<priorityFlag>0</priorityFlag>'
    '<recordDestinationID>HDD</recordDestinationID>'
    '</item>';

/// A stateful fake of the device's XSRS endpoint implementing
/// the measured zombie rule.
class FakeDevice {
  FakeDevice(this.items);

  /// id -> item XML, insertion ordered.
  final Map<String, String> items;
  final List<String> deletedIds = [];
  int createCalls = 0;

  MockClient get client => MockClient((request) async {
    final body = request.body;
    if (body.contains('<u:X_CreateRecordSchedule ')) {
      createCalls++;
      // The measured rule (plan 74.7): while an expired manual
      // entry remains listed, creation faults 830.
      final zombiePresent = items.keys.any(
        (id) => id == zombieId,
      );
      if (zombiePresent) {
        return http.Response(_fault('830'), 500);
      }
      return http.Response(
        _ok(
          'X_CreateRecordSchedule',
          '<RecordScheduleID>0x10000000000000000099</RecordScheduleID>',
        ),
        200,
      );
    }
    if (body.contains('<u:X_GetRecordScheduleList ')) {
      final doc =
          '<?xml version="1.0"?><xsrs xmlns="urn:schemas-xsrs-org:metadata-1-0/x_srs/">'
          '${items.values.join()}'
          '</xsrs>';
      return http.Response(
        _ok(
          'X_GetRecordScheduleList',
          '<Result>${_escape(doc)}</Result>'
          '<NumberReturned>${items.length}</NumberReturned>'
          '<TotalMatches>${items.length}</TotalMatches>',
        ),
        200,
      );
    }
    if (body.contains('<u:X_DeleteRecordSchedule ')) {
      final match = RegExp(
        r'<RecordScheduleID>([^<]+)</RecordScheduleID>',
      ).firstMatch(body);
      final id = match?.group(1) ?? '';
      deletedIds.add(id);
      items.remove(id);
      return http.Response(_ok('X_DeleteRecordSchedule'), 200);
    }
    return http.Response('no route', 500);
  });

  SoapScheduleService get service => SoapScheduleService(
    soap: SoapTransport(client: client),
    controlUrl: _controlUrl,
  );
}

const zombieId = '10000000000000000004';
const futureManualId = '10000000000000000005';
const expiredEpgId = '10000000000000000006';

Map<String, String> deviceItems() => {
  // Expired manual reservation: the zombie (plan 74.7 fixture
  // shape; start + 300 s ended long before "now" in the tests).
  zombieId: _itemXml(
    id: zombieId,
    start: '2026-11-18T04:00:00+0900',
    durationSeconds: 300,
    matchingId: '0x7880,0x7880,0xDE00,0x0000',
  ),
  // A manual reservation still in the future: not a zombie.
  futureManualId: _itemXml(
    id: futureManualId,
    start: '2999-01-01T04:00:00+0900',
    durationSeconds: 300,
    matchingId: '0x7880,0x7880,0xDE00,0x0000',
  ),
  // An expired EPG-linked reservation (eventId != 0): the
  // device removes these itself; cleanup must not touch it.
  expiredEpgId: _itemXml(
    id: expiredEpgId,
    start: '2026-11-18T05:00:00+0900',
    durationSeconds: 300,
    matchingId: '0x7880,0x7880,0xDE00,0x1234',
  ),
};

NewRecordSchedule candidate() => NewRecordSchedule(
  start: DateTime.parse('2999-01-02T04:00:00+09:00'),
  durationSeconds: 300,
  channel: const ScheduleChannel(
    broadcastingType: 2,
    channelType: 2,
    serviceId: 56832,
  ),
  networkId: 30848,
);

void main() {
  group('create blocked by a manual-reservation zombie (Fault 830)', () {
    test('create deletes only the zombie and retries to success', () async {
      final device = FakeDevice(deviceItems());
      final id = await device.service.createSchedule(candidate());
      expect(id, '10000000000000000099');
      expect(device.createCalls, 2, reason: 'one fault + one retry');
      expect(device.deletedIds, [zombieId]);
      expect(device.items.keys, containsAll([futureManualId, expiredEpgId]));
    });

    test('830 with no zombie present propagates and deletes nothing',
        () async {
      final items = deviceItems()..remove(zombieId);
      // The device still faults 830 for an unrelated reason.
      final client = MockClient((request) async {
        final body = request.body;
        if (body.contains('<u:X_CreateRecordSchedule ')) {
          return http.Response(_fault('830'), 500);
        }
        if (body.contains('<u:X_GetRecordScheduleList ')) {
          final doc =
              '<?xml version="1.0"?><xsrs xmlns="urn:schemas-xsrs-org:metadata-1-0/x_srs/">'
              '${items.values.join()}'
              '</xsrs>';
          return http.Response(
            _ok(
              'X_GetRecordScheduleList',
              '<Result>${_escape(doc)}</Result>'
              '<NumberReturned>${items.length}</NumberReturned>'
              '<TotalMatches>${items.length}</TotalMatches>',
            ),
            200,
          );
        }
        return http.Response('no route', 500);
      });
      final service = SoapScheduleService(
        soap: SoapTransport(client: client),
        controlUrl: _controlUrl,
      );
      await expectLater(
        service.createSchedule(candidate()),
        throwsA(
          isA<NasneError>().having((e) => e.code, 'code', '830'),
        ),
      );
      expect(items.keys, containsAll([futureManualId, expiredEpgId]));
    });

    test('a non-830 fault is never retried', () async {
      var createCalls = 0;
      final client = MockClient((request) async {
        if (request.body.contains('<u:X_CreateRecordSchedule ')) {
          createCalls++;
          return http.Response(_fault('402'), 500);
        }
        if (request.body.contains('<u:X_GetRecordScheduleList ')) {
          // A manual create reads the list first to assign
          // its unique event id (plan 197); the device holds
          // nothing here.
          const doc =
              '<?xml version="1.0"?><xsrs xmlns="urn:schemas-xsrs-org:metadata-1-0/x_srs/">'
              '</xsrs>';
          return http.Response(
            _ok(
              'X_GetRecordScheduleList',
              '<Result>${_escape(doc)}</Result>'
              '<NumberReturned>0</NumberReturned>'
              '<TotalMatches>0</TotalMatches>',
            ),
            200,
          );
        }
        return http.Response('no route', 500);
      });
      final service = SoapScheduleService(
        soap: SoapTransport(client: client),
        controlUrl: _controlUrl,
      );
      await expectLater(
        service.createSchedule(candidate()),
        throwsA(isA<NasneError>().having((e) => e.code, 'code', '402')),
      );
      expect(createCalls, 1);
    });
  });

  group('expiredManualScheduleIds', () {
    RecordSchedule entry({
      required String id,
      required DateTime start,
      int durationSeconds = 300,
      required String matchingId,
      String conditionId = '1',
    }) => RecordSchedule(
      id: id,
      start: start,
      durationSeconds: durationSeconds,
      conditionId: conditionId,
      channel: const ScheduleChannel(
        broadcastingType: 2,
        channelType: 2,
        serviceId: 56832,
      ),
      desiredQualityMode: 100,
      desiredMatchingId: matchingId,
      reservationCreatorId: '2000',
      priorityFlag: 0,
      recordDestinationId: 'HDD',
    );

    final now = DateTime.parse('2026-12-09T12:00:00+09:00');
    const manual = '0x7880,0x7880,0xDE00,0x0000';
    const epg = '0x7880,0x7880,0xDE00,0x1234';

    test('only ended manual reservations are zombies', () {
      final ids = expiredManualScheduleIds([
        entry(
          id: 'ended-manual',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: manual,
        ),
        entry(
          id: 'airing-manual',
          start: now.subtract(const Duration(minutes: 2)),
          matchingId: manual,
        ),
        entry(
          id: 'future-manual',
          start: now.add(const Duration(hours: 1)),
          matchingId: manual,
        ),
        entry(
          id: 'ended-epg',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: epg,
        ),
        entry(id: 'no-matching-id', start: now.subtract(const Duration(hours: 2)), matchingId: ''),
      ], now);
      expect(ids, ['ended-manual']);
    });

    test('an entry ending exactly now counts as ended', () {
      final ids = expiredManualScheduleIds([
        entry(
          id: 'just-ended',
          start: now.subtract(const Duration(seconds: 300)),
          matchingId: manual,
        ),
      ], now);
      expect(ids, ['just-ended']);
    });

    test('ended recurring and unknown-condition entries are never '
        'zombies (plan 203)', () {
      // A recurring entry is rolled forward by the device and
      // an unmeasured condition id may be a series in
      // disguise; automatic cleanup must not delete either,
      // even when the listed instance looks ended and manual.
      final ids = expiredManualScheduleIds([
        entry(
          id: 'ended-weekly-manual',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: manual,
          conditionId: 'w4',
        ),
        entry(
          id: 'ended-daily-manual',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: manual,
          conditionId: 'd',
        ),
        entry(
          id: 'ended-unknown-manual',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: manual,
          conditionId: 'x9',
        ),
        entry(
          id: 'ended-oneoff-manual',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: manual,
        ),
      ], now);
      expect(ids, ['ended-oneoff-manual']);
    });

    test('the 830 retry never removes a recurring or '
        'unknown-condition key holder (plan 203)', () {
      final candidate = NewRecordSchedule(
        start: now.add(const Duration(hours: 1)),
        durationSeconds: 300,
        channel: const ScheduleChannel(
          broadcastingType: 2,
          channelType: 2,
          serviceId: 56832,
        ),
        networkId: 0x7880,
        eventId: 0x1234,
      );
      final ids = expiredBlockingScheduleIds([
        entry(
          id: 'ended-weekly-key',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: epg,
          conditionId: 'w4',
        ),
        entry(
          id: 'ended-unknown-key',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: epg,
          conditionId: 'x9',
        ),
        entry(
          id: 'ended-oneoff-key',
          start: now.subtract(const Duration(hours: 2)),
          matchingId: epg,
        ),
      ], candidate, now);
      expect(ids, ['ended-oneoff-key']);
    });
  });
}
