/// DTCP-IP playback engine (Phase 5, plan 26): HEAD -> AKE ->
/// loopback proxy -> player. Enabled only when the user has
/// imported their own credential pair; without a pair, starting
/// playback throws a validation error whose detail the UI turns
/// into import guidance.
library;

import 'dart:async';
import 'dart:typed_data';

import '../diagnostics.dart';
import '../dtcp/ake.dart';
import '../dtcp/credential_store.dart';
import '../dtcp/dtcp_crypto.dart';
import '../dtcp/chase_resume.dart';
import '../dtcp/dtcp_proxy.dart';
import '../errors.dart';
import '../playback_buffer.dart';
import '../models/live_channel.dart';
import '../models/title.dart';
import 'interfaces.dart';

/// Sink for the always-on playback event ring (fork import):
/// the app layer hands the engine a recorder for its ring file,
/// so session starts, stage outcomes, re-authentications and
/// ends are on record even while the plan-28 debug mode is off.
/// Events carry safe facts only — stage names, outcomes, error
/// categories, counts and durations; never URLs, titles,
/// credential material or keys (the diagnostics hard rule).
typedef PlaybackEventSink = void Function(
  String event, [
  Map<String, Object?> fields,
]);

/// Supplies exchange keys to the proxy's decryptor (plan 29).
///
/// The AKE connection is one-shot for streaming: the source
/// closes it right after authentication, so when a packet arrives
/// with a label the current session never delivered (key
/// rotation), the key is obtained by RE-AUTHENTICATING on a fresh
/// connection — the reference client's model — rather than by
/// waiting on the ended session. Concurrent requests share one
/// in-flight re-authentication.
class PlaybackKeySource {
  // The public parameter names (session / reauthenticate) are the
  // call-site vocabulary while the fields stay private, hence no
  // initializing formals here.
  PlaybackKeySource({
    required ExchangeKeySession session,
    required Future<ExchangeKeySession> Function() reauthenticate,
    this.diag = const DiagLog.none(),
    this.eventLog,
  }) : _session = session, // ignore: prefer_initializing_formals
       _reauthenticate = reauthenticate; // ignore: prefer_initializing_formals

  /// The playback event ring sink, when the app wired one.
  final PlaybackEventSink? eventLog;

  ExchangeKeySession _session;
  final Future<ExchangeKeySession> Function() _reauthenticate;

  /// Whether [suspendSession] dropped the AKE session and no
  /// resume has replaced it yet (fork import, mod.15). While
  /// set, [keyForLabel] refuses instead of re-authenticating:
  /// a stray decryptor must not silently re-acquire the unit
  /// after a release.
  bool _suspended = false;

  /// Whether the AKE session is currently suspended.
  bool get isSuspended => _suspended;

  /// Diagnostics sink, category playback.
  final DiagLog diag;
  Future<ExchangeKeySession>? _reauthInFlight;

  /// The session currently supplying keys (the latest after any
  /// re-authentication); the playback session stops this one.
  ExchangeKeySession get currentSession => _session;

  /// The key for [label]: immediate when already delivered, a
  /// bounded wait while the session is alive, and a
  /// re-authentication when the session has ended without it.
  Future<Uint8List> keyForLabel(int label) async {
    if (_suspended) throw const AkeConnectionClosed();
    final known = _session.keyOrNull(label);
    if (known != null) return known;
    diag(DiagCategory.playback, 'waiting for exchange key, label $label');
    try {
      return await _session.waitExchangeKey(
        label,
        timeout: const Duration(seconds: 15),
      );
    } on AkeConnectionClosed {
      diag(
        DiagCategory.playback,
        'the AKE session ended without label $label; '
        're-authenticating',
      );
      final fresh = await _reauthenticateOnce();
      final firstLabel = await fresh.waitFirstExchangeKey(
        timeout: const Duration(seconds: 20),
      );
      final key = fresh.keyOrNull(label);
      if (key == null) {
        throw NasneError.parse(
          'dtcp:ake',
          cause:
              'the exchange key label still does not match after '
              're-authentication (wanted $label, got $firstLabel)',
        );
      }
      diag(
        DiagCategory.playback,
        're-authenticated; exchange key label $firstLabel in hand',
      );
      return key;
    }
  }

  /// Forces a fresh authentication even when the current
  /// session already holds keys (plan 129): after a long link
  /// outage the source-side session is the prime suspect, and
  /// the proxy's reconnect path re-authenticates before
  /// reissuing the content request. The fresh session replaces
  /// the current one (the old one is closed by
  /// [_reauthenticateOnce]), so the key cache the ended session
  /// held is invalidated with it; the wait for the fresh
  /// session's first exchange key is bounded like the start
  /// path's.
  Future<void> forceReauthenticate() async {
    eventLog?.call('reauth', {'reason': 'forced'});
    final fresh = await _reauthenticateOnce();
    await fresh.waitFirstExchangeKey(timeout: const Duration(seconds: 20));
    // Only a completed re-authentication lifts a suspension:
    // a failed resume leaves the source suspended so the
    // caller can retry it as a resume, not as a fresh start.
    _suspended = false;
  }

  /// Closes the current AKE session to free the unit's
  /// resources immediately, keeping this source reusable for
  /// a later resume (fork import, mod.15). Idempotent. The
  /// closed session's cached keys are not reused afterwards:
  /// [keyForLabel] refuses while suspended, and the resume
  /// path re-authenticates before any new stream is pulled.
  Future<void> suspendSession() async {
    if (_suspended) return;
    _suspended = true;
    eventLog?.call('ake_suspend');
    await _session.close();
  }

  Future<ExchangeKeySession> _reauthenticateOnce() async {
    final inFlight = _reauthInFlight;
    if (inFlight != null) return inFlight;
    final future = _reauthenticate();
    _reauthInFlight = future;
    try {
      final fresh = await future;
      final old = _session;
      _session = fresh;
      if (!identical(old, fresh)) unawaited(old.close());
      return fresh;
    } finally {
      if (identical(_reauthInFlight, future)) _reauthInFlight = null;
    }
  }
}

class DtcpPlaybackEngine implements PlaybackEngine {
  DtcpPlaybackEngine({
    required this.credentialStore,
    required SrmStore srmStore,
    this.diag = const DiagLog.none(),
    this.eventLog,
    this.chaseStatusSource,
    this.autoReconnect = false,
    AkeConnectionFactory? akeConnectionFactory,
    AkeClient Function(DeviceCredentials credentials)? clientFactory,
    DtcpMediaFetcher Function()? fetcherFactory,
    int Function()? bufferSecondsSource,
  }) : _bufferSecondsSource = // ignore: prefer_initializing_formals
           bufferSecondsSource,
       _clientFactory =
           clientFactory ??
           ((credentials) => akeConnectionFactory == null
               ? AkeClient(
                   credentials: credentials,
                   srmStore: srmStore,
                   diag: diag,
                 )
               : AkeClient(
                   credentials: credentials,
                   srmStore: srmStore,
                   diag: diag,
                   connectionFactory: akeConnectionFactory,
                 )),
       _fetcherFactory = fetcherFactory ?? (() => DtcpMediaFetcher(diag: diag));

  final CredentialStore credentialStore;

  /// Diagnostics sink (plan 28), categories playback/network/ake.
  final DiagLog diag;

  /// The playback event ring sink (fork import), when the app
  /// wired one. Independent of [diag]: the ring records even
  /// while debug mode is off.
  final PlaybackEventSink? eventLog;

  /// Samples a recording-in-progress title's current state for
  /// chase playback (fork import): whether it is still being
  /// recorded, its current size snapshot and its start. The app
  /// wires the title catalog into this; without it, a chase
  /// stream simply ends at the write head like any stream.
  final Future<ChaseRecordingStatus?> Function(RecordedTitle title)?
  chaseStatusSource;

  /// Whether the proxy recovers upstream drops automatically
  /// (plan 129): live streams reconnect with backoff and a
  /// fresh authentication, recordings resume at the reader's
  /// byte. The providers enable it on Android — the platform
  /// of the motivating environments (in-car Fire TV, phones on
  /// tethering links) — and every other platform keeps the
  /// long-standing drop behaviour until field data says
  /// otherwise.
  final bool autoReconnect;
  final AkeClient Function(DeviceCredentials credentials) _clientFactory;
  final DtcpMediaFetcher Function() _fetcherFactory;

  /// Reads the viewer's playback buffer choice (seconds; the
  /// standard value keeps the proxy's long-standing caps) at
  /// each start, so a settings change applies from the next
  /// playback without rebuilding the engine (plan 126). Null
  /// in headless / test contexts: the standard value then.
  final int Function()? _bufferSecondsSource;

  /// The engine itself is implemented; whether a credential pair
  /// has been imported is checked asynchronously in [startPlayback].
  @override
  bool get isSupported => true;

  Future<bool> get hasCredentials => credentialStore.hasCredentials;

  @override
  Future<PlaybackSession> startPlayback(RecordedTitle title, TitleRes res) {
    diag(
      DiagCategory.playback,
      'start: title=${title.title}; '
      'res quality=${res.quality ?? '(none)'}; '
      'credentials -> HEAD -> AKE -> proxy',
    );
    // Chase playback (fork import): a title still being
    // recorded plays from its head while the unit keeps
    // writing (plan 90). Its res carries no duration, so it is
    // unseekable by construction; the proxy is told it is a
    // chase, and resumes at the write head while the recording
    // continues.
    final isChase = title.recordingFlag;
    eventLog?.call('start', {
      'kind': isChase ? 'chase' : 'recorded',
      'quality': res.quality ?? 'none',
      'seekable': res.cleartextSize != null && res.duration != null,
    });
    // Recorded content is seekable when the res carries both the
    // plaintext size and the duration (plan 61); the proxy falls
    // back to the unseekable stream when either is missing.
    return _start(
      res,
      seekTotalBytes: isChase ? null : res.cleartextSize,
      seekTotalDuration: isChase ? null : res.duration,
      isChaseRecording: isChase,
      chaseTitle: isChase ? title : null,
    );
  }

  /// Live viewing (plan 39): the identical path against the
  /// channel's stream resource. The stream is endless, which the
  /// proxy already serves as-is (chunked, no content length);
  /// the session runs until the caller stops it.
  @override
  Future<PlaybackSession> startLivePlayback(LiveChannel channel, TitleRes res) {
    diag(
      DiagCategory.playback,
      'start (live): channel=${channel.channelName ?? '(no name)'}; '
      'program=${channel.programTitle}; '
      'res quality=${res.quality ?? '(none)'}; '
      'credentials -> HEAD -> AKE -> proxy',
    );
    eventLog?.call('start', {'kind': 'live', 'quality': res.quality ?? 'none'});
    return _start(res, isLive: true);
  }

  Future<PlaybackSession> _start(
    TitleRes res, {
    int? seekTotalBytes,
    Duration? seekTotalDuration,
    bool isLive = false,
    bool isChaseRecording = false,
    RecordedTitle? chaseTitle,
  }) async {
    final stopwatch = Stopwatch()..start();
    var stage = 'credentials';
    AkeSession? session;
    final fetcher = _fetcherFactory();
    try {
      final credentials = await credentialStore.load();
      if (credentials == null) {
        throw NasneError.validation(
          'dtcp:playback',
          'DTCP-IP の資格情報がインポートされていません。設定画面の'
              '「DTCP-IP 資格情報」から、ご自身の対応機器のペアをインポートしてください。',
        );
      }
      final contentUrl = Uri.parse(res.url);
      stage = 'head';
      final (host, port) = await fetcher.akeEndpoint(contentUrl);
      diag(
        DiagCategory.playback,
        'stage head ok (${stopwatch.elapsedMilliseconds} ms)',
      );
      stage = 'ake';
      final client = _clientFactory(credentials);
      session = await client.connect(host, port);
      diag(
        DiagCategory.playback,
        'stage ake ok (${stopwatch.elapsedMilliseconds} ms)',
      );
      // The reference client returns from authenticate() only with
      // the first exchange key in hand (plan 28). Waiting here
      // keeps a missing key a start failure with a named stage,
      // instead of a stall inside the player.
      stage = 'exchange key';
      final label = await session.waitFirstExchangeKey();
      diag(
        DiagCategory.playback,
        'stage exchange key ok, label $label '
        '(${stopwatch.elapsedMilliseconds} ms)',
      );
      stage = 'proxy';
      // Keys for later labels (rotation) come from fresh
      // authentications: each re-authentication builds a NEW
      // client, because an AkeClient carries one session's state
      // (plan 29).
      final keySource = PlaybackKeySource(
        session: session,
        reauthenticate: () async {
          final freshClient = _clientFactory(credentials);
          return freshClient.connect(host, port);
        },
        diag: diag,
        eventLog: eventLog,
      );
      final bufferSeconds =
          _bufferSecondsSource?.call() ?? playbackBufferStandardSeconds;
      final bufferCapBytes = playbackBufferCapBytes(bufferSeconds);
      diag(
        DiagCategory.playback,
        bufferCapBytes == null
            ? 'playback buffer: standard (the long-standing caps)'
            : 'playback buffer: $bufferSeconds s '
                  '(cap $bufferCapBytes bytes per layer)',
      );
      final proxy = await DtcpProxy.start(
        contentUrl: contentUrl,
        keyForLabel: keySource.keyForLabel,
        fetcher: fetcher,
        diag: diag,
        eventLog: eventLog,
        totalBytes: seekTotalBytes,
        totalDuration: seekTotalDuration,
        windowCapBytesOverride: bufferCapBytes,
        prefetchCapBytesOverride: bufferCapBytes,
        isLive: isLive,
        isChaseRecording: isChaseRecording,
        chaseStatusSource: isChaseRecording && chaseTitle != null
            ? () async => chaseStatusSource?.call(chaseTitle)
            : null,
        autoReconnect: autoReconnect,
        onReauthenticate: autoReconnect ? keySource.forceReauthenticate : null,
      );
      diag(
        DiagCategory.playback,
        'playback ready at ${proxy.uri} '
        '(${stopwatch.elapsedMilliseconds} ms)',
      );
      eventLog?.call('ready', {'ms': stopwatch.elapsedMilliseconds});
      return _DtcpPlaybackSession(proxy, keySource, fetcher, eventLog);
    } catch (e) {
      diag(DiagCategory.playback, 'failed at stage "$stage": $e');
      eventLog?.call('start_failed', {
        'stage': stage,
        'category': e is NasneError ? e.category.name : 'unknown',
        'ms': stopwatch.elapsedMilliseconds,
      });
      if (session != null) await session.close();
      fetcher.close();
      rethrow;
    }
  }
}

class _DtcpPlaybackSession
    implements
        PlaybackSession,
        LiveBankProbe,
        UpstreamSuspendable,
        TimeSeekSession {
  _DtcpPlaybackSession(
    this._proxy,
    this._keySource,
    this._fetcher,
    this._eventLog,
  );

  final DtcpProxy _proxy;
  final PlaybackKeySource _keySource;
  final DtcpMediaFetcher _fetcher;
  final PlaybackEventSink? _eventLog;
  bool _stopped = false;
  bool _suspended = false;

  @override
  Uri get mediaUri => _proxy.uri;

  /// The proxy's live bank depth (plan 175); the proxy
  /// itself answers null outside live viewing.
  @override
  double? get liveBankSeconds => _proxy.liveBankSeconds;

  @override
  Future<Duration> seekRecording(
    Duration target,
    Future<void> Function() detach,
  ) => _proxy.seekRecording(target, detach);

  /// Drops the upstream stream and the AKE session at once
  /// (fork import, mod.15): the proxy cut first, so nothing
  /// is left pulling ciphertext, then the AKE session closes.
  /// The fetcher's pooled sockets are dropped on both sides
  /// of the cut — a half-open pooled socket must not keep
  /// the unit's stream slot warm. Idempotent, and a no-op
  /// once stopped.
  @override
  Future<void> suspendUpstream() async {
    if (_stopped || _suspended) return;
    _suspended = true;
    _eventLog?.call('session_suspend');
    _fetcher.resetClient();
    try {
      await _proxy.suspendUpstream();
      await _keySource.suspendSession();
    } finally {
      _fetcher.resetClient();
    }
  }

  /// Re-establishes a suspended session (fork import,
  /// mod.15). The AKE session is always re-authenticated —
  /// the suspended one's keys are never reused — before the
  /// proxy is allowed to pull again, so a failed
  /// re-authentication leaves the session suspended and the
  /// resume retryable. A no-op when not suspended.
  @override
  Future<void> resumeUpstream({
    bool forceReauthenticate = false,
    Duration? position,
  }) async {
    if (_stopped || !_suspended) return;
    await _keySource.forceReauthenticate();
    await _proxy.resumeUpstream(position: position);
    _suspended = false;
    _eventLog?.call('session_resume');
  }

  @override
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _eventLog?.call('session_stop');
    await _proxy.stop();
    await _keySource.currentSession.close();
    _fetcher.close();
  }
}
