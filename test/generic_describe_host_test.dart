/// Bare-host manual registration for generic DTCP-IP devices:
/// the discovery service probes the measured description
/// locations in order (docs/generic-dtcp-live-design.md).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

String _fixture(String name) =>
    File('test/fixtures/$name').readAsStringSync();

void main() {
  test('candidates are the measured locations, DiXiM first', () {
    expect(
      genericDescriptionCandidates('192.0.2.10'),
      [
        Uri.parse('http://192.0.2.10:55247/dms/'),
        Uri.parse('http://192.0.2.10:55200/description.xml'),
      ],
    );
  });

  test('describeHost answers from the DiXiM location', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      if (request.url.port == 55247 && request.url.path == '/dms/') {
        return http.Response(
          _fixture('upnp_description_dbrt1007.xml'),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      }
      return http.Response('not found', 404);
    });
    final service = SsdpDiscoveryService(client: client);

    final device = await service.describeHost('192.0.2.10');

    expect(device.manufacturer, 'TOSHIBA');
    expect(device.isGenericDtcp, isTrue);
    expect(requested, [Uri.parse('http://192.0.2.10:55247/dms/')]);
  });

  test('describeHost falls through to the next candidate', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      if (request.url.port == 55200 &&
          request.url.path == '/description.xml') {
        return http.Response(
          _fixture('upnp_description_xa401.xml'),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      }
      return http.Response('not found', 404);
    });
    final service = SsdpDiscoveryService(client: client);

    final device = await service.describeHost('192.0.2.11');

    expect(device.modelName, 'XA401');
    expect(requested, [
      Uri.parse('http://192.0.2.11:55247/dms/'),
      Uri.parse('http://192.0.2.11:55200/description.xml'),
    ]);
  });

  test('describeHost throws when no candidate answers', () async {
    final client = MockClient((request) async {
      return http.Response('not found', 404);
    });
    final service = SsdpDiscoveryService(client: client);

    await expectLater(
      service.describeHost('192.0.2.12'),
      throwsA(isA<NasneError>()),
    );
  });
}
