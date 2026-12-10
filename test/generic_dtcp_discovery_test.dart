/// Generic DTCP-IP discovery (docs/generic-dtcp-live-design.md
/// section 2): the SSDP walk keeps only generic devices; the
/// nasne and PIXELA descriptions answering the same search are
/// skipped.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

class _FakeSsdpTransport extends SsdpTransport {
  _FakeSsdpTransport(this.locations);

  final List<String> locations;

  @override
  Future<List<SsdpResponse>> search(
    String searchTarget, {
    Duration timeout = const Duration(seconds: 3),
  }) async =>
      [
        for (final loc in locations)
          SsdpResponse(
            from: InternetAddress('192.0.2.254'),
            headers: {'LOCATION': loc},
          ),
      ];
}

void main() {
  test('discoverGeneric keeps the XA401 and skips the other kinds',
      () async {
    final descriptions = {
      '192.0.2.30': 'upnp_description_xa401.xml',
      '192.0.2.1': 'upnp_description.xml',
      '192.0.2.2': 'upnp_description_pixela.xml',
    };
    final client = MockClient((req) async {
      final name = descriptions[req.url.host];
      if (name == null) return http.Response('no', 404);
      return http.Response(
        File('test/fixtures/$name').readAsStringSync(),
        200,
        headers: {'content-type': 'text/xml; charset=utf-8'},
      );
    });
    final service = SsdpDiscoveryService(
      ssdp: _FakeSsdpTransport([
        'http://192.0.2.30/description.xml',
        'http://192.0.2.1:58888/',
        'http://192.0.2.2:49152/description.xml',
      ]),
      client: client,
    );
    final found = await service.discoverGeneric();
    expect(found, hasLength(1));
    expect(found.single.modelName, 'XA401');
    expect(found.single.host, '192.0.2.30');
    expect(found.single.descriptionUrl.toString(),
        'http://192.0.2.30/description.xml');
  });
}
