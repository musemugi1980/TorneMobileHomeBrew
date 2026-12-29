/// The REGZA ネットdeナビ programme guide service against
/// the shapes measured on a DBR-T1007 (docs/regza-reservation-
/// design.md, EPG phase): the setting / output / detail call
/// sequence, the bracketed i_param form, and the guide parsing
/// (UTC ISO times, reservation markers, the setting list's
/// channel order).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

const _registration = RegisteredGenericDtcp(
  host: 'regza.local',
  udn: 'uuid:regza-test',
  friendlyName: 'REGZA test',
  modelName: 'DBR-T1007',
  manufacturer: 'TOSHIBA',
  descriptionUrl: 'http://regza.local/dms/',
);

const _deviceInfoJson = '{"NETdeNAVI":{"result":true}}';

const _settingJson = '''
{"NETdeNAVI":{"result":true,"current_time":"2026-12-29 12:17:59",
 "start_time":"2026-12-29 12:17:59","network":"地上",
 "area_code":"Y100000018","area_receive":"18","duration":240,
 "date_num":1,"channel_num":2,
 "channel":[
   {"channel_id":"G00000001","channel_no":"011","channel_no_branch":"",
    "channel_name":"テスト総合１"},
   {"channel_id":"G00000002","channel_no":"021","channel_no_branch":"",
    "channel_name":"テストＥテレ１"}
 ],
 "reserve":[]}}''';

const _outputJson = '''
{"NETdeNAVI":{"result":true,"top_network":"地上",
 "top_area_code":"Y100000018","top_area_receive":"18",
 "top_channel_num":2,"top_current_time":"2026-12-29T12:17:59Z",
 "top_duration":"240","top_start_time":"2026-12-29T12:00:00Z",
 "epg":[
   {"sourceId":1001,"channelCode":"G00000002","channel_origin":null,
    "letter":"テストＥテレ１","start_time":"2026-12-29T12:00:00Z",
    "programs":[
      {"title":"番組B","sTitle":"","eTitle":"","genre":"教育",
       "genreId":3000000,"from":"2026-12-29T12:30:00.000Z",
       "duration":30,"programId":"2002",
       "to":"2026-12-29T13:00:00.000Z","rsv_flag":3,"rsv_id":777}
    ]},
   {"sourceId":1000,"channelCode":"G00000001","channel_origin":null,
    "letter":"テスト総合１","start_time":"2026-12-29T12:00:00Z",
    "programs":[
      {"title":"番組A","sTitle":"","eTitle":"","genre":"報道",
       "genreId":0,"from":"2026-12-29T12:00:00.000Z",
       "duration":45,"programId":"2001",
       "to":"2026-12-29T12:45:00.000Z","rsv_flag":0,"rsv_id":null}
    ]}
 ]}}''';

const _detailJson = '''
{"NETdeNAVI":{"result":true,"programId":"2001","title":"番組A",
 "description":"番組Aの説明文。","genre":"報道","category":"ニュース",
 "channelName":"テスト総合１","displayNumber":"011",
 "channelCode":"G00000001","duration":45,
 "from":"2026-12-29T12:00:00.000Z","serviceName":"テスト総合１",
 "thumbnailUrl":""}}''';

class _FakeNavi {
  final List<String> calls = [];
  final List<Map<String, String>?> forms = [];
  final Map<String, String> responses = {};

  Future<RegzaNaviResponse> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? form,
  }) async {
    calls.add('$method $path');
    forms.add(form);
    final body = responses[path];
    if (body == null) {
      return const RegzaNaviResponse(404, '');
    }
    return RegzaNaviResponse(200, body);
  }
}

Future<RegzaNaviCredentialStore> _storeWithCredentials() async {
  final store = InMemoryRegzaNaviCredentialStore();
  await store.save(
    _registration.udn,
    const RegzaNaviCredentials(username: 'user', password: 'pass'),
  );
  return store;
}

void main() {
  group('flattenNaviForm', () {
    test('brackets nested maps and lists like jQuery.param', () {
      final flat = flattenNaviForm('i_param', {
        'channel': [
          {'channel_id': 'G1'},
          {'channel_id': 'G2'},
        ],
        'channel_origin': ['G1', 'G2'],
        'duration': 240,
        'reserve': <Object?>[],
      });
      expect(flat['i_param[channel][0][channel_id]'], 'G1');
      expect(flat['i_param[channel][1][channel_id]'], 'G2');
      expect(flat['i_param[channel_origin][0]'], 'G1');
      expect(flat['i_param[duration]'], '240');
    });
  });

  group('fetchGuide', () {
    test('runs the measured sequence and parses the window', () async {
      final fake = _FakeNavi()
        ..responses['GetDeviceSettingInfo.php'] = _deviceInfoJson
        ..responses['GetEpgSetting.php'] = _settingJson
        ..responses['GetEpgOutput.php'] = _outputJson;
      final service = RegzaNaviEpgService(
        registration: _registration,
        credentialStore: await _storeWithCredentials(),
        naviCall: fake.call,
      );
      final guide = await service.fetchGuide();
      expect(fake.calls, [
        'POST GetDeviceSettingInfo.php',
        'POST GetEpgSetting.php',
        'POST GetEpgOutput.php',
      ]);
      // The output call carries the setting object back, with
      // channel_origin added.
      final outputForm = fake.forms[2]!;
      expect(outputForm['i_param[channel][0][channel_id]'], 'G00000001');
      expect(outputForm['i_param[channel_origin][1]'], 'G00000002');
      expect(outputForm['i_param[duration]'], '240');

      expect(guide.network, '地上');
      expect(guide.areaCode, 'Y100000018');
      expect(guide.startTime.toUtc().toIso8601String(),
          '2026-12-29T12:00:00.000Z');
      expect(guide.durationMinutes, 240);
      // Channels follow the setting list's order, not the
      // output's.
      expect(guide.channels.map((c) => c.channel.code),
          ['G00000001', 'G00000002']);
      final a = guide.channels[0].programs.single;
      expect(a.title, '番組A');
      expect(a.start.toUtc().toIso8601String(), '2026-12-29T12:00:00.000Z');
      expect(a.end.toUtc().toIso8601String(), '2026-12-29T12:45:00.000Z');
      expect(a.isReserved, isFalse);
      final b = guide.channels[1].programs.single;
      expect(b.isReserved, isTrue);
      expect(b.rsvId, '777');
      expect(b.genreLevel1, 3);
      expect(a.genreLevel1, 0);
    });

    test('passes the requested window start as i_date', () async {
      final fake = _FakeNavi()
        ..responses['GetDeviceSettingInfo.php'] = _deviceInfoJson
        ..responses['GetEpgSetting.php'] = _settingJson
        ..responses['GetEpgOutput.php'] = _outputJson;
      final service = RegzaNaviEpgService(
        registration: _registration,
        credentialStore: await _storeWithCredentials(),
        naviCall: fake.call,
      );
      await service.fetchGuide(
          windowStart: DateTime.utc(2026, 12, 30, 15));
      expect(fake.forms[1]!['i_date'], '2026-12-30T15:00:00.000Z');
    });

    test('without stored credentials, fails as validation', () async {
      final fake = _FakeNavi();
      final service = RegzaNaviEpgService(
        registration: _registration,
        credentialStore: InMemoryRegzaNaviCredentialStore(),
        naviCall: fake.call,
      );
      await expectLater(
        service.fetchGuide(),
        throwsA(isA<NasneError>()
            .having((e) => e.category, 'category', NasneErrorCategory.validation)),
      );
      expect(fake.calls, isEmpty);
    });

    test('a false device result surfaces as a webapi error', () async {
      final fake = _FakeNavi()
        ..responses['GetDeviceSettingInfo.php'] = _deviceInfoJson
        ..responses['GetEpgSetting.php'] =
            '{"NETdeNAVI":{"result":false,"reason":"server-network"}}';
      final service = RegzaNaviEpgService(
        registration: _registration,
        credentialStore: await _storeWithCredentials(),
        naviCall: fake.call,
      );
      await expectLater(
        service.fetchGuide(),
        throwsA(isA<NasneError>()
            .having((e) => e.category, 'category', NasneErrorCategory.webapi)
            .having((e) => e.detail, 'detail', 'server-network')),
      );
    });
  });

  group('fetchDetail', () {
    test('posts the measured parameter set and parses', () async {
      final fake = _FakeNavi()
        ..responses['GetDeviceSettingInfo.php'] = _deviceInfoJson
        ..responses['GetEpgDetail.php'] = _detailJson;
      final service = RegzaNaviEpgService(
        registration: _registration,
        credentialStore: await _storeWithCredentials(),
        naviCall: fake.call,
      );
      final detail = await service.fetchDetail(
        programId: '2001',
        areaCode: 'Y100000018',
        channelCode: 'G00000001',
      );
      expect(fake.calls, [
        'POST GetDeviceSettingInfo.php',
        'POST GetEpgDetail.php',
      ]);
      final form = fake.forms[1]!;
      expect(form['i_param[program_id]'], '2001');
      expect(form['i_param[area_code]'], 'Y100000018');
      expect(form['i_param[channel_code]'], 'G00000001');
      expect(detail.title, '番組A');
      expect(detail.description, '番組Aの説明文。');
      expect(detail.displayNumber, '011');
    });
  });
}
