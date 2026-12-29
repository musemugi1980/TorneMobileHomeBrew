/// Live audio startup policy (fork import: tak's torne
/// mobile HB KAI): the temporary AAC decode error at the
/// head of a live stream, and the Android 9 audio buffer
/// adjustment.
///
/// At a live join the demuxer can hand the AAC decoder a
/// partial first frame, and mpv reports exactly
/// "Error decoding audio." for that packet while the stream
/// itself is healthy. Before playback has started the error
/// policy (player_error_policy) classes codec errors as
/// fatal, so that one packet used to fail the whole start.
/// This policy holds only that exact message, only for live
/// viewing, only before playback has started, and only
/// within a bounded window from the first such error: if
/// playback starts inside the window the burst is recovered
/// and nothing is shown; if the window expires first the
/// held error is surfaced as the start failure it would
/// have been. There is no retry and no reconnect — the same
/// session either proves itself by playing or fails once,
/// and the start watchdog remains as backstop either way.
/// "Could not open codec." is deliberately not held: a codec
/// that cannot open at all is not a transient packet error.
library;

/// How long a held startup AAC error waits for playback to
/// prove the stream healthy before it is surfaced. Bounded
/// well inside the player screen's start watchdog.
const Duration liveAudioStartupRecoveryWindow = Duration(seconds: 12);

/// Whether [error] is the transient per-packet AAC decode
/// complaint: exactly mpv's message, nothing around it.
/// Codec-open failures, connection failures and errors with
/// extra text are not this event.
bool isLiveAudioPacketError(String error) {
  final normalized = error.trim();
  return normalized == 'Error decoding audio.' ||
      normalized == 'Error decoding audio';
}

/// What the player screen should do with a player error
/// under this policy.
enum LiveAudioStartupDecision {
  /// Not this policy's event; the ordinary error policy
  /// decides.
  notApplicable,

  /// Hold the error: neither fail the start nor show
  /// anything yet, pending playback starting inside the
  /// recovery window.
  hold,

  /// The recovery window already expired; surface the
  /// error as a start failure.
  surface,
}

/// Tracks one live start's held AAC packet errors. A fresh
/// tracker (or [reset]) belongs to each start — initial
/// open and each channel switch alike — so a burst held on
/// one channel can never excuse an error on the next.
class LiveAudioStartupRecovery {
  LiveAudioStartupRecovery({this.window = liveAudioStartupRecoveryWindow});

  /// The bounded wait from the first held error.
  final Duration window;

  DateTime? _firstHeldAt;
  bool _finished = false;

  /// Whether an error is currently held awaiting proof.
  bool get pending => _firstHeldAt != null && !_finished;

  /// Classifies a player [error] arriving at [now].
  /// [live] and [alreadyPlaying] gate the hold to the live
  /// start; once playback has started the ordinary policy
  /// already classes codec errors as non-fatal, so there is
  /// nothing to hold.
  LiveAudioStartupDecision onError(
    String error, {
    required bool live,
    required bool alreadyPlaying,
    required DateTime now,
  }) {
    if (!live || alreadyPlaying || !isLiveAudioPacketError(error)) {
      return LiveAudioStartupDecision.notApplicable;
    }
    if (_finished) return LiveAudioStartupDecision.surface;
    _firstHeldAt ??= now;
    if (now.difference(_firstHeldAt!) >= window) {
      _finished = true;
      return LiveAudioStartupDecision.surface;
    }
    return LiveAudioStartupDecision.hold;
  }

  /// Playback started: a held burst is recovered. Returns
  /// whether an error was being held, so the screen can log
  /// the recovery.
  bool onPlaybackStarted() {
    final wasPending = pending;
    _finished = true;
    return wasPending;
  }

  /// The recovery window expired without playback starting:
  /// returns whether a held error should now be surfaced.
  /// Called by the screen's one-shot timer, armed at the
  /// first held error for [window]; a playback start in the
  /// meantime makes this answer false.
  bool onWindowExpired() {
    if (!pending) return false;
    _finished = true;
    return true;
  }

  /// Forgets any held error for a fresh start.
  void reset() {
    _firstHeldAt = null;
    _finished = false;
  }
}

/// The mpv audio-output options for the Android 9 buffer
/// adjustment (fork import: tak's torne mobile HB KAI,
/// measured there on a Fire HD10 2019): on Android 9
/// (API 28) handheld live playback only, shorten the
/// OpenSL enqueue interval and mpv's audio buffer so live
/// audio starts without the long initial lag that
/// generation's default buffering produces. Every other
/// combination — recordings, the TV edition, other Android
/// generations, other platforms, an unknown SDK int —
/// returns no options, so no other environment's audio
/// settings move. The demuxer/transport buffering and the
/// OS stream volume are untouched.
Map<String, String> android9LiveAudioOptions({
  required bool isAndroid,
  required bool live,
  required bool tvVariant,
  required int? androidSdkInt,
}) => isAndroid && live && !tvVariant && androidSdkInt == 28
    ? const {'opensles-buffer-size-in-ms': '72', 'audio-buffer': '0.08'}
    : const {};
