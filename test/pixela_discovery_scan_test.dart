/// PIXELA subnet-scan discovery + composite chain (design
/// section 18), against a MockClient. 192.0.2.0/24 is
/// TEST-NET-1; .7 serves a PIXELA description on :49152, .8
/// serves a nasne description there (not a PIXELA tuner), .9
/// answers 200 with a non-description body, everything else is
/// absent.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

final String _pixelaXml =
    File('test/fixtures/upnp_description_pixela.xml').readAsStringSync();
final String _nasneXml =
    File('test/fixtures/upnp_description.xml').readAsStringSync();

MockClient _scanClient() {
  return MockClient((request) async {
    final url = request.url;
    if (url.port == 49152 && url.path == '/description.xml') {
      switch (url.host) {
        case '192.0.2.7':
          return http.Response(_pixelaXml, 200);
        case '192.0.2.8':
          return http.Response(_nasneXml, 200);
        case '192.0.2.9':
          return http.Response('<html>not a description</html>', 200);
      }
    }
    throw http.ClientException('no route to host', url);
  });
}

void main() {
  test('scan probes the subnet and identifies by description', () async {
    final service = PixelaSubnetScanDiscoveryService(
      client: _scanClient(),
      subnetBases: () async => ['192.0.2'],
      probeTimeout: const Duration(seconds: 1),
    );
    final found = await service.discoverPixela();
    expect(found.map((d) => d.host), ['192.0.2.7']);
    expect(found.single.isPixela, isTrue);
    expect(found.single.modelName, 'POE-BR310L-SB1');
  });

  test('scan stops at the first subnet that yields a device', () async {
    final probed = <String>{};
    final client = MockClient((request) async {
      probed.add(request.url.host);
      if (request.url.host == '192.0.2.7' &&
          request.url.port == 49152 &&
          request.url.path == '/description.xml') {
        return http.Response(_pixelaXml, 200);
      }
      throw http.ClientException('no route to host', request.url);
    });
    final service = PixelaSubnetScanDiscoveryService(
      client: client,
      subnetBases: () async => ['192.0.2', '198.51.100'],
    );
    final found = await service.discoverPixela();
    expect(found.map((d) => d.host), ['192.0.2.7']);
    expect(probed.any((h) => h.startsWith('198.51.100.')), isFalse);
  });

  test('scan finds nothing on an empty subnet', () async {
    final service = PixelaSubnetScanDiscoveryService(
      client: _scanClient(),
      subnetBases: () async => ['198.51.100'],
    );
    expect(await service.discoverPixela(), isEmpty);
  });

  test('scan describe delegates to the describer', () async {
    final describer = _FakeDescriber();
    final service = PixelaSubnetScanDiscoveryService(
      client: _scanClient(),
      subnetBases: () async => ['192.0.2'],
      describer: describer,
    );
    final url = Uri.parse('http://192.0.2.7:49152/description.xml');
    final device = await service.describe(url);
    expect(device.host, '192.0.2.7');
    expect(describer.describedUrls, [url]);
  });

  group('CompositePixelaDiscoveryService', () {
    NasneDevice device(String host) => NasneDevice(
          host: host,
          descriptionUrl: Uri.parse('http://$host:49152/description.xml'),
          friendlyName: 'PIXELA Digital TV Tuner',
          modelName: 'POE-BR310L-SB1',
          manufacturer: 'PIXELA CORPORATION',
          udn: 'uuid:fake-$host',
          services: const {},
        );

    test('merges the results of every implementation', () async {
      final order = <String>[];
      final composite = CompositePixelaDiscoveryService([
        _StubPixelaDiscovery('ssdp', [device('192.0.2.7')], order),
        _StubPixelaDiscovery('scan', [device('192.0.2.9')], order),
      ]);
      final found = await composite.discoverPixela();
      expect(found.map((d) => d.host), ['192.0.2.7', '192.0.2.9']);
      expect(order, ['ssdp', 'scan']);
    });

    test('deduplicates a host reported by both', () async {
      final composite = CompositePixelaDiscoveryService([
        _StubPixelaDiscovery('ssdp', [device('192.0.2.7')], []),
        _StubPixelaDiscovery('scan', [device('192.0.2.7')], []),
      ]);
      final found = await composite.discoverPixela();
      expect(found.map((d) => d.host), ['192.0.2.7']);
    });

    test('describe delegates to the first implementation', () async {
      final first = _StubPixelaDiscovery('ssdp', const [], []);
      final composite = CompositePixelaDiscoveryService([
        first,
        _StubPixelaDiscovery('scan', const [], []),
      ]);
      final url = Uri.parse('http://192.0.2.7:49152/description.xml');
      await composite.describe(url);
      expect(first.describedUrls, [url]);
    });
  });
}

class _FakeDescriber implements DiscoveryService {
  final List<Uri> describedUrls = [];

  @override
  Future<NasneDevice> describe(Uri location) async {
    describedUrls.add(location);
    return NasneDevice(
      host: location.host,
      descriptionUrl: location,
      friendlyName: 'PIXELA Digital TV Tuner',
      modelName: 'POE-BR310L-SB1',
      manufacturer: 'PIXELA CORPORATION',
      udn: 'uuid:fake-1',
      services: const {},
    );
  }

  @override
  Future<List<NasneDevice>> discover({Duration timeout = Duration.zero}) =>
      throw UnimplementedError();
}

class _StubPixelaDiscovery implements PixelaDiscoveryService {
  _StubPixelaDiscovery(this.name, this.result, this.calls);

  final String name;
  final List<NasneDevice> result;
  final List<String> calls;
  final List<Uri> describedUrls = [];

  @override
  Future<List<NasneDevice>> discoverPixela({
    Duration timeout = Duration.zero,
  }) async {
    calls.add(name);
    return result;
  }

  @override
  Future<NasneDevice> describe(Uri location) async {
    describedUrls.add(location);
    return NasneDevice(
      host: location.host,
      descriptionUrl: location,
      friendlyName: 'PIXELA Digital TV Tuner',
      modelName: 'POE-BR310L-SB1',
      manufacturer: 'PIXELA CORPORATION',
      udn: 'uuid:fake-1',
      services: const {},
    );
  }
}
