/// PIXELA device identification, description parsing and the
/// registration record (design section 2).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

void main() {
  group('parseDeviceDescription with a PIXELA description', () {
    final xml =
        File('test/fixtures/upnp_description_pixela.xml').readAsStringSync();
    final device = parseDeviceDescription(
        xml, Uri.parse('http://192.0.2.2:49152/description.xml'));

    test('identifies as PIXELA by the X_AirTunerControl service', () {
      expect(device.isPixela, isTrue);
      expect(device.isNasne, isFalse);
    });

    test('reads friendlyName / modelName / serialNumber', () {
      expect(device.friendlyName, 'PIXELA Digital TV Tuner');
      expect(device.modelName, 'POE-BR310L-SB1');
      expect(device.serialNumber, '0000000000X');
      expect(device.host, '192.0.2.2');
    });

    test('resolves the X_AirTunerControl control URL', () {
      expect(
        device.controlUrl(pixelaAirTunerControlServiceType),
        Uri.parse('http://192.0.2.2:49152/upnp/control/X_AirTunerControl'),
      );
    });
  });

  test('a nasne description is not a PIXELA tuner and has no serial', () {
    final xml = File('test/fixtures/upnp_description.xml').readAsStringSync();
    final device =
        parseDeviceDescription(xml, Uri.parse('http://192.0.2.1:58888/'));
    expect(device.isPixela, isFalse);
    expect(device.serialNumber, isNull);
  });

  group('RegisteredPixela', () {
    test('JSON round trip keeps every field', () {
      final reg = RegisteredPixela(
        host: '192.0.2.2',
        udn: 'uuid:00000000-0000-0000-0000-000000000000',
        friendlyName: 'PIXELA Digital TV Tuner',
        modelName: 'POE-BR310L-SB1',
        serialNumber: '0000000000X',
        registeredAt: DateTime.utc(2026, 12, 5),
      );
      final back = RegisteredPixela.fromJson(reg.toJson());
      expect(back.host, reg.host);
      expect(back.udn, reg.udn);
      expect(back.friendlyName, reg.friendlyName);
      expect(back.modelName, reg.modelName);
      expect(back.serialNumber, reg.serialNumber);
      expect(back.registeredAt, reg.registeredAt);
    });

    test('serialNumber is omitted from JSON when absent', () {
      const reg = RegisteredPixela(
        host: '192.0.2.2',
        udn: 'uuid:x',
        friendlyName: 'PIXELA Digital TV Tuner',
        modelName: 'POE-BR310L-SB1',
      );
      expect(reg.toJson().containsKey('serialNumber'), isFalse);
      expect(RegisteredPixela.fromJson(reg.toJson()).serialNumber, isNull);
    });
  });
}
