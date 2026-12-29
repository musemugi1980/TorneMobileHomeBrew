/// Worker-isolate offloading of the programme guide's
/// CPU-bound stages (plan 189.2): the isolate path must
/// produce exactly what the synchronous parsers produce,
/// for the terrestrial and the satellite walks and for
/// the inflate + parse of a response.
///
/// Fixtures are synthetic, built in this file the same
/// way test/epg_test.dart builds them: no broadcast
/// programme data is stored in the repository.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

const _channel = Channel(
  broadcastingType: 2,
  networkId: 0x1111,
  transportStreamId: 0x2222,
  serviceId: 0x3333,
  serviceType: 1,
  channelNumber: 1,
  serviceName: 'テスト局',
);

const _titleTv = [0x1b, 0x7c, 0xc6, 0xec, 0xd3];

Uint8List _descriptor(int tag, List<int> body) =>
    Uint8List.fromList([tag, body.length, ...body]);

Uint8List _shortEvent(List<int> name) {
  return _descriptor(0x4d, [
    0x6a, 0x70, 0x6e,
    name.length, ...name,
    0,
  ]);
}

Uint8List _event({
  required int id,
  required int mjd,
  required List<int> timeBcd,
  required List<int> durationBcd,
  List<int> descriptors = const [],
}) {
  final out = BytesBuilder();
  out.add([id >> 8, id & 0xff, mjd >> 8, mjd & 0xff]);
  out.add(timeBcd);
  out.add(durationBcd);
  out.add([descriptors.length >> 8, descriptors.length & 0xff]);
  out.add(descriptors);
  return out.toBytes();
}

int _crc32Mpeg(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte << 24;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 0x80000000) != 0
          ? ((crc << 1) ^ 0x04c11db7) & 0xffffffff
          : (crc << 1) & 0xffffffff;
    }
  }
  return crc;
}

Uint8List _section({
  required int tableId,
  required int sectionNumber,
  required List<int> eventsBytes,
}) {
  final out = BytesBuilder();
  final sectionLength = 11 + eventsBytes.length + 4;
  out.add([tableId]);
  out.add([0xb0 | ((sectionLength >> 8) & 0x0f), sectionLength & 0xff]);
  out.add([0x33, 0x33]);
  out.add([0xc1]);
  out.add([sectionNumber, 0x3f]);
  out.add([0x22, 0x22]);
  out.add([0x11, 0x11]);
  out.add([0x3f, 0x50]);
  out.add(eventsBytes);
  final crc = _crc32Mpeg(out.toBytes());
  out.add([(crc >> 24) & 0xff, (crc >> 16) & 0xff, (crc >> 8) & 0xff, crc & 0xff]);
  return out.toBytes();
}

/// One titled event on 2026-11-16 (MJD 61360) at 09:55 JST.
Uint8List _syntheticPlaintext() {
  final ev = _event(
    id: 0x101,
    mjd: 61360,
    timeBcd: [0x09, 0x55, 0x00],
    durationBcd: [0x00, 0x30, 0x00],
    descriptors: [..._shortEvent(_titleTv)],
  );
  return _section(tableId: 0x50, sectionNumber: 32, eventsBytes: ev);
}

List<int> _wrap(List<int> plain) {
  final zipped = ZLibEncoder().convert(plain);
  return zipped.map((b) => b ^ epgXorKey).toList();
}

/// A version table with one 144-byte record per service
/// plus a trailing block-less record (plan 24 shape).
List<int> _versionTableOf(List<EpgServiceRef> services) {
  final out = BytesBuilder();
  final header = List.filled(12, 0);
  final count = services.length + 1;
  header[8] = count >> 8;
  header[9] = count & 0xff;
  out.add(header);
  for (final s in services) {
    out.add([
      s.networkId >> 8, s.networkId & 0xff,
      s.transportStreamId >> 8, s.transportStreamId & 0xff,
      s.serviceId >> 8, s.serviceId & 0xff,
      0xc0, 0x00,
    ]);
    out.add(List.filled(136, 0));
  }
  out.add(List.filled(8, 0));
  return out.toBytes();
}

void main() {
  group('prepareEpgRequestInIsolate (plan 189.2)', () {
    test('matches the synchronous terrestrial walk and body', () async {
      final table = _versionTableOf(const [
        EpgServiceRef(0x1111, 0x2222, 0x3333),
        EpgServiceRef(0x4444, 0x5555, 0x6666),
      ]);
      final result = await prepareEpgRequestInIsolate(
        table,
        const [_channel],
        isSatellite: false,
      );
      expect(result.offloaded, isTrue);
      expect(result.services, parseEpgVersionServices(table));
      expect(result.body, buildEpgGetBody(result.services));
    });

    test('matches the synchronous satellite walk', () async {
      final table = _versionTableOf(const [
        EpgServiceRef(0x1111, 0x2222, 0x3333),
        EpgServiceRef(0x4444, 0x5555, 0x6666),
      ]);
      final result = await prepareEpgRequestInIsolate(
        table,
        const [_channel],
        isSatellite: true,
      );
      expect(result.offloaded, isTrue);
      // Only the service matching a channel of this unit is kept.
      expect(result.services, const [EpgServiceRef(0x1111, 0x2222, 0x3333)]);
      expect(
        result.services,
        parseSatelliteEpgVersionServices(table, const [_channel]),
      );
    });
  });

  group('parseEpgResponseInIsolate (plan 189.2)', () {
    test('matches the synchronous inflate + parse', () async {
      final raw = _wrap(_syntheticPlaintext());
      final result = await parseEpgResponseInIsolate(
        raw,
        const [_channel],
        broadcastingType: 2,
      );
      expect(result.offloaded, isTrue);
      final sync = parseEpgGuide(
        inflateEpgResponse(raw),
        const [_channel],
        broadcastingType: 2,
      );
      expect(result.guide.broadcastingType, sync.broadcastingType);
      expect(result.guide.services.length, 1);
      final event = result.guide.services.single.events.single;
      final syncEvent = sync.services.single.events.single;
      expect(event.eventId, syncEvent.eventId);
      expect(event.start, syncEvent.start);
      expect(event.duration, syncEvent.duration);
      expect(event.title, 'テレビ');
      expect(event.title, syncEvent.title);
    });
  });
}
