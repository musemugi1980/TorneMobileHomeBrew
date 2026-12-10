/// Generic DTCP-IP live catalog (docs/generic-dtcp-live-design.md
/// section 4): the root walk over the real XA401 captures —
/// band detection, channel mapping, and res selection.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

const _xa401Udn = 'uuid:7e0ee826-1cb4-11e2-8dfc-A4DE26292E54';

String _fixture(String name) =>
    File('test/fixtures/$name').readAsStringSync();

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

String _didl(String inner) => '<DIDL-Lite '
    'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
    '$inner</DIDL-Lite>';

/// A recordings container's answer: one plain videoItem (a
/// recording), which must not turn the container into a band.
final _recordingDidl = _didl(
  '<item id="0/rec/all/1" parentID="0/rec">'
  '<dc:title>録画した番組</dc:title>'
  '<upnp:class>object.item.videoItem</upnp:class>'
  '<res protocolInfo="http-get:*:application/x-dtcp1;'
  'DTCP1HOST=192.0.2.30;DTCP1PORT=50000">'
  'http://192.0.2.30:50000/rec/1</res>'
  '</item>',
);

void main() {
  const registration = RegisteredGenericDtcp(
    host: '192.0.2.30',
    udn: _xa401Udn,
    friendlyName: 'J:COM LINK XA401',
    modelName: 'XA401',
    manufacturer: 'KDDI',
    descriptionUrl: 'http://192.0.2.30/description.xml',
  );

  GenericLiveCatalogService service(MockClient client) =>
      GenericLiveCatalogService(
        registration: registration,
        discovery: SsdpDiscoveryService(client: client),
        soap: SoapTransport(client: client),
      );

  test('the XA401 walk finds the terrestrial band and its channels',
      () async {
    final root = _fixture('didl_xa401_root.xml');
    final tb = _fixture('didl_xa401_tb.xml');
    final requested = <String>[];
    final client = MockClient((req) async {
      if (req.method == 'GET') {
        return http.Response(
          _fixture('upnp_description_xa401.xml'),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      }
      final objectId = RegExp(r'<ObjectID>([^<]*)</ObjectID>')
          .firstMatch(req.body)
          ?.group(1);
      requested.add(objectId ?? '');
      http.Response respond(String didl) => http.Response(
            _browseResponse(didl,
                totalMatches:
                    parseDidl(didl, 'test').containers.length +
                        parseDidl(didl, 'test').items.length),
            200,
            headers: {'content-type': 'text/xml; charset=utf-8'},
          );
      return switch (objectId) {
        '0' => respond(root),
        '0/tb' => respond(tb),
        '0/rec' => respond(_recordingDidl),
        _ => respond(_didl('')),
      };
    });

    final bands = await service(client).listLiveChannels();

    // Only the terrestrial band is served by this fixture set;
    // the recordings container is not a band, and the walk
    // never descends into it.
    expect(bands, hasLength(1));
    expect(requested, contains('0/rec'));
    expect(requested.where((id) => id.startsWith('0/rec/')), isEmpty);
    final band = bands.single;
    expect(band.containerId, '0/tb');
    expect(band.title, '地上デジタル');
    expect(band.channels, hasLength(5));

    final first = band.channels.first;
    expect(first.channelName, 'ＮＨＫ総合１・東京');
    expect(first.programTitle, startsWith('ＮＨＫニュース７'));
    expect(first.genre, 'ニュース／報道');
    expect(first.channelNr, 10110);
    // The identity rides in the '_' separated id query.
    expect(first.networkId, 0x7fe0);
    expect(first.transportStreamId, 0x7fe0);
    expect(first.serviceId, 0x400);
    expect(first.bandId, '0/tb');
    // The XA401 advertises no scheduled times for the current
    // programme.
    expect(first.programStart, isNull);
    expect(first.programEnd, isNull);

    expect(first.res, hasLength(3));
    final original = first.originalRes;
    expect(original, isNotNull);
    expect(original!.quality, isNull);
    expect(original.dtcpHost, '192.168.0.16');
    expect(original.dtcpPort, 56484);
    expect(first.mobileRes?.quality, 'mobile1');
    expect(first.res[2].quality, 'mobile2');
  });

  test('a device with no live band yields no bands', () async {
    final client = MockClient((req) async {
      if (req.method == 'GET') {
        return http.Response(
          _fixture('upnp_description_xa401.xml'),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      }
      final objectId = RegExp(r'<ObjectID>([^<]*)</ObjectID>')
          .firstMatch(req.body)
          ?.group(1);
      final didl = objectId == '0'
          ? _fixture('didl_xa401_root.xml')
          : _didl('');
      return http.Response(
        _browseResponse(didl,
            totalMatches: parseDidl(didl, 'test').containers.length),
        200,
        headers: {'content-type': 'text/xml; charset=utf-8'},
      );
    });
    expect(await service(client).listLiveChannels(), isEmpty);
  });

  group('res selection with vendor mobile variants', () {
    TitleRes res(String? quality) => TitleRes(
          url: quality == null
              ? 'http://192.0.2.30/ch'
              : 'http://192.0.2.30/ch?quality=$quality',
          protocolInfo: 'http-get:*:application/x-dtcp1:*',
          quality: quality,
        );

    test('original + mobile1 + mobile2 (the XA401 family)', () {
      final list = [res(null), res('mobile1'), res('mobile2')];
      expect(list.originalRes?.quality, isNull);
      expect(list.mobileRes?.quality, 'mobile1');
    });

    test('mobile variants only: original falls back to the first', () {
      final list = [res('mobile2'), res('mobile1')];
      expect(list.originalRes?.quality, 'mobile2');
      expect(list.mobileRes?.quality, 'mobile2');
    });

    test('the nasne family is unchanged', () {
      final list = [res('mobile'), res('dr')];
      expect(list.originalRes?.quality, 'dr');
      expect(list.mobileRes?.quality, 'mobile');
    });
  });
}
