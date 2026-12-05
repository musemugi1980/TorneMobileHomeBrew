/// PIXELA registration service and store (design section 2.2).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

const _soapOk = '<?xml version="1.0" encoding="utf-8"?>'
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
    '<s:Body>'
    '<u:X_GetStateVersatileResponse '
    'xmlns:u="urn:schemas-pixela.jp:service:X_AirTunerControl:1">'
    '<Result>ok</Result>'
    '</u:X_GetStateVersatileResponse>'
    '</s:Body></s:Envelope>';

NasneDevice _pixelaDevice() {
  final xml =
      File('test/fixtures/upnp_description_pixela.xml').readAsStringSync();
  return parseDeviceDescription(
      xml, Uri.parse('http://192.0.2.2:49152/description.xml'));
}

SoapPixelaRegistrationService _service(MockClient client) =>
    SoapPixelaRegistrationService(client: client);

void main() {
  group('SoapPixelaRegistrationService.register', () {
    test('succeeds when X_GetStateVersatile answers', () async {
      final client = MockClient((req) async {
        expect(req.url.path, '/upnp/control/X_AirTunerControl');
        expect(req.headers['SOAPACTION'],
            contains('X_GetStateVersatile'));
        return http.Response(_soapOk, 200);
      });
      final reg = await _service(client).register(_pixelaDevice());
      expect(reg.host, '192.0.2.2');
      expect(reg.modelName, 'POE-BR310L-SB1');
      expect(reg.serialNumber, '0000000000X');
      expect(reg.registeredAt, isNotNull);
    });

    test('rejects a device without X_AirTunerControl', () async {
      final xml = File('test/fixtures/upnp_description.xml').readAsStringSync();
      final nasne =
          parseDeviceDescription(xml, Uri.parse('http://192.0.2.1:58888/'));
      final client = MockClient((req) async => http.Response('', 500));
      await expectLater(
        _service(client).register(nasne),
        throwsA(isA<NasneError>()
            .having((e) => e.category, 'category',
                NasneErrorCategory.validation)),
      );
    });

    test('propagates an HTTP failure of the state call', () async {
      final client = MockClient((req) async => http.Response('no', 500));
      await expectLater(
        _service(client).register(_pixelaDevice()),
        throwsA(isA<NasneError>()),
      );
    });
  });

  group('SoapPixelaRegistrationService.verify', () {
    RegisteredPixela reg() => const RegisteredPixela(
          host: '192.0.2.2',
          udn: 'uuid:00000000-0000-0000-0000-000000000000',
          friendlyName: 'PIXELA Digital TV Tuner',
          modelName: 'POE-BR310L-SB1',
        );

    test('true when description and state call both answer', () async {
      final xml =
          File('test/fixtures/upnp_description_pixela.xml').readAsStringSync();
      final client = MockClient((req) async {
        if (req.url.path == '/description.xml') {
          return http.Response(xml, 200);
        }
        return http.Response(_soapOk, 200);
      });
      expect(await _service(client).verify(reg()), isTrue);
    });

    test('false when the state call fails with HTTP 500', () async {
      final xml =
          File('test/fixtures/upnp_description_pixela.xml').readAsStringSync();
      final client = MockClient((req) async {
        if (req.url.path == '/description.xml') {
          return http.Response(xml, 200);
        }
        return http.Response('no', 500);
      });
      expect(await _service(client).verify(reg()), isFalse);
    });
  });

  group('PixelaRegistrationStore', () {
    RegisteredPixela reg({String host = '192.0.2.2', String udn = 'uuid:1'}) =>
        RegisteredPixela(
          host: host,
          udn: udn,
          friendlyName: 'PIXELA Digital TV Tuner',
          modelName: 'POE-BR310L-SB1',
        );

    test('re-registering the same UDN updates the host', () async {
      final store = InMemoryPixelaRegistrationStore();
      await store.save(reg());
      await store.save(reg(host: '192.0.2.9'));
      final all = await store.loadAll();
      expect(all, hasLength(1));
      expect(all.single.host, '192.0.2.9');
    });

    test('JSON file store round-trips and removes by UDN', () async {
      final dir = await Directory.systemTemp.createTemp('pixela_store');
      addTearDown(() => dir.delete(recursive: true));
      final store =
          JsonFilePixelaRegistrationStore(File('${dir.path}/pixela.json'));
      await store.save(reg());
      await store.save(reg(host: '192.0.2.3', udn: 'uuid:2'));
      expect(await store.loadAll(), hasLength(2));
      await store.remove('uuid:1');
      final all = await store.loadAll();
      expect(all, hasLength(1));
      expect(all.single.udn, 'uuid:2');
    });
  });
}
