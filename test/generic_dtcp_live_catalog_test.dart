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

  group('the REGZA DBR-T1007 walk (bands nested three levels down)', () {
    const regza = RegisteredGenericDtcp(
      host: '192.0.2.40',
      udn: 'uuid:a8231256-5b56-11e1-8c6f-ec21e5330266',
      friendlyName: 'DBR-T1007',
      modelName: 'DBRT7',
      manufacturer: 'TOSHIBA',
      descriptionUrl: 'http://192.0.2.40/description.xml',
    );

    test('finds the terrestrial band and never descends past the depth bound',
        () async {
      final pages = {
        '0': _fixture('didl_dbrt1007_root.xml'),
        'root/video/': _fixture('didl_dbrt1007_video.xml'),
        'root/video/RD_00020000/': _fixture('didl_dbrt1007_hdd.xml'),
        'root/video/RD_00020000/RD_00020001/':
            _fixture('didl_dbrt1007_recordings.xml'),
        'root/video/LIVE_TUNER/': _fixture('didl_dbrt1007_live_tuner.xml'),
        'root/video/LIVE_TUNER/TB/': _fixture('didl_dbrt1007_tb.xml'),
      };
      final requested = <String>[];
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
        requested.add(objectId ?? '');
        final didl = pages[objectId] ?? _didl('');
        final doc = parseDidl(didl, 'test');
        return http.Response(
          _browseResponse(didl,
              totalMatches: doc.containers.length + doc.items.length),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      });
      final catalog = GenericLiveCatalogService(
        registration: regza,
        discovery: SsdpDiscoveryService(client: client),
        soap: SoapTransport(client: client),
      );

      final bands = await catalog.listLiveChannels();

      // Only the terrestrial band is served by this fixture
      // set (BS / CS answer empty).
      expect(bands, hasLength(1));
      final band = bands.single;
      expect(band.containerId, 'root/video/LIVE_TUNER/TB/');
      expect(band.title, '地上デジタル');
      expect(band.channels, hasLength(5));
      final first = band.channels.first;
      expect(first.channelName, 'ＮＨＫ総合・東京');
      expect(first.channelNr, 10110);
      // The REGZA's channel ids are opaque: no ARIB identity.
      expect(first.networkId, isNull);
      expect(first.transportStreamId, isNull);
      expect(first.serviceId, isNull);
      expect(first.originalRes?.dtcpHost, '192.168.0.20');
      expect(first.originalRes?.dtcpPort, 58293);
      // The walk went down the tuner chain and the recordings
      // folders to the depth bound, and no further: the
      // series folders one level below the recordings list
      // (level 4) are never browsed.
      expect(requested, contains('root/video/LIVE_TUNER/TB/'));
      expect(requested,
          contains('root/video/RD_00020000/RD_00020001/'));
      expect(
        requested.where(
            (id) => id.startsWith('root/video/RD_00020000/RD_00020001/R')),
        isEmpty,
      );
    });

    test('a band below the depth bound is not found', () async {
      String container(String id, String childId) => _didl(
            '<container id="$childId" parentID="$id">'
            '<dc:title>c</dc:title>'
            '<upnp:class>object.container</upnp:class>'
            '</container>',
          );
      final channel = _didl(
        '<item id="ch1" parentID="D">'
        '<dc:title>番組</dc:title>'
        '<upnp:class>object.item.videoItem.videoBroadcast</upnp:class>'
        '<res protocolInfo="http-get:*:application/x-dtcp1;'
        'DTCP1HOST=192.0.2.40;DTCP1PORT=50000">'
        'http://192.0.2.40/ch</res>'
        '</item>',
      );
      final pages = {
        '0': container('0', 'A'),
        'A': container('A', 'B'),
        'B': container('B', 'C'),
        'C': container('C', 'D'),
        'D': channel,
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
        final didl = pages[objectId] ?? _didl('');
        final doc = parseDidl(didl, 'test');
        return http.Response(
          _browseResponse(didl,
              totalMatches: doc.containers.length + doc.items.length),
          200,
          headers: {'content-type': 'text/xml; charset=utf-8'},
        );
      });
      final catalog = GenericLiveCatalogService(
        registration: regza,
        discovery: SsdpDiscoveryService(client: client),
        soap: SoapTransport(client: client),
      );
      expect(await catalog.listLiveChannels(), isEmpty);
    });
  });

  test('the walk reads library folders once and bands fully', () async {
    String envelope(String didl, int returned, int total) =>
        '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
        '<s:Body>'
        '<u:BrowseResponse '
        'xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">'
        '<Result>${_escapeXml(didl)}</Result>'
        '<NumberReturned>$returned</NumberReturned>'
        '<TotalMatches>$total</TotalMatches>'
        '<UpdateID>0</UpdateID>'
        '</u:BrowseResponse>'
        '</s:Body></s:Envelope>';
    String channelItem(int n) =>
        '<item id="band/ch$n" parentID="band">'
        '<dc:title>番組$n</dc:title>'
        '<upnp:class>object.item.videoItem.videoBroadcast</upnp:class>'
        '<upnp:channelName>局$n</upnp:channelName>'
        '<res protocolInfo="http-get:*:application/x-dtcp1;'
        'DTCP1HOST=192.0.2.30;DTCP1PORT=50000">'
        'http://192.0.2.30/ch$n</res>'
        '</item>';
    final root = _didl(
      '<container id="lib" parentID="0">'
      '<dc:title>ライブラリ</dc:title>'
      '<upnp:class>object.container</upnp:class>'
      '</container>'
      '<container id="band" parentID="0">'
      '<dc:title>地上デジタル</dc:title>'
      '<upnp:class>object.container</upnp:class>'
      '</container>',
    );
    final libPage = _didl([
      for (var i = 0; i < 5; i++)
        '<item id="lib/r$i" parentID="lib">'
            '<dc:title>録画$i</dc:title>'
            '<upnp:class>object.item.videoItem</upnp:class>'
            '</item>',
    ].join());
    var libCalls = 0;
    var bandCalls = 0;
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
      final start = int.parse(RegExp(r'<StartingIndex>([^<]*)</StartingIndex>')
              .firstMatch(req.body)
              ?.group(1) ??
          '0');
      http.Response respond(String body) => http.Response(
            body,
            200,
            headers: {'content-type': 'text/xml; charset=utf-8'},
          );
      return switch (objectId) {
        '0' => respond(envelope(root, 2, 2)),
        // A deep library: every page claims a thousand
        // matches. A full walk would keep paging it; the
        // traversal must read it exactly once.
        'lib' => () {
            libCalls++;
            return respond(envelope(libPage, 5, 1000));
          }(),
        'band' => () {
            bandCalls++;
            return start == 0
                ? respond(
                    envelope(_didl(channelItem(1) + channelItem(2)), 2, 4))
                : respond(
                    envelope(_didl(channelItem(3) + channelItem(4)), 2, 4));
          }(),
        _ => respond(envelope(_didl(''), 0, 0)),
      };
    });

    final bands = await service(client).listLiveChannels();

    expect(libCalls, 1);
    // First page (band detection) + two full-read pages.
    expect(bandCalls, 3);
    expect(bands, hasLength(1));
    expect(bands.single.channels, hasLength(4));
    expect(bands.single.channels.last.channelName, '局4');
  });

  group('hasLiveBand (the registration proof)', () {
    DlnaMetadataService metadata(MockClient client) => DlnaMetadataService(
          soap: SoapTransport(client: client),
          controlUrl: Uri.parse('http://192.0.2.30/cds'),
        );

    MockClient clientFor(
      Map<String, String> pages, {
      required List<String> requested,
      required List<String> counts,
    }) =>
        MockClient((req) async {
          final objectId = RegExp(r'<ObjectID>([^<]*)</ObjectID>')
              .firstMatch(req.body)
              ?.group(1);
          requested.add(objectId ?? '');
          counts.add(RegExp(r'<RequestedCount>([^<]*)</RequestedCount>')
                  .firstMatch(req.body)
                  ?.group(1) ??
              '');
          final didl = pages[objectId] ?? _didl('');
          final doc = parseDidl(didl, 'test');
          return http.Response(
            _browseResponse(didl,
                totalMatches: doc.containers.length + doc.items.length),
            200,
            headers: {'content-type': 'text/xml; charset=utf-8'},
          );
        });

    test('stops at the first band, reading first pages only', () async {
      final requested = <String>[];
      final counts = <String>[];
      final client = clientFor(
        {
          '0': _fixture('didl_xa401_root.xml'),
          '0/tb': _fixture('didl_xa401_tb.xml'),
        },
        requested: requested,
        counts: counts,
      );
      expect(await hasLiveBand(metadata(client)), isTrue);
      // Root, then the level-1 containers in listed order up
      // to the terrestrial band; BS / remux are never read.
      expect(requested, ['0', '0/rec', '0/tb']);
      expect(counts, everyElement('500'));
    });

    test('reaches the REGZA band without walking the whole tree',
        () async {
      final requested = <String>[];
      final counts = <String>[];
      final client = clientFor(
        {
          '0': _fixture('didl_dbrt1007_root.xml'),
          'root/video/': _fixture('didl_dbrt1007_video.xml'),
          'root/video/RD_00020000/': _fixture('didl_dbrt1007_hdd.xml'),
          'root/video/LIVE_TUNER/':
              _fixture('didl_dbrt1007_live_tuner.xml'),
          'root/video/LIVE_TUNER/TB/': _fixture('didl_dbrt1007_tb.xml'),
        },
        requested: requested,
        counts: counts,
      );
      expect(await hasLiveBand(metadata(client)), isTrue);
      expect(requested.last, 'root/video/LIVE_TUNER/TB/');
      expect(requested.length, lessThanOrEqualTo(10));
      expect(requested, isNot(contains('root/video/LIVE_TUNER/BS/')));
    });

    test('false when no band exists', () async {
      final requested = <String>[];
      final counts = <String>[];
      final client = clientFor(
        {'0': _fixture('didl_xa401_root.xml')},
        requested: requested,
        counts: counts,
      );
      expect(await hasLiveBand(metadata(client)), isFalse);
    });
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
