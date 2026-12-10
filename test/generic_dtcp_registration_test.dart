/// Generic DTCP-IP device identification, registration service
/// and store (docs/generic-dtcp-live-design.md sections 2 / 3).
///
/// The description and DIDL fixtures are the real J:COM LINK
/// XA401 captures (pydtcpip dump, 2026-12-10): the root
/// container listing and the terrestrial band's channel items.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

const _xa401Udn = 'uuid:7e0ee826-1cb4-11e2-8dfc-A4DE26292E54';
final _descriptionUrl = Uri.parse('http://192.0.2.30/description.xml');

String _fixture(String name) =>
    File('test/fixtures/$name').readAsStringSync();

NasneDevice _xa401Device() =>
    parseDeviceDescription(_fixture('upnp_description_xa401.xml'),
        _descriptionUrl);

String _escapeXml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

String _browseResponse(String didl, {required int totalMatches}) {
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
      '<s:Body>'
      '<u:BrowseResponse '
      'xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">'
      '<Result>${_escapeXml(didl)}</Result>'
      '<NumberReturned>$totalMatches</NumberReturned>'
      '<TotalMatches>$totalMatches</TotalMatches>'
      '<UpdateID>0</UpdateID>'
      '</u:BrowseResponse>'
      '</s:Body></s:Envelope>';
}

const _emptyDidl = '<DIDL-Lite '
    'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
    '</DIDL-Lite>';

/// A MockClient answering as the XA401: GET returns the real
/// description, Browse POSTs are dispatched by ObjectID to the
/// real root / terrestrial DIDLs (or to empty / band-less
/// variants for the negative cases).
MockClient _deviceClient({bool withBand = true, bool bandHasChannels = true}) {
  final root = _fixture('didl_xa401_root.xml');
  final tb = _fixture('didl_xa401_tb.xml');
  final rootCount = parseDidl(root, 'test').containers.length;
  final tbDoc = parseDidl(tb, 'test');
  return MockClient((req) async {
    if (req.method == 'GET') {
      return http.Response(
        _fixture('upnp_description_xa401.xml'),
        200,
        headers: {'content-type': 'text/xml; charset=utf-8'},
      );
    }
    expect(req.headers['SOAPACTION'], contains('Browse'));
    final objectId =
        RegExp(r'<ObjectID>([^<]*)</ObjectID>').firstMatch(req.body)?.group(1);
    switch (objectId) {
      case '0':
        return http.Response(
          _browseResponse(root, totalMatches: rootCount),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      case '0/tb':
        if (!withBand) {
          return http.Response(
            _browseResponse(_emptyDidl, totalMatches: 0),
            200,
            headers: {'content-type': 'text/xml; charset=utf-8'},
          );
        }
        return http.Response(
          _browseResponse(bandHasChannels ? tb : _emptyDidl,
              totalMatches:
                  bandHasChannels ? tbDoc.items.length : 0),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      default:
        return http.Response(
          _browseResponse(_emptyDidl, totalMatches: 0),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
    }
  });
}

BrowseGenericDtcpRegistrationService _service(MockClient client) =>
    BrowseGenericDtcpRegistrationService(client: client);

void main() {
  group('identification', () {
    test('the XA401 description is a generic DTCP-IP device', () {
      final device = _xa401Device();
      expect(device.isNasne, isFalse);
      expect(device.isPixela, isFalse);
      expect(device.isGenericDtcp, isTrue);
      expect(device.modelName, 'XA401');
      expect(device.manufacturer, 'KDDI');
      expect(device.udn, _xa401Udn);
      // The control URLs are relative in the real description
      // (no URLBase) and resolve against the description origin.
      expect(
        device.controlUrl(contentDirectoryServiceType),
        Uri.parse('http://192.0.2.30/UD/7e0ee826-1cb4-11e2-8dfc-A4DE26292E54?0'),
      );
    });

    test('a nasne and a PIXELA tuner are not generic devices', () {
      final nasne = parseDeviceDescription(
        _fixture('upnp_description.xml'),
        Uri.parse('http://192.0.2.1:58888/'),
      );
      expect(nasne.isGenericDtcp, isFalse);
      final pixela = parseDeviceDescription(
        _fixture('upnp_description_pixela.xml'),
        Uri.parse('http://192.0.2.2:49152/description.xml'),
      );
      expect(pixela.isGenericDtcp, isFalse);
    });

    test('isLiveChannelItem reads the videoBroadcast class', () {
      DidlItem item(String cls) => DidlItem(
            id: 'x',
            parentId: '0',
            title: 't',
            properties: {'upnp:class': cls},
          );
      expect(
        isLiveChannelItem(item('object.item.videoItem.videoBroadcast')),
        isTrue,
      );
      expect(
        isLiveChannelItem(item('object.item.videoItem')),
        isFalse,
      );
      expect(
        isLiveChannelItem(
            const DidlItem(id: 'x', parentId: '0', title: 't')),
        isFalse,
      );
    });
  });

  group('BrowseGenericDtcpRegistrationService.register', () {
    test('succeeds when a band holds live channels', () async {
      final reg = await _service(_deviceClient()).register(_xa401Device());
      expect(reg.host, '192.0.2.30');
      expect(reg.udn, _xa401Udn);
      expect(reg.modelName, 'XA401');
      expect(reg.manufacturer, 'KDDI');
      expect(reg.friendlyName, startsWith('J:COM LINK XA401'));
      expect(reg.descriptionUrl, _descriptionUrl.toString());
      expect(reg.registeredAt, isNotNull);
      // The band locations are remembered for the catalog.
      expect(reg.liveBands, hasLength(1));
      expect(reg.liveBands.single.containerId, '0/tb');
      expect(reg.liveBands.single.title, '地上デジタル');
    });

    test('succeeds for the REGZA DBR-T1007 (bands three levels down)',
        () async {
      final device = parseDeviceDescription(
        _fixture('upnp_description_dbrt1007.xml'),
        Uri.parse('http://192.0.2.40/description.xml'),
      );
      expect(device.isGenericDtcp, isTrue);
      final pages = {
        '0': _fixture('didl_dbrt1007_root.xml'),
        'root/video/': _fixture('didl_dbrt1007_video.xml'),
        'root/video/LIVE_TUNER/': _fixture('didl_dbrt1007_live_tuner.xml'),
        'root/video/LIVE_TUNER/TB/': _fixture('didl_dbrt1007_tb.xml'),
      };
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response(
            _fixture('upnp_description_dbrt1007.xml'),
            200,
            headers: {'content-type': 'text/xml; charset=utf-8'},
          );
        }
        final objectId = RegExp(r'<ObjectID>([^<]*)</ObjectID>')
            .firstMatch(req.body)
            ?.group(1);
        final didl = pages[objectId] ??
            '<DIDL-Lite '
                'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
                'xmlns:dc="http://purl.org/dc/elements/1.1/" '
                'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
                '</DIDL-Lite>';
        final doc = parseDidl(didl, 'test');
        return http.Response(
          _browseResponse(didl,
              totalMatches: doc.containers.length + doc.items.length),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      });
      final reg = await _service(client).register(device);
      expect(reg.modelName, 'DBRT7');
      expect(reg.manufacturer, 'TOSHIBA');
      expect(reg.udn, 'uuid:a8231256-5b56-11e1-8c6f-ec21e5330266');
      expect(reg.descriptionUrl, 'http://192.0.2.40/description.xml');
      // Only the terrestrial band is served by this fixture
      // set; its location is remembered for the catalog.
      expect(reg.liveBands, hasLength(1));
      expect(reg.liveBands.single.containerId,
          'root/video/LIVE_TUNER/TB/');
      expect(reg.liveBands.single.title, '地上デジタル');
    });

    test('the remembered band locations survive a JSON round trip', () {
      const reg = RegisteredGenericDtcp(
        host: '192.0.2.40',
        udn: 'uuid:regza-1',
        friendlyName: 'DBR-T1007',
        modelName: 'DBRT7',
        manufacturer: 'TOSHIBA',
        descriptionUrl: 'http://192.0.2.40/description.xml',
        liveBands: [
          GenericLiveBandRef(
            containerId: 'root/video/LIVE_TUNER/TB/',
            title: '地上デジタル',
          ),
          GenericLiveBandRef(
            containerId: 'root/video/LIVE_TUNER/BS/',
            title: 'ＢＳデジタル',
          ),
        ],
      );
      final restored = RegisteredGenericDtcp.fromJson(reg.toJson());
      expect(restored.liveBands, hasLength(2));
      expect(restored.liveBands[1].containerId,
          'root/video/LIVE_TUNER/BS/');
      expect(restored.liveBands[1].title, 'ＢＳデジタル');
      // A record written before the field existed reads as
      // no remembered locations.
      final legacy = RegisteredGenericDtcp.fromJson({
        'host': '192.0.2.40',
        'descriptionUrl': 'http://192.0.2.40/description.xml',
      });
      expect(legacy.liveBands, isEmpty);
    });

    test('rejects a device with no live band', () async {
      await expectLater(
        _service(_deviceClient(withBand: false)).register(_xa401Device()),
        throwsA(isA<NasneError>().having((e) => e.category, 'category',
            NasneErrorCategory.validation)),
      );
    });

    test('rejects a nasne without touching the network', () async {
      final nasne = parseDeviceDescription(
        _fixture('upnp_description.xml'),
        Uri.parse('http://192.0.2.1:58888/'),
      );
      final client = MockClient((req) async => http.Response('', 500));
      await expectLater(
        _service(client).register(nasne),
        throwsA(isA<NasneError>().having((e) => e.category, 'category',
            NasneErrorCategory.validation)),
      );
    });
  });

  group('BrowseGenericDtcpRegistrationService.verify', () {
    RegisteredGenericDtcp reg({String udn = _xa401Udn}) =>
        RegisteredGenericDtcp(
          host: '192.0.2.30',
          udn: udn,
          friendlyName: 'J:COM LINK XA401',
          modelName: 'XA401',
          manufacturer: 'KDDI',
          descriptionUrl: _descriptionUrl.toString(),
        );

    test('true when the description and the band both answer', () async {
      expect(await _service(_deviceClient()).verify(reg()), isTrue);
    });

    test('false when the band no longer has channels', () async {
      expect(
        await _service(_deviceClient(bandHasChannels: false)).verify(reg()),
        isFalse,
      );
    });

    test('false when the answering device has another UDN', () async {
      expect(
        await _service(_deviceClient()).verify(reg(udn: 'uuid:other')),
        isFalse,
      );
    });

    test('false when the description read is refused', () async {
      final client = MockClient((req) async => http.Response('no', 404));
      expect(await _service(client).verify(reg()), isFalse);
    });
  });

  group('RegisteredGenericDtcp JSON', () {
    test('round-trips every field', () {
      final reg = RegisteredGenericDtcp(
        host: '192.0.2.30',
        udn: _xa401Udn,
        friendlyName: 'J:COM LINK XA401',
        modelName: 'XA401',
        manufacturer: 'KDDI',
        descriptionUrl: _descriptionUrl.toString(),
        serialNumber: 'A4DE26292E54',
        registeredAt: DateTime.utc(2026, 12, 10),
      );
      final back = RegisteredGenericDtcp.fromJson(reg.toJson());
      expect(back.host, reg.host);
      expect(back.udn, reg.udn);
      expect(back.friendlyName, reg.friendlyName);
      expect(back.modelName, reg.modelName);
      expect(back.manufacturer, reg.manufacturer);
      expect(back.descriptionUrl, reg.descriptionUrl);
      expect(back.serialNumber, reg.serialNumber);
      expect(back.registeredAt, reg.registeredAt);
    });
  });

  group('GenericDtcpRegistrationStore', () {
    RegisteredGenericDtcp reg({String host = '192.0.2.30'}) =>
        RegisteredGenericDtcp(
          host: host,
          udn: _xa401Udn,
          friendlyName: 'J:COM LINK XA401',
          modelName: 'XA401',
          manufacturer: 'KDDI',
          descriptionUrl: _descriptionUrl.toString(),
        );

    test('in-memory store replaces by UDN and removes', () async {
      final store = InMemoryGenericDtcpRegistrationStore();
      await store.save(reg());
      await store.save(reg(host: '192.0.2.31'));
      final all = await store.loadAll();
      expect(all, hasLength(1));
      expect(all.single.host, '192.0.2.31');
      await store.remove(_xa401Udn);
      expect(await store.loadAll(), isEmpty);
    });

    test('JSON file store persists across instances', () async {
      final dir = await Directory.systemTemp.createTemp('generic_dtcp');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/generic_dtcp_registrations.json');
      await JsonFileGenericDtcpRegistrationStore(file).save(reg());
      final loaded =
          await JsonFileGenericDtcpRegistrationStore(file).loadAll();
      expect(loaded, hasLength(1));
      expect(loaded.single.descriptionUrl, _descriptionUrl.toString());
      expect(loaded.single.modelName, 'XA401');
    });
  });
}
