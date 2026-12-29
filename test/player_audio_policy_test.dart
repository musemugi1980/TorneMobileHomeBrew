/// Tests for the live audio startup policy (KAI fork
/// import): the transient AAC packet error at a live join
/// is held for a bounded window and recovered by playback
/// starting inside it, and the Android 9 audio buffer
/// options apply to exactly one environment combination.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/ui/player_audio_policy.dart';

void main() {
  group('isLiveAudioPacketError', () {
    test('matches exactly the per-packet message', () {
      expect(isLiveAudioPacketError('Error decoding audio.'), isTrue);
      expect(isLiveAudioPacketError('Error decoding audio'), isTrue);
      expect(isLiveAudioPacketError('  Error decoding audio.  '), isTrue);
    });

    test('does not match codec-open or other errors', () {
      expect(isLiveAudioPacketError('Could not open codec.'), isFalse);
      expect(
        isLiveAudioPacketError('mpv: Error decoding audio. (aac)'),
        isFalse,
      );
      expect(isLiveAudioPacketError('Failed to open.'), isFalse);
      expect(isLiveAudioPacketError(''), isFalse);
    });
  });

  group('LiveAudioStartupRecovery', () {
    final t0 = DateTime(2026, 12, 6, 6);

    LiveAudioStartupDecision hold(
      LiveAudioStartupRecovery recovery, {
      Duration after = Duration.zero,
      bool live = true,
      bool alreadyPlaying = false,
      String error = 'Error decoding audio.',
    }) => recovery.onError(
      error,
      live: live,
      alreadyPlaying: alreadyPlaying,
      now: t0.add(after),
    );

    test('a live startup packet error is held, then recovered', () {
      final recovery = LiveAudioStartupRecovery();
      expect(hold(recovery), LiveAudioStartupDecision.hold);
      expect(recovery.pending, isTrue);
      expect(recovery.onPlaybackStarted(), isTrue);
      expect(recovery.pending, isFalse);
      expect(recovery.onWindowExpired(), isFalse);
    });

    test('the window expiring surfaces the held error once', () {
      final recovery = LiveAudioStartupRecovery();
      expect(hold(recovery), LiveAudioStartupDecision.hold);
      expect(recovery.onWindowExpired(), isTrue);
      expect(recovery.onWindowExpired(), isFalse);
      // A later packet error is no longer held: no
      // unbounded holding or retrying.
      expect(
        hold(recovery, after: const Duration(seconds: 30)),
        LiveAudioStartupDecision.surface,
      );
    });

    test('a burst past the window surfaces instead of holding', () {
      final recovery = LiveAudioStartupRecovery();
      expect(hold(recovery), LiveAudioStartupDecision.hold);
      expect(
        hold(recovery, after: liveAudioStartupRecoveryWindow),
        LiveAudioStartupDecision.surface,
      );
    });

    test('recordings and already-playing errors are not held', () {
      final recovery = LiveAudioStartupRecovery();
      expect(
        hold(recovery, live: false),
        LiveAudioStartupDecision.notApplicable,
      );
      expect(
        hold(recovery, alreadyPlaying: true),
        LiveAudioStartupDecision.notApplicable,
      );
      expect(
        hold(recovery, error: 'Could not open codec.'),
        LiveAudioStartupDecision.notApplicable,
      );
      expect(recovery.pending, isFalse);
    });

    test('reset forgets a held burst for the next start', () {
      final recovery = LiveAudioStartupRecovery();
      expect(hold(recovery), LiveAudioStartupDecision.hold);
      recovery.reset();
      expect(recovery.pending, isFalse);
      expect(recovery.onWindowExpired(), isFalse);
      expect(
        hold(recovery, after: const Duration(minutes: 1)),
        LiveAudioStartupDecision.hold,
      );
    });
  });

  group('android9LiveAudioOptions', () {
    Map<String, String> options({
      bool isAndroid = true,
      bool live = true,
      bool tvVariant = false,
      int? androidSdkInt = 28,
    }) => android9LiveAudioOptions(
      isAndroid: isAndroid,
      live: live,
      tvVariant: tvVariant,
      androidSdkInt: androidSdkInt,
    );

    test('Android 9 handheld live gets the shortened buffers', () {
      expect(options(), {
        'opensles-buffer-size-in-ms': '72',
        'audio-buffer': '0.08',
      });
    });

    test('every other combination gets no options', () {
      expect(options(androidSdkInt: 29), isEmpty);
      expect(options(androidSdkInt: 27), isEmpty);
      expect(options(androidSdkInt: null), isEmpty);
      expect(options(live: false), isEmpty);
      expect(options(tvVariant: true), isEmpty);
      expect(options(isAndroid: false), isEmpty);
    });
  });
}
