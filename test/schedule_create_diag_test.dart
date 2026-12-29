/// Diagnostic-log tests for reservation creation failures
/// (plan 195, adopted into the service in plan 197): the
/// user-facing message for a SOAP fault is generic
/// ("操作に失敗しました。"), so the reservation diag category
/// must carry the fault code, the candidate's (service,
/// eventId) key, and — on Fault 830 — the listed reservations
/// in the same terms, or a real-device report cannot identify
/// the blocking entry. The candidate summaries name the
/// candidate as sent: a manual candidate appears with the
/// unique event id plan 197 assigned it.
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

SoapScheduleService _service({
  required String createFault,
  required List<String> items,
  required List<String> log,
}) {
  final client = MockClient((request) async {
    final body = request.body;
    if (body.contains('<u:X_CreateRecordSchedule ')) {
      return http.Response(_fault(createFault), 500);
    }
    if (body.contains('<u:X_GetRecordScheduleList ')) {
      final doc =
          '<?xml version="1.0"?><xsrs xmlns="urn:schemas-xsrs-org:metadata-1-0/x_srs/">'
          '${items.join()}'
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
      return http.Response(_ok('X_DeleteRecordSchedule'), 200);
    }
    return http.Response('no route', 500);
  });
  return SoapScheduleService(
    soap: SoapTransport(client: client),
    controlUrl: _controlUrl,
    diagLog: DiagLog((_, message) => log.add(message), (_) => true),
  );
}

NewRecordSchedule _candidate({int eventId = 0}) => NewRecordSchedule(
      start: DateTime.parse('2999-01-02T04:00:00+09:00'),
      durationSeconds: 1800,
      channel: const ScheduleChannel(
        broadcastingType: 2,
        channelType: 2,
        serviceId: 56832,
      ),
      networkId: 30848,
      eventId: eventId,
    );

void main() {
  group('create failure diagnostics (plan 195)', () {
    test('a non-830 fault is logged with its code and the candidate key',
        () async {
      final log = <String>[];
      final service = _service(createFault: '402', items: [], log: log);
      await expectLater(
        service.createSchedule(_candidate()),
        throwsA(
          isA<NasneError>()
              .having((e) => e.code, 'code', '402'),
        ),
      );
      // The manual candidate is logged as sent, with the
      // unique event id plan 197 assigned it (never 0).
      expect(
        log,
        contains(
          allOf(
            contains('create failed'),
            contains('code=402'),
            contains('service=0xde00'),
            contains('eventId=0x'),
            isNot(contains('eventId=0x0 ')),
          ),
        ),
      );
      expect(
        log,
        contains(contains('assigned eventId')),
        reason: 'the assignment itself is logged',
      );
    });

    test('an 830 fault logs every listed entry with its relation to the '
        'candidate', () async {
      final log = <String>[];
      final service = _service(
        createFault: '830',
        items: [
          // A live reservation sharing the candidate's
          // (service, eventId) key: the plan 195 (a) suspect.
          _itemXml(
            id: '10000000000000000005',
            start: '2999-01-01T04:00:00+0900',
            durationSeconds: 1800,
            matchingId: '0x7880,0x7880,0xDE00,0x2222',
          ),
          // An unrelated future EPG-linked reservation.
          _itemXml(
            id: '10000000000000000006',
            start: '2999-01-03T04:00:00+0900',
            durationSeconds: 1800,
            matchingId: '0x7880,0x7880,0xDE00,0x1234',
          ),
        ],
        log: log,
      );
      await expectLater(
        service.createSchedule(_candidate(eventId: 0x2222)),
        throwsA(isA<NasneError>().having((e) => e.code, 'code', '830')),
      );
      final listed = log.where((l) => l.contains('listed:')).toList();
      expect(listed, hasLength(2));
      expect(
        listed.first,
        allOf(
          contains('id=10000000000000000005'),
          contains('sameKey=true'),
          contains('expiredManual=false'),
        ),
      );
      expect(
        listed.last,
        allOf(
          contains('id=10000000000000000006'),
          contains('sameKey=false'),
          contains('eventId=0x1234'),
        ),
      );
    });
  });
}
