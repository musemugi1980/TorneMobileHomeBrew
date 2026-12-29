/// CS (broadcastingType 4) programme-guide coverage on the real
/// capture of plan 168: a Sony unit whose satellite EPG had
/// accumulated, taken with tool/epg_capture (--type 4). The
/// fixtures are the unit's own answers: its channel list, its
/// version table, the bulk EPGGet request the capture built from
/// them, and the EPGGet response.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

List<Channel> _csChannels() {
  final file =
      File('test/fixtures/webapi/status_channelListGet_broadcastingType4.json');
  final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return [
    for (final e in json['channel'] as List)
      Channel.fromJson((e as Map).cast<String, dynamic>(),
          broadcastingType: 4),
  ];
}

Uint8List _fixtureBin(String name) =>
    File('test/fixtures/epg/$name').readAsBytesSync();

const _csSynthetic = Channel(
  broadcastingType: 4,
  networkId: 4,
  transportStreamId: 17489,
  serviceId: 193,
  serviceType: 1,
  channelNumber: 193,
  serviceName: 'CS test',
);

Uint8List eitSection(int tableId) {
  const bytes = [0x1b, 0x7c, 0xc6, 0xec, 0xd3]; // テレビ
  final descriptor = [0x4d, 10, 0x6a, 0x70, 0x6e, 5, ...bytes, 0];
  final event = [
    0, 42, 0xef, 0xb0,
    0x09, 0x55, 0, 0, 0x30, 0,
    0xf0, descriptor.length,
    ...descriptor,
  ];
  final size = 11 + event.length + 4;
  final data = [
    tableId, 0xb0 | ((size >> 8) & 0x0f), size & 255,
    0, 193, 0xc1, 0, 0,
    0x44, 0x51, 0, 4, 0, tableId,
    ...event,
  ];
  final crc = crc32Mpeg(data);
  return Uint8List.fromList([
    ...data,
    (crc >> 24) & 255, (crc >> 16) & 255, (crc >> 8) & 255, crc & 255,
  ]);
}

void main() {
  group('CS version table (real capture)', () {
    test('walks all 57 records at 80 bytes each', () {
      final table = _fixtureBin('epg_version_table_type4.bin');
      expect(table.length, 4572);
      final refs = parseEpgVersionServices(table);
      expect(refs, hasLength(57));
      // Every CS-form record requests both segment bitmaps.
      expect(refs.every((r) => r.hasBasic && r.hasExtended), isTrue);
      expect(refs.last.serviceId, 801);
    });

    test('request set drops only the data service', () {
      final table = _fixtureBin('epg_version_table_type4.bin');
      final channels = _csChannels();
      expect(channels, hasLength(57));
      final services = parseSatelliteEpgVersionServices(table, channels);
      expect(services, hasLength(56));
      // The two promotion services (serviceType 165) are requested.
      expect(services.map((s) => s.serviceId), containsAll([1, 100]));
      // The data service (serviceType 192, sid 101) is not.
      expect(services.map((s) => s.serviceId), isNot(contains(101)));
    });

    test('request body reproduces the captured bulk request', () {
      final table = _fixtureBin('epg_version_table_type4.bin');
      final services = parseSatelliteEpgVersionServices(table, _csChannels());
      expect(buildEpgGetBody(services),
          _fixtureBin('epg_get_request_type4.bin'));
    });
  });

  group('CS guide parse (real capture)', () {
    late final channels = _csChannels();
    late final plain =
        inflateEpgResponse(_fixtureBin('epg_get_response_type4.raw'));

    test('separates into 54 services and 9,280 events', () {
      final guide = parseEpgGuide(plain, channels, broadcastingType: 4);
      expect(guide.services, hasLength(54));
      expect(guide.eventCount, 9280);
      final byId = {for (final s in guide.services) s.channel.serviceId: s};
      expect(byId[353]!.events, hasLength(355));
      expect(byId[296]!.events, hasLength(189));
      expect(
        byId[296]!.events.map((e) => e.title),
        contains('十津川警部シリーズ「パリ・東京殺人ルート」[字]'),
      );
      // The promotion services return no events, and the data
      // service was never requested.
      expect(byId.keys, isNot(contains(1)));
      expect(byId.keys, isNot(contains(100)));
      expect(byId.keys, isNot(contains(101)));
      final withGenre = guide.services
          .expand((s) => s.events)
          .where((e) => e.genreLevel1 != null)
          .length;
      expect(withGenre, 9172);
    });

    test('extension-first content descriptors resolve to the '
        'standard genre (plan 188)', () {
      // The capture-side summary counted only the first
      // content-descriptor entry and so reported 映画 = 106
      // events: CS broadcasters prepend an extension entry
      // (level 1 = 0xE) ahead of the standard genre entry.
      // Resolving the primary genre as the first non-extension
      // entry recovers those events.
      final guide = parseEpgGuide(plain, channels, broadcastingType: 4);
      final events = guide.services.expand((s) => s.events).toList();
      expect(events.where((e) => e.genreLevel1 == 6), hasLength(447));
      expect(events.where((e) => e.genreLevel1 == 1), hasLength(801));
      expect(events.where((e) => e.genreLevel1 == 14), isEmpty);
      final byId = {for (final s in guide.services) s.channel.serviceId: s};
      // 東映チャンネル: 37 of its 163 events are films whose
      // descriptor opens with the extension entry.
      expect(
        byId[218]!.events.where((e) => e.genreLevel1 == 6),
        hasLength(37),
      );
      // ザ・シネマ: every film (91) sat behind an extension entry.
      expect(
        byId[227]!.events.where((e) => e.genreLevel1 == 6),
        hasLength(91),
      );
    });

    test('the 0x60..0x6f family carries about 42% of the events', () {
      // The same plaintext parsed for terrestrial-typed channels
      // — whose section gate stays shut for the other-TS family —
      // keeps only the basic family. The difference is the share
      // the satellite gate adds, matching the capture-side count
      // of plan 168 (3,940 of 9,280 events).
      Channel asTerrestrial(Channel ch) => Channel(
            broadcastingType: 2,
            networkId: ch.networkId,
            transportStreamId: ch.transportStreamId,
            serviceId: ch.serviceId,
            serviceType: ch.serviceType,
            channelNumber: ch.channelNumber,
            serviceName: ch.serviceName,
          );
      final basicOnly = parseEpgGuide(
        plain,
        [for (final ch in channels) asTerrestrial(ch)],
        broadcastingType: 2,
      );
      expect(basicOnly.eventCount, 5340);
      expect(9280 - basicOnly.eventCount, 3940);
      expect((9280 - basicOnly.eventCount) / 9280, closeTo(0.425, 0.005));
    });

    test('completion lists exactly the video channels as columns', () {
      final guide = parseEpgGuide(plain, channels, broadcastingType: 4);
      final completed = completeSatelliteEpgGuide(guide, channels);
      expect(completed.services, hasLength(54));
      expect(completed.eventCount, 9280);
      expect(completed.services.every((s) => s.channel.serviceType == 1),
          isTrue);
    });
  });

  group('CS sections (synthetic)', () {
    test('a CS channel accepts an other-TS 0x61 section', () {
      final guide =
          parseEpgGuide(eitSection(0x61), const [_csSynthetic],
              broadcastingType: 4);
      expect(guide.services.single.events.single.title, 'テレビ');
    });

    test('completion adds empty columns for CS video channels only', () {
      Channel cs(int sid, {int serviceType = 1}) => Channel(
            broadcastingType: 4,
            networkId: 6,
            transportStreamId: 0x6d60,
            serviceId: sid,
            serviceType: serviceType,
            channelNumber: sid,
            serviceName: 'CS $sid',
          );
      final parsed = EpgGuide(broadcastingType: 4, services: [
        EpgServiceGuide(channel: cs(296), events: const []),
      ]);
      final completed = completeSatelliteEpgGuide(parsed, [
        cs(296),
        cs(353),
        cs(1, serviceType: 165),
        cs(101, serviceType: 192),
      ]);
      expect(completed.services.map((s) => s.channel.serviceId), [296, 353]);
    });
  });
}
