/// The REGZA ネットdeナビ reservation service against the
/// shapes measured on a DBR-T1007 (docs/regza-reservation-
/// design.md section 1): list / channel / editor JSON, the
/// write call order (the edit-session call before the POST),
/// the reserveInfo form construction, and the result-code
/// mapping (0 success, 3–9 success with warning, 24 exclusive).
library;

import 'dart:convert';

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

const _listJson = '''
{"NETdeNAVI":{"torunaviInfo":[
  {"num":2,"id":2002,"exec":1,"option":2,"eventname":"番組B",
   "network":0,"ch":"041","repeat":64,"datetime":1798275600,
   "duration":1800,"conflictstart":0,"conflictend":0,"recording":0},
  {"num":1,"id":1001,"exec":1,"option":2,"eventname":"番組A",
   "network":0,"ch":"051","repeat":8,"datetime":1798027200,
   "duration":4140,"conflictstart":0,"conflictend":0,"recording":0}
]}}''';

const _channelsJson = '''
{"NETdeNAVI":{"network_channel_list":[
  {"service":[
    {"channelid":"x","channelNr":"051","channelName":"テレビ朝日",
     "networkId":32736,"serviceId":1064,"multiSub":0},
    {"channelid":"y","channelNr":"041","channelName":"日テレ１",
     "networkId":32740,"serviceId":1040,"multiSub":0}
  ]},
  {"service":[
    {"channelid":"z","channelNr":"101","channelName":"",
     "networkId":4,"serviceId":101,"multiSub":0}
  ]},
  {"service":[]}
]}}''';

const _initJson = '''
{"NETdeNAVI":{"selectionInfo":{
  "day_select":[
    {"num":0,"str":"しない"},
    {"num":127,"str":"毎日"},
    {"num":62,"str":"月～金"}
  ],
  "disc_select":[
    {"drive_id":0,"str":"HDD","folder_select":[
      {"folder_id":0,"str":"(なし)"},
      {"folder_id":3,"str":"ドラマ"}
    ]}
  ]
}}}''';

class _FakeNavi {
  final List<String> calls = [];
  final Map<String, String> responses = {};

  Future<RegzaNaviResponse> call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? form,
  }) async {
    calls.add('$method $path ${query ?? ''} ${form ?? ''}');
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
  group('listSchedules', () {
    test('parses the measured list shape, in start order', () async {
      final fake = _FakeNavi()..responses['LoadReserveList.php'] = _listJson;
      final service = RegzaNaviScheduleService(
        registration: _registration,
        credentialStore: await _storeWithCredentials(),
        naviCall: fake.call,
      );
      final schedules = await service.listSchedules();
      expect(schedules, hasLength(2));
      expect(schedules.first.id, '1001');
      expect(schedules.first.title, '番組A');
      expect(schedules.first.channelNumber, '051');
      expect(schedules.first.repeatMask, 8);
      expect(schedules.first.durationSeconds, 4140);
      expect(schedules.first.start.millisecondsSinceEpoch, 1798027200000);
      expect(schedules.last.repeatMask, 64);
    });

    test('without stored credentials, fails as validation', () async {
      final fake = _FakeNavi();
      final service = RegzaNaviScheduleService(
        registration: _registration,
        credentialStore: InMemoryRegzaNaviCredentialStore(),
        naviCall: fake.call,
      );
      await expectLater(
        service.listSchedules(),
        throwsA(isA<NasneError>()
            .having((e) => e.category, 'category', NasneErrorCategory.validation)),
      );
      expect(fake.calls, isEmpty);
    });
  });

  test('listChannels flattens the networks, BS names empty', () async {
    final fake = _FakeNavi()..responses['LoadChannelList.php'] = _channelsJson;
    final service = RegzaNaviScheduleService(
      registration: _registration,
      credentialStore: await _storeWithCredentials(),
      naviCall: fake.call,
    );
    final channels = await service.listChannels();
    expect(channels, hasLength(3));
    expect(channels[0].network, 0);
    expect(channels[0].displayName, 'テレビ朝日');
    expect(channels[0].serviceId, 1064);
    expect(channels[2].network, 1);
    expect(channels[2].name, isEmpty);
    expect(channels[2].displayName, '101');
  });

  test('openEditor parses the day presets and folders', () async {
    final fake = _FakeNavi()
      ..responses['LoadDialogInitializationData.php'] = _initJson;
    final service = RegzaNaviScheduleService(
      registration: _registration,
      credentialStore: await _storeWithCredentials(),
      naviCall: fake.call,
    );
    final options = await service.openEditor('0');
    expect(options.repeatPresets.map((p) => p.mask), [0, 127, 62]);
    expect(options.drives.single.folders.map((f) => f.name), ['(なし)', 'ドラマ']);
    expect(fake.calls.single, contains('schId: 0'));
  });

  group('createSchedule', () {
    test('opens the edit session before the POST, returns schid', () async {
      final fake = _FakeNavi()
        ..responses['LoadDialogInitializationData.php'] = _initJson
        ..responses['DoReserve.php'] =
            '{"NETdeNAVI":{"result":0,"reason":"","schid":"53000"}}';
      final store = await _storeWithCredentials();
      final service = RegzaNaviScheduleService(
        registration: _registration,
        credentialStore: store,
        naviCall: fake.call,
      );
      final result = await service.createSchedule(NewRegzaSchedule(
        channel: const RegzaChannel(
          network: 0,
          channelNumber: '031',
          name: 'チバテレ１',
          networkId: 32744,
          serviceId: 1080,
        ),
        start: DateTime.fromMillisecondsSinceEpoch(1798100000000),
        durationSeconds: 1800,
      ));
      expect(result.result, 0);
      expect(result.schid, '53000');
      expect(fake.calls[0], contains('LoadDialogInitializationData.php'));
      expect(fake.calls[0], contains('schId: 0'));
      expect(fake.calls[1], contains('POST DoReserve.php'));
      expect(fake.calls[1], contains('reserveInfo[ch]: 031'));
      expect(fake.calls[1], contains('reserveInfo[datetime]: 1798100000'));
    });

    test('result 3 is a success with warning', () async {
      final fake = _FakeNavi()
        ..responses['LoadDialogInitializationData.php'] = _initJson
        ..responses['DoReserve.php'] =
            '{"NETdeNAVI":{"result":3,"reason":"","schid":"53001"}}';
      final service = RegzaNaviScheduleService(
        registration: _registration,
        credentialStore: await _storeWithCredentials(),
        naviCall: fake.call,
      );
      final result = await service.createSchedule(NewRegzaSchedule(
        channel: const RegzaChannel(
          network: 0,
          channelNumber: '031',
          name: '',
          networkId: 0,
          serviceId: 0,
        ),
        start: DateTime.fromMillisecondsSinceEpoch(1798100000000),
        durationSeconds: 1800,
      ));
      expect(result.isWarning, isTrue);
      expect(result.schid, '53001');
    });

    test('result 24 maps to the exclusive error', () async {
      final fake = _FakeNavi()
        ..responses['LoadDialogInitializationData.php'] = _initJson
        ..responses['DoReserve.php'] =
            '{"NETdeNAVI":{"result":24,"reason":"ERR_EXCLUSIVE","schid":"0"}}';
      final service = RegzaNaviScheduleService(
        registration: _registration,
        credentialStore: await _storeWithCredentials(),
        naviCall: fake.call,
      );
      await expectLater(
        service.createSchedule(NewRegzaSchedule(
          channel: const RegzaChannel(
            network: 0,
            channelNumber: '031',
            name: '',
            networkId: 0,
            serviceId: 0,
          ),
          start: DateTime.fromMillisecondsSinceEpoch(1798100000000),
          durationSeconds: 1800,
        )),
        throwsA(isA<NasneError>()
            .having((e) => e.messageKey, 'messageKey', 'error.regzaExclusive')),
      );
    });
  });

  test('deleteSchedule rebuilds the form from the listed item', () async {
    final fake = _FakeNavi()
      ..responses['LoadDialogInitializationData.php'] = _initJson
      ..responses['DeleteReserve.php'] =
          '{"NETdeNAVI":{"result":0,"reason":""}}';
    final service = RegzaNaviScheduleService(
      registration: _registration,
      credentialStore: await _storeWithCredentials(),
      naviCall: fake.call,
    );
    final item = (jsonDecode(_listJson) as Map<String, dynamic>)['NETdeNAVI']
        ['torunaviInfo'][0] as Map<String, dynamic>;
    final schedule = RegzaSchedule.fromJson(item);
    final result = await service.deleteSchedule(schedule);
    expect(result.result, 0);
    expect(fake.calls[0], contains('schId: 2002'));
    expect(fake.calls[1], contains('POST DeleteReserve.php'));
    expect(fake.calls[1], contains('reserveInfo[id]: 2002'));
    expect(fake.calls[1], contains('reserveInfo[datetime]: 1798275600'));
  });
}
