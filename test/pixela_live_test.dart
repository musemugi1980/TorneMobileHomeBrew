/// PIXELA live catalog + playback engine (design section 5)
/// against a simulated device: the pairing mirror from the
/// pairing tests plus the tuner-control actions and a
/// ContentDirectory Browse in the real device's DIDL shape.
/// The stream connector is a fake — no sockets are opened.
/// All keys and identities are synthetic dummies.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

final _keys = AtdrmKeys(
  kInt: List.generate(16, (i) => i * 7 + 1),
  kStore: '0123456789abcdef'.codeUnits,
);

AtdrmRandomBytes _makeRand(String tag) {
  var counter = 0;
  return (n) {
    final out = <int>[];
    while (out.length < n) {
      final ctr = ByteData(4)..setUint32(0, counter, Endian.big);
      out.addAll(md5Bytes([...tag.codeUnits, ...ctr.buffer.asUint8List()]));
      counter++;
    }
    return Uint8List.fromList(out.sublist(0, n));
  };
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

const _didlChildren = '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
    '<item id="100400" parentID="10" restricted="1">'
    '<dc:title>ＮＨＫ総合１・東京</dc:title>'
    '<upnp:class>object.item.videoItem</upnp:class>'
    '<res protocolInfo="http-get:*:video/X-atd1:*">'
    'http://192.0.2.57:50125/live.TB.557.7fe0.0400.at1</res>'
    '</item>'
    '<item id="100801" parentID="10" restricted="1">'
    '<dc:title>ＴＢＳ１・東京</dc:title>'
    '<upnp:class>object.item.videoItem</upnp:class>'
    '<res protocolInfo="http-get:*:video/X-atd1:*">'
    'http://192.0.2.57:50125/live.TB.533.7fe0.0401.at1</res>'
    '</item>'
    '</DIDL-Lite>';

const _didlMetadata = '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
    '<container id="10" parentID="0" childCount="21">'
    '<dc:title>地デジ</dc:title>'
    '<upnp:class>object.container</upnp:class>'
    '</container>'
    '</DIDL-Lite>';

/// Mirror-image device for pairing (as in pixela_pairing_test)
/// plus the tuner-control and Browse actions.
class _Device {
  _Device(this._rand);

  final AtdrmRandomBytes _rand;
  final deviceKey = Uint8List.fromList(List.generate(16, (i) => 0xA0 + i));
  late final bDev = buildDeviceInfoBlock(
      0x11223344, 'SIMULATED-TUNER!'.codeUnits, 'DEVICE-ID-000001'.codeUnits);
  Uint8List? p;
  bool registered = false;
  int registCount = 0;
  String? tunedWave;
  String? tunedFrequency;

  /// X_GetOfdmTunerInfo faults (501) this many times before it
  /// answers — the real device does this right after tuning.
  int ofdmFaultsLeft = 0;

  /// Mutual-auth state for X_ExchangeInfo (design section
  /// 17). The keepalive test reports a stream header built
  /// from these values through its fake connector.
  final streamBaseKey =
      Uint8List.fromList(List.generate(16, (i) => 0x50 + i));
  final streamCounterSeed = 0x0BADBEEF;
  int? _exchangeCtr;
  Uint8List? _exchangeX;
  int exchangeCount = 0;
  final exchangeInfos = <String>[];

  String _respond(List<int> rClient, List<int> plainData) {
    final rDev = _rand(16);
    final iv = _rand(16);
    final k = md5Bytes([...rClient, ...rDev, ..._keys.kInt]);
    final header = Uint8List.fromList([...Uint8List(4), ...rDev, ...iv]);
    final trailer = md5Bytes([...header.sublist(0, 36), ...plainData]);
    final ct = atdrmAesCbcEncrypt(k, iv, [...plainData, ...trailer]);
    return atdrmBytesToHex([...header, ...ct]);
  }

  String _round1(String requestHex) {
    final req = atdrmHexToBytes(requestHex);
    final r1 = req.sublist(0, 16);
    p = _rand(16);
    return _respond(r1, [...deviceKey, ...bDev, ...p!]);
  }

  String _round2(String requestHex) {
    final req = atdrmHexToBytes(requestHex);
    final r5 = req.sublist(0, 16);
    final r6 = req.sublist(16, 32);
    final plain = atdrmAesCbcDecrypt(
        md5Bytes([...r5, ..._keys.kInt]), r6, req.sublist(32, 144));
    if (plain.sublist(80, 96).join(',') != p?.join(',')) {
      throw StateError('device rejects this resume');
    }
    return _respond(r5, [...deviceKey, ...bDev]);
  }

  http.Response handle(http.Request req) {
    final body = req.body;
    http.Response envelope(String urn, String action, String inner) =>
        http.Response.bytes(
          utf8.encode('<?xml version="1.0"?>'
              '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
              '<s:Body><u:${action}Response xmlns:u="$urn">'
              '$inner</u:${action}Response></s:Body></s:Envelope>'),
          200,
          headers: {'content-type': 'text/xml; charset="utf-8"'},
        );
    String arg(String name) {
      final m = RegExp('<$name>([^<]*)</$name>').firstMatch(body);
      return m?.group(1) ?? '';
    }

    const ctrl = pixelaAirTunerControlServiceType;
    if (body.contains('X_RegistClientID')) {
      registered = true;
      registCount++;
      return envelope(ctrl, 'X_RegistClientID', '<Res>1</Res><Clnum>1</Clnum>');
    }
    if (body.contains('X_VerifyClientID')) {
      return envelope(ctrl, 'X_VerifyClientID',
          '<Res>${registered ? 1 : 0}</Res><Clnum>1</Clnum>');
    }
    if (body.contains('X_DeleteClientID')) {
      registered = false;
      return envelope(ctrl, 'X_DeleteClientID', '');
    }
    if (body.contains('X_RequestPairing')) {
      return envelope(ctrl, 'X_RequestPairing',
          '<Response>${_round1(arg('Request'))}</Response>');
    }
    if (body.contains('X_AuthenticatePairing')) {
      try {
        return envelope(ctrl, 'X_AuthenticatePairing',
            '<Response>${_round2(arg('Request'))}</Response>');
      } on StateError {
        return http.Response('rejected', 500);
      }
    }
    if (body.contains('X_ExchangeInfo')) {
      final info = arg('ClientInformation');
      exchangeInfos.add(info);
      exchangeCount++;
      _exchangeX ??= streamBaseKey;
      _exchangeCtr =
          ((_exchangeCtr ?? streamCounterSeed) + 1) & 0xFFFFFFFF;
      final req = atdrmHexToBytes(info);
      final rm = req.sublist(16, 32);
      final be = ByteData(4)..setUint32(0, _exchangeCtr!, Endian.big);
      final beBytes = be.buffer.asUint8List();
      final expectD = md5Bytes([...beBytes, ..._exchangeX!, ...p!]);
      final rdev = _rand(16);
      // A client D that does not verify earns a zero
      // digest back, so the engine-side acceptance fails
      // and the same information comes again next tick.
      final ok = req.sublist(0, 16).join(',') == expectD.join(',');
      final ddev = ok
          ? md5Bytes([...beBytes, ...rm, ...p!])
          : Uint8List(16);
      if (ok) _exchangeX = rdev;
      return envelope(ctrl, 'X_ExchangeInfo',
          '<ServerInformation>'
          '${atdrmBytesToHex([...ddev, ...rdev])}'
          '</ServerInformation>');
    }
    if (body.contains('X_GetTranscodeSetting')) {
      return envelope(ctrl, 'X_GetTranscodeSetting',
          '<Resolution>1280x720</Resolution>'
          '<VideoBitrate>6000,6000,5500,5000</VideoBitrate>'
          '<DualMonoral>LL</DualMonoral>');
    }
    if (body.contains('X_SetTuning')) {
      tunedWave = arg('BroadcastWave');
      tunedFrequency = arg('Frequency');
      return envelope(ctrl, 'X_SetTuning', '');
    }
    if (body.contains('X_GetOfdmTunerInfo')) {
      if (ofdmFaultsLeft > 0) {
        ofdmFaultsLeft--;
        return http.Response.bytes(
          utf8.encode('<?xml version="1.0"?>'
              '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
              '<s:Body><s:Fault><faultcode>s:Client</faultcode>'
              '<faultstring>UPnPError</faultstring><detail>'
              '<UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
              '<errorCode>501</errorCode>'
              '<errorDescription>Action Failed</errorDescription>'
              '</UPnPError></detail></s:Fault></s:Body></s:Envelope>'),
          500,
          headers: {'content-type': 'text/xml; charset="utf-8"'},
        );
      }
      return envelope(ctrl, 'X_GetOfdmTunerInfo',
          '<Frequency>557</Frequency><Cn>25.5</Cn>');
    }
    if (body.contains('Browse')) {
      const cds = 'urn:schemas-upnp-org:service:ContentDirectory:1';
      final didl =
          body.contains('BrowseMetadata') ? _didlMetadata : _didlChildren;
      return envelope(cds, 'Browse',
          '<Result>${_esc(didl)}</Result><NumberReturned>2</NumberReturned>');
    }
    return http.Response('unknown action', 500);
  }
}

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
          pixelaAirTunerControlServiceType: UpnpServiceInfo(
            serviceType: pixelaAirTunerControlServiceType,
            controlUrl: Uri.parse(
                'http://192.0.2.57:49152/upnp/control/X_AirTunerControl'),
          ),
          'urn:schemas-upnp-org:service:ContentDirectory:1': UpnpServiceInfo(
            serviceType: 'urn:schemas-upnp-org:service:ContentDirectory:1',
            controlUrl: Uri.parse(
                'http://192.0.2.57:49152/upnp/control/ContentDirectory'),
          ),
        },
      );
}

class _FakeSession implements PlaybackSession {
  @override
  Uri get mediaUri => Uri.parse('http://127.0.0.1:9/stream.ts');

  @override
  Future<void> stop() async {}
}

const _registration = RegisteredPixela(
  host: '192.0.2.57',
  udn: 'uuid:test-pixela',
  friendlyName: 'PIXELA Digital TV Tuner',
  modelName: 'POE-BR310L-SB1',
);

void main() {
  test('catalog lists the terrestrial band from Browse', () async {
    final device = _Device(_makeRand('device'));
    final catalog = PixelaLiveCatalog(
      registration: _registration,
      discovery: _Discovery(),
      soap: SoapTransport(
          client: MockClient((req) async => device.handle(req))),
    );
    final bands = await catalog.listLiveChannels();
    expect(bands, hasLength(1));
    expect(bands.single.title, '地デジ');
    expect(bands.single.channels, hasLength(2));
    expect(bands.single.channels.first.programTitle, 'ＮＨＫ総合１・東京');
    expect(bands.single.channels.first.res.single.url,
        'http://192.0.2.57:50125/live.TB.557.7fe0.0400.at1');
  });

  test('catalog reads the PIX-BR310W broken DIDL and prefers the '
      'atDRM res', () async {
    // The 310W firmware's DIDL is not well-formed (raw
    // quotes inside protocolInfo) and lists a DTCP res
    // before the atDRM one (design section 12).
    const didl310w = '<DIDL-Lite '
        'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" '
        'xmlns:at="urn:schemas-pixela.jp:elements-1-0/">'
        '<item id="100400" parentID="10" restricted="1">'
        '<dc:title>ＮＨＫ総合１・東京</dc:title>'
        '<upnp:class>object.item.videoItem</upnp:class>'
        '<at:networkID>0x7fe0</at:networkID>'
        '<at:transportStreamID>0x7fe0</at:transportStreamID>'
        '<at:serviceID>0x0400</at:serviceID>'
        '<res protocolInfo="http-get:*:application/vnd.dtcp:*">'
        'http://192.0.2.62:50125/dtcp/100400</res>'
        '<res protocolInfo="http-get:*:video/X-atd1:*:'
        'CONTENTFORMAT="video/X-atf1"">'
        'http://192.0.2.62:50125/live.TB.557.7fe0.0400.at1</res>'
        '</item>'
        '</DIDL-Lite>';
    final catalog = PixelaLiveCatalog(
      registration: _registration,
      discovery: _Discovery(),
      soap: SoapTransport(
        client: MockClient((req) async {
          final didl =
              req.body.contains('BrowseMetadata') ? _didlMetadata : didl310w;
          const cds = 'urn:schemas-upnp-org:service:ContentDirectory:1';
          return http.Response.bytes(
            utf8.encode('<?xml version="1.0"?>'
                '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
                '<s:Body><u:BrowseResponse xmlns:u="$cds">'
                '<Result>${_esc(didl)}</Result>'
                '<NumberReturned>1</NumberReturned>'
                '<TotalMatches>1</TotalMatches>'
                '</u:BrowseResponse></s:Body></s:Envelope>'),
            200,
            headers: {'content-type': 'text/xml; charset="utf-8"'},
          );
        }),
      ),
    );
    final bands = await catalog.listLiveChannels();
    final channel = bands.single.channels.single;
    expect(channel.programTitle, 'ＮＨＫ総合１・東京');
    expect(channel.networkId, 0x7fe0);
    expect(channel.serviceId, 0x0400);
    expect(channel.originalRes?.url,
        'http://192.0.2.62:50125/live.TB.557.7fe0.0400.at1');
  });

  group('engine', () {
    late _Device device;
    late PixelaPairingService pairing;
    late InMemoryPairingSessionStore store;
    late InMemoryAtdrmKeyStore keyStore;
    late List<Map<String, Object?>> connectCalls;
    int connectFailures = 0;

    PixelaPlaybackEngine engine() => PixelaPlaybackEngine(
          registration: _registration,
          discovery: _Discovery(),
          keyStore: keyStore,
          pairingService: pairing,
          sessionStore: store,
          tunerControl: PixelaTunerControl(
            soap: SoapTransport(
                client: MockClient((req) async => device.handle(req))),
          ),
          streamConnector: (
              {required host,
              required port,
              required requestTarget,
              required session}) async {
            connectCalls.add({
              'host': host,
              'port': port,
              'target': requestTarget,
              'clientId': session.clientId,
            });
            if (connectFailures > 0) {
              connectFailures--;
              throw const AtdrmUpstreamException(503);
            }
            return PixelaStreamSession(
                playback: _FakeSession(), headerInfo: null);
          },
          lockPollInterval: Duration.zero,
          lockPollAttempts: 4,
        );

    setUp(() async {
      device = _Device(_makeRand('device'));
      pairing = PixelaPairingService(
        soap: SoapTransport(
            client: MockClient((req) async => device.handle(req))),
        rand: _makeRand('svc'),
      );
      store = InMemoryPairingSessionStore();
      keyStore = InMemoryAtdrmKeyStore();
      await keyStore.save(kInt: _keys.kInt, kStore: _keys.kStore);
      connectCalls = [];
      connectFailures = 0;
    });

    Future<LiveChannel> channel() async {
      final catalog = PixelaLiveCatalog(
        registration: _registration,
        discovery: _Discovery(),
        soap: SoapTransport(
            client: MockClient((req) async => device.handle(req))),
      );
      final bands = await catalog.listLiveChannels();
      return bands.single.channels.first;
    }

    test('start tunes, builds the measured target and connects', () async {
      final ch = await channel();
      // The real device faults the first OFDM polls after
      // tuning; the start must ride over them.
      device.ofdmFaultsLeft = 2;
      final session = await engine().startLivePlayback(ch, ch.res.single);
      expect(session.mediaUri.host, '127.0.0.1');
      expect(device.tunedWave, 'tb');
      expect(device.tunedFrequency, '557');
      expect(connectCalls, hasLength(1));
      expect(connectCalls.single['host'], '192.0.2.57');
      expect(connectCalls.single['port'], 50125);
      expect(
        connectCalls.single['target'],
        'live.TB.557.7fe0.0400.at1&resolution=1280x720'
        '&videoBitrate=6000,6000,5500,5000&dualMono=LL'
        '&deliverymode=inside',
      );
    });

    test('the keep-alive exchanges while the stream runs and '
        'stops with the session', () async {
      final ch = await channel();
      final eng = PixelaPlaybackEngine(
        registration: _registration,
        discovery: _Discovery(),
        keyStore: keyStore,
        pairingService: pairing,
        sessionStore: store,
        tunerControl: PixelaTunerControl(
          soap: SoapTransport(
              client: MockClient((req) async => device.handle(req))),
        ),
        streamConnector: (
            {required host,
            required port,
            required requestTarget,
            required session}) async =>
          PixelaStreamSession(
            playback: _FakeSession(),
            headerInfo: AtdrmHeaderInfo(
              period: 0,
              baseKey: device.streamBaseKey,
              counterSeed: device.streamCounterSeed,
              rawTail: Uint8List(16),
              plain: Uint8List(188),
            ),
          ),
        lockPollInterval: Duration.zero,
        lockPollAttempts: 4,
        keepaliveInterval: const Duration(milliseconds: 25),
      );
      final session = await eng.startLivePlayback(ch, ch.res.single);
      // Wait for the exchanges themselves, not a fixed time: on
      // a busy machine the ticks arrive late.
      final waited = Stopwatch()..start();
      while (device.exchangeCount < 3 &&
          waited.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(device.exchangeCount, greaterThanOrEqualTo(3));
      // Every exchange verified on the device, so each
      // tick sent a fresh ClientInformation.
      expect(device.exchangeInfos.toSet().length,
          device.exchangeInfos.length);
      await session.stop();
      final atStop = device.exchangeCount;
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(device.exchangeCount, atStop,
          reason: 'no exchanges after stop');
    });

    test('a 503 runs a full re-pairing and retries once', () async {
      final ch = await channel();
      connectFailures = 1;
      final before = device.registCount;
      await engine().startLivePlayback(ch, ch.res.single);
      expect(connectCalls, hasLength(2));
      // ensurePaired paired once; the 503 forced a second,
      // full pairing (one more registration).
      expect(device.registCount, before + 2);
    });

    test('recording start builds the measured target, no tuning',
        () async {
      const recording = PixelaRecording(
        id: '200000000001',
        title: 'ニュース７',
        res: [
          TitleRes(
            url: 'http://192.0.2.62:50125/dtcp/2625',
            protocolInfo: 'http-get:*:application/vnd.dtcp:*',
          ),
          TitleRes(
            url: 'http://192.0.2.62:50125/rec.0001.at1',
            protocolInfo: 'http-get:*:video/X-atd1:*',
          ),
        ],
      );
      final session = await engine().startRecordingPlayback(recording);
      expect(session.mediaUri.host, '127.0.0.1');
      // Recordings are already tuned by definition: the
      // engine must not touch the tuner.
      expect(device.tunedWave, isNull);
      expect(connectCalls, hasLength(1));
      expect(connectCalls.single['host'], '192.0.2.62');
      expect(connectCalls.single['port'], 50125);
      expect(
        connectCalls.single['target'],
        'rec.0001.at1&resolution=1280x720'
        '&videoBitrate=6000,6000,5500,5000&dualMono=LL'
        '&deliverymode=inside',
      );
    });

    test('a recording without an atDRM res is unsupported', () async {
      const recording = PixelaRecording(
        id: '1',
        title: 'x',
        res: [
          TitleRes(
            url: 'http://192.0.2.62:50125/dtcp/1',
            protocolInfo: 'http-get:*:application/vnd.dtcp:*',
          ),
        ],
      );
      await expectLater(
        () async => engine().startRecordingPlayback(recording),
        throwsA(isA<NasneError>().having((e) => e.category, 'category',
            NasneErrorCategory.unsupported)),
      );
      expect(connectCalls, isEmpty);
    });

    test('without credentials the start is a validation error', () async {
      final ch = await channel();
      final bare = PixelaPlaybackEngine(
        registration: _registration,
        discovery: _Discovery(),
        keyStore: InMemoryAtdrmKeyStore(),
        pairingService: pairing,
        sessionStore: store,
        streamConnector: (
            {required host,
            required port,
            required requestTarget,
            required session}) async =>
          PixelaStreamSession(playback: _FakeSession(), headerInfo: null),
      );
      await expectLater(
        bare.startLivePlayback(ch, ch.res.single),
        throwsA(isA<NasneError>()
            .having((e) => e.category, 'category',
                NasneErrorCategory.validation)),
      );
    });
  });
}
