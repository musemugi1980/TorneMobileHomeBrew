import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

/// The guide builder over the real capture: the two NHK
/// services of TS 0x7fe0 get their events from the one database
/// file, matched by service id, with times as absolute instants.
void main() {
  final body =
      File('test/fixtures/pixela_epg_tb_7fe0.bin').readAsBytesSync();

  const registration = RegisteredPixela(
    host: '192.0.2.1',
    udn: 'uuid:test',
    friendlyName: 'PIXELA Digital TV Tuner',
    modelName: 'POE-BR310L-SB1',
  );

  LiveChannel channel(int serviceId, String name) => LiveChannel(
        id: 'item-$serviceId',
        bandId: '10',
        networkId: 0x7fe0,
        transportStreamId: 0x7fe0,
        serviceId: serviceId,
        channelName: name,
        programTitle: '',
      );

  test('builds the guide from the TS database', () async {
    final service = PixelaEpgGuideService(
      registration: registration,
      fetcher: (url) async {
        expect(url.path, '/epg/tb/0x7fe0');
        return body;
      },
    );
    final guide = await service.fetchGuide([
      channel(0x0400, 'ＮＨＫ総合１・東京'),
      channel(0x0401, 'ＮＨＫ総合２・東京'),
    ]);
    expect(guide.broadcastingType, 2);
    expect(guide.services.length, 2);
    expect(guide.services[0].channel.serviceName, 'ＮＨＫ総合１・東京');
    expect(guide.services[0].events.length, 522);
    expect(guide.services[1].events.length, 529);
    // The DIDL-verified present event: 2026-12-06 10:05 JST
    // for 25 minutes.
    final ev = guide.services[0].events
        .firstWhere((e) => e.eventId == 0x6721);
    expect(ev.start, DateTime.utc(2026, 12, 6, 1, 5));
    expect(ev.duration, const Duration(minutes: 25));
    expect(ev.title, contains('明日をまもるナビ'));
    expect(ev.description, contains('津波警報'));
    // The record trailer's primary genre is 0x22 (the DIDL
    // genreCode's last slot): level 1 = 2 (情報), level 2 = 2.
    expect(ev.genreLevel1, 2);
    expect(ev.genreLevel2, 2);
  });

  test('a failing TS fails the fetch when it is the only one',
      () async {
    final service = PixelaEpgGuideService(
      registration: registration,
      fetcher: (url) async => throw StateError('boom'),
    );
    await expectLater(
      service.fetchGuide([channel(0x0400, 'ＮＨＫ総合１・東京')]),
      throwsA(isA<NasneError>()),
    );
  });

  test('channels without identity are skipped', () async {
    final service = PixelaEpgGuideService(
      registration: registration,
      fetcher: (url) async => body,
    );
    final guide = await service.fetchGuide([
      const LiveChannel(id: 'x', bandId: '10', programTitle: ''),
      channel(0x0400, 'ＮＨＫ総合１・東京'),
    ]);
    expect(guide.services.length, 1);
    expect(guide.services.single.channel.serviceId, 0x0400);
  });
}
