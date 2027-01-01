/// Playback screen (Phase 5, plan 26): plays the decrypted TS
/// stream from the DTCP-IP session's loopback proxy via media_kit
/// (mpv). AVPlayer cannot decode MPEG-2 TS on iOS, hence media_kit.
///
/// Plan 29: the player's state streams are mirrored into the
/// playback diagnostics category (playing / buffering transitions
/// and mpv errors), mpv errors are surfaced on screen instead of
/// an eternal spinner, and a start watchdog turns "nothing ever
/// plays" into a classified timeout error.
///
/// Plan 30: mpv's network timeout is raised from its 5 s default
/// to 30 s before opening. In the build-8 field test the player
/// failed with "Failed to open" about 5 s after the content GET
/// while the (then packet-at-a-time) proxy had not delivered a
/// single byte yet; the proxy now streams and prefetches, and the
/// longer timeout keeps a slow path from tripping mpv first.
///
/// Plan 32: while the player reports playing, a wakelock keeps
/// the device from idle-sleeping (the build-10 iPad field test
/// had the device try to sleep about five minutes into playback).
/// The lock follows the playing stream exactly and is released
/// on pause, stop, error and when this screen is disposed.
///
/// Plan 35: the screen no longer owns a private controller — it
/// opens a session on the app-wide [PlaybackWakelock], so two
/// overlapping player screens cannot drop the OS lock from under
/// each other (build-13 field log).
///
/// Plan 39: live viewing reuses this screen unchanged. Nothing
/// here seeks, resumes, or assumes a stream length (recordings
/// also arrive as an unbounded chunked stream), so an endless
/// broadcast needs no special case; leaving the screen stops
/// the session in dispose, which is what a channel switch is.
/// The wakelock follows the playing stream exactly as it does
/// for recordings.
///
/// Plan 42: for live viewing, mpv's "Cannot seek in this
/// stream." complaint no longer fails the start. mpv queues an
/// initial seek for streams whose timestamps do not start at
/// zero (observed with DR broadcasts on Android) and reports
/// the refusal at error level even though playback itself is
/// unaffected; the live stream is unseekable by design, so the
/// complaint is logged and ignored (see player_error_policy).
/// Recorded playback keeps the previous behaviour.
///
/// Plan 53: subtitle (caption) and sub-audio controls. Every
/// stream kind carries its ARIB caption as a separate subtitle
/// track (measured; see player_track_policy), so the caption
/// toggle is mpv's subtitle track selection — and because mpv
/// may auto-select a caption track matching the device
/// language, the default-off state is forced (sid=no before
/// open, re-applied when the track list settles) until the
/// user turns captions on. Dual-audio programmes carry a
/// second audio track; when two or more audio tracks exist an
/// audio switcher （主音声 / 副音声） is offered. Both selections
/// live only in this screen's state and nothing is persisted —
/// unlike the quality choice, which the detail screens keep
/// in the saved playback quality.
///
/// Plan 54 corrections, driven by the owner's build-20 device
/// log and desktop-mpv measurements on the same streams:
/// (1) media_kit's synthetic 'auto'/'no' list entries are no
/// longer counted as tracks — plan 53's menu sent "副音声" on
/// a single-audio stream to aid=no (silence). Real tracks
/// only; see player_track_policy.
/// (2) mpv's demuxer cache stalls audio track switching on
/// unseekable streams indefinitely (measured: still no audio
/// decode 30 s after a switch; the same switch from a file
/// settles in ~0.15 s, and with cache=no in ~2 s), so the
/// player disables mpv's cache before open. Jitter buffering
/// is the proxy prefetch queue's job, not mpv's cache.
/// (3) The caption toggle's selection is correct, but the
/// bundled ffmpeg builds carry no ARIB caption decoder
/// (plan 54; see player_track_policy), so captions cannot
/// render until the libmpv builds gain one.
///
/// Plan 86: a recording can open at the resume position the
/// nasne holds for it ([PlayerScreen.initialStart]); the title
/// detail asks whether to continue from there or start over.
/// Before this the position was fetched and displayed but never
/// used, so every viewing of a long programme restarted at the
/// beginning (plan 85 item 1).
///
/// Plan 102: the other half of that pair — leaving this screen
/// reports where the viewing stopped ([PlayerScreen
/// .onResumePosition]), because the unit does not learn a
/// position from being streamed to: its points stayed zero
/// through every HB playback until this write existed, so
/// "continue" could never be offered for them. The terms of
/// the report (nothing when playback never started, zero —
/// a cleared point — when it ran to the end) are
/// player_resume_policy's.
///
/// Plan 104: leaving the screen could fail to stop the
/// audio. The plan-102 report ran first in dispose and read
/// the diagnostics log through ref; Riverpod 3 forbids ref
/// once the widget is deactivating, so the read threw a
/// StateError that aborted dispose before the player was
/// disposed and the session stopped — the screen went back
/// to the list and mpv kept playing (field report). Live
/// viewing escaped only because it has no report to send.
/// Dispose now decides the report from the state's own
/// fields, reads no provider (the log is captured in a
/// field at initState), and runs every teardown step —
/// player stop and dispose, session stop, the report last —
/// unconditionally through player_teardown_policy, each
/// guarded so one failure cannot starve the rest.
///
/// Plan 86 (plan 85 item 7): recorded playback gains a speed
/// control in the app bar (1.0 / 1.25 / 1.5 / 2.0, applied via
/// mpv's rate with pitch-corrected audio). Live viewing is
/// excluded — a live stream has nothing to catch up from
/// (see player_speed_policy).
///
/// Plan 86 (plan 85 item 9): the start-failure view leads
/// with a plain explanation and what to do next; the raw
/// player error moves into a collapsed detail section,
/// matching the playback error dialog (playback_launcher).
///
/// Plan 80: the seek-freeze fixes. Recorded playback now
/// runs with mpv's cache on (see player_cache_policy) so
/// the demuxer's re-reads stop round-tripping the proxy.
/// And a playback that had started and then dies mid-stream
/// — a fatal error after the start, or the silent stall of
/// plan 78, where mpv stopped on the last frame with no
/// error at all — is surfaced as an interruption over the
/// frozen frame, with a resume action that re-opens the
/// same session stream in place, instead of the screen
/// failing wholesale as if the start had been bad.
///
/// Player UI follow-up (after 1.4.0), from the owner's
/// device feedback: the recorded screen's transport row
/// gains ±10 s skip buttons, and the seek bar gains a
/// taller touch target. The buttons follow mpv's own
/// `seekable` property and stay disabled while the stream
/// is not seekable — with the loopback proxy's chunked,
/// range-less responses that is today's steady state (see
/// player_seek_policy). The seek bar's stock Material
/// theme leaves it flush with the bottom edge outside
/// fullscreen (zero margin, and the controls take no
/// safe-area padding there), under the iPhone home
/// indicator where a thumb cannot reach it; the themes
/// below raise its container height and thumb size and
/// lift the non-fullscreen bar off the edge.
///
/// The fixed lift alone did not clear the indicator on
/// the owner's devices (plan 105): the bottom margins
/// of the seek bar and of the bottom button bar sharing
/// its stack now grow by the device's actual bottom
/// view padding, so the whole touch target and the
/// button row sit above the gesture area, and the
/// interruption banner pads itself the same way (see
/// player_safe_area_policy).
///
/// Plan 112: chapter skip for recordings. The points
/// are the unit's own silence-cut chapters, fetched
/// once as the screen opens ([PlayerScreen.loadChapters])
/// and validated on the way in (see the core chapter
/// parsing) — a title whose data is absent or broken
/// simply has no chapter controls, and no interval
/// fallback stands in for them. The transport rows
/// gain previous / next chapter buttons beside the
/// ±10 s skips, following the same seekable signal,
/// and the seek bar gains a tick at each point: the
/// bar is media_kit's, built inside its controls with
/// no slot for markers, so the ticks are an overlay
/// aligned to the bar from the same theme values the
/// controls lay it out with (see player_chapter_policy
/// and _ChapterTicksOverlay). Live viewing has no
/// chapters and is untouched.
///
/// Plan 139: two Fire TV field failures, both on the player
/// side of an otherwise healthy stream. On Android at API 28
/// or below (Fire OS 7), media_kit's async initialization
/// can wait forever for an event reply, so the player is
/// created with the synchronous property path there (see
/// app/mpv_compat.dart). And the viewer's decode-mode
/// setting (see player_hwdec_policy.dart) can move MPEG-2 —
/// or all decoding — off a hardware path that never
/// produces a picture; it is applied before open, alongside
/// the cache mode.
///
/// Plan 175: live timeshift on the proxy bank. While the
/// viewer pauses, the proxy keeps banking the stream up to
/// the playback buffer setting's cap (plan 126); the bank's
/// measured depth is the lag behind the live edge, shown in
/// the header once it passes the engage line. Resuming
/// drains the bank at the stepped catch-up rates (see
/// player_live_timeshift_policy). And a live picture that
/// stops advancing while it should be playing — the silent
/// freeze the fork's mod.12 measured — is recovered by
/// restarting the session at the edge, a bounded number of
/// times, before the plan-80 interruption notice takes
/// over.
/// Plan 176: the Niconico Jikkyo comment overlay, adopted
/// from nullpon19's fork. When the caller hands over the
/// channel source (live) or the recording's broadcast
/// window (recorded), the screen offers the overlay: a
/// toggle and an adjustment dialog in the app bar, the
/// danmaku layer over the picture, and a status strip
/// naming the Jikkyo channel the comments come from. The
/// comment path is wholly beside playback — its client,
/// session and timers are the screen's own, every failure
/// inside them is contained there, and leaving the screen
/// stops them like everything else. Default off; see
/// core/jikkyo/ and ui/jikkyo_policy.dart.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' as services;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app/background_session_notifier.dart';
import '../app/desktop_mini_player.dart';
import '../app/mpv_compat.dart';
import '../app/variant.dart';
import '../app/playback_event_log.dart';
import '../app/providers.dart';
import '../core/core.dart';
import 'channel_badge.dart';
import 'epg_screen.dart' show showEpgEventDetail;
import 'jikkyo_momentum_graph.dart';
import 'jikkyo_overlay.dart';
import 'mini_player_presentation.dart';
import 'jikkyo_policy.dart';
import 'player_audio_policy.dart';
import 'player_cache_policy.dart';
import 'player_click_osd.dart';
import 'player_chapter_policy.dart';
import 'player_error_policy.dart';
import 'player_deinterlace_policy.dart';
import 'player_hwdec_policy.dart';
import 'player_live_timeshift_policy.dart';
import 'player_mini_guide.dart';
import 'player_resume_policy.dart';
import 'player_safe_area_policy.dart';
import 'player_seek_policy.dart';
import 'player_next_episode_policy.dart';
import 'player_speed_policy.dart';
import 'player_teardown_policy.dart';
import 'player_track_policy.dart';
import 'player_tv_controls.dart';
import 'player_volume.dart';
import 'player_zap_policy.dart';
import 'widgets.dart' show showSnack;

/// A channel the viewer can move to from inside the
/// player (live viewing only): the name the header strip
/// shows, and the start that opens the channel's session —
/// the same start the channel's detail view runs for its
/// own viewing (see live_screen.dart). Switching channels
/// is starting the new channel's session after stopping
/// the old one (see PlaybackEngine.startLivePlayback).
class PlayerZapTarget {
  const PlayerZapTarget({
    required this.name,
    required this.start,
    this.serviceKey,
    this.jikkyoSource,
    this.logoBytes,
  });

  /// Display name: the channel's name, as the player's
  /// title for that channel.
  final String name;

  /// Starts this channel's playback session.
  final Future<PlaybackSession> Function() start;

  /// The channel's identity in the guide's space (see
  /// zapServiceKey in player_mini_guide.dart), when the
  /// caller knows it: the mini guide matches its channels
  /// to zap targets by it, so a programme's watch action
  /// lands on the right channel. Null when unknown — the
  /// mini guide then offers no watch for that channel.
  final String? serviceKey;

  /// The channel's Jikkyo source (plan 176), when the
  /// caller can describe the channel for the comment
  /// overlay's mapping. A switch to this target restarts
  /// the comment session against it; null leaves the
  /// switched-to channel without comments.
  final JikkyoChannelSource? jikkyoSource;

  /// The station logo for the switching header, when the
  /// caller has it (channel_badge.dart). Shown on the
  /// tight plate with no added white padding (fork
  /// mod.15).
  final List<int>? logoBytes;
}

/// How a Jikkyo channel match was reached, for the
/// 「実況調整」 dialog (plan 176).
String _jikkyoMatchSourceLabel(JikkyoMatchSource source) => switch (source) {
  JikkyoMatchSource.manual => '手動設定',
  JikkyoMatchSource.disabled => '手動無効',
  JikkyoMatchSource.unmatched => '未一致',
  _ => '自動判定',
};

/// The Jikkyo status strip's content (plan 176): the
/// status line's text (null hides the strip), the
/// programme-mismatch warning, and — for a recording —
/// the momentum buckets with the play position's
/// fraction. Carried by a ValueNotifier so the polling
/// that maintains it never rebuilds the player screen.
class _JikkyoStatus {
  const _JikkyoStatus({
    this.text,
    this.mismatch = false,
    this.buckets = const [],
    this.posFraction = 0,
  });

  final String? text;
  final bool mismatch;
  final List<int> buckets;
  final double posFraction;
}

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.title,
    required this.session,
    this.live = false,
    this.initialStart,
    this.timeSeekDuration,
    this.onResumePosition,
    this.loadChapters,
    this.zapTargets,
    this.zapIndex = 0,
    this.miniGuideReg,
    this.loadMiniGuide,
    this.currentEpisode,
    this.nextEpisode,
    this.onPlayNextEpisode,
    this.continuousPlaylist = false,
    this.onEpisodeCompleted,
    this.chase = false,
    this.onChaseFollowNext,
    this.liveRestart,
    this.jikkyoLive,
    this.jikkyoRecorded,
  });

  /// Display heading: a recording's title, or a live channel's
  /// name (plan 39). The screen itself is source-agnostic — it
  /// plays the session's stream, finite or endless.
  final String title;
  final PlaybackSession session;

  /// Whether the session is a live broadcast (plan 43). A live
  /// stream is unseekable by design, so mpv's seek complaint is
  /// non-fatal there (see player_error_policy).
  final bool live;

  /// Where a recording starts playing (plan 86): the resume
  /// position the nasne recorded for the title, when the viewer
  /// chose to continue from it. Null (and always null for live)
  /// starts at the beginning. Handed to mpv as the open start,
  /// so the proxy's time-seek path establishes the stream at
  /// that position from the first byte.
  final Duration? initialStart;

  /// The recording's length when its source can only be moved by
  /// time (see [TimeSeekSession]): each seek then re-opens the
  /// stream, and the positions shown are offset by where it
  /// starts. Null for everything mpv can seek itself.
  final Duration? timeSeekDuration;

  /// Where the position a recording was stopped at goes when
  /// this screen closes (plan 102): the unit is told, so its
  /// resume point — the value [initialStart] is later read
  /// from — follows the viewer. What is sent follows
  /// player_resume_policy: the stopped-at position, or zero
  /// (clearing the point) when playback ran to the end, and
  /// nothing at all when playback never started. Null (live
  /// viewing has no position to report) disables the report.
  ///
  /// The report is a notification to the unit, not local
  /// persistence: it is awaited inside its own task off the
  /// dispose path, and a failure is logged to the playback
  /// diagnostics and dropped — leaving the player must never
  /// fail or hang because a report did not land.
  ///
  /// Plan 104: the report is decided from the screen's own
  /// fields before teardown and sent as a guarded teardown
  /// step once the player's stop is under way; see
  /// player_teardown_policy for why dispose touches no ref
  /// and lets no step's failure starve the rest.
  final Future<void> Function(Duration position)? onResumePosition;

  /// Where this recording's chapter points come from
  /// (plan 112): called once as the screen opens and
  /// expected to answer the title's validated points.
  /// An empty answer — no chapters, or data that failed
  /// validation — simply leaves the screen without
  /// chapter controls. Null (live viewing has no
  /// chapters) disables the feature. The load runs
  /// beside the open, never before it, and a failure is
  /// logged and dropped: chapters decorate playback and
  /// must not delay or fail it.
  final Future<List<Duration>> Function()? loadChapters;

  /// The channels the viewer can move between without
  /// leaving the player (live viewing only, owner request
  /// 2026-11-23): the band's playable channels in the order
  /// the live list shows them, with the channel this screen
  /// opened at [zapIndex]. The header shows the previous
  /// and next channels beside the current one, and the
  /// up / down keys move as well (see player_zap_policy).
  /// Null — recordings, and live viewing whose band has a
  /// single playable channel — keeps the plain title and
  /// offers no movement.
  final List<PlayerZapTarget>? zapTargets;

  /// The index of the currently playing channel in
  /// [zapTargets].
  final int zapIndex;

  /// The all-channel mini guide (player_mini_guide.dart,
  /// adopted from nullpon19's fork): the registration the
  /// guide's programme cards act on, and the loader that
  /// builds the entries from the three band guides. Both
  /// null — recordings, and live viewing the caller did
  /// not wire — keeps the player without the strip.
  final RegisteredNasne? miniGuideReg;
  final Future<List<MiniGuideEntry>> Function(
    void Function(List<MiniGuideEntry> entries) onPartial,
  )?
  loadMiniGuide;

  /// The recorded episode this playback is of, when the caller
  /// knows it as a title (fork import: next-episode autoplay).
  /// Null for live playback and for callers that do not track
  /// episodes; the next-episode advance then never arms.
  final RecordedTitle? currentEpisode;

  /// The next episode of the same series, resolved by the
  /// caller; null when there is none (or autoplay is off — the
  /// caller withholds the episode rather than the player
  /// consulting the setting).
  final RecordedTitle? nextEpisode;

  /// Starts [nextEpisode] (and resolves the one after it) when
  /// the current episode ends. See player_next_episode_policy.
  final NextEpisodeStarter? onPlayNextEpisode;

  /// The advance wired through [nextEpisode] /
  /// [onPlayNextEpisode] is a viewer-chosen continuous
  /// playlist (plan 190; see player_playlist_policy), not a
  /// series' next episode: the countdown card names a next
  /// title rather than a next episode, and the advance is
  /// recorded under the continuous-play diagnostics. The
  /// mechanism is the same one — only its meaning differs.
  final bool continuousPlaylist;

  /// Called with an episode that played to its end because the
  /// next one took over, so the caller can settle its resume
  /// point (a finished episode reports position zero). The
  /// final episode of a viewing goes through [onResumePosition]
  /// as usual instead.
  final void Function(RecordedTitle finished)? onEpisodeCompleted;

  /// Chase playback (fork import): this viewing is of a
  /// recording still in progress. The player shows the
  /// recording state, offers no speed control (the policy
  /// excludes it) and no resume reporting — the caller simply
  /// withholds [onResumePosition] for a chase.
  final bool chase;

  /// When a chase viewing's recording ends, the caller can
  /// start the following programme's chase (the same channel's
  /// next slot, itself recording); the player then swaps to it
  /// in place. Null — or a null answer — ends the viewing as an
  /// ordinary completion.
  final NextEpisodeStarter? onChaseFollowNext;

  /// Starts a fresh session for the channel this screen is
  /// viewing (live viewing only, plan 175): the freeze
  /// recovery's restart route — the same start the live
  /// list ran for this screen's own session. A fresh
  /// session's stream starts at the live edge, which is
  /// where a frozen playback re-syncs to. Null (recordings;
  /// a live caller without a restart route) disables the
  /// automatic re-sync: a freeze then surfaces through the
  /// plan-80 interruption notice alone.
  final Future<PlaybackSession> Function()? liveRestart;

  /// The live channel's Jikkyo source (plan 176): what
  /// the comment overlay's channel mapping reads for this
  /// viewing. Null — recordings, and any live caller that
  /// cannot describe its channel — offers no overlay. A
  /// channel switch replaces it with the target's own
  /// source (see PlayerZapTarget.jikkyoSource).
  final JikkyoChannelSource? jikkyoLive;

  /// The recording's Jikkyo source (plan 176): the
  /// channel identity plus the broadcast window the
  /// past-log archive syncs the playback position against.
  /// Null — live viewing, and recordings whose listing
  /// carries no start or duration — offers no overlay.
  final JikkyoRecordedSource? jikkyoRecorded;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with WidgetsBindingObserver {
  late final Player _player;
  late final VideoController _videoController;
  late final WakelockSession _wakelockSession;

  /// Whether this screen's player runs media_kit's
  /// synchronous property path (plan 139): Android at API 28
  /// or below, decided once in [initState] from the SDK int
  /// read at startup (see app/mpv_compat.dart).
  bool _legacySyncMpvInit = false;

  /// The viewer's video decode mode in force for this screen
  /// (plan 139; see player_hwdec_policy.dart), snapshotted in
  /// [initState] so the video controller and the properties
  /// [_open] sets cannot disagree. A settings change applies
  /// from the next playback, like the buffer choice.
  late final VideoHwdecMode _hwdecMode;

  /// The viewer's deinterlace mode in force for this screen
  /// (plan 187; see player_deinterlace_policy.dart), snapshotted
  /// in [initState] beside [_hwdecMode] for the same reason:
  /// the property [_open] sets must match what the settings
  /// said when the screen opened.
  late final DeinterlaceMode _deinterlaceMode;

  /// Whether this screen runs on the TV variant, snapshotted
  /// in [initState] (the variant is chosen once at startup).
  /// The TV variant replaces the stock video controls with
  /// the remote-driven ones (plan 147; see
  /// player_tv_controls.dart) — the stock Material controls
  /// answer pointer events only, so a remote can neither
  /// raise them nor focus their buttons.
  late final bool _tvVariant;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _watchdog;
  bool _playing = false;
  String? _error;

  /// Interruption state (plan 80): playback that had started
  /// stopped mid-stream — a fatal player error after the
  /// start, or the silent stall of plan 78 — and the notice
  /// with its resume action is showing over the frozen frame.
  bool _interrupted = false;
  String? _interruptDetail;
  Timer? _stallTimer;

  /// The latest value of the playing stream (unlike
  /// [_playing], which latches once playback has started),
  /// and the signals the interruption policy reads: mpv's
  /// end-of-stream flag, whether buffering was the last
  /// observed state while playing, and the last position a
  /// resume should return to.
  bool _playingNow = false;
  bool _completed = false;
  bool _bufferingSincePlaying = false;
  Duration _lastPosition = Duration.zero;

  /// How long a mid-stream stop may last before it is
  /// surfaced as an interruption (plan 80): long enough for
  /// mpv's own recovery and a passing stall, short enough
  /// that a dead playback does not sit silent.
  static const Duration stallTimeout = Duration(seconds: 10);

  /// Tracks the demuxer currently reports, and the selection
  /// mpv currently holds (plan 53). Both start empty/'auto'
  /// and settle once the stream is being demuxed.
  Tracks _tracks = const Tracks();
  Track _selectedTrack = const Track();

  /// The demuxer's real audio tracks, without media_kit's
  /// synthetic 'auto'/'no' entries (plan 54).
  List<AudioTrack> get _realAudioTracks => [
    for (final track in _tracks.audio)
      if (isRealTrackId(track.id)) track,
  ];

  /// The demuxer's real subtitle tracks (plan 54).
  List<SubtitleTrack> get _realSubtitleTracks => [
    for (final track in _tracks.subtitle)
      if (isRealTrackId(track.id)) track,
  ];

  /// The caption toggle (plan 53). Default off, per the
  /// owner's spec; kept in this state only, never persisted.
  bool _subtitlesOn = false;

  /// The playback rate (plan 86, plan 85 item 7): 1.0 is
  /// normal speed. Offered for recordings only (see
  /// player_speed_policy); kept in this state only, like the
  /// caption and audio selections, and never persisted. mpv
  /// holds the rate on the player instance, so it carries
  /// over the in-place resume's re-open (plan 80) unchanged.
  double _playbackRate = 1.0;

  /// Whether mpv reports the current stream seekable,
  /// observed from its `seekable` property (player UI
  /// follow-up). Starts false — the skip buttons stay
  /// disabled until mpv gives a definite yes — and follows
  /// the property for the screen's lifetime. The buttons
  /// listen to this notifier directly, so no rebuild of
  /// this screen is involved when it flips. The property
  /// observation is registered on the player instance and
  /// dies with it; the notifier itself holds nothing that
  /// needs releasing.
  final ValueNotifier<bool> _seekable = ValueNotifier<bool>(false);

  /// The recording's chapter points (plan 112), loaded
  /// once as the screen opens (see [_loadChapters]).
  /// Empty — live viewing, a title without chapters, a
  /// load that failed — keeps the chapter buttons out
  /// of the transport rows and the ticks off the seek
  /// bar.
  List<Duration> _chapters = const [];

  /// Chapter presses gathered into one seek (KAI fork
  /// import; see ChapterSeekCoalescer): a burst of presses
  /// issues only the final target, so the proxy upstream
  /// is not re-established for intermediate chapters.
  late final ChapterSeekCoalescer _chapterSeeks = ChapterSeekCoalescer(
    _issueChapterSeek,
  );

  /// The demuxer read-ahead last applied for chapter
  /// movement, and the position bucket it was computed in
  /// (recomputed at most once per bucket; see
  /// chapterReadAheadSeconds).
  int? _chapterReadAheadApplied;
  int? _chapterReadAheadBucket;

  /// The device's Android SDK int, snapshotted in
  /// initState: the Android 9 audio adjustment branches
  /// on it at every open (player_audio_policy).
  int? _androidSdkInt;

  /// The live-start AAC recovery tracker and its expiry
  /// timer (player_audio_policy): a transient packet error
  /// at a live join is held for a bounded window instead
  /// of failing the start, and surfaced if playback does
  /// not start inside it.
  final LiveAudioStartupRecovery _audioStartup = LiveAudioStartupRecovery();
  Timer? _audioStartupTimer;

  // -- Player volume and Windows mini player (plan 185
  // supplement, adopted from tak's KAI derivative) --
  //
  // The volume and mute choices persist across viewings; the
  // notifiers are captured in initState so dispose can save
  // without reading a provider while deactivating (plan 104).
  // [_volumeApplier] coalesces drag updates to one mpv request
  // in flight plus the newest pending value.
  late final DesktopMiniPlayer _miniPlayer;
  late final VolumeApplier _volumeApplier;
  late final PlayerVolumeNotifier _volumeNotifier;
  late final PlayerMutedNotifier _mutedNotifier;
  double _lastVolume = 100.0;
  bool _lastMuted = false;
  double? _lastAppliedVolume;
  Timer? _volumeSaveTimer;

  /// Windows mini-player state: the same session and player
  /// keep running while the top-level window shrinks. The
  /// reference picture size is captured before the resize so
  /// the Jikkyo text can shrink with the picture.
  bool _miniActive = false;
  bool _miniChanging = false;
  bool _miniPinned = true;
  MiniPlayerReference? _miniReference;
  Timer? _miniSaveTimer;
  Size? _videoViewportSize;

  bool get _miniAvailable => Platform.isWindows && !_tvVariant;

  double get _mediaAspect {
    final width = _player.state.width;
    final height = _player.state.height;
    return width != null && height != null && width > 0 && height > 0
        ? width / height
        : 16.0 / 9.0;
  }

  /// The latest duration the player reported, kept for
  /// the Jikkyo momentum graph's position fraction
  /// (plan 176). Zero until the demuxer names one.
  Duration _lastDuration = Duration.zero;

  // -- Niconico Jikkyo (plan 176) --
  //
  // The comment overlay's state: whether it is on for
  // this screen (the persisted switch, snapshotted at
  // initState and written back by the toggle), the
  // channel source in force (the widget's at the open,
  // the zap target's after a switch), and the comment
  // session itself. Everything here is beside playback:
  // no failure in it reaches the player's state machine,
  // and its timers and connections are torn down with
  // the screen.

  /// Whether the overlay is on for this screen. The
  /// settings providers restore asynchronously, so
  /// initState also re-checks once the restore lands
  /// (see there); [_jikkyoToggleTouched] marks a viewer
  /// decision in this screen, which the restore must not
  /// override.
  bool _jikkyoOn = false;
  bool _jikkyoToggleTouched = false;

  /// The Jikkyo client, read once in [initState] (the
  /// teardown reads no provider; see [_diag]).
  late final JikkyoClient _jikkyoClient;

  /// The playback buffer choice in force for this
  /// screen, snapshotted in [initState]: it is part of
  /// the live comment delay (see jikkyo_policy).
  int _jikkyoBufferSeconds = 0;

  /// The channel source the comment session resolves
  /// against (live only; a recording's is the widget's
  /// and never changes).
  JikkyoChannelSource? _jikkyoSource;

  /// The mapping the current session resolved, and the
  /// settings it resolved from (the restore re-check
  /// compares against the latter).
  JikkyoChannelMatch? _jikkyoMatch;
  JikkyoSettings? _jikkyoStartSettings;

  JikkyoPlaybackController? _jikkyoController;
  final JikkyoDanmakuController _jikkyoOverlayController =
      JikkyoDanmakuController();
  Timer? _jikkyoSyncTimer;

  /// The status strip's content, driven by the sync tick
  /// through this notifier so the 250 ms polling never
  /// rebuilds the player screen itself.
  final ValueNotifier<_JikkyoStatus> _jikkyoStatus = ValueNotifier(
    const _JikkyoStatus(),
  );

  /// Whether this viewing can offer the overlay at all:
  /// the caller handed over a channel source.
  bool get _jikkyoAvailable =>
      widget.live ? widget.jikkyoLive != null : widget.jikkyoRecorded != null;

  /// How long playback may take to reach the playing state before
  /// the screen gives up with a timeout error (plan 29). Kept
  /// above mpv's network timeout (plan 30) so mpv's own classified
  /// error normally surfaces first and this stays a backstop.
  static const Duration startTimeout = Duration(seconds: 45);

  /// mpv's network timeout, set before opening (plan 30). The
  /// factory default of 5 s is shorter than a slow path's time to
  /// first byte even with the streaming proxy.
  static const int mpvNetworkTimeoutSeconds = 30;

  /// Seek bar dimensions in the video controls (player UI
  /// follow-up). The stock Material theme's visible bar is
  /// 2.4 px inside a 36 px container with a 12.8 px thumb;
  /// the container is the touch target, so it grows to
  /// 48 px, the thumb to 16 px and the visible bar to 4 px.
  /// The desktop theme takes the same three values.
  static const double seekBarThickness = 4.0;
  static const double seekBarTouchHeight = 48.0;
  static const double seekBarThumbDiameter = 16.0;

  /// How far the non-fullscreen seek bar is lifted off the
  /// video's bottom edge (player UI follow-up). Outside
  /// fullscreen the stock theme gives the bar a zero margin
  /// and the controls no safe-area padding, leaving it
  /// under the iPhone home indicator; the fullscreen theme
  /// already carries a 42 px margin over the safe-area
  /// padding and keeps it. This lift is only the gap kept
  /// above the gesture area: the theme adds the device's
  /// bottom view padding under it (plan 105, see
  /// player_safe_area_policy).
  static const double seekBarBottomLift = 12.0;

  /// The diagnostics log, captured in [initState] (plan
  /// 104): dispose and the teardown it drives read no
  /// provider through ref — Riverpod 3 throws once the
  /// widget is deactivating, and a throw there aborts the
  /// teardown (see player_teardown_policy).
  late final DiagLog _diag;

  /// The always-on playback event ring (fork import), captured
  /// in [initState] like [_diag]: the screen's milestones —
  /// opens, completions, interruptions, errors — are recorded
  /// even while debug mode is off. Null when the app has no
  /// store directory (tests / headless contexts).
  late final PlaybackEventRingLog? _eventLog;

  /// The episode currently on screen and the one after it
  /// (fork import); seeded from the widget and advanced by
  /// each next-episode switch.
  RecordedTitle? _currentEpisode;
  RecordedTitle? _nextEpisode;

  /// The viewer closed the next-episode countdown card for
  /// this episode: no card, no automatic advance.
  bool _nextDismissed = false;

  /// A next-episode switch is in flight; player events in the
  /// window are reconciled the way a zap reconciles them.
  bool _switchingNext = false;

  /// Whole seconds left on the countdown card, when it shows.
  int? _countdownSeconds;

  // -- Background pause / auto-release (fork import, mod.15) --
  //
  // On mobile (iOS / Android, not the TV edition) leaving
  // the app pauses playback and starts the auto-release
  // clock: the session keeps holding the unit for the
  // viewer's chosen minutes — a live timeshift bank keeps
  // filling meanwhile — with a one-minute countdown
  // notification, then suspends the upstream (tuner /
  // stream slot and AKE session freed) and offers the
  // in-place resume on return. Desktop and TV never enter
  // this state; their background behaviour is unchanged.

  /// The notification bridge; inert off mobile.
  final BackgroundSessionNotifier _bgNotifier = BackgroundSessionNotifier();

  /// Playback is paused because the app went to the
  /// background, and the auto-release clock is running.
  bool _pausedByBackground = false;

  /// The auto-release (or the notification's end action)
  /// suspended the upstream; the resume re-authenticates.
  bool _releasedByBackgroundIdle = false;
  DateTime? _backgroundPausedAt;
  Timer? _backgroundIdleReleaseTimer;

  /// Whether the background-pause flow applies here.
  bool get _backgroundPauseApplies =>
      !_tvVariant && (Platform.isIOS || Platform.isAndroid);

  void _ring(String event, [Map<String, Object?> fields = const {}]) {
    _eventLog?.record(event, fields);
  }

  /// The session currently playing: [PlayerScreen.session]
  /// at the first open, and the zap target's own session
  /// after a channel switch (see _zapTo). Leaving the
  /// screen stops this one; a switch stops the replaced
  /// one as it swaps.
  late PlaybackSession _session;

  /// Where the viewer stands in [PlayerScreen.zapTargets].
  int _zapIndex = 0;

  /// A channel switch is in flight: the old session is
  /// stopping or the new one is starting. Movement input
  /// is ignored meanwhile, so a held key or a double tap
  /// cannot queue competing starts against one tuner.
  bool _zapping = false;

  /// An open is in flight (the first open, or a switch's):
  /// channel movement and the in-place resume wait for it
  /// to land, so two opens never race on the one player.
  bool _opening = false;

  /// Time-only seek state ([PlayerScreen.timeSeekDuration]):
  /// where the open stream starts within the recording, the
  /// seek under way, and the latest one asked for meanwhile.
  Duration _timeBase = Duration.zero;
  Duration? _activeSeek;
  Duration? _pendingSeek;
  bool _timeSeeking = false;

  bool get _timeSeekOnly => widget.timeSeekDuration != null;

  /// The positions the controls show. During a time-only seek
  /// the player passes through zero, which is not a position in
  /// the recording.
  late final Stream<Duration> _controlsPosition = _timeSeekOnly
      ? _player.stream.position
            .where((_) => !_timeSeeking)
            .map((position) => _timeBase + position)
      : _player.stream.position;
  late final Stream<Duration> _controlsDuration = _timeSeekOnly
      ? const Stream<Duration>.empty()
      : _player.stream.duration;
  Duration get _controlsInitialPosition =>
      _timeSeekOnly ? _lastPosition : _player.state.position;
  Duration get _controlsInitialDuration =>
      widget.timeSeekDuration ?? _player.state.duration;

  /// Moves a time-only recording to [wanted]. Requests arriving
  /// during a seek collapse into the latest. A failure leaves
  /// the interruption notice up, whose resume asks again.
  Future<void> _seekByTime(Duration wanted, {bool resuming = false}) async {
    final session = _session;
    if (session is! TimeSeekSession || !mounted) return;
    if (!resuming &&
        (_opening || _pausedByBackground || _releasedByBackgroundIdle)) {
      return;
    }
    final end = widget.timeSeekDuration! - const Duration(seconds: 1);
    _pendingSeek = wanted > end
        ? end
        : wanted < Duration.zero
        ? Duration.zero
        : wanted;
    if (_timeSeeking) return;
    _timeSeeking = true;
    final play = resuming || _interrupted || _playingNow || _completed;
    _stallTimer?.cancel();
    try {
      while (_pendingSeek != null) {
        final goal = _pendingSeek!;
        _activeSeek = goal;
        _pendingSeek = null;
        final landed = await (session as TimeSeekSession).seekRecording(
          goal,
          () async {
            if (mounted) await _player.stop();
          },
        );
        if (!mounted) return;
        _diag(
          DiagCategory.genericRecording,
          'seek: asked ${goal.inSeconds}s, landed ${landed.inSeconds}s',
        );
        _timeBase = landed;
        _lastPosition = landed;
        if (_pendingSeek != null) continue;
        await _player.open(
          Media(_session.mediaUri.toString()),
          play: play && !_pausedByBackground,
        );
        if (!mounted) return;
        _completed = false;
        _bufferingSincePlaying = false;
        _applyEffectiveVolume();
        if (_playbackRate != 1.0) await _player.setRate(_playbackRate);
        if (!mounted) return;
        if (landed == Duration.zero && goal >= skipSeekStep) {
          showSnack(context, '移動先の時刻が機器から返されなかったため、先頭から再生します');
        }
      }
    } catch (e) {
      _diag(
        DiagCategory.genericRecording,
        'seek failed: ${e is NasneError ? '${e.category.name} ${e.code ?? ''}' : e.runtimeType}',
      );
      if (!mounted) return;
      _lastPosition = _pendingSeek ?? _activeSeek ?? _lastPosition;
      setState(() {
        _interrupted = true;
        _interruptDetail = '再生位置を変更できませんでした';
      });
    } finally {
      _pendingSeek = null;
      _activeSeek = null;
      _timeSeeking = false;
    }
  }

  /// Live timeshift state (plan 175; see
  /// player_live_timeshift_policy.dart): the once-a-second
  /// watch, the lag behind the live edge as the proxy's
  /// bank reports it, the catch-up rate in force, and the
  /// freeze watch's bookkeeping.
  Timer? _liveTimer;
  double? _liveLagSeconds;
  int _liveLagDisplaySeconds = -1;
  double _liveCatchUpRate = 1.0;
  bool _autoCatchUp = true;
  bool _bufferingNow = false;
  DateTime? _lastPositionAdvanceAt;
  Duration _lastAdvancePosition = Duration.zero;
  int _liveAutoResyncs = 0;

  /// Whether channel movement is offered (see
  /// player_zap_policy).
  bool get _canZap =>
      canZap(live: widget.live, targetCount: widget.zapTargets?.length ?? 0);

  /// The mini guide strip's state (player_mini_guide.dart):
  /// open or not, the entries as last loaded, and the
  /// refresh timer that keeps 今/次 honest while it stays
  /// open (a programme boundary passes under an open strip
  /// the same way it passes under the live list).
  bool _miniGuideOpen = false;
  bool _miniGuideLoading = false;
  List<MiniGuideEntry>? _miniGuideEntries;
  Timer? _miniGuideTimer;

  bool get _canMiniGuide =>
      widget.live &&
      widget.miniGuideReg != null &&
      widget.loadMiniGuide != null;

  /// Opens or closes the mini guide strip. Opening loads
  /// the entries and starts the periodic refresh; closing
  /// stops it. A load that lands after the strip closed
  /// (or the screen went away) is dropped.
  Future<void> _toggleMiniGuide() async {
    if (_miniGuideOpen) {
      _miniGuideTimer?.cancel();
      _miniGuideTimer = null;
      setState(() => _miniGuideOpen = false);
      return;
    }
    setState(() {
      _miniGuideOpen = true;
      _miniGuideLoading = true;
    });
    await _reloadMiniGuide();
    if (!mounted || !_miniGuideOpen) return;
    _miniGuideTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_reloadMiniGuide());
    });
  }

  Future<void> _reloadMiniGuide() async {
    final load = widget.loadMiniGuide;
    if (load == null) return;
    try {
      final entries = await load((partial) {
        if (!mounted || !_miniGuideOpen) return;
        setState(() {
          _miniGuideEntries = partial;
          _miniGuideLoading = false;
        });
      });
      if (!mounted || !_miniGuideOpen) return;
      setState(() {
        _miniGuideEntries = entries;
        _miniGuideLoading = false;
      });
    } catch (_) {
      if (!mounted || !_miniGuideOpen) return;
      setState(() => _miniGuideLoading = false);
    }
  }

  /// Opens the detail card of a programme tapped in the
  /// mini guide. The card is the guide's own
  /// (showEpgEventDetail): reservation works from it, and
  /// its watch action — offered only for the programme on
  /// air, and only when the channel is among this
  /// player's zap targets — zaps this player to the
  /// channel and closes the strip. Watching a channel of
  /// another band is not offered: the zap targets are
  /// this band's, by the zap design.
  void _openMiniGuideEvent(MiniGuideEntry entry, EpgEvent event) {
    final reg = widget.miniGuideReg;
    if (reg == null) return;
    final key = entry.serviceKey;
    int? zapIndex;
    if (key != null && widget.zapTargets != null) {
      for (var i = 0; i < widget.zapTargets!.length; i++) {
        if (widget.zapTargets![i].serviceKey == key) zapIndex = i;
      }
    }
    final now = DateTime.now();
    final onAir = !event.start.isAfter(now) && event.end.isAfter(now);
    final schedule = event == entry.now
        ? entry.nowSchedule
        : entry.nextSchedule;
    VoidCallback? onWatch;
    if (onAir && zapIndex != null) {
      final target = zapIndex;
      onWatch = () {
        if (_miniGuideOpen) unawaited(_toggleMiniGuide());
        if (target != _zapIndex) unawaited(_zapTo(target));
      };
    }
    showEpgEventDetail(
      context,
      reg: reg,
      channel: entry.channel,
      channelName: entry.channel.serviceName,
      event: event,
      reservedSchedule: schedule,
      onWatch: onWatch,
    );
  }

  @override
  void initState() {
    super.initState();
    _diag = ref.read(diagLogProvider);
    _eventLog = ref.read(playbackEventLogProvider);
    _currentEpisode = widget.currentEpisode;
    _nextEpisode = widget.nextEpisode;
    _tvVariant = ref.read(appVariantProvider).isTv;
    _session = widget.session;
    _zapIndex = widget.zapIndex;
    final zapTargets = widget.zapTargets;
    if (zapTargets != null &&
        (_zapIndex < 0 || _zapIndex >= zapTargets.length)) {
      // A caller-supplied index outside the targets must
      // not reach the header's lookups; fall back to the
      // first target rather than failing the screen.
      _zapIndex = 0;
    }
    if (_canZap || _canMiniGuide) {
      services.HardwareKeyboard.instance.addHandler(_onZapKeyEvent);
    }
    // The player's mpv initialization follows the device's
    // Android generation (plan 139; see app/mpv_compat.dart):
    // at API 28 or below the async initialization can wait
    // forever for an event reply, so the player is created
    // with the synchronous property path there. The SDK int
    // was read at startup (app/android_sdk.dart); an unknown
    // value keeps the long-standing async default.
    final androidSdkInt = ref.read(androidSdkIntProvider);
    _androidSdkInt = androidSdkInt;
    _legacySyncMpvInit = shouldUseLegacySyncMpvInit(
      isAndroid: Platform.isAndroid,
      androidSdkInt: androidSdkInt,
    );
    _player = _legacySyncMpvInit
        ? Player(configuration: const PlayerConfiguration(async: false))
        : Player();
    if (_legacySyncMpvInit) {
      _diag(
        DiagCategory.playback,
        'player: legacy sync mpv init (async: false, android api '
        '$androidSdkInt)',
      );
      unawaited(_kickLegacyMpvAfterInit());
    }
    _hwdecMode = ref.read(videoHwdecModeProvider);
    _deinterlaceMode = ref.read(deinterlaceModeProvider);
    _videoController = videoControllerHardwareAcceleration(_hwdecMode)
        ? VideoController(_player)
        : VideoController(
            _player,
            configuration: const VideoControllerConfiguration(
              enableHardwareAcceleration: false,
            ),
          );
    _wakelockSession = ref.read(playbackWakelockProvider).openSession();
    _miniPlayer = DesktopMiniPlayer(ref.read(keyValueStoreProvider));
    _volumeNotifier = ref.read(playerVolumeProvider.notifier);
    _mutedNotifier = ref.read(playerMutedProvider.notifier);
    _lastVolume = ref.read(playerVolumeProvider);
    _lastMuted = ref.read(playerMutedProvider);
    _volumeApplier = VolumeApplier((value) async {
      _lastAppliedVolume = value;
      await _player.setVolume(value);
    });
    _applyEffectiveVolume();
    _subscriptions.add(_player.stream.volume.listen(_onPlayerVolume));
    _watchdog = Timer(startTimeout, _onStartTimeout);
    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        _diag(DiagCategory.playback, 'player: playing=$playing');
        _wakelockSession.setPlaying(playing);
        final wasPlaying = _playingNow;
        _playingNow = playing;
        if (_zapping) {
          // A channel switch is in flight: this event may
          // still belong to the channel being left, so it
          // must not drive the start / interruption state
          // machine. _zapTo reconciles from _playingNow
          // when the switch completes.
          return;
        }
        if (playing) {
          _playing = true;
          _watchdog?.cancel();
          if (_audioStartup.onPlaybackStarted()) {
            _audioStartupTimer?.cancel();
            _diag(
              DiagCategory.playback,
              'player: live AAC startup error recovered '
              '(playback started inside the recovery window)',
            );
          }
          // A (re)start clears any interruption state
          // (plan 80): playback is running again, whether it
          // recovered on its own or the user resumed it.
          _stallTimer?.cancel();
          _bufferingSincePlaying = false;
          if (_interrupted && mounted) {
            setState(() {
              _interrupted = false;
              _interruptDetail = null;
            });
          }
        } else if (wasPlaying) {
          _onPlaybackStopped();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        _diag(DiagCategory.playback, 'player: buffering=$buffering');
        _bufferingNow = buffering;
        if (_playingNow) {
          // Buffering while mpv is trying to play is the
          // signature the plan-78 stalls left just before
          // mpv stopped (plan 80); buffering clearing again
          // while playing is a recovery and clears it.
          _bufferingSincePlaying = buffering;
        }
      }),
    );
    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        _diag(DiagCategory.playback, 'player: completed=$completed');
        // A seek's cut ends the old stream; that is not the end
        // of the recording.
        if (_timeSeeking) return;
        _completed = completed;
        if (completed) {
          _ring('completed', {
            'live': widget.live,
            'positionSec': _lastPosition.inSeconds,
          });
          if (widget.chase &&
              widget.onChaseFollowNext != null &&
              !_switchingNext) {
            unawaited(_followChaseNext());
          } else if (_nextEpisode != null &&
              !_nextDismissed &&
              !_switchingNext) {
            unawaited(_switchToNextEpisode());
          }
        }
      }),
    );
    _subscriptions.add(
      _player.stream.position.listen((position) {
        if (_timeSeeking) return;
        _lastPosition = _timeBase + position;
        _updateChapterReadAhead(position);
        _updateNextCountdown(position);
        // The freeze watch's heartbeat (plan 175): any
        // movement of the position is an advance.
        if (position != _lastAdvancePosition) {
          _lastAdvancePosition = position;
          _lastPositionAdvanceAt = DateTime.now();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.duration.listen((duration) {
        _lastDuration = widget.timeSeekDuration ?? duration;
      }),
    );
    _subscriptions.add(
      _player.stream.tracks.listen((tracks) {
        _diag(
          DiagCategory.playback,
          'player: tracks: video=${tracks.video.length} '
          'audio=${tracks.audio.length} subtitle=${tracks.subtitle.length} '
          '(real audio='
          '${realTrackIds([for (final t in tracks.audio) t.id]).length} '
          'real subtitle='
          '${realTrackIds([for (final t in tracks.subtitle) t.id]).length})',
        );
        for (final track in tracks.audio) {
          _diag(
            DiagCategory.playback,
            'player: audio track: id=${track.id} codec=${track.codec} '
            'channels=${track.channelscount} language=${track.language}',
          );
        }
        for (final track in tracks.subtitle) {
          _diag(
            DiagCategory.playback,
            'player: subtitle track: id=${track.id} codec=${track.codec} '
            'language=${track.language}',
          );
        }
        if (mounted) setState(() => _tracks = tracks);
        // Re-resolve the caption selection against the settled
        // track list: applies the forced-off default, or the
        // track the user asked for before the list arrived.
        _applySubtitleSelection();
      }),
    );
    _subscriptions.add(
      _player.stream.track.listen((track) {
        if (mounted) setState(() => _selectedTrack = track);
      }),
    );
    _subscriptions.add(
      _player.stream.error.listen((error) {
        _diag(DiagCategory.playback, 'player: error: $error');
        // The expected echo of the seek's cut.
        if (_timeSeeking) return;
        if (_zapping) {
          // An error surfacing during a channel switch may
          // belong to the channel being left (its proxy is
          // closing): it must not cancel the new channel's
          // watchdog or cover the new channel with the
          // start error. The switch's own open arbitrates
          // the new channel's start.
          _diag(
            DiagCategory.playback,
            'player: ignoring an error during a channel switch',
          );
          return;
        }
        final audioDecision = _audioStartup.onError(
          error,
          live: widget.live,
          alreadyPlaying: _playing,
          now: DateTime.now(),
        );
        if (audioDecision == LiveAudioStartupDecision.hold) {
          // A transient AAC packet error at the live join
          // (player_audio_policy): hold it for the bounded
          // recovery window. Playback starting inside the
          // window recovers it silently; the timer surfaces
          // it as the start failure if it does not. The
          // watchdog keeps running either way.
          _diag(
            DiagCategory.playback,
            'player: holding live AAC startup error for '
            '${liveAudioStartupRecoveryWindow.inSeconds}s '
            'recovery window',
          );
          _audioStartupTimer ??= Timer(
            liveAudioStartupRecoveryWindow,
            _onAudioStartupWindowExpired,
          );
          return;
        }
        if (!playerErrorIsFatal(
          error,
          live: widget.live,
          alreadyPlaying: _playing,
        )) {
          // A seek complaint the policy classes as benign
          // (plan 43, extended after 1.4.0): live viewing,
          // where the stream is unseekable by design, or any
          // playback already under way, where the complaint
          // can only be answering a seek and mpv keeps
          // playing. Leave the watchdog running as the
          // arbiter of a start that never reaches playback.
          _diag(
            DiagCategory.playback,
            'player: ignoring the seek complaint '
            '(live=${widget.live}, alreadyPlaying=$_playing)',
          );
          return;
        }
        if (_releasedByBackgroundIdle) {
          // The release cut the stream under mpv; its
          // complaint is the expected echo, and the release
          // notice already owns the screen.
          _diag(
            DiagCategory.playback,
            'player: ignoring an error after the background release',
          );
          return;
        }
        _wakelockSession.setPlaying(false);
        _watchdog?.cancel();
        _ring('player_error', {'live': widget.live, 'started': _playing});
        if (!mounted) return;
        if (_playing) {
          // The failure arrived after playback had started
          // (plan 80): an interruption, not a failed start.
          // Keep the frozen frame and offer the in-place
          // resume instead of replacing the screen with the
          // start-failure message.
          setState(() {
            _interrupted = true;
            _interruptDetail = error;
          });
        } else if (_error == null) {
          setState(() => _error = error);
        }
      }),
    );
    if (widget.live) {
      _liveTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _onLiveTick(),
      );
    }
    _observeSeekable();
    // The Jikkyo overlay (plan 176) snapshots its switch
    // and the buffer choice like the decode mode above:
    // a settings change applies from the next playback.
    // The persisted values restore asynchronously (see
    // the providers), so a microtask re-checks once the
    // restore has landed: an untouched screen follows the
    // restored switch, and a session started from the
    // default settings restarts against the restored ones
    // (the channel mapping may differ). A toggle the
    // viewer made in this screen is never overridden.
    _jikkyoClient = ref.read(jikkyoClientProvider);
    _jikkyoBufferSeconds = ref.read(playbackBufferProvider);
    _jikkyoOn = ref.read(jikkyoEnabledProvider);
    _jikkyoSource = widget.jikkyoLive;
    if (_jikkyoOn && _jikkyoAvailable) {
      _startOrRestartJikkyo();
    }
    Future.microtask(() {
      if (!mounted || _jikkyoToggleTouched) return;
      final restoredOn = ref.read(jikkyoEnabledProvider);
      if (restoredOn != _jikkyoOn) {
        setState(() => _jikkyoOn = restoredOn);
        if (restoredOn && _jikkyoAvailable) {
          _startOrRestartJikkyo();
        }
        return;
      }
      if (_jikkyoOn &&
          _jikkyoAvailable &&
          ref.read(jikkyoSettingsProvider) != _jikkyoStartSettings) {
        _startOrRestartJikkyo();
      }
    });
    if (_backgroundPauseApplies) {
      WidgetsBinding.instance.addObserver(this);
      _bgNotifier.setOnStopRequested(
        () => _releaseSessionForBackgroundIdle(fromNotificationAction: true),
      );
      // Permission is asked as playback opens: it cannot be
      // asked from the background, which is when the first
      // countdown would post. A refusal only silences the
      // countdown; the pause and release still happen.
      if (ref.read(backgroundIdleReleaseMinutesProvider) > 0) {
        unawaited(_bgNotifier.requestPermission());
      }
    }
    _open();
    _loadChapters();
  }

  /// The background-pause state machine (fork import,
  /// mod.15). Hidden/paused enters the pause; resumed
  /// cancels the clock and the countdown — or, when the
  /// delay already elapsed while the app was suspended
  /// and its timer never ran, releases on the spot.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_backgroundPauseApplies) return;
    if (state == AppLifecycleState.resumed) {
      _backgroundIdleReleaseTimer?.cancel();
      _backgroundIdleReleaseTimer = null;
      unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
      unawaited(_bgNotifier.endBackgroundGraceTask());
      if (!_releasedByBackgroundIdle &&
          shouldAutoReleaseForBackgroundElapsed(
            backgroundPausedAt: _backgroundPausedAt,
            now: DateTime.now(),
            releaseMinutes: ref.read(backgroundIdleReleaseMinutesProvider),
          )) {
        unawaited(_releaseSessionForBackgroundIdle());
      } else {
        _pausedByBackground = false;
        _backgroundPausedAt = null;
      }
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _enterBackgroundPausedState();
    }
  }

  /// Enters the background pause: pauses the player (a
  /// live bank keeps filling behind it), posts the
  /// countdown notification and arms the auto-release
  /// timer. Skipped while a switch/open is in flight, on
  /// an error or interruption, before playback ever
  /// started, and once already released — those states
  /// own their own recovery.
  void _enterBackgroundPausedState() {
    if (!mounted ||
        _pausedByBackground ||
        _releasedByBackgroundIdle ||
        !_playing ||
        _completed ||
        _interrupted ||
        _error != null ||
        _zapping ||
        _opening ||
        _switchingNext ||
        _session is! UpstreamSuspendable) {
      return;
    }
    _diag(
      DiagCategory.playback,
      'player: entering the background pause '
      '(live=${widget.live}, playing=$_playingNow)',
    );
    _ring('background_pause', {'live': widget.live});
    _stallTimer?.cancel();
    if (_playingNow) unawaited(_player.pause());
    _pausedByBackground = true;
    final pausedAt = DateTime.now();
    _backgroundPausedAt = pausedAt;
    final releaseMinutes = ref.read(backgroundIdleReleaseMinutesProvider);
    final baseTitle = widget.live
        ? 'TV 視聴を一時停止中（nasne 接続維持）'
        : '録画再生を一時停止中（nasne 接続維持）';
    final summary = _canZap ? widget.zapTargets![_zapIndex].name : widget.title;
    final payload = buildBackgroundCountdownNotificationPayload(
      baseTitle: baseTitle,
      summary: summary,
      pausedAt: pausedAt,
      releaseMinutes: releaseMinutes,
    );
    unawaited(_bgNotifier.beginBackgroundGraceTask());
    unawaited(
      _bgNotifier.showBackgroundSessionNotification(
        title: baseTitle,
        body: payload.initialBody,
        releaseMinutes: releaseMinutes,
        countdownUpdates: payload.countdownUpdates,
        releasedTitle: payload.releasedTitle,
        releasedBody: payload.releasedBody,
      ),
    );
    _backgroundIdleReleaseTimer?.cancel();
    if (releaseMinutes > 0) {
      _backgroundIdleReleaseTimer = Timer(
        Duration(minutes: releaseMinutes),
        () => unawaited(_releaseSessionForBackgroundIdle()),
      );
    }
  }

  /// Releases the unit from a background pause (fork
  /// import, mod.15): suspends the upstream stream and
  /// the AKE session immediately, whichever kind of
  /// playback holds them, and leaves the interruption
  /// notice with its resume on screen for the return.
  /// Idempotent; the timer, the elapsed check on resume
  /// and the notification action may all arrive.
  Future<void> _releaseSessionForBackgroundIdle({
    bool fromNotificationAction = false,
  }) async {
    _backgroundIdleReleaseTimer?.cancel();
    _backgroundIdleReleaseTimer = null;
    if (!mounted || _releasedByBackgroundIdle || _zapping || _switchingNext) {
      return;
    }
    _releasedByBackgroundIdle = true;
    _pausedByBackground = false;
    _backgroundPausedAt = null;
    _stallTimer?.cancel();
    _diag(
      DiagCategory.playback,
      'player: releasing the session from the background pause '
      '(fromNotification=$fromNotificationAction)',
    );
    _ring('background_release', {
      'live': widget.live,
      'fromNotification': fromNotificationAction,
    });
    if (_session case final UpstreamSuspendable suspendable) {
      try {
        await suspendable.suspendUpstream();
      } catch (e) {
        _diag(
          DiagCategory.playback,
          'player: background suspendUpstream failed: $e',
        );
      }
    }
    if (fromNotificationAction) {
      // The viewer ended it themselves: no released
      // confirmation is owed. A timer release keeps the
      // scheduled confirmation, which is its point.
      unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
    }
    unawaited(_bgNotifier.endBackgroundGraceTask());
    final releaseMinutes = ref.read(backgroundIdleReleaseMinutesProvider);
    if (mounted) {
      setState(() {
        _interrupted = true;
        _interruptDetail = fromNotificationAction
            ? '通知から視聴を終了し、nasne との接続を解放しました。'
            : 'バックグラウンド一時停止が $releaseMinutes 分を'
                  '超えたため、nasne との接続を自動解放しました。';
      });
    }
  }

  /// Clears the background-pause state for a fresh session
  /// (a zap, a next episode, a chase follow, a live
  /// re-sync): the new session starts in the foreground
  /// with no clock running against it.
  void _resetBackgroundPauseState() {
    _backgroundIdleReleaseTimer?.cancel();
    _backgroundIdleReleaseTimer = null;
    _pausedByBackground = false;
    _releasedByBackgroundIdle = false;
    _backgroundPausedAt = null;
    unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
    unawaited(_bgNotifier.endBackgroundGraceTask());
  }

  /// Applies the effective output volume (zero while muted)
  /// through the coalescing applier.
  void _applyEffectiveVolume() {
    unawaited(_volumeApplier.set(_lastMuted ? 0.0 : _lastVolume));
  }

  /// A volume change that did not come from this screen's own
  /// controls — the stock desktop volume button or its
  /// keyboard shortcuts — is adopted into the persisted state
  /// so the next viewing starts where this one left off.
  void _onPlayerVolume(double value) {
    if (!value.isFinite) return;
    final applied = _lastAppliedVolume;
    if (applied != null && (value - applied).abs() < 0.5) return;
    if (_lastMuted && value < 0.5) return;
    _lastVolume = clampPlayerVolume(value);
    _volumeNotifier.setVolume(_lastVolume);
    if (_lastMuted) {
      _lastMuted = false;
      _mutedNotifier.setMuted(false);
    }
    _scheduleVolumeSave();
  }

  void _setPlayerVolume(double value) {
    _lastVolume = clampPlayerVolume(value);
    _volumeNotifier.setVolume(_lastVolume);
    if (_lastMuted && _lastVolume > 0) {
      _lastMuted = false;
      _mutedNotifier.setMuted(false);
    }
    _applyEffectiveVolume();
    _scheduleVolumeSave();
  }

  void _togglePlayerMute() {
    _lastMuted = !_lastMuted;
    _mutedNotifier.setMuted(_lastMuted);
    _applyEffectiveVolume();
    _savePlayerVolume();
  }

  void _scheduleVolumeSave() {
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = Timer(
      const Duration(milliseconds: 800),
      _savePlayerVolume,
    );
  }

  void _savePlayerVolume() {
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = null;
    unawaited(_volumeNotifier.save());
    unawaited(_mutedNotifier.save());
  }

  /// Enters the Windows mini player: the window shrinks to the
  /// remembered rectangle while this screen, its session and
  /// its player stay exactly as they are.
  Future<void> _enterMiniPlayer() async {
    if (!_miniAvailable || _miniActive || _miniChanging) return;
    _miniChanging = true;
    final viewport = _videoViewportSize ?? MediaQuery.sizeOf(context);
    final reference = MiniPlayerReference(
      normalPictureHeight: miniPlayerVideoRect(viewport, _mediaAspect).height,
      normalOverlayHeight: viewport.height,
    );
    final entered = await _miniPlayer.enter();
    if (!mounted) {
      if (entered) unawaited(_miniPlayer.exit());
      return;
    }
    if (entered) {
      final pinned = await _miniPlayer.isPinned();
      if (!mounted) {
        unawaited(_miniPlayer.exit());
        return;
      }
      _miniSaveTimer?.cancel();
      _miniSaveTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_miniPlayer.save()),
      );
      setState(() {
        _miniActive = true;
        _miniPinned = pinned;
        _miniReference = reference;
        _miniChanging = false;
      });
      _diag(DiagCategory.playback, 'player: mini player entered');
    } else {
      setState(() => _miniChanging = false);
      _diag(DiagCategory.playback, 'player: mini player entry failed');
    }
  }

  Future<void> _exitMiniPlayer() async {
    if (!_miniActive || _miniChanging) return;
    _miniChanging = true;
    _miniSaveTimer?.cancel();
    _miniSaveTimer = null;
    final exited = await _miniPlayer.exit();
    if (!mounted) return;
    if (exited) {
      setState(() {
        _miniActive = false;
        _miniReference = null;
        _miniChanging = false;
      });
      _diag(DiagCategory.playback, 'player: mini player exited');
    } else {
      _miniSaveTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_miniPlayer.save()),
      );
      setState(() => _miniChanging = false);
      _diag(DiagCategory.playback, 'player: mini player exit failed');
    }
  }

  Future<void> _toggleMiniPinned() async {
    if (!_miniActive || _miniChanging) return;
    final target = !_miniPinned;
    if (await _miniPlayer.setPinned(target) && mounted) {
      setState(() => _miniPinned = target);
      unawaited(_miniPlayer.save());
    }
  }

  void _onStartTimeout() {
    if (!mounted || _playing || _error != null) return;
    _diag(
      DiagCategory.playback,
      'player: no playback within ${startTimeout.inSeconds} seconds; '
      'showing a timeout error',
    );
    _ring('start_timeout', {'timeoutSec': startTimeout.inSeconds});
    setState(
      () => _error =
          '再生が開始できませんでした (${startTimeout.inSeconds} 秒以内に'
          '映像が届きませんでした)。',
    );
  }

  /// A playing→stopped transition (plan 80): when the
  /// policy classes it as a mid-stream death, give mpv a
  /// grace period to recover on its own before surfacing
  /// anything.
  void _onPlaybackStopped() {
    // A background pause stops playback on purpose; the
    // stall watch must not turn it into an interruption.
    if (_pausedByBackground || _releasedByBackgroundIdle) return;
    if (_timeSeeking) return;
    if (!playbackStoppedEarly(
      alreadyPlaying: _playing,
      completed: _completed,
      bufferedBeforeStop: _bufferingSincePlaying,
    )) {
      return;
    }
    _diag(
      DiagCategory.playback,
      'player: playback stopped after buffering without '
      'completing; watching for a recovery for '
      '${stallTimeout.inSeconds} seconds (plan 80)',
    );
    _stallTimer?.cancel();
    _stallTimer = Timer(stallTimeout, _onStallTimeout);
  }

  void _onStallTimeout() {
    if (!mounted ||
        _playingNow ||
        _completed ||
        _error != null ||
        _pausedByBackground ||
        _releasedByBackgroundIdle) {
      return;
    }
    _diag(
      DiagCategory.playback,
      'player: playback did not recover; showing the '
      'interruption notice (plan 80)',
    );
    _ring('interrupted', {'positionSec': _lastPosition.inSeconds});
    setState(() => _interrupted = true);
  }

  /// Re-establishes playback after an interruption, in
  /// place (plan 80): the session — authentication, the
  /// loopback proxy and all — is still alive (only leaving
  /// the screen stops it), so resuming re-opens the same
  /// stream URL on the same player and, for a recording,
  /// starts from the last observed position. The title is
  /// never re-opened from the list, and nothing is
  /// re-asked. The player's properties (cache mode, sid)
  /// persist across the re-open; the track listener
  /// re-applies the caption selection when the new track
  /// list settles, exactly as at the first open.
  Future<void> _resume() async {
    if (_zapping || _opening) return;
    _diag(
      DiagCategory.playback,
      'player: resuming after an interruption at '
      '${_lastPosition.inSeconds}s (live=${widget.live})',
    );
    _stallTimer?.cancel();
    setState(() {
      _interrupted = false;
      _interruptDetail = null;
    });
    // The resume's open holds the same in-flight flag as a
    // switch's open (import adjustment, 2026-11-23): without
    // it a channel switch could start while this open is
    // still landing, and the two opens would race on the one
    // player — the switch stops the session this open is
    // reopening.
    _opening = true;
    try {
      // A background-released session re-establishes its
      // upstream (fresh AKE included) before the player
      // re-opens the loopback stream; a session that was
      // never suspended answers this as a no-op (fork
      // import, mod.15). A chase resumes at the position
      // it was left at; live resumes at the edge.
      if (_session case final UpstreamSuspendable suspendable) {
        await suspendable.resumeUpstream(
          forceReauthenticate: _releasedByBackgroundIdle,
          position: widget.chase ? _lastPosition : null,
        );
        _releasedByBackgroundIdle = false;
        _pausedByBackground = false;
        _backgroundPausedAt = null;
      }
      if (_timeSeekOnly) {
        // mpv cannot start this stream mid-way; the seek
        // re-opens it there, and reports its own failure.
        await _seekByTime(_lastPosition, resuming: true);
        _opening = false;
        return;
      }
      await _player.open(
        Media(
          _session.mediaUri.toString(),
          start: (!widget.live && _lastPosition > Duration.zero)
              ? _lastPosition
              : null,
        ),
      );
      _opening = false;
      _diag(DiagCategory.playback, 'player: resume open completed');
    } catch (e) {
      _opening = false;
      _diag(DiagCategory.playback, 'player: resume failed: $e');
      if (mounted) {
        setState(() {
          _interrupted = true;
          _interruptDetail = '$e';
        });
      }
    }
  }

  /// A key event for channel movement (desktop): the up
  /// key moves to the previous channel, the down key to
  /// the next, and the event is claimed, so the desktop
  /// controls do not also take it (their up / down keys
  /// are volume there; the on-screen volume control keeps
  /// working). Anything else — and any key while a menu
  /// or dialog sits over this screen, or while a switch
  /// or an open is in flight — passes through untouched.
  /// The keys stay live on the start error, so a channel
  /// whose start failed can be left by key as well as by
  /// tap.
  bool _onZapKeyEvent(services.KeyEvent event) {
    if (event is! services.KeyDownEvent) return false;
    if (_zapping || _opening) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    if (event.logicalKey == services.LogicalKeyboardKey.arrowUp) {
      _zapBy(-1);
      return true;
    }
    if (event.logicalKey == services.LogicalKeyboardKey.arrowDown) {
      _zapBy(1);
      return true;
    }
    // G toggles the mini guide (player_mini_guide.dart),
    // the desktop counterpart of the strip's app-bar
    // button; the swipe-up gesture the fork uses is not
    // adopted — it would fight the video controls'
    // gestures on the same surface.
    if (_canMiniGuide && event.logicalKey == services.LogicalKeyboardKey.keyG) {
      unawaited(_toggleMiniGuide());
      return true;
    }
    return false;
  }

  /// Moves [delta] channels from the current one, wrapping
  /// at the band's ends (see player_zap_policy).
  void _zapBy(int delta) {
    if (!_canZap || _zapping || _opening) return;
    _zapTo(
      zapIndexAfter(
        current: _zapIndex,
        delta: delta,
        count: widget.zapTargets!.length,
      ),
    );
  }

  /// Switches playback to the zap target at [index], in
  /// place: the current session stops, the target's
  /// session starts and opens on this screen's player, and
  /// the header follows. A start that fails lands on the
  /// start error this screen already shows for a failed
  /// open — the header strip stays, so the viewer can move
  /// back — and a switch that finishes after the screen
  /// went away stops the session it started, like the
  /// launcher does with a late start.
  ///
  /// The switch stays in flight until the new channel's
  /// open completes: player events arriving meanwhile may
  /// belong to the channel being left, so the listeners
  /// hold them back from the start / interruption state
  /// machine, and this method reconciles the playing
  /// state from the latest event when it lands.
  Future<void> _zapTo(int index) async {
    if (!_canZap || _zapping || _opening || index == _zapIndex) return;
    final target = widget.zapTargets![index];
    _diag(
      DiagCategory.playback,
      'player: zapping to channel ${target.name} '
      '(index $index of ${widget.zapTargets!.length})',
    );
    setState(() => _zapping = true);
    try {
      await _session.stop();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: zap: old session stop failed: $e');
    }
    if (!mounted) return;
    final PlaybackSession newSession;
    try {
      newSession = await target.start();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: zap: start failed: $e');
      if (mounted) {
        setState(() {
          _zapping = false;
          _error = '$e';
        });
      }
      return;
    }
    if (!mounted) {
      await newSession.stop();
      return;
    }
    _resetBackgroundPauseState();
    _session = newSession;
    // The new channel starts the way the first one did:
    // the watchdog arbitrates its start, and the playing /
    // interruption signals begin clean. The player's own
    // properties persist across the switch, and _open
    // re-pins what it pins at every open.
    _watchdog?.cancel();
    _watchdog = Timer(startTimeout, _onStartTimeout);
    _stallTimer?.cancel();
    _playing = false;
    _playingNow = false;
    _completed = false;
    _bufferingSincePlaying = false;
    _bufferingNow = false;
    // The new channel starts at the live edge: the
    // timeshift state and the freeze-recovery count begin
    // clean with it (plan 175).
    _liveAutoResyncs = 0;
    _resetLiveTimeshiftState();
    setState(() {
      _zapIndex = index;
      _interrupted = false;
      _interruptDetail = null;
      _error = null;
      _tracks = const Tracks();
      _selectedTrack = const Track();
    });
    await _open();
    if (!mounted) return;
    // The comment session follows the channel (plan 176):
    // the new channel's source replaces the old one's, and
    // a session that is on restarts against it.
    _jikkyoSource = target.jikkyoSource;
    if (_jikkyoOn) {
      _startOrRestartJikkyo();
    }
    setState(() {
      _zapping = false;
      // Player events were held back while the switch was
      // in flight; if the new channel already reached
      // playing in that window, take up the started state
      // the playing listener would have set.
      if (_playingNow) {
        _playing = true;
        _watchdog?.cancel();
        // Playback reached during the switch also recovers
        // a held AAC startup error (player_audio_policy);
        // the playing listener held it back while zapping.
        if (_audioStartup.onPlaybackStarted()) {
          _audioStartupTimer?.cancel();
        }
      }
    });
  }

  /// Continues a chase into the following programme (fork
  /// import): the recording this viewing chased has ended, and
  /// the caller's starter begins chasing the next slot's
  /// recording. The swap follows the next-episode pattern; the
  /// viewing stays a chase throughout.
  Future<void> _followChaseNext() async {
    final starter = widget.onChaseFollowNext;
    final finished = _currentEpisode;
    if (starter == null || finished == null || _switchingNext) return;
    _switchingNext = true;
    _diag(
      DiagCategory.playback,
      'player: chase: following into the next programme',
    );
    _ring('chase_follow');
    try {
      await _session.stop();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: chase follow: stop failed: $e');
    }
    if (!mounted) return;
    final NextEpisodePlayback? started;
    try {
      started = await starter(finished);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: chase follow: start failed: $e');
      if (mounted) setState(() => _switchingNext = false);
      return;
    }
    if (started == null) {
      if (mounted) setState(() => _switchingNext = false);
      return;
    }
    final playback = started;
    if (!mounted) {
      await playback.session.stop();
      return;
    }
    _resetBackgroundPauseState();
    _session = playback.session;
    _watchdog?.cancel();
    _watchdog = Timer(startTimeout, _onStartTimeout);
    _stallTimer?.cancel();
    _playing = false;
    _playingNow = false;
    _completed = false;
    _bufferingSincePlaying = false;
    setState(() {
      _currentEpisode = playback.title;
      _interrupted = false;
      _interruptDetail = null;
      _error = null;
      _tracks = const Tracks();
      _selectedTrack = const Track();
    });
    await _open();
    if (!mounted) return;
    setState(() {
      _switchingNext = false;
      if (_playingNow) {
        _playing = true;
        _watchdog?.cancel();
      }
    });
  }

  /// Keeps the next-episode countdown card in step with the
  /// playback position (fork import). Only visibility / second
  /// changes touch the state, so the per-position events do
  /// not rebuild the screen.
  void _updateNextCountdown(Duration position) {
    if (!mounted || _nextEpisode == null) return;
    final state = nextEpisodeCountdownState(
      live: widget.live,
      hasNext: true,
      dismissed: _nextDismissed,
      switching: _switchingNext,
      interrupted: _interrupted,
      hasError: _error != null,
      position: position,
      duration: _player.state.duration,
    );
    final next = state.visible ? state.remainingSeconds : null;
    if (next != _countdownSeconds) {
      setState(() => _countdownSeconds = next);
    }
  }

  /// Advances to the next episode in place (fork import), on
  /// the pattern of a channel zap: the finished episode's
  /// session stops, the caller's starter begins the next one,
  /// and this screen opens it with its state reset. The
  /// finished episode is reported through [onEpisodeCompleted]
  /// before the swap, so its resume point settles as watched
  /// to the end.
  Future<void> _switchToNextEpisode() async {
    final next = _nextEpisode;
    final starter = widget.onPlayNextEpisode;
    if (next == null || starter == null || _switchingNext) return;
    _switchingNext = true;
    final finished = _currentEpisode;
    _diag(
      DiagCategory.playback,
      'player: advancing to the next episode "${next.title}"',
    );
    if (widget.continuousPlaylist) {
      _diag(
        DiagCategory.continuousPlay,
        'playlist: advancing to "${next.title}" '
        'at ${playbackSpeedLabel(_playbackRate)}',
      );
    }
    _ring('next_episode', {'positionSec': _lastPosition.inSeconds});
    if (finished != null) {
      widget.onEpisodeCompleted?.call(finished);
    }
    try {
      await _session.stop();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: next: old session stop failed: $e');
    }
    if (!mounted) return;
    final NextEpisodePlayback? started;
    try {
      started = await starter(next);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: next: start failed: $e');
      if (mounted) {
        setState(() {
          _switchingNext = false;
          _error = '$e';
        });
      }
      return;
    }
    if (started == null) {
      if (mounted) setState(() => _switchingNext = false);
      return;
    }
    final playback = started;
    if (!mounted) {
      await playback.session.stop();
      return;
    }
    _resetBackgroundPauseState();
    _session = playback.session;
    _watchdog?.cancel();
    _watchdog = Timer(startTimeout, _onStartTimeout);
    _stallTimer?.cancel();
    _playing = false;
    _playingNow = false;
    _completed = false;
    _bufferingSincePlaying = false;
    setState(() {
      _currentEpisode = playback.title;
      _nextEpisode = playback.followingEpisode;
      _nextDismissed = false;
      _countdownSeconds = null;
      _interrupted = false;
      _interruptDetail = null;
      _error = null;
      _tracks = const Tracks();
      _selectedTrack = const Track();
    });
    await _open();
    if (!mounted) return;
    setState(() {
      _switchingNext = false;
      if (_playingNow) {
        _playing = true;
        _watchdog?.cancel();
      }
    });
  }

  /// The once-a-second live watch (plan 175): refreshes
  /// the lag the header chip shows from the session's bank
  /// probe, drives the automatic catch-up rate, and runs
  /// the freeze watch. The timer only runs for live
  /// viewing; recorded playback never starts it.
  void _onLiveTick() {
    if (!mounted) return;
    // A background pause freezes the picture on purpose;
    // the freeze watch must not re-sync or give up on it.
    if (_pausedByBackground || _releasedByBackgroundIdle) return;
    // A session that has played a full minute of content
    // earns the freeze-recovery count back.
    if (_liveAutoResyncs > 0 && _lastPosition >= liveFreezeResetPlayback) {
      _liveAutoResyncs = 0;
    }
    final lag = switch (_session) {
      LiveBankProbe probe => probe.liveBankSeconds,
      _ => null,
    };
    _liveLagSeconds = lag;
    final displaySeconds = lag?.floor() ?? -1;
    if (displaySeconds != _liveLagDisplaySeconds) {
      _liveLagDisplaySeconds = displaySeconds;
      setState(() {});
    }
    // The catch-up follows the bank while the picture is
    // this screen's to drive: not during a swap, and not
    // while an interruption or an error owns the screen.
    if (!_zapping && !_opening && _error == null && !_interrupted) {
      if (_playingNow && lag != null) {
        final target = liveCatchUpTargetRate(
          lagSeconds: lag,
          currentRate: _liveCatchUpRate,
          autoCatchUpEnabled: _autoCatchUp,
        );
        if (target != _liveCatchUpRate) {
          unawaited(_applyLiveCatchUpRate(target));
        }
      } else if (_bufferingNow && _liveCatchUpRate > 1.0) {
        // The bank ran dry under the catch-up: the viewer
        // is back at the live edge — or the source stalled,
        // which the plan-129 reconnect owns. Either way the
        // rate's work is done.
        unawaited(_applyLiveCatchUpRate(1.0));
      }
    }
    // The freeze watch.
    final lastAdvance = _lastPositionAdvanceAt;
    if (lastAdvance == null) return;
    final action = liveFreezeAction(
      live: widget.live,
      playingNow: _playingNow,
      bufferingNow: _bufferingNow,
      interrupted: _interrupted,
      hasError: _error != null,
      swapInFlight: _zapping || _opening,
      sincePositionAdvance: DateTime.now().difference(lastAdvance),
      autoResyncsUsed: _liveAutoResyncs,
    );
    switch (action) {
      case LiveFreezeAction.resync:
        unawaited(_resyncLiveToEdge());
      case LiveFreezeAction.giveUp:
        _diag(
          DiagCategory.playback,
          'player: live position still frozen after '
          '$liveFreezeMaxAutoResyncs automatic re-syncs; '
          'showing the interruption notice (plan 175)',
        );
        setState(() => _interrupted = true);
      case LiveFreezeAction.none:
        break;
    }
  }

  /// Applies the live catch-up rate (plan 175): the
  /// automatic counterpart of [_selectPlaybackRate], kept
  /// in its own field so the recorded speed menu's rate is
  /// never the live rate's business.
  Future<void> _applyLiveCatchUpRate(double rate) async {
    if (rate == _liveCatchUpRate) return;
    _diag(
      DiagCategory.playback,
      'player: live catch-up rate -> ${playbackSpeedLabel(rate)} '
      '(lag ${_liveLagSeconds?.toStringAsFixed(1)}s)',
    );
    if (mounted) setState(() => _liveCatchUpRate = rate);
    try {
      await _player.setRate(rate);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: live catch-up rate failed: $e');
    }
  }

  /// The header chip's tap (plan 175): turns the automatic
  /// catch-up off or back on. Turning it off returns the
  /// rate to 1.0 at once; the lag itself stays — the bank
  /// is still there, draining at the normal rate.
  void _toggleAutoCatchUp() {
    setState(() => _autoCatchUp = !_autoCatchUp);
    _diag(
      DiagCategory.playback,
      'player: live auto catch-up ${_autoCatchUp ? 'on' : 'off'} '
      '(user toggle)',
    );
    if (!_autoCatchUp && _liveCatchUpRate != 1.0) {
      unawaited(_applyLiveCatchUpRate(1.0));
    }
  }

  /// Resets the timeshift state for a fresh live session
  /// (a channel switch, a freeze re-sync): the new stream
  /// starts at the live edge, so the lag clears and the
  /// rate returns to 1.0.
  void _resetLiveTimeshiftState() {
    _liveLagSeconds = null;
    _liveLagDisplaySeconds = -1;
    _lastPositionAdvanceAt = null;
    _lastAdvancePosition = Duration.zero;
    if (_liveCatchUpRate != 1.0) {
      unawaited(_applyLiveCatchUpRate(1.0));
    }
  }

  /// The freeze recovery (plan 175): restart the live
  /// session so playback resumes at the live edge. A fresh
  /// session's stream starts at the edge by construction —
  /// the proxy's stream cannot be rewound to it — so the
  /// recovery is the channel switch's swap with the same
  /// channel's own start, and it runs under the switch's
  /// in-flight flag: input and the stream listeners hold
  /// back exactly as during a zap.
  Future<void> _resyncLiveToEdge() async {
    final restart = widget.liveRestart;
    if (restart == null || _zapping || _opening) return;
    _liveAutoResyncs++;
    _diag(
      DiagCategory.playback,
      'player: live position frozen for '
      '${liveFreezeResyncThreshold.inSeconds} seconds; re-syncing '
      'to the live edge with a fresh session '
      '(attempt $_liveAutoResyncs of $liveFreezeMaxAutoResyncs)',
    );
    setState(() => _zapping = true);
    try {
      await _session.stop();
    } catch (e) {
      _diag(
        DiagCategory.playback,
        'player: resync: old session stop failed: $e',
      );
    }
    if (!mounted) return;
    final PlaybackSession newSession;
    try {
      newSession = await restart();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: resync: start failed: $e');
      if (mounted) {
        setState(() {
          _zapping = false;
          _error = '$e';
        });
      }
      return;
    }
    if (!mounted) {
      await newSession.stop();
      return;
    }
    _resetBackgroundPauseState();
    _session = newSession;
    // The restarted channel starts the way the first one
    // did, as in _zapTo.
    _watchdog?.cancel();
    _watchdog = Timer(startTimeout, _onStartTimeout);
    _stallTimer?.cancel();
    _playing = false;
    _playingNow = false;
    _completed = false;
    _bufferingSincePlaying = false;
    _bufferingNow = false;
    _resetLiveTimeshiftState();
    setState(() {
      _interrupted = false;
      _interruptDetail = null;
      _error = null;
      _tracks = const Tracks();
      _selectedTrack = const Track();
    });
    await _open();
    if (!mounted) return;
    setState(() {
      _zapping = false;
      if (_playingNow) {
        _playing = true;
        _watchdog?.cancel();
      }
    });
  }

  /// The channel source the comment session resolves
  /// against now (plan 176): the live source in force
  /// (the widget's, or the zap target's after a switch),
  /// or the recording's fixed one.
  JikkyoChannelSource? get _currentJikkyoSource =>
      widget.live ? _jikkyoSource : widget.jikkyoRecorded?.channel;

  /// Starts the comment session for the viewing in force,
  /// replacing any session already running (plan 176):
  /// resolves the channel mapping from the current
  /// settings, opens the live stream or the archive sync,
  /// and starts the polling timer that feeds the overlay.
  /// A channel with no mapping (or a manual "off") gets
  /// the status line only — there is nothing to connect
  /// to, and that is a normal state, not a failure.
  void _startOrRestartJikkyo() {
    unawaited(_stopJikkyo());
    if (!_jikkyoOn || !mounted || !_jikkyoAvailable) return;
    final settings = ref.read(jikkyoSettingsProvider);
    _jikkyoStartSettings = settings;
    final source = _currentJikkyoSource;
    if (source == null) {
      _jikkyoMatch = null;
      _refreshJikkyoStatus(settings);
      return;
    }
    final match = source.resolve(settings);
    _jikkyoMatch = match;
    if (!match.hasChannel) {
      _diag(
        DiagCategory.playback,
        'jikkyo: no channel for ${match.displayLabel} '
        '(source: ${match.source.name}); overlay stays empty',
      );
      _refreshJikkyoStatus(settings);
      return;
    }
    final controller = JikkyoPlaybackController(
      client: _jikkyoClient,
      onStateChanged: _onJikkyoStateChanged,
    );
    _jikkyoController = controller;
    if (widget.live) {
      controller.startLive(
        jkId: match.jkId!,
        initialNasneTitle: source.programTitle ?? '',
      );
    } else {
      final recorded = widget.jikkyoRecorded!;
      controller.startRecorded(
        jkId: match.jkId!,
        scheduledStart: recorded.scheduledStart,
        duration: Duration(seconds: recorded.durationSeconds),
      );
    }
    _diag(
      DiagCategory.playback,
      'jikkyo: started for ${match.jkId} '
      '(channel: ${match.displayLabel}, source: ${match.source.name})',
    );
    _jikkyoSyncTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _syncJikkyoTick(),
    );
    _refreshJikkyoStatus(settings);
  }

  /// Stops the comment session (plan 176): the polling
  /// timer, the live connection and the archive state go
  /// away, and the overlay is emptied. Runs from the
  /// toggle, a restart, and the screen's teardown — the
  /// teardown path reads no provider and tolerates being
  /// called with nothing running.
  Future<void> _stopJikkyo() async {
    _jikkyoSyncTimer?.cancel();
    _jikkyoSyncTimer = null;
    final controller = _jikkyoController;
    _jikkyoController = null;
    _jikkyoMatch = null;
    _jikkyoOverlayController.clear();
    if (controller != null) {
      controller.dispose();
    }
  }

  /// The comment session reports a change worth showing
  /// (plan 176): the live channel info landed, or an
  /// archive chunk did. Refreshes the status strip only.
  void _onJikkyoStateChanged() {
    if (!mounted || !_jikkyoOn) return;
    _refreshJikkyoStatus(ref.read(jikkyoSettingsProvider));
  }

  /// One polling step (plan 176): asks the session for
  /// the comments whose moment the picture has reached
  /// since the last step and hands them to the overlay.
  /// While playback is not running nothing is polled —
  /// for a recording the position stands still anyway,
  /// and for live the frozen frame's moment has passed:
  /// on resume the session's cursor jump drops the gap
  /// instead of dumping it on screen.
  void _syncJikkyoTick() {
    if (!mounted || !_jikkyoOn) return;
    final controller = _jikkyoController;
    if (controller == null) return;
    final settings = ref.read(jikkyoSettingsProvider);
    if (_playingNow) {
      final List<JikkyoComment> incoming;
      if (widget.live) {
        controller.updateLiveProgramTitle(
          _currentJikkyoSource?.programTitle ?? '',
        );
        incoming = controller.pollLiveComments(
          effectivePlaybackClock: DateTime.now(),
          delaySeconds: jikkyoLiveDelaySeconds(
            baseDelaySeconds: settings.liveDelaySeconds,
            playbackBufferSeconds: _jikkyoBufferSeconds,
          ),
          manualOffsetSeconds: settings.manualOffsetSeconds,
        );
      } else {
        incoming = controller.pollRecordedComments(
          position: _lastPosition,
          offsetSeconds: settings.manualOffsetSeconds,
        );
      }
      if (incoming.isNotEmpty) {
        _jikkyoOverlayController.enqueue(incoming);
      }
    }
    _refreshJikkyoStatus(settings);
  }

  /// Rebuilds the status strip's content from the match
  /// and the session (plan 176), through the notifier, so
  /// the polling cadence never rebuilds this screen. The
  /// strip is a status display, not a control: it names
  /// the Jikkyo channel, the programme or archive state,
  /// and the programme-mismatch warning.
  void _refreshJikkyoStatus(JikkyoSettings settings) {
    final match = _jikkyoMatch;
    if (!_jikkyoOn || match == null) {
      if (_jikkyoStatus.value.text != null) {
        _jikkyoStatus.value = const _JikkyoStatus();
      }
      return;
    }
    final controller = _jikkyoController;
    final String text;
    var mismatch = false;
    var buckets = const <int>[];
    var fraction = 0.0;
    if (widget.live) {
      text = jikkyoLiveStatusText(
        match: match,
        connected: controller?.liveConnected ?? false,
        jikkyoProgramTitle: controller?.jikkyoProgramTitle,
        offsetSeconds: settings.manualOffsetSeconds,
      );
      mismatch = controller?.isProgramLikelyDifferent ?? false;
    } else {
      text = jikkyoRecordedStatusText(
        match: match,
        loadedAny: controller?.recordedLoadedAny ?? false,
        totalCommentCount: controller?.totalCommentCount ?? 0,
        offsetSeconds: settings.manualOffsetSeconds,
      );
      buckets = controller?.momentumBuckets ?? const [];
      final totalMs = _lastDuration.inMilliseconds;
      fraction = totalMs > 0
          ? (_lastPosition.inMilliseconds / totalMs).clamp(0.0, 1.0)
          : 0.0;
    }
    final current = _jikkyoStatus.value;
    if (current.text != text ||
        current.mismatch != mismatch ||
        !identical(current.buckets, buckets) ||
        (current.posFraction - fraction).abs() > 0.002) {
      _jikkyoStatus.value = _JikkyoStatus(
        text: text,
        mismatch: mismatch,
        buckets: buckets,
        posFraction: fraction,
      );
    }
  }

  /// The app-bar toggle (plan 176): turns the overlay on
  /// or off for this viewing and persists the choice, so
  /// the next viewing starts the same way.
  void _toggleJikkyo() {
    final next = !_jikkyoOn;
    _jikkyoToggleTouched = true;
    setState(() => _jikkyoOn = next);
    unawaited(ref.read(jikkyoEnabledProvider.notifier).set(next));
    _diag(DiagCategory.playback, 'jikkyo: toggled ${next ? 'on' : 'off'}');
    if (next) {
      _startOrRestartJikkyo();
    } else {
      unawaited(_stopJikkyo());
      _jikkyoStatus.value = const _JikkyoStatus();
    }
  }

  /// The 「実況調整」 dialog (plan 176): the channel
  /// mapping for the channel being watched (a manual
  /// override, "off", or back to automatic) and the sync
  /// offset, which is the persisted setting the settings
  /// screen also edits. A mapping change restarts the
  /// session against the new resolution.
  Future<void> _openJikkyoQuickDialog() async {
    if (!mounted) return;
    final settingsNotifier = ref.read(jikkyoSettingsProvider.notifier);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final settings = ref.read(jikkyoSettingsProvider);
            final source = _currentJikkyoSource;
            final match = source?.resolve(settings);
            final offset = settings.manualOffsetSeconds;
            return AlertDialog(
              title: const Text('ニコニコ実況調整'),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (match != null) ...[
                      Text(
                        '現在の参照チャンネル: '
                        '${match.isDisabled ? 'このチャンネルは無効' : (match.channelDef?.displayLabel ?? '自動判定なし (未割当)')}'
                        ' (${_jikkyoMatchSourceLabel(match.source)})',
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.tv),
                        label: const Text('チャンネルを変更 / 無効化'),
                        onPressed: () async {
                          final selected = await _pickJikkyoChannelDialog(
                            dialogContext,
                            currentMatch: match,
                          );
                          if (selected == null) return;
                          if (selected == '__auto__') {
                            await settingsNotifier.removeChannelOverride(
                              match.overrideKey,
                            );
                          } else {
                            await settingsNotifier.setChannelOverride(
                              match.overrideKey,
                              selected,
                              label: match.displayLabel,
                            );
                          }
                          if (mounted) {
                            _startOrRestartJikkyo();
                            setDialogState(() {});
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                    Text(
                      '表示タイミング補正: '
                      '${offset == 0 ? '±0秒' : '${offset > 0 ? '+' : ''}$offset秒'}',
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final delta in const [-10, -1, 0, 1, 10])
                          OutlinedButton(
                            onPressed: () async {
                              await settingsNotifier.setManualOffsetSeconds(
                                delta == 0 ? 0 : offset + delta,
                              );
                              setDialogState(() {});
                            },
                            child: Text(
                              delta == 0
                                  ? '0秒'
                                  : (delta > 0 ? '+$delta秒' : '$delta秒'),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('閉じる'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// The channel picker behind 「実況調整」 (plan 176):
  /// back to automatic, off for this channel, or one of
  /// the Jikkyo channels. Answers the channel id,
  /// [kJikkyoDisabledId], '__auto__', or null for cancel.
  Future<String?> _pickJikkyoChannelDialog(
    BuildContext parentContext, {
    required JikkyoChannelMatch currentMatch,
  }) {
    return showDialog<String>(
      context: parentContext,
      builder: (context) {
        return AlertDialog(
          title: Text('${currentMatch.displayLabel} の実況先'),
          content: SizedBox(
            width: 420,
            height: 360,
            child: ListView(
              children: [
                ListTile(
                  leading: const Icon(Icons.auto_fix_high),
                  title: const Text('自動判定に戻す'),
                  onTap: () => Navigator.of(context).pop('__auto__'),
                ),
                ListTile(
                  leading: const Icon(Icons.block),
                  title: const Text('このチャンネルは実況しない (無効)'),
                  selected: currentMatch.isDisabled,
                  onTap: () => Navigator.of(context).pop(kJikkyoDisabledId),
                ),
                const Divider(),
                for (final ch in kJikkyoChannels)
                  ListTile(
                    title: Text(ch.displayLabel),
                    selected: currentMatch.jkId == ch.id,
                    trailing: currentMatch.jkId == ch.id
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.of(context).pop(ch.id),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('キャンセル'),
            ),
          ],
        );
      },
    );
  }

  /// Applies the caption selection for the current toggle
  /// state (plan 53): the first caption track when on, and
  /// mpv's no-track selection when off — the off case is what
  /// keeps mpv's language-based auto-selection from turning
  /// captions on by itself.
  Future<void> _applySubtitleSelection() async {
    final id = subtitleTrackIdToSelect(
      subtitlesOn: _subtitlesOn,
      subtitleTrackIds: [for (final track in _realSubtitleTracks) track.id],
    );
    try {
      if (id == null) {
        await _player.setSubtitleTrack(SubtitleTrack.no());
      } else {
        await _player.setSubtitleTrack(
          _realSubtitleTracks.firstWhere((track) => track.id == id),
        );
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: subtitle selection failed: $e');
    }
  }

  void _toggleSubtitles() {
    setState(() => _subtitlesOn = !_subtitlesOn);
    _diag(
      DiagCategory.playback,
      'player: subtitles ${_subtitlesOn ? 'on' : 'off'} (user toggle)',
    );
    _applySubtitleSelection();
  }

  Future<void> _selectAudioTrack(int index) async {
    if (index < 0 || index >= _realAudioTracks.length) return;
    final track = _realAudioTracks[index];
    _diag(
      DiagCategory.playback,
      'player: audio track -> ${audioTrackLabel(index)} (id=${track.id})',
    );
    try {
      await _player.setAudioTrack(track);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: audio selection failed: $e');
    }
  }

  /// Applies a user-chosen playback rate (plan 86, plan 85
  /// item 7). mpv pitch-corrects the audio at these rates,
  /// so speech stays intelligible; the proxy and the stream
  /// are untouched — the demuxer just consumes faster.
  Future<void> _selectPlaybackRate(double rate) async {
    if (rate == _playbackRate) return;
    setState(() => _playbackRate = rate);
    _diag(
      DiagCategory.playback,
      'player: playback rate -> ${playbackSpeedLabel(rate)} '
      '(user selection)',
    );
    _ring('rate', {'rate': rate});
    try {
      await _player.setRate(rate);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: rate change failed: $e');
    }
  }

  int get _selectedAudioIndex => selectedAudioIndex(
    selectedId: _selectedTrack.audio.id,
    trackIds: [for (final track in _realAudioTracks) track.id],
  );

  /// Follows mpv's `seekable` property into [_seekable]
  /// (player UI follow-up): the recorded screen's skip
  /// buttons' enable signal. mpv re-evaluates the property
  /// as the demuxer settles, so this is an observation,
  /// not a one-shot read.
  Future<void> _observeSeekable() async {
    if (_timeSeekOnly) {
      _seekable.value = true;
      return;
    }
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.observeProperty('seekable', (value) async {
        final seekable = isSeekablePropertyValue(value);
        if (seekable != _seekable.value) {
          _diag(
            DiagCategory.playback,
            'player: seekable=$value; skip buttons '
            '${seekable ? 'enabled' : 'disabled'}',
          );
          _seekable.value = seekable;
        }
      });
    } catch (e) {
      _diag(DiagCategory.playback, 'player: seekable observation failed: $e');
    }
  }

  /// Seeks by [offset] (±[skipSeekStep]) from the current
  /// position (player UI follow-up). Reached only through
  /// the skip buttons, which stay disabled while [_seekable]
  /// is false; a refusal that still comes back lands on the
  /// error stream and is classified there (see
  /// player_error_policy), so it cannot fail a playback
  /// already under way.
  Future<void> _skipSeek(Duration offset) async {
    final target = skipSeekTarget(
      position: _pendingSeek ?? _activeSeek ?? _controlsInitialPosition,
      offset: offset,
      duration: _controlsInitialDuration,
    );
    if (_timeSeekOnly) return _seekByTime(target);
    _diag(
      DiagCategory.playback,
      'player: skip seek by ${offset.inSeconds}s '
      'to ${target.inSeconds}s',
    );
    try {
      await _player.seek(target);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: skip seek failed: $e');
    }
  }

  /// Seeks to an absolute [target] (plan 147): the TV
  /// controls' seek bar steps from the current position
  /// through player_seek_policy and lands here. A refusal
  /// is classified on the error stream like a skip's (see
  /// [_skipSeek]).
  Future<void> _seekToPosition(Duration target) async {
    if (_timeSeekOnly) return _seekByTime(target);
    _diag(
      DiagCategory.playback,
      'player: seek to ${target.inSeconds}s (plan 147)',
    );
    try {
      await _player.seek(target);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: seek failed: $e');
    }
  }

  /// Loads the recording's chapter points once (plan
  /// 112). Runs beside the open, not before it: playback
  /// starts without waiting, and the chapter controls
  /// join the transport rows when the points land. Any
  /// failure — including a synchronous throw from the
  /// loader resolving the unit's services through the
  /// caller's ref — is logged and dropped.
  Future<void> _loadChapters() async {
    final loader = widget.loadChapters;
    if (loader == null || widget.live) return;
    try {
      final chapters = await loader();
      _diag(
        DiagCategory.playback,
        'player: chapters: ${chapters.length} points loaded (plan 112)',
      );
      if (mounted && chapters.isNotEmpty) {
        setState(() => _chapters = chapters);
      }
    } catch (e) {
      _diag(DiagCategory.playback, 'player: chapter load failed: $e');
    }
  }

  /// Seeks to the next or previous chapter point (plan
  /// 112), chosen from the player's current position by
  /// player_chapter_policy. Reached only through the
  /// chapter buttons, which exist only when the title
  /// has points and follow the same seekable signal as
  /// the skip buttons; a side with no point is a no-op.
  ///
  /// Presses are coalesced (KAI fork import): the target
  /// is computed from a still-pending press when one is
  /// waiting — the reported position has not moved yet —
  /// and only the final target of a burst is issued, so
  /// intermediate chapters never re-establish the proxy
  /// upstream for a position nobody watches.
  void _seekToChapter({required bool forward}) {
    final position = _chapterSeeks.pendingTarget ?? _player.state.position;
    final target = forward
        ? nextChapterTarget(chapters: _chapters, position: position)
        : previousChapterTarget(chapters: _chapters, position: position);
    if (target == null) {
      _diag(
        DiagCategory.playback,
        'player: chapter seek ${forward ? 'next' : 'previous'}: '
        'no point from ${position.inSeconds}s (plan 112)',
      );
      return;
    }
    _diag(
      DiagCategory.playback,
      'player: chapter seek ${forward ? 'next' : 'previous'} '
      'to ${target.inSeconds}s (plan 112)',
    );
    _chapterSeeks.request(target);
  }

  /// Issues the coalesced chapter seek. A refusal is
  /// classified on the error stream like a skip's (see
  /// [_skipSeek]).
  Future<void> _issueChapterSeek(Duration target) async {
    try {
      await _player.seek(target);
    } catch (e) {
      _diag(DiagCategory.playback, 'player: chapter seek failed: $e');
    }
  }

  /// Keeps the next chapter point inside the demuxer's
  /// in-memory read-ahead (KAI fork import; see
  /// chapterReadAheadSeconds), so the common single step
  /// forward is served locally instead of round-tripping
  /// the proxy. Recordings with chapter points only,
  /// recomputed at most once per five-second position
  /// bucket and applied only on change; the demuxer byte
  /// caps set at open stay the memory limit, and no disk
  /// cache is involved.
  void _updateChapterReadAhead(Duration position) {
    if (!mounted || widget.live || _chapters.isEmpty) return;
    final bucket = position.inSeconds ~/ 5;
    if (bucket == _chapterReadAheadBucket) return;
    _chapterReadAheadBucket = bucket;
    final bufferSeconds = ref.read(playbackBufferProvider);
    final seconds = chapterReadAheadSeconds(
      chapters: _chapters,
      position: position,
      normalSeconds: bufferSeconds > 0 ? bufferSeconds : 10,
    );
    if (seconds == _chapterReadAheadApplied) return;
    _chapterReadAheadApplied = seconds;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    unawaited(
      platform.setProperty('demuxer-readahead-secs', '$seconds').catchError((
        Object e,
      ) {
        _diag(
          DiagCategory.playback,
          'player: chapter read-ahead set failed: $e',
        );
      }),
    );
  }

  /// The live AAC recovery window expired without playback
  /// starting (player_audio_policy): the held packet error
  /// is the start failure it would have been without the
  /// hold. Surfaced once; the watchdog is left to its own
  /// arbitration of the same start.
  void _onAudioStartupWindowExpired() {
    _audioStartupTimer = null;
    if (!_audioStartup.onWindowExpired() || !mounted) return;
    if (_playing || _error != null) return;
    _diag(
      DiagCategory.playback,
      'player: live AAC startup error not recovered inside '
      'the window; failing the start',
    );
    _ring('player_error', {'live': widget.live, 'started': false});
    setState(() => _error = 'Error decoding audio.');
  }

  /// Pokes the mpv event loop once the player's handle
  /// exists (plan 139; see app/mpv_compat.dart). The kick is
  /// a backstop beside the synchronous init — its delivery
  /// goes to the log either way, so a field log shows
  /// whether libmpv answered at all. Only ever called on the
  /// legacy path, where the handle getter's initialization
  /// wait completes.
  Future<void> _kickLegacyMpvAfterInit() async {
    try {
      final kicked = kickMpvEventLoop(await _player.handle);
      _diag(
        DiagCategory.playback,
        'player: mpv wakeup kick after init: '
        '${kicked ? 'sent' : 'unavailable'}',
      );
    } catch (e) {
      _diag(DiagCategory.playback, 'player: mpv wakeup kick failed: $e');
    }
  }

  /// Records the decoder state mpv settled on for this start
  /// (plan 139): the hwdec actually in use, the video codec
  /// and whether a video output is configured. Together with
  /// the init timing in [_open], a field log can tell
  /// "stopped in initialization" from "initialized but never
  /// decoded" — the two Fire TV failure shapes of this round.
  /// Best-effort: a failed read is logged and dropped, never
  /// a failed open.
  Future<void> _logDecodeStatus() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      final hwdecCurrent = await platform.getProperty('hwdec-current');
      final videoCodec = await platform.getProperty('video-codec');
      final voConfigured = await platform.getProperty('vo-configured');
      _diag(
        DiagCategory.playback,
        'player: decode status: hwdec-current=$hwdecCurrent '
        'video-codec=$videoCodec vo-configured=$voConfigured',
      );
    } catch (e) {
      _diag(DiagCategory.playback, 'player: decode status read failed: $e');
    }
  }

  /// Records the deinterlace state mpv settled on for this
  /// start (plan 187): the property in force, the effective
  /// filter chain, the decoder actually in use and the video
  /// codec. Together these show whether the filter engaged —
  /// in particular whether a hardware decoder's frames ever
  /// reached it. Best-effort, like [_logDecodeStatus]: a
  /// failed read is logged and dropped.
  Future<void> _logDeinterlaceStatus() async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      final deinterlace = await platform.getProperty('deinterlace');
      final vf = await platform.getProperty('vf');
      final hwdecCurrent = await platform.getProperty('hwdec-current');
      final videoCodec = await platform.getProperty('video-codec');
      final vfFps = await platform.getProperty('estimated-vf-fps');
      _diag(
        DiagCategory.deinterlace,
        'deinterlace: status: deinterlace=$deinterlace vf=$vf '
        'hwdec-current=$hwdecCurrent video-codec=$videoCodec '
        'estimated-vf-fps=$vfFps',
      );
    } catch (e) {
      _diag(DiagCategory.deinterlace, 'deinterlace: status read failed: $e');
    }
  }

  Future<void> _open() async {
    _opening = true;
    // Each open is a fresh start for the live AAC recovery
    // hold: a burst held on the previous channel/session
    // must not excuse this one (player_audio_policy).
    _audioStartup.reset();
    _audioStartupTimer?.cancel();
    _audioStartupTimer = null;
    _diag(DiagCategory.playback, 'player: opening ${_session.mediaUri}');
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        // The first property round trip doubles as the init
        // readiness probe (plan 139): on the devices the
        // legacy sync init exists for, this is the call the
        // async path was observed never to return from, so
        // its duration goes to the log on every start.
        final initStopwatch = Stopwatch()..start();
        await platform.setProperty(
          'network-timeout',
          '$mpvNetworkTimeoutSeconds',
        );
        initStopwatch.stop();
        _diag(
          DiagCategory.playback,
          'player: mpv init ready in '
          '${initStopwatch.elapsedMilliseconds} ms',
        );
        if (_legacySyncMpvInit) {
          // Pre-open wakeup kick (plan 139; see
          // app/mpv_compat.dart).
          try {
            final kicked = kickMpvEventLoop(await _player.handle);
            _diag(
              DiagCategory.playback,
              'player: mpv wakeup kick before open: '
              '${kicked ? 'sent' : 'unavailable'}',
            );
          } catch (e) {
            _diag(DiagCategory.playback, 'player: mpv wakeup kick failed: $e');
          }
        }
        _diag(
          DiagCategory.playback,
          'player: mpv network-timeout set to '
          '${mpvNetworkTimeoutSeconds}s',
        );
        // Captions default to off (plan 53): pin the subtitle
        // selection to "no track" before the stream opens, so
        // mpv's auto-selection never gets a say. The tracks
        // listener re-applies the resolution once the demuxer's
        // track list settles.
        await platform.setProperty('sid', 'no');
        _diag(DiagCategory.playback, 'player: mpv sid pinned to no (default)');
        // The viewer's decode mode (plan 139; see
        // player_hwdec_policy.dart): auto sets nothing and
        // keeps mpv's defaults exactly as they were; the
        // MPEG-2-only mode narrows hwdec-codecs so MPEG-2
        // alone falls back to software decoding; the full
        // software mode pins hwdec off (its video controller
        // was already created without hardware acceleration
        // in initState).
        final hwdecCodecs = hwdecCodecsPropertyFor(_hwdecMode);
        if (hwdecCodecs != null) {
          await platform.setProperty('hwdec-codecs', hwdecCodecs);
        }
        final hwdec = hwdecPropertyFor(_hwdecMode);
        if (hwdec != null) {
          await platform.setProperty('hwdec', hwdec);
        }
        _diag(
          DiagCategory.playback,
          'player: video hwdec mode: ${_hwdecMode.name}'
          '${hwdecCodecs != null ? '; hwdec-codecs=$hwdecCodecs' : ''}'
          '${hwdec != null ? '; hwdec=$hwdec' : ''}',
        );
        // The viewer's deinterlace mode (plan 187; see
        // player_deinterlace_policy.dart): set before open,
        // for every mode — including off — so the value in
        // force never depends on a previous playback in this
        // process. mpv inserts its deinterlacing filter (or
        // lets the video output deinterlace) per this
        // property; no filter chain is built by hand.
        final deinterlaceProperty = deinterlacePropertyFor(_deinterlaceMode);
        await platform.setProperty('deinterlace', deinterlaceProperty);
        _diag(
          DiagCategory.deinterlace,
          'deinterlace: mode=${_deinterlaceMode.name}; '
          'property deinterlace=$deinterlaceProperty; '
          'hwdec mode=${_hwdecMode.name}',
        );
        // mpv's cache follows the playback kind (plans 54
        // and 80; see player_cache_policy). Live keeps it
        // off: with the demuxer cache on, an audio track
        // switch on the unseekable live stream never
        // re-engages decoding (measured 30 s and counting),
        // and the proxy's prefetch queue is the jitter
        // buffer. Recordings turn it on, sized by the two
        // demuxer limits, so the demuxer's probe and seek
        // re-reads (plan 78.1) are absorbed locally instead
        // of round-tripping the proxy per hop.
        final cacheMode = mpvCacheMode(live: widget.live);
        await platform.setProperty('cache', cacheMode);
        if (!widget.live) {
          // The forward demuxer limit follows the viewer's
          // playback buffer choice (plan 126); the back limit
          // stays at its long-standing value (backward scans
          // are not link buffering — see player_cache_policy).
          final bufferSeconds = ref.read(playbackBufferProvider);
          final demuxerMaxBytes = recordingDemuxerMaxBytesFor(bufferSeconds);
          await platform.setProperty('demuxer-max-bytes', '$demuxerMaxBytes');
          await platform.setProperty(
            'demuxer-max-back-bytes',
            '$recordingDemuxerMaxBackBytes',
          );
          _diag(
            DiagCategory.playback,
            'player: mpv demuxer-max-bytes=$demuxerMaxBytes '
            '(playback buffer: '
            '${bufferSeconds == playbackBufferStandardSeconds ? 'standard' : '$bufferSeconds s'})',
          );
        }
        _diag(
          DiagCategory.playback,
          'player: mpv cache=$cacheMode (live=${widget.live})',
        );
        // The Android 9 audio buffer adjustment (KAI fork
        // import; see player_audio_policy): API 28 handheld
        // live playback only, every other environment gets
        // no options and keeps its audio settings untouched.
        final audioOptions = android9LiveAudioOptions(
          isAndroid: Platform.isAndroid,
          live: widget.live,
          tvVariant: _tvVariant,
          androidSdkInt: _androidSdkInt,
        );
        for (final option in audioOptions.entries) {
          await platform.setProperty(option.key, option.value);
        }
        if (audioOptions.isNotEmpty) {
          _diag(
            DiagCategory.playback,
            'player: android 9 live audio options applied: '
            '$audioOptions',
          );
        }
      }
      final start =
          (!widget.live &&
              widget.initialStart != null &&
              widget.initialStart! > Duration.zero)
          ? widget.initialStart
          : null;
      if (start != null) {
        _diag(
          DiagCategory.playback,
          'player: opening at the resume position ${start.inSeconds}s '
          '(plan 86)',
        );
      }
      await _player.open(Media(_session.mediaUri.toString(), start: start));
      _applyEffectiveVolume();
      // The playback rate is re-applied after every recorded
      // open (plan 190): a title switch — a playlist advance
      // or a next-episode advance — goes through this same
      // open, and the rate the viewer chose must hold for the
      // new title exactly as the volume above does, by this
      // screen's own act rather than by mpv happening to keep
      // the property across opens. The first open of a viewing
      // has the default 1.0 in force and skips this; live and
      // chase playbacks offer no rate and never carry one.
      if (!widget.live && !widget.chase && _playbackRate != 1.0) {
        try {
          await _player.setRate(_playbackRate);
          _diag(
            DiagCategory.playback,
            'player: playback rate re-applied after open: '
            '${playbackSpeedLabel(_playbackRate)}',
          );
        } catch (e) {
          _diag(DiagCategory.playback, 'player: rate re-apply failed: $e');
        }
      }
      _diag(DiagCategory.playback, 'player: open completed');
      _ring('open', {'live': widget.live, 'startSec': start?.inSeconds ?? 0});
      await _logDecodeStatus();
      await _logDeinterlaceStatus();
      await _applySubtitleSelection();
      _opening = false;
    } catch (e) {
      _diag(DiagCategory.playback, 'player: open failed: $e');
      if (!playerErrorIsFatal('$e', live: widget.live)) {
        // Same seek complaint as the error-stream path, thrown
        // through open() instead (plan 43): not a failed start.
        _diag(
          DiagCategory.playback,
          'player: ignoring the seek complaint for live viewing',
        );
        _opening = false;
        return;
      }
      _watchdog?.cancel();
      if (mounted) setState(() => _error = '$e');
      _opening = false;
    }
  }

  /// The Material (Android / iOS) controls theme with this
  /// screen's seek bar dimensions (player UI follow-up)
  /// and, for recordings, the ±10 s skip buttons in the
  /// transport row. Built from media_kit's defaults via
  /// copyWith so the gestures and the rest of the stock
  /// behaviour carry over unchanged.
  ///
  /// Outside fullscreen the bottom margins also clear the
  /// system gesture area (plan 105): the seek bar's margin
  /// and the bottom button bar's margin grow by
  /// [bottomViewPadding], the device's bottom view
  /// padding, and the button bar's right margin moves the
  /// fullscreen button in from the corner (see
  /// player_safe_area_policy). Fullscreen needs none of
  /// this: media_kit pads the fullscreen controls by the
  /// safe area itself, under the stock 42 px margins.
  MaterialVideoControlsThemeData _materialControlsTheme({
    required bool fullscreen,
    double bottomViewPadding = 0,
  }) {
    final base = fullscreen
        ? kDefaultMaterialVideoControlsThemeDataFullscreen
        : kDefaultMaterialVideoControlsThemeData;
    var data = base.copyWith(
      seekBarHeight: seekBarThickness,
      seekBarContainerHeight: seekBarTouchHeight,
      seekBarThumbSize: seekBarThumbDiameter,
    );
    if (!fullscreen) {
      data = data.copyWith(
        seekBarMargin: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: seekBarBottomMargin(
            lift: seekBarBottomLift,
            viewPaddingBottom: bottomViewPadding,
          ),
        ),
        bottomButtonBarMargin: EdgeInsets.only(
          left: 16,
          right: bottomButtonBarRightMargin,
          bottom: bottomButtonBarBottomMargin(bottomViewPadding),
        ),
      );
    }
    if (!widget.live) {
      data = data.copyWith(
        primaryButtonBar: _recordedPrimaryButtonBar(
          playIconSize: fullscreen ? 56.0 : 48.0,
        ),
      );
    }
    return data;
  }

  /// The desktop controls theme with the same seek bar
  /// dimensions (player UI follow-up); the desktop defaults
  /// are one data set for both normal and fullscreen. The
  /// skip buttons join the bottom transport row, which is
  /// where the desktop controls keep theirs.
  MaterialDesktopVideoControlsThemeData _desktopControlsTheme() {
    var data = kDefaultMaterialDesktopVideoControlsThemeData.copyWith(
      seekBarHeight: seekBarThickness,
      seekBarContainerHeight: seekBarTouchHeight,
      seekBarThumbSize: seekBarThumbDiameter,
    );
    if (!widget.live) {
      data = data.copyWith(bottomButtonBar: _recordedDesktopButtonBar());
    }
    return data;
  }

  /// The Material transport row for recordings: media_kit's
  /// stock row with a ±10 s skip button flanking the
  /// play/pause button on each side (player UI follow-up),
  /// and — when the title has chapter points — a chapter
  /// button outside each skip button (plan 112).
  List<Widget> _recordedPrimaryButtonBar({required double playIconSize}) => [
    const Spacer(flex: 2),
    const MaterialSkipPreviousButton(),
    const Spacer(),
    if (_chapters.isNotEmpty) ...[
      _ChapterSkipButton(
        seekable: _seekable,
        forward: false,
        onSeek: () => _seekToChapter(forward: false),
      ),
      const Spacer(),
    ],
    _SkipSeekButton(
      seekable: _seekable,
      offset: -skipSeekStep,
      onSkip: _skipSeek,
    ),
    const Spacer(),
    MaterialPlayOrPauseButton(iconSize: playIconSize),
    const Spacer(),
    _SkipSeekButton(
      seekable: _seekable,
      offset: skipSeekStep,
      onSkip: _skipSeek,
    ),
    if (_chapters.isNotEmpty) ...[
      const Spacer(),
      _ChapterSkipButton(
        seekable: _seekable,
        forward: true,
        onSeek: () => _seekToChapter(forward: true),
      ),
    ],
    const Spacer(),
    const MaterialSkipNextButton(),
    const Spacer(flex: 2),
  ];

  /// The desktop bottom row for recordings: the stock row
  /// with the ±10 s skip buttons after the skip-next button
  /// (player UI follow-up) and, when the title has chapter
  /// points, the chapter buttons after them (plan 112).
  List<Widget> _recordedDesktopButtonBar() => [
    const MaterialDesktopSkipPreviousButton(),
    const MaterialDesktopPlayOrPauseButton(),
    const MaterialDesktopSkipNextButton(),
    _SkipSeekButton(
      seekable: _seekable,
      offset: -skipSeekStep,
      onSkip: _skipSeek,
      iconSize: 28,
    ),
    _SkipSeekButton(
      seekable: _seekable,
      offset: skipSeekStep,
      onSkip: _skipSeek,
      iconSize: 28,
    ),
    if (_chapters.isNotEmpty) ...[
      _ChapterSkipButton(
        seekable: _seekable,
        forward: false,
        onSeek: () => _seekToChapter(forward: false),
        iconSize: 28,
      ),
      _ChapterSkipButton(
        seekable: _seekable,
        forward: true,
        onSeek: () => _seekToChapter(forward: true),
        iconSize: 28,
      ),
    ],
    const MaterialDesktopVolumeButton(),
    const MaterialDesktopPositionIndicator(),
    const Spacer(),
    const MaterialDesktopFullscreenButton(),
  ];

  /// The controls for the standard variant: nothing in the
  /// mini player (its compact bar overlays the picture), the
  /// click-to-toggle menu on Windows when that mode is on,
  /// and the stock adaptive controls otherwise.
  Widget _playerControls(VideoState state, {required bool clickOsd}) {
    if (_miniActive) return const SizedBox.shrink();
    if (clickOsd) {
      return PlayerClickOsd(
        playingStream: _player.stream.playing,
        positionStream: _controlsPosition,
        durationStream: _controlsDuration,
        initialPlaying: _player.state.playing,
        initialPosition: _controlsInitialPosition,
        initialDuration: _controlsInitialDuration,
        onTogglePlay: () => _player.playOrPause(),
        live: widget.live,
        chapters: _chapters,
        seekable: _seekable,
        volume: _lastVolume,
        muted: _lastMuted,
        jikkyoAvailable: _jikkyoAvailable,
        jikkyoOn: _jikkyoOn,
        isFullscreen: state.isFullscreen(),
        onSkip: (offset) => unawaited(_skipSeek(offset)),
        onChapter: (forward) => _seekToChapter(forward: forward),
        onSeek: (target) => unawaited(_seekToPosition(target)),
        onPrevious: widget.live && _canZap ? () => _zapBy(-1) : null,
        onNext: widget.live && _canZap ? () => _zapBy(1) : null,
        onVolume: _setPlayerVolume,
        onVolumeEnd: _savePlayerVolume,
        onToggleMute: _togglePlayerMute,
        onToggleJikkyo: _toggleJikkyo,
        onMiniPlayer: _miniAvailable && !state.isFullscreen()
            ? () => unawaited(_enterMiniPlayer())
            : null,
        onToggleFullscreen: () => state.toggleFullscreen(),
      );
    }
    return _chapters.isEmpty
        ? AdaptiveVideoControls(state)
        : _controlsWithChapterTicks(state);
  }

  /// The video controls with the chapter ticks overlaid
  /// on the seek bar (plan 112): the stock adaptive
  /// controls, plus the ticks layer aligned to their
  /// seek bar. Only built while the title has chapter
  /// points — the plain adaptive controls serve live
  /// viewing and chapterless recordings, exactly as
  /// before.
  Widget _controlsWithChapterTicks(VideoState state) {
    return Stack(
      children: [
        AdaptiveVideoControls(state),
        Positioned.fill(
          child: _ChapterTicksOverlay(player: _player, chapters: _chapters),
        ),
      ],
    );
  }

  /// The TV variant's video controls (plan 147): the
  /// remote-driven bar from player_tv_controls.dart, fed
  /// with this screen's player streams and seek actions.
  /// The chapter ticks the standard variant overlays on
  /// the stock seek bar are drawn by the TV seek bar
  /// itself, so no overlay joins it here.
  Widget _tvControls(VideoState state) {
    return TvVideoControls(
      playingStream: _player.stream.playing,
      positionStream: _controlsPosition,
      durationStream: _controlsDuration,
      initialPlaying: _player.state.playing,
      initialPosition: _controlsInitialPosition,
      initialDuration: _controlsInitialDuration,
      seekable: _seekable,
      live: widget.live,
      chapters: _chapters,
      onTogglePlayPause: () => _player.playOrPause(),
      onPlay: () => _player.play(),
      onPause: () => _player.pause(),
      onSkip: _skipSeek,
      onChapterSeek: (forward) => _seekToChapter(forward: forward),
      onSeek: _seekToPosition,
      onToggleFullscreen: () => state.toggleFullscreen(),
      isFullscreen: () => state.isFullscreen(),
    );
  }

  /// The position leaving this screen reports to the unit,
  /// or null when nothing is to be reported (plan 102; the
  /// terms are player_resume_policy's). Decided from this
  /// state's own fields — deliberately nothing through ref:
  /// dispose runs while the widget is deactivating, where
  /// Riverpod 3 forbids ref (plan 104).
  Duration? _resumePositionToReport() {
    if (widget.onResumePosition == null) return null;
    return resumePositionToReport(
      started: _playing,
      completed: _completed,
      position: _lastPosition,
    );
  }

  /// Sends the resume report (plan 102) as the last teardown
  /// step: the player's stop is already under way, and
  /// nothing about leaving waits on the report landing. The
  /// sink invocation sits inside the try because the sink
  /// resolves the unit's services through the caller's ref
  /// before its future exists — a synchronous throw there is
  /// a failed report, not a failed teardown (plan 104).
  void _reportResumePosition(Duration position) {
    final sink = widget.onResumePosition;
    if (sink == null) return;
    _diag(
      DiagCategory.playback,
      'player: reporting the resume position '
      '${position.inSeconds}s to the unit (plan 102)',
    );
    try {
      unawaited(
        sink(position).then(
          (_) {},
          onError: (Object e) {
            _diag(
              DiagCategory.playback,
              'player: resume position report failed: $e',
            );
          },
        ),
      );
    } catch (e) {
      _diag(DiagCategory.playback, 'player: resume position report failed: $e');
    }
  }

  /// Stops the player and then disposes it (plan 104): the
  /// explicit stop silences mpv first, and the dispose runs
  /// even when the stop fails — media_kit's own dispose also
  /// stops internally, but leaving must not depend on a
  /// single call landing.
  Future<void> _stopAndDisposePlayer() async {
    try {
      await _player.stop();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: stop on leaving failed: $e');
    }
    try {
      await _player.dispose();
    } catch (e) {
      _diag(DiagCategory.playback, 'player: dispose on leaving failed: $e');
    }
  }

  /// Stops the playback session (plan 104): closes the
  /// loopback proxy and the DTCP session behind it. A
  /// failure is logged inside and dropped; the session's
  /// stop can never hold up the rest of the teardown.
  Future<void> _stopSession() async {
    try {
      await _session.stop();
    } catch (e) {
      _diag(
        DiagCategory.playback,
        'player: session stop on leaving failed: $e',
      );
    }
  }

  @override
  void dispose() {
    _miniGuideTimer?.cancel();
    _miniSaveTimer?.cancel();
    _volumeSaveTimer?.cancel();
    _savePlayerVolume();
    _volumeApplier.close();
    if (_miniActive) {
      // Leaving while mini restores the normal window; the
      // exit saves the remembered rectangle first.
      unawaited(_miniPlayer.exit());
    }
    if (_canZap || _canMiniGuide) {
      services.HardwareKeyboard.instance.removeHandler(_onZapKeyEvent);
    }
    // What leaving reports to the unit is decided first,
    // from plain fields, before anything is torn down
    // (plan 104).
    final resumePosition = _resumePositionToReport();
    // Every step runs unconditionally (plan 104; see
    // player_teardown_policy): a failure in one is logged
    // and dropped, so the rest — above all the player's
    // stop — always run, whichever exit path got here.
    runTeardownSteps(
      [
        (name: 'watchdog', run: () => _watchdog?.cancel()),
        (name: 'stall timer', run: () => _stallTimer?.cancel()),
        (name: 'live timer', run: () => _liveTimer?.cancel()),
        (name: 'audio startup timer', run: () => _audioStartupTimer?.cancel()),
        (name: 'chapter seeks', run: () => _chapterSeeks.cancel()),
        (
          name: 'background pause',
          run: () {
            if (_backgroundPauseApplies) {
              WidgetsBinding.instance.removeObserver(this);
            }
            _backgroundIdleReleaseTimer?.cancel();
            _bgNotifier.setOnStopRequested(null);
            unawaited(_bgNotifier.cancelBackgroundSessionNotifications());
            unawaited(_bgNotifier.endBackgroundGraceTask());
          },
        ),
        (
          name: 'jikkyo',
          run: () {
            unawaited(_stopJikkyo());
            _jikkyoOverlayController.dispose();
          },
        ),
        (name: 'wakelock', run: () => _wakelockSession.release()),
        (
          name: 'subscriptions',
          run: () {
            for (final subscription in _subscriptions) {
              subscription.cancel();
            }
          },
        ),
        (name: 'player', run: () => unawaited(_stopAndDisposePlayer())),
        (name: 'session', run: () => unawaited(_stopSession())),
        if (resumePosition != null)
          (
            name: 'resume report',
            run: () => _reportResumePosition(resumePosition),
          ),
      ],
      onFailure: (name, error) {
        _diag(
          DiagCategory.playback,
          'player: leaving: the $name step failed: $error',
        );
      },
    );
    super.dispose();
  }

  /// The header while channel movement is offered
  /// (owner request, 2026-11-23): the previous channel on
  /// the left, the channel being watched in the centre and
  /// the next channel on the right; tapping a side moves
  /// to that channel. Each name ellipsizes inside its
  /// third of the bar, so a long channel name never pushes
  /// the others out, and the centre keeps the title's
  /// usual style and place.
  Widget _buildZapTitle(BuildContext context) {
    final targets = widget.zapTargets!;
    final count = targets.length;
    final prevIndex = zapIndexAfter(
      current: _zapIndex,
      delta: -1,
      count: count,
    );
    final nextIndex = zapIndexAfter(current: _zapIndex, delta: 1, count: count);
    final theme = Theme.of(context);
    final sideStyle = theme.textTheme.titleMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    Widget side(int index, {required bool previous}) {
      return InkWell(
        onTap: _zapping ? null : () => _zapTo(index),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: previous
                ? MainAxisAlignment.start
                : MainAxisAlignment.end,
            children: [
              if (previous) const Icon(Icons.chevron_left, size: 20),
              Flexible(
                child: Text(
                  targets[index].name,
                  style: sideStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: previous ? TextAlign.left : TextAlign.right,
                ),
              ),
              if (!previous) const Icon(Icons.chevron_right, size: 20),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        Expanded(child: side(prevIndex, previous: true)),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (targets[_zapIndex].logoBytes != null) ...[
                ChannelLogoPlate(
                  bytes: targets[_zapIndex].logoBytes!,
                  width: 40,
                  height: 22,
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  targets[_zapIndex].name,
                  style: theme.textTheme.titleLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
        Expanded(child: side(nextIndex, previous: false)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // The device's bottom view padding — the home
    // indicator's area on iPhone / iPad, the gesture
    // bar's on Android, zero where the system keeps the
    // window clear. The non-fullscreen controls' bottom
    // margins grow by it (plan 105, see
    // player_safe_area_policy). viewPadding, not
    // padding: it reports the raw inset whether or not
    // an ancestor has consumed the padding form.
    final bottomViewPadding = MediaQuery.viewPaddingOf(context).bottom;
    // The persisted volume restores asynchronously; when it
    // lands (or another screen changes it), follow it.
    ref.listen(playerVolumeProvider, (previous, next) {
      if ((next - _lastVolume).abs() >= 0.5) {
        _lastVolume = next;
        _applyEffectiveVolume();
      }
    });
    ref.listen(playerMutedProvider, (previous, next) {
      if (next != _lastMuted) {
        _lastMuted = next;
        _applyEffectiveVolume();
      }
    });
    final volume = ref.watch(playerVolumeProvider);
    final muted = ref.watch(playerMutedProvider);
    // The stock controls seek the player directly, so a
    // time-only recording uses the app's own on every platform.
    final clickOsd =
        !_tvVariant &&
        (_timeSeekOnly ||
            (Platform.isWindows && ref.watch(playerClickOsdProvider)));
    final mediaSize = MediaQuery.sizeOf(context);
    _videoViewportSize = _miniActive
        ? mediaSize
        : Size(
            mediaSize.width,
            mediaSize.height -
                kToolbarHeight -
                MediaQuery.paddingOf(context).top,
          );
    return Scaffold(
      appBar: _miniActive
          ? null
          : AppBar(
              title: _canZap
                  ? _buildZapTitle(context)
                  : widget.chase
                  ? Row(
                      children: [
                        Expanded(
                          child: Text(
                            _currentEpisode?.title ?? widget.title,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Chip(
                          avatar: Icon(
                            Icons.fiber_manual_record,
                            size: 14,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          label: const Text('録画中'),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    )
                  : Text(_currentEpisode?.title ?? widget.title),
              actions: [
                if (_miniAvailable)
                  IconButton(
                    tooltip: 'ミニプレイヤー',
                    icon: const Icon(Icons.picture_in_picture_alt_outlined),
                    onPressed: () => unawaited(_enterMiniPlayer()),
                  ),
                if (_canMiniGuide)
                  IconButton(
                    tooltip: 'ミニ番組表',
                    icon: const Icon(Icons.view_list),
                    onPressed: () => unawaited(_toggleMiniGuide()),
                  ),
                // The live lag and the catch-up state (plan 175):
                // shown once the viewer is behind the live edge
                // past the engage line, or while a catch-up is
                // running. The tap turns the automatic catch-up
                // off or back on.
                if (widget.live &&
                    _liveLagSeconds != null &&
                    (_liveLagSeconds! >= liveCatchUpEngageSeconds ||
                        _liveCatchUpRate > 1.0))
                  TextButton.icon(
                    onPressed: _toggleAutoCatchUp,
                    icon: Icon(
                      _autoCatchUp ? Icons.fast_forward : Icons.schedule,
                    ),
                    label: Text(
                      _liveCatchUpRate > 1.0
                          ? '${liveLagLabel(_liveLagSeconds!)} '
                                '${playbackSpeedLabel(_liveCatchUpRate)}'
                          : liveLagLabel(_liveLagSeconds!),
                    ),
                  ),
                if (canChangePlaybackSpeed(
                  live: widget.live,
                  chase: widget.chase,
                ))
                  PopupMenuButton<double>(
                    tooltip: '再生速度',
                    initialValue: _playbackRate,
                    onSelected: _selectPlaybackRate,
                    itemBuilder: (context) => [
                      for (final rate in playbackSpeeds)
                        CheckedPopupMenuItem<double>(
                          value: rate,
                          checked: rate == _playbackRate,
                          child: Text(playbackSpeedLabel(rate)),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.speed),
                          if (_playbackRate != 1.0) ...[
                            const SizedBox(width: 4),
                            Text(playbackSpeedLabel(_playbackRate)),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (canSwitchAudio(_realAudioTracks.length))
                  PopupMenuButton<int>(
                    tooltip: '音声',
                    icon: const Icon(Icons.audiotrack),
                    initialValue: _selectedAudioIndex,
                    onSelected: _selectAudioTrack,
                    itemBuilder: (context) => [
                      for (var i = 0; i < _realAudioTracks.length; i++)
                        CheckedPopupMenuItem<int>(
                          value: i,
                          checked: i == _selectedAudioIndex,
                          child: Text(audioTrackLabel(i)),
                        ),
                    ],
                  ),
                if (canToggleSubtitles(_realSubtitleTracks.length))
                  IconButton(
                    tooltip: '字幕',
                    icon: Icon(
                      _subtitlesOn
                          ? Icons.closed_caption
                          : Icons.closed_caption_off,
                    ),
                    onPressed: _toggleSubtitles,
                  ),
                // The Jikkyo overlay's toggle and adjustment
                // (plan 176): offered whenever the caller could
                // describe the channel, whatever the switch's
                // state — the toggle is how a viewing turns it
                // on. The adjustment dialog rides on a running
                // (or resolvable) session, so it shows only
                // while the overlay is on.
                if (_jikkyoAvailable)
                  IconButton(
                    tooltip: 'ニコニコ実況',
                    icon: Icon(_jikkyoOn ? Icons.forum : Icons.forum_outlined),
                    onPressed: _toggleJikkyo,
                  ),
                if (_jikkyoAvailable && _jikkyoOn)
                  IconButton(
                    tooltip: '実況調整',
                    icon: const Icon(Icons.tune),
                    onPressed: _openJikkyoQuickDialog,
                  ),
              ],
            ),
      body: _error != null
          ? Center(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('再生を開始できませんでした。', textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      const Text(
                        'nasne との接続やネットワークの状態を確認して、'
                        'もう一度お試しください。',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      // The raw player error (an mpv message, or
                      // this screen's own timeout wording) is
                      // diagnostic text, not something a viewer
                      // can act on: it sits behind the detail
                      // expander (plan 86, plan 85 item 9), and
                      // is in the diagnostic log as well.
                      ExpansionTile(
                        title: const Text('詳細'),
                        children: [
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Stack(
              children: [
                MaterialVideoControlsTheme(
                  normal: _materialControlsTheme(
                    fullscreen: false,
                    bottomViewPadding: bottomViewPadding,
                  ),
                  fullscreen: _materialControlsTheme(fullscreen: true),
                  child: MaterialDesktopVideoControlsTheme(
                    normal: _desktopControlsTheme(),
                    fullscreen: _desktopControlsTheme(),
                    child: Video(
                      controller: _videoController,
                      // The stock adaptive controls, with
                      // the chapter ticks overlaid while
                      // the title has points (plan 112). The
                      // TV variant builds its own remote-
                      // driven controls instead (plan 147).
                      controls: _tvVariant
                          ? _tvControls
                          : (state) =>
                                _playerControls(state, clickOsd: clickOsd),
                    ),
                  ),
                ),
                // The Jikkyo comment layer and its status
                // strip (plan 176): over the picture, under
                // the interruption banner. The layer itself
                // takes no input; the strip is a display.
                if (_jikkyoOn && _jikkyoAvailable)
                  Positioned.fill(
                    child: JikkyoDanmakuOverlay(
                      settings: ref.watch(jikkyoSettingsProvider),
                      controller: _jikkyoOverlayController,
                      isPlaying: _playingNow,
                      playbackRate: _playbackRate,
                      avoidBottomSubtitles: _subtitlesOn,
                      referencePictureHeight: _miniActive
                          ? _miniReference?.normalPictureHeight
                          : null,
                      pictureHeight: _miniActive
                          ? miniPlayerVideoRect(
                              _videoViewportSize ?? mediaSize,
                              _mediaAspect,
                            ).height
                          : null,
                    ),
                  ),
                if (_jikkyoOn && _jikkyoAvailable && !_miniActive)
                  _buildJikkyoStatusBar(),
                // The Android right-edge volume gesture: a
                // translucent listener, so tap, double-tap
                // seek and horizontal seek keep working.
                if (Platform.isAndroid && !_tvVariant && !_miniActive)
                  Positioned(
                    top: 64,
                    right: 0,
                    bottom: 96,
                    width: 88,
                    child: AndroidVolumeGestureOverlay(
                      volume: volume,
                      muted: muted,
                      onVolume: _setPlayerVolume,
                      onVolumeEnd: _savePlayerVolume,
                      onToggleMute: _togglePlayerMute,
                    ),
                  ),
                // The mini player's compact controls.
                if (_miniActive)
                  Positioned.fill(
                    child: StreamBuilder<bool>(
                      stream: _player.stream.playing,
                      initialData: _player.state.playing,
                      builder: (context, snapshot) {
                        return MiniPlayerControls(
                          playing: snapshot.data ?? false,
                          volume: volume,
                          muted: muted,
                          jikkyoAvailable: _jikkyoAvailable,
                          jikkyoOn: _jikkyoOn,
                          pinned: _miniPinned,
                          live: widget.live,
                          onTogglePlay: () => _player.playOrPause(),
                          onVolume: _setPlayerVolume,
                          onVolumeEnd: _savePlayerVolume,
                          onToggleMute: _togglePlayerMute,
                          onToggleJikkyo: _toggleJikkyo,
                          onPrevious: widget.live
                              ? (_canZap ? () => _zapBy(-1) : null)
                              : (_chapters.isNotEmpty
                                    ? () => _seekToChapter(forward: false)
                                    : null),
                          onNext: widget.live
                              ? (_canZap ? () => _zapBy(1) : null)
                              : (_chapters.isNotEmpty
                                    ? () => _seekToChapter(forward: true)
                                    : null),
                          onTogglePinned: () => unawaited(_toggleMiniPinned()),
                          onExit: () => unawaited(_exitMiniPlayer()),
                          onDrag: () => unawaited(_miniPlayer.drag()),
                        );
                      },
                    ),
                  ),
                if (_interrupted) _buildInterruptionBanner(),
                // The mini guide strip overlays the
                // picture's lower part while open
                // (player_mini_guide.dart); playback
                // continues behind it.
                if (_miniGuideOpen)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: MediaQuery.sizeOf(context).height * 0.45,
                    child: PlayerMiniGuideStrip(
                      entries: _miniGuideEntries,
                      loading: _miniGuideLoading,
                      currentServiceKey: _canZap
                          ? widget.zapTargets![_zapIndex].serviceKey
                          : null,
                      onEventTap: _openMiniGuideEvent,
                      onClose: () => unawaited(_toggleMiniGuide()),
                    ),
                  ),
                if (_countdownSeconds != null && _nextEpisode != null)
                  _buildNextEpisodeCard(),
              ],
            ),
    );
  }

  /// The next-episode countdown card (fork import): sits over
  /// the lower right of the picture in the last seconds of an
  /// episode, naming what plays next and when. "Play now"
  /// advances at once; closing the card dismisses the advance
  /// for this episode (the recording then just ends).
  Widget _buildNextEpisodeCard() {
    final next = _nextEpisode!;
    return Positioned(
      right: 16,
      bottom: 88,
      child: Card(
        key: const ValueKey('next-episode-card'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.continuousPlaylist ? '次のタイトル' : '次の話'}: '
                '${next.title}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text('あと $_countdownSeconds 秒で再生します'),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      _nextDismissed = true;
                      _countdownSeconds = null;
                    }),
                    child: const Text('閉じる'),
                  ),
                  FilledButton(
                    onPressed: () => unawaited(_switchToNextEpisode()),
                    child: const Text('今すぐ再生'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The Jikkyo status strip (plan 176): a slim bar along
  /// the picture's top edge naming the Jikkyo channel the
  /// comments come from and their state, with the
  /// programme-mismatch warning when the two sides' titles
  /// clearly diverge (a local programme on a network
  /// channel is the usual cause). For a recording, the
  /// comment-momentum graph rides under the line. The
  /// content arrives through [_jikkyoStatus], so the
  /// polling cadence costs no rebuild of this screen.
  Widget _buildJikkyoStatusBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: ValueListenableBuilder<_JikkyoStatus>(
        valueListenable: _jikkyoStatus,
        builder: (context, status, _) {
          if (status.text == null) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: Colors.black54,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.forum_outlined,
                      color: Colors.white70,
                      size: 14,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        status.text!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                    if (status.mismatch) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF57C00)
                              .withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: Colors.amberAccent,
                            width: 1,
                          ),
                        ),
                        child: const Text(
                          '別番組の可能性',
                          style: TextStyle(
                            color: Colors.amberAccent,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (status.buckets.isNotEmpty)
                Container(
                  color: Colors.black38,
                  child: JikkyoMomentumGraph(
                    buckets: status.buckets,
                    posFraction: status.posFraction,
                    height: 22,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// The interruption notice (plan 80): shown over the
  /// frozen frame when playback that had started dies
  /// mid-stream. Resume re-establishes the stream in place
  /// (see [_resume]); the close button dismisses the notice
  /// and leaves the stopped frame as it is.
  Widget _buildInterruptionBanner() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        color: Colors.black87,
        // The banner's buttons sit at the screen's bottom
        // edge like the controls do, so its bottom padding
        // clears the gesture area the same way (plan 105,
        // see player_safe_area_policy).
        padding: EdgeInsets.fromLTRB(
          16,
          10,
          16,
          10 + bottomGestureInset(MediaQuery.viewPaddingOf(context).bottom),
        ),
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '再生が中断されました',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (_interruptDetail != null)
                    Text(
                      _interruptDetail!,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(onPressed: _resume, child: const Text('再開')),
            IconButton(
              tooltip: '閉じる',
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => setState(() => _interrupted = false),
            ),
          ],
        ),
      ),
    );
  }
}

/// A ±10-second skip button for the video controls' button
/// bars (player UI follow-up). Follows the seekable signal
/// the player screen observes from mpv: enabled — and white,
/// like the neighbouring transport buttons — while the
/// stream is seekable, and a disabled, dimmed button while
/// it is not, so an unseekable stream shows its state
/// instead of inviting a seek that would be refused.
class _SkipSeekButton extends StatelessWidget {
  const _SkipSeekButton({
    required this.seekable,
    required this.offset,
    required this.onSkip,
    this.iconSize = 36,
  });

  /// The observed seekable signal (see _PlayerScreenState).
  final ValueListenable<bool> seekable;

  /// How far this button seeks: −[skipSeekStep] or
  /// +[skipSeekStep]; the sign also picks the icon.
  final Duration offset;

  /// Invoked with [offset] when the button is tapped.
  final void Function(Duration offset) onSkip;

  /// Icon size: 36 in the Material transport row, matching
  /// its larger centre buttons; the desktop row passes its
  /// own 28.
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final forward = offset > Duration.zero;
    return ValueListenableBuilder<bool>(
      valueListenable: seekable,
      builder: (context, canSeek, _) => IconButton(
        tooltip: forward ? '10秒スキップ' : '10秒戻し',
        iconSize: iconSize,
        color: Colors.white,
        onPressed: canSeek ? () => onSkip(offset) : null,
        icon: Icon(forward ? Icons.forward_10 : Icons.replay_10),
      ),
    );
  }
}

/// A chapter skip button for the video controls' button
/// bars (plan 112): seeks to the adjacent chapter point
/// (see player_chapter_policy for which point that is).
/// Like the ±10 s skip buttons it follows the seekable
/// signal — enabled and white while the stream is
/// seekable, disabled and dimmed while it is not — and
/// the bars only include it when the title has chapter
/// points at all.
class _ChapterSkipButton extends StatelessWidget {
  const _ChapterSkipButton({
    required this.seekable,
    required this.forward,
    required this.onSeek,
    this.iconSize = 36,
  });

  /// The observed seekable signal (see _PlayerScreenState).
  final ValueListenable<bool> seekable;

  /// True for the next-chapter button, false for the
  /// previous-chapter one; also picks the icon.
  final bool forward;

  /// Invoked when the button is tapped.
  final VoidCallback onSeek;

  /// Icon size, matching the neighbouring transport
  /// buttons (see _SkipSeekButton).
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: seekable,
      builder: (context, canSeek, _) => IconButton(
        tooltip: forward ? '次のチャプター' : '前のチャプター',
        iconSize: iconSize,
        color: Colors.white,
        onPressed: canSeek ? onSeek : null,
        icon: Icon(forward ? Icons.fast_forward : Icons.fast_rewind),
      ),
    );
  }
}

/// The chapter ticks on the seek bar (plan 112): one
/// mark per chapter point, drawn over the stock seek
/// bar's line.
///
/// media_kit's controls expose neither a slot in their
/// seek bar nor their own visibility, so two alignments
/// are maintained here, both best-effort:
///
/// - Geometry: the line's extent and centre are
///   computed from the effective controls theme — the
///   same values the controls lay the bar out with —
///   via player_chapter_policy, so the ticks follow
///   the app's theming (including the safe-area lift
///   of plan 105, which reaches the ticks through the
///   theme's seek bar margin, and the fullscreen
///   safe-area padding the controls substitute).
/// - Visibility: the stock controls show on
///   interaction and fade after their hover duration.
///   This overlay mirrors that from the pointer
///   activity it can observe through a translucent
///   listener, fading on the same duration. The one
///   divergence the mirror cannot see is a tap meant
///   to hide the controls: the ticks then stay for
///   the remainder of the hover duration.
class _ChapterTicksOverlay extends StatefulWidget {
  const _ChapterTicksOverlay({required this.player, required this.chapters});

  final Player player;

  /// The title's chapter points (see
  /// _PlayerScreenState._chapters).
  final List<Duration> chapters;

  @override
  State<_ChapterTicksOverlay> createState() => _ChapterTicksOverlayState();
}

class _ChapterTicksOverlayState extends State<_ChapterTicksOverlay> {
  bool _visible = false;
  Timer? _hideTimer;
  StreamSubscription<Duration>? _durationSubscription;
  Duration _duration = Duration.zero;

  /// The hover duration of the controls theme resolved
  /// by the latest build; the hide timer mirrors it.
  Duration _hoverDuration = const Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    _duration = widget.player.state.duration;
    _durationSubscription = widget.player.stream.duration.listen((duration) {
      if (mounted && duration != _duration) {
        setState(() => _duration = duration);
      }
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _durationSubscription?.cancel();
    super.dispose();
  }

  /// Notes an interaction: the ticks show, and the
  /// hide timer restarts — the mirror of the stock
  /// controls' show-and-fade (see the class comment).
  void _poke() {
    if (!_visible) setState(() => _visible = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(_hoverDuration, () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final fractions = chapterTickFractions(
      chapters: widget.chapters,
      duration: _duration,
    );
    if (fractions.isEmpty) return const SizedBox.expand();
    final platform = Theme.of(context).platform;
    final fullscreen = isFullscreen(context);
    final themePadding = fullscreen
        ? MediaQuery.of(context).padding
        : EdgeInsets.zero;
    // The line's geometry depends on the video area's
    // size, which the layout constraints give (the
    // overlay fills the controls' stack).
    ({double left, double right, double centerY}) lineFor(Size area) {
      if (platform == TargetPlatform.android ||
          platform == TargetPlatform.iOS) {
        final themeWidget = MaterialVideoControlsTheme.maybeOf(context);
        final data = fullscreen
            ? (themeWidget?.fullscreen ??
                  kDefaultMaterialVideoControlsThemeDataFullscreen)
            : (themeWidget?.normal ?? kDefaultMaterialVideoControlsThemeData);
        _hoverDuration = data.controlsHoverDuration;
        return materialChapterSeekBarLine(
          areaWidth: area.width,
          areaHeight: area.height,
          columnPadding: data.padding ?? themePadding,
          seekBarMargin: data.seekBarMargin,
          seekBarHeight: data.seekBarHeight,
        );
      }
      final themeWidget = MaterialDesktopVideoControlsTheme.maybeOf(context);
      final data = fullscreen
          ? (themeWidget?.fullscreen ??
                kDefaultMaterialDesktopVideoControlsThemeDataFullscreen)
          : (themeWidget?.normal ??
                kDefaultMaterialDesktopVideoControlsThemeData);
      _hoverDuration = data.controlsHoverDuration;
      return desktopChapterSeekBarLine(
        areaWidth: area.width,
        areaHeight: area.height,
        columnPadding: data.padding ?? themePadding,
        seekBarMargin: data.seekBarMargin,
        seekBarContainerHeight: data.seekBarContainerHeight,
        buttonBarExtent:
            data.buttonBarHeight +
            data.bottomButtonBarMargin.top +
            data.bottomButtonBarMargin.bottom,
        seekBarTranslate: data.bottomButtonBar.isNotEmpty
            ? desktopSeekBarTranslateWithButtonBar
            : 0,
      );
    }

    if (platform != TargetPlatform.android &&
        platform != TargetPlatform.iOS &&
        platform != TargetPlatform.macOS &&
        platform != TargetPlatform.windows &&
        platform != TargetPlatform.linux) {
      // No stock seek bar on this platform (the
      // adaptive controls show none), so no ticks.
      return const SizedBox.expand();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final line = lineFor(Size(constraints.maxWidth, constraints.maxHeight));
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _poke(),
          onPointerMove: (_) => _poke(),
          onPointerHover: (_) => _poke(),
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _visible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 300),
              child: CustomPaint(
                painter: _ChapterTicksPainter(
                  fractions: fractions,
                  left: line.left,
                  right: line.right,
                  centerY: line.centerY,
                ),
                size: Size.infinite,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Paints the chapter ticks: a short vertical mark at
/// each chapter fraction, centred on the seek bar's
/// line (see _ChapterTicksOverlay for how the line is
/// located).
class _ChapterTicksPainter extends CustomPainter {
  const _ChapterTicksPainter({
    required this.fractions,
    required this.left,
    required this.right,
    required this.centerY,
  });

  /// Chapter positions as fractions of the duration.
  final List<double> fractions;

  /// The seek bar line's horizontal extent and
  /// vertical centre, in the overlay's coordinates.
  final double left;
  final double right;
  final double centerY;

  /// Tick dimensions: taller than the 4 px line so
  /// the marks read as its divisions, narrow enough
  /// not to be mistaken for the thumb.
  static const double tickHeight = 12;
  static const double tickWidth = 2;

  @override
  void paint(Canvas canvas, Size size) {
    final width = right - left;
    if (width <= 0) return;
    final paint = Paint()..color = const Color(0xE6FFFFFF);
    for (final fraction in fractions) {
      final x = left + width * fraction;
      canvas.drawRect(
        Rect.fromLTWH(
          x - tickWidth / 2,
          centerY - tickHeight / 2,
          tickWidth,
          tickHeight,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ChapterTicksPainter oldDelegate) =>
      !listEquals(oldDelegate.fractions, fractions) ||
      oldDelegate.left != left ||
      oldDelegate.right != right ||
      oldDelegate.centerY != centerY;
}
