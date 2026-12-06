import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

/// The PIXELA reservation codec and service against the
/// measurements on the real tuner (design section 10.1):
/// the browsed `<scheduleList>` (the user's real
/// reservation 0x00000001 plus the dummy created for the
/// measurement, 0x00000002) and the `<srs>` create echo.
void main() {
  group('parsePixelaScheduleResult', () {
    test('parses the measured browse result', () {
      final items = parsePixelaScheduleResult(_browseResult);
      expect(items.length, 2);
      final first = items[0];
      expect(first.id, '0x00000001');
      expect(first.title, '明日は有吉ゼミ');
      expect(first.scheduleClass, 'epg');
      expect(first.desiredRecordQuality, 'AVC-HI-RES');
      expect(first.eventId, 0x2d82);
      expect(first.networkId, 0x7fe2);
      expect(first.transportStreamId, 0x7fe2);
      expect(first.serviceId, 0x0410);
      expect(first.objectType, 'tb');
      // JST wall 2026-12-06 21:54 -> the same instant.
      expect(first.start, DateTime.utc(2026, 12, 6, 12, 54));
      expect(first.durationSeconds, 360);
      expect(first.scheduleState, 'idle');
      expect(first.repeatDayOfTheWeek, 1);
      final second = items[1];
      expect(second.id, '0x00000002');
      expect(second.title, 'ザ！鉄腕！ＤＡＳＨ！！');
      expect(second.eventId, 0x2d7e);
      expect(second.start, DateTime.utc(2026, 12, 6, 10, 0));
      expect(second.durationSeconds, 3480);
      expect(second.end, DateTime.utc(2026, 12, 6, 10, 58));
      expect(
        second.matchesEvent(
          networkId: 0x7fe2,
          transportStreamId: 0x7fe2,
          serviceId: 0x0410,
          eventId: 0x2d7e,
          start: DateTime.utc(2026, 12, 6, 10, 0),
        ),
        isTrue,
      );
      expect(
        second.matchesEvent(
          networkId: 0x7fe2,
          transportStreamId: 0x7fe2,
          serviceId: 0x0410,
          eventId: 0x2d82,
          start: DateTime.utc(2026, 12, 6, 10, 0),
        ),
        isFalse,
      );
    });

    test('parses the measured create echo (<srs> root)', () {
      final items = parsePixelaScheduleResult(_createResult);
      expect(items.length, 1);
      expect(items[0].id, '0x00000002');
      expect(items[0].title, 'ザ！鉄腕！ＤＡＳＨ！！');
      expect(items[0].start, DateTime.utc(2026, 12, 6, 10, 0));
    });
  });

  group('buildPixelaScheduleElements', () {
    test('matches the Elements the device accepted', () {
      final elements = buildPixelaScheduleElements(
        title: 'ザ！鉄腕！ＤＡＳＨ！！',
        eventId: 0x2d7e,
        networkId: 0x7fe2,
        transportStreamId: 0x7fe2,
        serviceId: 0x0410,
        objectType: 'tb',
        start: DateTime.utc(2026, 12, 6, 10, 0),
        durationSeconds: 3480,
      );
      expect(elements, _dummyElements);
    });
  });

  group('PixelaScheduleService with a fake SOAP seam', () {
    test('listSchedules pages until TotalMatches', () async {
      final calls = <(String, Map<String, String>)>[];
      final service = _service((action, args) async {
        calls.add((action, args));
        if (calls.length == 1) {
          return SoapResponse({
            'Result': _browseResultPage1,
            'NumberReturned': '1',
            'TotalMatches': '2',
            'UpdateID': '4',
          });
        }
        return SoapResponse({
          'Result': _browseResultPage2,
          'NumberReturned': '1',
          'TotalMatches': '2',
          'UpdateID': '4',
        });
      });
      final items = await service.listSchedules();
      expect(items.map((i) => i.id), ['0x00000002', '0x00000001']);
      expect(calls.length, 2);
      expect(calls[0].$1, 'X_BrowseRecordSchedules');
      expect(calls[0].$2['StartingIndex'], '0');
      expect(calls[0].$2['RequestedCount'], '100');
      expect(calls[1].$2['StartingIndex'], '1');
    });

    test('createEventSchedule sends the measured Elements', () async {
      String? sentElements;
      final service = _service((action, args) async {
        expect(action, 'X_CreateRecordSchedule');
        sentElements = args['Elements'];
        return const SoapResponse({
          'RecordScheduleID': '0x00000002',
          'Result': _createResult,
          'UpdateID': '4',
        });
      });
      final created = await service.createEventSchedule(
        title: 'ザ！鉄腕！ＤＡＳＨ！！',
        eventId: 0x2d7e,
        networkId: 0x7fe2,
        transportStreamId: 0x7fe2,
        serviceId: 0x0410,
        start: DateTime.utc(2026, 12, 6, 10, 0),
        durationSeconds: 3480,
      );
      expect(sentElements, _dummyElements);
      expect(created.id, '0x00000002');
      expect(created.title, 'ザ！鉄腕！ＤＡＳＨ！！');
    });

    test('createEventSchedule falls back to the sent values', () async {
      final service = _service((action, args) async =>
          const SoapResponse({'RecordScheduleID': '0x00000003'}));
      final created = await service.createEventSchedule(
        title: 'ザ！鉄腕！ＤＡＳＨ！！',
        eventId: 0x2d7e,
        networkId: 0x7fe2,
        transportStreamId: 0x7fe2,
        serviceId: 0x0410,
        start: DateTime.utc(2026, 12, 6, 10, 0),
        durationSeconds: 3480,
      );
      expect(created.id, '0x00000003');
      expect(created.start, DateTime.utc(2026, 12, 6, 10, 0));
      expect(created.durationSeconds, 3480);
    });

    test('deleteSchedule sends the device id', () async {
      String? sentId;
      final service = _service((action, args) async {
        expect(action, 'X_DeleteRecordSchedule');
        sentId = args['RecordScheduleID'];
        return const SoapResponse({});
      });
      await service.deleteSchedule('0x00000002');
      expect(sentId, '0x00000002');
    });
  });
}

PixelaScheduleService _service(PixelaScheduleSoapCall call) =>
    PixelaScheduleService(
      registration: const RegisteredPixela(
        host: '192.0.2.57',
        udn: 'uuid:test',
        friendlyName: 'PIXELA Digital TV Tuner',
        modelName: 'POE-BR310L-SB1',
      ),
      soapCall: call,
    );

/// The browse Result the user measured (two items), trimmed
/// to the fields the codec reads.
const _browseResult = '''
<scheduleList>
<item id="0x00000001">
<title>明日は有吉ゼミ</title>
<label></label>
<class>epg</class>
<desiredPriority>default</desiredPriority>
<desiredRecordQuality>AVC-HI-RES</desiredRecordQuality>
<scheduledEventID>0x2d82</scheduledEventID>
<scheduledNetworkID>0x7fe2</scheduledNetworkID>
<scheduledTransportStreamID>0x7fe2</scheduledTransportStreamID>
<scheduledServiceID>0x0410</scheduledServiceID>
<arib:objectType>tb</arib:objectType>
<scheduledStartDateTime>2026-12-06T21:54:00</scheduledStartDateTime>
<scheduledDuration>360</scheduledDuration>
<totalDesiredRecordCount>1</totalDesiredRecordCount>
<timeMigration>1</timeMigration>
<scheduleState>idle</scheduleState>
<currentRecordCount>0</currentRecordCount>
<failRecordCount>0</failRecordCount>
<failRecordState>0x00000000</failRecordState>
<repeatDayOfTheWeek>0x00000001</repeatDayOfTheWeek>
</item>
<item id="0x00000002">
<title>ザ！鉄腕！ＤＡＳＨ！！</title>
<label></label>
<class>epg</class>
<desiredPriority>default</desiredPriority>
<desiredRecordQuality>AVC-HI-RES</desiredRecordQuality>
<scheduledEventID>0x2d7e</scheduledEventID>
<scheduledNetworkID>0x7fe2</scheduledNetworkID>
<scheduledTransportStreamID>0x7fe2</scheduledTransportStreamID>
<scheduledServiceID>0x0410</scheduledServiceID>
<arib:objectType>tb</arib:objectType>
<scheduledStartDateTime>2026-12-06T19:00:00</scheduledStartDateTime>
<scheduledDuration>3480</scheduledDuration>
<totalDesiredRecordCount>1</totalDesiredRecordCount>
<timeMigration>1</timeMigration>
<scheduleState>idle</scheduleState>
<currentRecordCount>0</currentRecordCount>
<failRecordCount>0</failRecordCount>
<failRecordState>0x00000000</failRecordState>
<repeatDayOfTheWeek>0x00000001</repeatDayOfTheWeek>
</item>
</scheduleList>''';

const _browseResultPage1 = '''
<scheduleList>
<item id="0x00000002">
<title>ザ！鉄腕！ＤＡＳＨ！！</title>
<label></label>
<class>epg</class>
<desiredPriority>default</desiredPriority>
<desiredRecordQuality>AVC-HI-RES</desiredRecordQuality>
<scheduledEventID>0x2d7e</scheduledEventID>
<scheduledNetworkID>0x7fe2</scheduledNetworkID>
<scheduledTransportStreamID>0x7fe2</scheduledTransportStreamID>
<scheduledServiceID>0x0410</scheduledServiceID>
<arib:objectType>tb</arib:objectType>
<scheduledStartDateTime>2026-12-06T19:00:00</scheduledStartDateTime>
<scheduledDuration>3480</scheduledDuration>
<totalDesiredRecordCount>1</totalDesiredRecordCount>
<timeMigration>1</timeMigration>
<scheduleState>idle</scheduleState>
<currentRecordCount>0</currentRecordCount>
<failRecordCount>0</failRecordCount>
<failRecordState>0x00000000</failRecordState>
<repeatDayOfTheWeek>0x00000001</repeatDayOfTheWeek>
</item>
</scheduleList>''';

const _browseResultPage2 = '''
<scheduleList>
<item id="0x00000001">
<title>明日は有吉ゼミ</title>
<label></label>
<class>epg</class>
<desiredPriority>default</desiredPriority>
<desiredRecordQuality>AVC-HI-RES</desiredRecordQuality>
<scheduledEventID>0x2d82</scheduledEventID>
<scheduledNetworkID>0x7fe2</scheduledNetworkID>
<scheduledTransportStreamID>0x7fe2</scheduledTransportStreamID>
<scheduledServiceID>0x0410</scheduledServiceID>
<arib:objectType>tb</arib:objectType>
<scheduledStartDateTime>2026-12-06T21:54:00</scheduledStartDateTime>
<scheduledDuration>360</scheduledDuration>
<totalDesiredRecordCount>1</totalDesiredRecordCount>
<timeMigration>1</timeMigration>
<scheduleState>idle</scheduleState>
<currentRecordCount>0</currentRecordCount>
<failRecordCount>0</failRecordCount>
<failRecordState>0x00000000</failRecordState>
<repeatDayOfTheWeek>0x00000001</repeatDayOfTheWeek>
</item>
</scheduleList>''';

/// The create Result the user measured (root `<srs>`).
const _createResult = '''
<srs>
<item id="0x00000002">
<title>ザ！鉄腕！ＤＡＳＨ！！</title>
<label></label>
<class>epg</class>
<desiredPriority>default</desiredPriority>
<desiredRecordQuality>AVC-HI-RES</desiredRecordQuality>
<scheduledEventID>0x2d7e</scheduledEventID>
<scheduledNetworkID>0x7fe2</scheduledNetworkID>
<scheduledTransportStreamID>0x7fe2</scheduledTransportStreamID>
<scheduledServiceID>0x0410</scheduledServiceID>
<arib:objectType>tb</arib:objectType>
<scheduledStartDateTime>2026-12-06T19:00:00</scheduledStartDateTime>
<scheduledDuration>3480</scheduledDuration>
<totalDesiredRecordCount>1</totalDesiredRecordCount>
<timeMigration>1</timeMigration>
<scheduleState>idle</scheduleState>
<currentRecordCount>0</currentRecordCount>
<failRecordCount>0</failRecordCount>
<failRecordState>0x00000000</failRecordState>
<repeatDayOfTheWeek>0x00000001</repeatDayOfTheWeek>
</item>
</srs>''';

/// The Elements the device accepted for the dummy
/// (tunerctl's dummy_schedule.xml, verbatim).
const _dummyElements = '''
<recordScheduleParts>
<title>ザ！鉄腕！ＤＡＳＨ！！</title>
<label></label>
<class>epg</class>
<desiredPriority>default</desiredPriority>
<desiredRecordQuality>AVC-HI-RES</desiredRecordQuality>
<scheduledEventID>0x2d7e</scheduledEventID>
<scheduledNetworkID>0x7fe2</scheduledNetworkID>
<scheduledTransportStreamID>0x7fe2</scheduledTransportStreamID>
<scheduledServiceID>0x0410</scheduledServiceID>
<arib:objectType>tb</arib:objectType>
<scheduledStartDateTime>2026-12-06T19:00:00</scheduledStartDateTime>
<scheduledDuration>3480</scheduledDuration>
<totalDesiredRecordCount>1</totalDesiredRecordCount>
<timeMigration>1</timeMigration>
<repeatDayOfTheWeek>0x00000001</repeatDayOfTheWeek>
</recordScheduleParts>''';
