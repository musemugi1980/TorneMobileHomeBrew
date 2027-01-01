/// Generic DTCP-IP recordings catalog
/// (docs/generic-dtcp-live-design.md section 0, amended
/// 2026-12-29): the walk to the all-recordings container
/// over the real REGZA / XA401 captures, against a
/// MockClient.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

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

/// Two recording items as a device serves them in its
/// all-recordings container.
final _recordingsDidl = _didl(
  '<item id="rec/1" parentID="all">'
  '<dc:title>録画した番組その1</dc:title>'
  '<dc:date>2026-12-20T21:00:00</dc:date>'
  '<upnp:class>object.item.videoItem</upnp:class>'
  '<upnp:channelName>テスト放送</upnp:channelName>'
  '<res protocolInfo="http-get:*:application/x-dtcp1;'
  'DTCP1HOST=192.0.2.30;DTCP1PORT=50000" duration="0:30:00">'
  'http://192.0.2.30:50000/rec/1</res>'
  '</item>'
  '<item id="rec/2" parentID="all">'
  '<dc:title>録画した番組その2</dc:title>'
  '<dc:date>2026-12-21T22:00:00</dc:date>'
  '<upnp:class>object.item.videoItem</upnp:class>'
  '<res protocolInfo="http-get:*:application/x-dtcp1;'
  'DTCP1HOST=192.0.2.30;DTCP1PORT=50000" duration="1:00:00">'
  'http://192.0.2.30:50000/rec/2</res>'
  '</item>',
);

MockClient _client({
  required String descriptionFixture,
  required Map<String, String> pages,
  List<String>? requested,
}) {
  return MockClient((req) async {
    if (req.method == 'GET') {
      return http.Response(
        _fixture(descriptionFixture),
        200,
        headers: {'content-type': 'text/xml; charset=utf-8'},
      );
    }
    final objectId =
        RegExp(r'<ObjectID>([^<]*)</ObjectID>').firstMatch(req.body)?.group(1);
    requested?.add(objectId ?? '');
    final didl = pages[objectId] ?? _didl('');
    return http.Response(
      _browseResponse(
        didl,
        totalMatches: parseDidl(didl, 'test').containers.length +
            parseDidl(didl, 'test').items.length,
      ),
      200,
      headers: {'content-type': 'text/xml; charset=utf-8'},
    );
  });
}

BrowseGenericRecordingsCatalogService _service(
  MockClient client, {
  required String host,
  required String udn,
  required String descriptionUrl,
  List<GenericLiveBandRef> liveBands = const [],
}) {
  return BrowseGenericRecordingsCatalogService(
    registration: RegisteredGenericDtcp(
      host: host,
      udn: udn,
      friendlyName: 'test',
      modelName: 'test',
      manufacturer: 'test',
      descriptionUrl: descriptionUrl,
      liveBands: liveBands,
    ),
    discovery: SsdpDiscoveryService(client: client),
    soap: SoapTransport(client: client),
  );
}

void main() {
  test('the REGZA walk reaches the すべて container four levels down',
      () async {
    final requested = <String>[];
    final client = _client(
      descriptionFixture: 'upnp_description_dbrt1007.xml',
      requested: requested,
      pages: {
        '0': _fixture('didl_dbrt1007_root.xml'),
        'root/video/': _fixture('didl_dbrt1007_video.xml'),
        'root/video/RD_00020000/': _fixture('didl_dbrt1007_hdd.xml'),
        'root/video/RD_00020000/RD_00020001/':
            _fixture('didl_dbrt1007_recordings.xml'),
        'root/video/RD_00020000/RD_00020001/RD_00020002/':
            _recordingsDidl,
      },
    );
    final service = _service(
      client,
      host: '192.0.2.40',
      udn: 'uuid:dbrt1007-test',
      descriptionUrl: 'http://192.0.2.40:55247/dms/',
    );

    final recordings = await service.listRecordings();

    expect(recordings, hasLength(2));
    expect(recordings.first.title, '録画した番組その1');
    expect(recordings.first.channelName, 'テスト放送');
    expect(recordings.first.res.first.duration,
        const Duration(minutes: 30));
    // The all-recordings container was read, and nothing
    // below the live tuner container was ever browsed.
    expect(
      requested,
      contains('root/video/RD_00020000/RD_00020001/RD_00020002/'),
    );
    expect(
      requested.where(
        (id) =>
            id.startsWith('root/video/LIVE_TUNER/') &&
            id != 'root/video/LIVE_TUNER/',
      ),
      isEmpty,
    );
  });

  test('the XA401 0/rec container lists directly; the live band is '
      'not a recordings leaf', () async {
    final client = _client(
      descriptionFixture: 'upnp_description_xa401.xml',
      pages: {
        '0': _fixture('didl_xa401_root.xml'),
        '0/rec': _recordingsDidl,
        '0/tb': _fixture('didl_xa401_tb.xml'),
      },
    );
    final service = _service(
      client,
      host: '192.0.2.30',
      udn: 'uuid:7e0ee826-1cb4-11e2-8dfc-A4DE26292E54',
      descriptionUrl: 'http://192.0.2.30/description.xml',
    );

    final recordings = await service.listRecordings();

    expect(recordings, hasLength(2));
    expect(recordings.last.title, '録画した番組その2');
  });

  test('a folder lists the device order without the live bands', () async {
    final client = _client(
      descriptionFixture: 'upnp_description_xa401.xml',
      pages: {
        '0': _fixture('didl_xa401_root.xml'),
        '0/rec': _recordingsDidl,
        '0/tb': _fixture('didl_xa401_tb.xml'),
      },
    );
    final service = _service(
      client,
      host: '192.0.2.30',
      udn: 'uuid:7e0ee826-1cb4-11e2-8dfc-A4DE26292E54',
      descriptionUrl: 'http://192.0.2.30/description.xml',
      liveBands: const [
        GenericLiveBandRef(containerId: '0/tb', title: '地上デジタル'),
        GenericLiveBandRef(containerId: '0/bs', title: 'ＢＳデジタル'),
      ],
    );

    final root = await service.browseFolder(genericRecordingsRootId);
    expect(root.containers.map((c) => c.id), ['0/rec', '0/remux']);
    expect(root.items, isEmpty);
    expect((await service.browseFolder('0/rec')).items, hasLength(2));
    // Live channels never show up as recordings.
    expect((await service.browseFolder('0/tb')).items, isEmpty);
  });

  test('a REGZA folder keeps its series folders', () async {
    const id = 'root/video/RD_00020000/RD_00020001/';
    final service = _service(
      _client(
        descriptionFixture: 'upnp_description_dbrt1007.xml',
        pages: {id: _fixture('didl_dbrt1007_recordings.xml')},
      ),
      host: '192.0.2.40',
      udn: 'uuid:dbrt1007-test',
      descriptionUrl: 'http://192.0.2.40:55247/dms/',
    );
    final page = await service.browseFolder(id);
    expect(page.containers.map((c) => c.title).take(3), [
      'すべて',
      'ジャンル',
      'ワンピース',
    ]);
  });

  test('a device with no recordings leaf yields an empty list',
      () async {
    final client = _client(
      descriptionFixture: 'upnp_description_xa401.xml',
      pages: {
        '0': _fixture('didl_xa401_root.xml'),
        '0/tb': _fixture('didl_xa401_tb.xml'),
      },
    );
    final service = _service(
      client,
      host: '192.0.2.30',
      udn: 'uuid:7e0ee826-1cb4-11e2-8dfc-A4DE26292E54',
      descriptionUrl: 'http://192.0.2.30/description.xml',
    );

    expect(await service.listRecordings(), isEmpty);
  });
}
