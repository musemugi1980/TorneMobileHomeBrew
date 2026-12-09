/// PIXELA live viewing (docs/pixela-support-design.md section
/// 5): the channel catalog over ContentDirectory Browse and the
/// playback engine running the measured start sequence —
/// pairing ladder, transcode read, tuning, lock check, then the
/// AT-header stream GET through the decrypting loopback proxy.
/// Terrestrial (tb) only in this phase; BS/CS tuning semantics
/// are unmeasured.
library;

import 'dart:async';

import '../atdrm/atdrm_key_store.dart';
import '../atdrm/atdrm_proxy.dart';
import '../atdrm/atdrm_stream.dart';
import '../atdrm/mutual_auth.dart';
import '../atdrm/pairing.dart';
import '../atdrm/tuner_control.dart';
import '../diagnostics.dart';
import '../errors.dart';
import '../models/device.dart';
import '../models/didl.dart';
import '../models/live_channel.dart';
import '../models/pixela_recording.dart';
import '../models/title.dart';
import '../parsing/didl.dart';
import '../transport/soap_transport.dart';
import 'interfaces.dart';
import 'pixela_registration.dart';

const String _contentDirectoryServiceType =
    'urn:schemas-upnp-org:service:ContentDirectory:1';

/// The terrestrial wave container's ObjectID (measured).
const String pixelaTerrestrialContainerId = '10';

/// Opens a decrypted loopback stream for one viewing. The
/// engine's seam for tests; the default is [AtdrmProxy.connect].
typedef PixelaStreamConnector = Future<PixelaStreamSession> Function({
  required String host,
  required int port,
  required String requestTarget,
  required PairingSession session,
});

/// One opened stream: the playback session the player
/// consumes, plus the validated stream header the
/// keep-alive seeds from (design section 17). A connector
/// that cannot report the header (test fakes) leaves it
/// null; no keep-alive runs for that stream then.
class PixelaStreamSession {
  const PixelaStreamSession({required this.playback, this.headerInfo});

  final PlaybackSession playback;
  final AtdrmHeaderInfo? headerInfo;
}

/// The ContentDirectory Browse the catalog walks.
class PixelaLiveCatalog implements LiveCatalogService {
  PixelaLiveCatalog({
    required this.registration,
    required this.discovery,
    SoapTransport? soap,
  }) : _soap = soap ?? SoapTransport();

  final RegisteredPixela registration;
  final PixelaDiscoveryService discovery;
  final SoapTransport _soap;

  Future<String> _browse(Uri cdsUrl, String objectId, String flag) async {
    final resp = await _soap.call(
      controlUrl: cdsUrl,
      serviceType: _contentDirectoryServiceType,
      action: 'Browse',
      args: {
        'ObjectID': objectId,
        'BrowseFlag': flag,
        'Filter': '*',
        'StartingIndex': '0',
        'RequestedCount': '0',
        'SortCriteria': '',
      },
    );
    final result = resp.values['Result'];
    if (result == null) {
      throw NasneError.parse('pixela:browse', cause: 'missing Result');
    }
    return result;
  }

  @override
  Future<List<LiveBand>> listLiveChannels() async {
    final device = await discovery
        .describe(SoapPixelaRegistrationService.descriptionUrl(
            registration.host));
    final cdsUrl = device.controlUrl(_contentDirectoryServiceType);
    if (cdsUrl == null) {
      throw NasneError.parse('pixela:browse',
          cause: 'ContentDirectory service not in the description');
    }
    var bandTitle = '地上デジタル';
    try {
      final meta = parseDidl(
          await _browse(cdsUrl, pixelaTerrestrialContainerId,
              'BrowseMetadata'),
          'pixela:browse');
      if (meta.containers.isNotEmpty && meta.containers.first.title.isNotEmpty) {
        bandTitle = meta.containers.first.title;
      }
    } on NasneError {
      // The container title is decoration; the children are not.
    }
    final doc = parseDidl(
        await _browse(cdsUrl, pixelaTerrestrialContainerId,
            'BrowseDirectChildren'),
        'pixela:browse');
    return [
      LiveBand(
        containerId: pixelaTerrestrialContainerId,
        title: bandTitle,
        channels: [
          for (final item in doc.items)
            if (item.res.isNotEmpty) liveChannelFromDidl(_preferAtdrmRes(item)),
        ],
      ),
    ];
  }
}

/// Moves the atDRM resource to the head of the item's
/// resource list (design section 12): some models list a
/// DTCP resource alongside it, and the shared resource
/// selection (first non-mobile) must land on the atDRM
/// one, which is the only one this tuner family plays.
DidlItem _preferAtdrmRes(DidlItem item) {
  final at = item.res.atdrmRes;
  if (at == null || identical(item.res.first, at)) return item;
  return DidlItem(
    id: item.id,
    parentId: item.parentId,
    title: item.title,
    date: item.date,
    description: item.description,
    longDescription: item.longDescription,
    channelName: item.channelName,
    channelNr: item.channelNr,
    copyCountRemaining: item.copyCountRemaining,
    res: [at, for (final r in item.res) if (!identical(r, at)) r],
    properties: item.properties,
  );
}

/// The PIXELA live playback engine (design section 5).
class PixelaPlaybackEngine implements PlaybackEngine {
  PixelaPlaybackEngine({
    required this.registration,
    required this.discovery,
    required this.keyStore,
    required this.pairingService,
    required this.sessionStore,
    PixelaTunerControl? tunerControl,
    PixelaStreamConnector? streamConnector,
    this.lockPollInterval = const Duration(seconds: 1),
    this.lockPollAttempts = 10,
    this.keepaliveInterval = const Duration(seconds: 20),
    this.diag = const DiagLog.none(),
  })  : _tuner = tunerControl ?? PixelaTunerControl(),
        _connect = streamConnector ??
            (({required host, required port, required requestTarget,
                    required session}) async {
                final proxy = await AtdrmProxy.connect(
                  host: host,
                  port: port,
                  requestTarget: requestTarget,
                  session: session,
                  diag: diag,
                );
                return PixelaStreamSession(
                  playback: _ProxySession(proxy),
                  headerInfo: proxy.headerInfo,
                );
              });

  final RegisteredPixela registration;
  final PixelaDiscoveryService discovery;
  final AtdrmKeyStore keyStore;
  final PixelaPairingService pairingService;
  final PairingSessionStore sessionStore;
  final Duration lockPollInterval;
  final int lockPollAttempts;

  /// The X_ExchangeInfo cadence while a stream runs
  /// (design section 17; 20 s as measured).
  final Duration keepaliveInterval;

  /// Diagnostics sink (stage transitions, codes, byte counts
  /// and durations only — the diagnostics hard rule).
  final DiagLog diag;
  final PixelaTunerControl _tuner;
  final PixelaStreamConnector _connect;

  @override
  bool get isSupported => true;

  @override
  Future<PlaybackSession> startPlayback(RecordedTitle title, TitleRes res) {
    throw NasneError.unsupported('pixela:playback',
        detail: 'PIXELA の録画再生は未対応です');
  }

  @override
  Future<PlaybackSession> startLivePlayback(
      LiveChannel channel, TitleRes res) {
    return _start('pixela live',
        (session, controlUrl) => _open(session, controlUrl, res));
  }

  /// Starts playback of one recording (design section 13):
  /// the measured live start sequence minus tuning — the
  /// recording's atDRM resource, the same transcode read
  /// and target suffix, and the same pairing ladder.
  Future<PlaybackSession> startRecordingPlayback(
      PixelaRecording recording) {
    final res = recording.res.atdrmRes;
    if (res == null) {
      throw NasneError.unsupported('pixela:playback',
          detail: 'この録画には再生用リソースがありません');
    }
    return _start('pixela recording',
        (session, controlUrl) => _openRecording(session, controlUrl, res));
  }

  /// The start sequence live viewing and recording
  /// playback share: credentials, discovery, pairing,
  /// then [open]; a 503 from the stream runs the ladder
  /// once more, all the way to a full pairing, and
  /// retries [open] once (design section 5).
  Future<PlaybackSession> _start(
    String label,
    Future<PlaybackSession> Function(
            PairingSession session, Uri controlUrl)
        open,
  ) async {
    final keys = await keyStore.load();
    if (keys == null) {
      throw NasneError.validation(
        'pixela:playback',
        'PIXELA 資格情報がインポートされていません。設定画面の'
            '「PIXELA 資格情報」からインポートしてください。',
      );
    }
    final device = await discovery
        .describe(SoapPixelaRegistrationService.descriptionUrl(
            registration.host));
    final controlUrl = device.controlUrl(pixelaAirTunerControlServiceType);
    if (controlUrl == null) {
      throw NasneError.parse('pixela:playback',
          cause: 'X_AirTunerControl service not in the description');
    }
    diag(DiagCategory.playback, '$label: start');
    var session = await pairingService.ensurePaired(
      controlUrl: controlUrl,
      keys: keys,
      store: sessionStore,
      udn: registration.udn,
    );
    diag(DiagCategory.playback, '$label: pairing ready');
    try {
      return await open(session, controlUrl);
    } on AtdrmUpstreamException catch (e) {
      diag(DiagCategory.playback,
          '$label: stream refused, HTTP ${e.statusCode}');
      if (e.statusCode != 503) {
        throw NasneError.http(e.statusCode, 'atdrm:stream');
      }
      // 503: the device no longer accepts this session.
      session = await pairingService.fullPairing(
          controlUrl: controlUrl, keys: keys);
      await sessionStore.save(registration.udn, session, keys);
      try {
        return await open(session, controlUrl);
      } on AtdrmUpstreamException catch (e2) {
        throw NasneError.http(e2.statusCode, 'atdrm:stream');
      }
    }
  }

  /// The recording open (design section 13): transcode
  /// read and the stream connect, with no tuning — the
  /// target is the recording's res path plus the same
  /// suffix the live target carries.
  Future<PlaybackSession> _openRecording(
      PairingSession session, Uri controlUrl, TitleRes res) async {
    final setting = await _tuner.getTranscodeSetting(controlUrl);
    diag(DiagCategory.playback,
        'pixela recording: transcode ${setting.resolution} / '
        '${setting.videoBitrate}');
    final resUri = Uri.parse(res.url);
    final target = '${resUri.path.substring(1)}'
        '&resolution=${setting.resolution}'
        '&videoBitrate=${setting.videoBitrate}'
        '&dualMono=LL&deliverymode=inside';
    final stream = await _connect(
      host: resUri.host,
      port: resUri.port,
      requestTarget: target,
      session: session,
    );
    diag(DiagCategory.playback,
        'pixela recording: stream open at ${stream.playback.mediaUri}');
    return _withKeepalive(stream, session, controlUrl);
  }

  Future<PlaybackSession> _open(
      PairingSession session, Uri controlUrl, TitleRes res) async {
    final setting = await _tuner.getTranscodeSetting(controlUrl);
    final resUri = Uri.parse(res.url);
    final path = resUri.path;
    // The res path embeds wave and frequency: /live.TB.557.…
    final parts = path.split('.');
    if (parts.length < 3) {
      throw NasneError.parse('pixela:playback',
          cause: 'res path carries no wave/frequency: $path');
    }
    final wave = parts[1].toLowerCase();
    final frequency = int.tryParse(parts[2]);
    if (frequency == null) {
      throw NasneError.parse('pixela:playback',
          cause: 'res path frequency is not a number: $path');
    }
    diag(DiagCategory.playback,
        'pixela live: transcode ${setting.resolution} / '
        '${setting.videoBitrate}');
    await _tuner.setTuning(controlUrl,
        broadcastWave: wave, frequencyMHz: frequency);
    diag(DiagCategory.playback,
        'pixela live: tuned $wave $frequency MHz');
    // Lock check: poll the OFDM C/N. No lock within the window
    // does not abort the start — the measured flow tries the
    // stream anyway and lets its status speak. A fault during
    // polling counts as "not locked yet", not as a failure:
    // right after X_SetTuning the device answers
    // X_GetOfdmTunerInfo with 501 Action Failed until the tuner
    // settles (the probe polls saw the same and retried; the
    // first app version treated the fault as fatal — real
    // device, 2026-12-05).
    for (var i = 0; i < lockPollAttempts; i++) {
      double? cn;
      try {
        cn = await _tuner.getOfdmCn(controlUrl);
      } on NasneError {
        cn = null;
      }
      if (cn != null && cn != 0) {
        diag(DiagCategory.playback,
            'pixela live: lock, C/N $cn (poll ${i + 1})');
        break;
      }
      if (i + 1 < lockPollAttempts) {
        await Future<void>.delayed(lockPollInterval);
      } else {
        diag(DiagCategory.playback,
            'pixela live: no lock within the poll window; '
            'trying the stream anyway');
      }
    }
    final target = '${path.substring(1)}'
        '&resolution=${setting.resolution}'
        '&videoBitrate=${setting.videoBitrate}'
        '&dualMono=LL&deliverymode=inside';
    final stream = await _connect(
      host: resUri.host,
      port: resUri.port,
      requestTarget: target,
      session: session,
    );
    diag(DiagCategory.playback,
        'pixela live: stream open at ${stream.playback.mediaUri}');
    return _withKeepalive(stream, session, controlUrl);
  }

  /// Wraps an opened stream with the X_ExchangeInfo
  /// keep-alive (design section 17): the device discards
  /// a stream session with no mutual authentication after
  /// about 60 seconds, so the exchanges run for as long
  /// as the playback session lives. Without a reported
  /// header there is nothing to seed the exchanges from
  /// and the session is returned as-is.
  PlaybackSession _withKeepalive(PixelaStreamSession stream,
      PairingSession session, Uri controlUrl) {
    final info = stream.headerInfo;
    if (info == null) return stream.playback;
    final keepalive = AtdrmKeepalive(
      auth: AtdrmMutualAuth(p: session.p, header: info),
      exchange: (clientInfo) => _tuner.exchangeInfo(controlUrl, clientInfo),
      interval: keepaliveInterval,
      diag: diag,
    )..start();
    diag(DiagCategory.playback, 'pixela keepalive: started');
    return _KeepaliveSession(stream.playback, keepalive);
  }
}

class _ProxySession implements PlaybackSession {
  _ProxySession(this._proxy);

  final AtdrmProxy _proxy;
  bool _stopped = false;

  @override
  Uri get mediaUri => _proxy.uri;

  @override
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    await _proxy.stop();
  }
}

/// A playback session with its stream keep-alive
/// (design section 17): stopping the session stops the
/// exchanges first, then the stream itself.
class _KeepaliveSession implements PlaybackSession {
  _KeepaliveSession(this._inner, this._keepalive);

  final PlaybackSession _inner;
  final AtdrmKeepalive _keepalive;
  bool _stopped = false;

  @override
  Uri get mediaUri => _inner.mediaUri;

  @override
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    await _keepalive.stop();
    await _inner.stop();
  }
}
