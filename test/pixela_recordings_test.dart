/// PIXELA recordings (design section 11) against a
/// simulated device: the recordings container is found
/// in the root listing and its items are parsed from
/// DIDL in the shape the tunerctl survey measured.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/pixela_titles_screen.dart';

const _registration = RegisteredPixela(
  host: '192.0.2.57',
  udn: 'uuid:test-pixela',
  friendlyName: 'PIXELA Digital TV Tuner',
  modelName: 'POE-BR310L-SB1',
);

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

const _cds = 'urn:schemas-upnp-org:service:ContentDirectory:1';

const _didlRoot = '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
    '<container id="10" parentID="0" childCount="3">'
    '<dc:title>放送</dc:title>'
    '<upnp:class>object.container</upnp:class>'
    '</container>'
    '<container id="20" parentID="0" childCount="2">'
    '<dc:title>録画番組</dc:title>'
    '<upnp:class>object.container</upnp:class>'
    '</container>'
    '</DIDL-Lite>';

const _didlRecordings =
    '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" '
    'xmlns:at="urn:schemas-pixela.jp:metadata-1-0/">'
    '<item id="2001" parentID="20" restricted="1">'
    '<dc:title>古い録画</dc:title>'
    '<dc:date>2026-12-01T21:00:05</dc:date>'
    '<upnp:class>object.item.videoItem</upnp:class>'
    '<upnp:genre>ニュース</upnp:genre>'
    '<at:channelName>テスト局</at:channelName>'
    '<dc:description>古い説明文</dc:description>'
    '<res protocolInfo="http-get:*:video/X-atd1:*" '
    'duration="0:30:00.000" size="1000000000">'
    'http://192.0.2.57:50125/rec/2001.at1</res>'
    '</item>'
    '<item id="2002" parentID="20" restricted="1">'
    '<dc:title>新しい録画</dc:title>'
    '<dc:date>2026-12-05T19:00:03</dc:date>'
    '<upnp:class>object.item.videoItem</upnp:class>'
    '<upnp:genre>ドラマ</upnp:genre>'
    '<at:channelName>テスト局</at:channelName>'
    '<res protocolInfo="http-get:*:video/X-atd1:*" '
    'duration="1:00:00.000" size="2000000000">'
    'http://192.0.2.57:50125/rec/2002.at1</res>'
    '</item>'
    '</DIDL-Lite>';

class _Discovery implements PixelaDiscoveryService {
  @override
  Future<List<NasneDevice>> discoverPixela({
    Duration timeout = Duration.zero,
  }) =>
      throw UnimplementedError();

  @override
  Future<NasneDevice> describe(Uri location) async => NasneDevice(
        host: '192.0.2.57',
        descriptionUrl: location,
        friendlyName: 'PIXELA Digital TV Tuner',
        modelName: 'POE-BR310L-SB1',
        manufacturer: 'PIXELA CORPORATION',
        udn: 'uuid:test-pixela',
        services: {
          _cds: UpnpServiceInfo(
            serviceType: _cds,
            controlUrl: Uri.parse(
                'http://192.0.2.57:49152/upnp/control/ContentDirectory'),
          ),
        },
      );
}

http.Response _browseResponse(String body) {
  String arg(String name) {
    final m = RegExp('<$name>([^<]*)</$name>').firstMatch(body);
    return m?.group(1) ?? '';
  }

  final objectId = arg('ObjectID');
  final (didl, total) = switch (objectId) {
    '0' => (_didlRoot, 2),
    '20' => (_didlRecordings, 2),
    _ => ('<DIDL-Lite/>', 0),
  };
  final inner = '<Result>${_esc(didl)}</Result>'
      '<NumberReturned>2</NumberReturned>'
      '<TotalMatches>$total</TotalMatches><UpdateID>1</UpdateID>';
  return http.Response.bytes(
    utf8.encode('<?xml version="1.0"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
        '<s:Body><u:BrowseResponse xmlns:u="$_cds">'
        '$inner</u:BrowseResponse></s:Body></s:Envelope>'),
    200,
    headers: {'content-type': 'text/xml; charset="utf-8"'},
  );
}

PixelaRecordingService _service() => PixelaRecordingService(
      registration: _registration,
      discovery: _Discovery(),
      soap: SoapTransport(
        client: MockClient((req) async => _browseResponse(req.body)),
      ),
    );

class _FakeRecordingService extends PixelaRecordingService {
  _FakeRecordingService()
      : super(registration: _registration, discovery: _Discovery());

  final List<String> deleted = [];

  @override
  Future<void> deleteRecording(String id) async => deleted.add(id);
}

void main() {
  test('deleteRecording sends DestroyObject with the id', () async {
    String? seenBody;
    final service = PixelaRecordingService(
      registration: _registration,
      discovery: _Discovery(),
      soap: SoapTransport(
        client: MockClient((req) async {
          seenBody = req.body;
          return http.Response.bytes(
            utf8.encode('<?xml version="1.0"?>'
                '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
                '<s:Body><u:DestroyObjectResponse xmlns:u="$_cds">'
                '</u:DestroyObjectResponse></s:Body></s:Envelope>'),
            200,
            headers: {'content-type': 'text/xml; charset="utf-8'},
          );
        }),
      ),
    );
    await service.deleteRecording('200000000001');
    expect(seenBody, contains('DestroyObject'));
    expect(seenBody, contains('<ObjectID>200000000001</ObjectID>'));
  });

  test('lists recordings newest first with the measured fields', () async {
    final recordings = await _service().listRecordings();
    expect(recordings, hasLength(2));
    final newest = recordings.first;
    expect(newest.title, '新しい録画');
    expect(newest.recordedAt, DateTime.parse('2026-12-05T19:00:03'));
    expect(newest.duration, const Duration(hours: 1));
    expect(newest.sizeBytes, 2000000000);
    expect(newest.channelName, 'テスト局');
    expect(newest.genre, 'ドラマ');
    final oldest = recordings.last;
    expect(oldest.title, '古い録画');
    expect(oldest.description, '古い説明文');
    expect(oldest.duration, const Duration(minutes: 30));
  });

  test('a recording takes duration and size from the atDRM res',
      () {
    final doc = parseDidl(
      '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
      '<item id="2001" parentID="20" restricted="1">'
      '<dc:title>録画</dc:title>'
      '<res protocolInfo="http-get:*:application/vnd.dtcp:*" '
      'duration="0:10:00.000" size="111">'
      'http://192.0.2.57:50125/dtcp/2001</res>'
      '<res protocolInfo="http-get:*:video/X-atd1:*" '
      'duration="0:30:00.000" size="222">'
      'http://192.0.2.57:50125/rec/2001.at1</res>'
      '</item>'
      '</DIDL-Lite>',
      'test',
    );
    final recording = pixelaRecordingFromDidl(doc.items.single);
    expect(recording.duration, const Duration(minutes: 30));
    expect(recording.sizeBytes, 222);
  });

  testWidgets('the titles screen lists recordings and opens a detail',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pixelaRecordingsProvider(_registration).overrideWith(
            (ref) async => [
              const PixelaRecording(
                id: '2002',
                title: '新しい録画',
                channelName: 'テスト局',
                genre: 'ドラマ',
                description: '詳細の説明文',
              ),
            ],
          ),
        ],
        child: const MaterialApp(
          home: PixelaTitlesScreen(registration: _registration),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('新しい録画'), findsOneWidget);
    await tester.tap(find.text('新しい録画'));
    await tester.pumpAndSettle();
    expect(find.text('録画の詳細'), findsOneWidget);
    expect(find.text('詳細の説明文'), findsOneWidget);
    // No atDRM resource on this recording: no play button.
    expect(find.text('再生'), findsNothing);
  });

  testWidgets('the detail deletes after confirmation', (tester) async {
    final fake = _FakeRecordingService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pixelaRecordingServiceProvider(_registration)
              .overrideWith((ref) => fake),
        ],
        child: const MaterialApp(
          home: PixelaRecordingDetailPage(
            registration: _registration,
            recording: PixelaRecording(
              id: '200000000001',
              title: 'ニュース７',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('削除'));
    await tester.pumpAndSettle();
    expect(find.text('録画を削除'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(fake.deleted, ['200000000001']);
    expect(find.text('録画を削除しました'), findsOneWidget);
    // The page is the test's root route, so the pop after a
    // successful delete cannot happen here; the snack and
    // the service call are the observable effects.
  });

  testWidgets('the detail offers playback with an atDRM resource',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: PixelaRecordingDetailPage(
            registration: _registration,
            recording: PixelaRecording(
              id: '200000000001',
              title: 'ニュース７',
              res: [
                TitleRes(
                  url: 'http://192.0.2.62:50125/rec.0001.at1',
                  protocolInfo: 'http-get:*:video/X-atd1:*',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('再生'), findsOneWidget);
  });
}
