/// Background-pause countdown tests (fork import, mod.15):
/// the one-minute countdown payload, the auto-release
/// delay choices and elapsed check, the persisted setting,
/// and the method-channel bridge's silent fallback where
/// notifications are unavailable.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/background_session_notifier.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('countdown payload', () {
    test('counts down one minute at a time to the release', () {
      final payload = buildBackgroundCountdownNotificationPayload(
        baseTitle: 'TV 視聴を一時停止中（nasne 接続維持）',
        summary: 'テスト局',
        pausedAt: DateTime(2026, 12, 6, 12, 0),
        releaseMinutes: 3,
      );
      expect(payload.initialBody, contains('12:03'));
      expect(payload.initialBody, contains('あと 3 分'));
      expect(payload.countdownUpdates, hasLength(2));
      expect(payload.countdownUpdates[0].delaySeconds, 60);
      expect(payload.countdownUpdates[0].title, contains('あと 2 分'));
      expect(payload.countdownUpdates[1].delaySeconds, 120);
      expect(payload.countdownUpdates[1].title, contains('あと 1 分'));
      expect(payload.releasedTitle, contains('自動解放'));
      expect(payload.releasedBody, contains('3 分'));
    });

    test('one minute has no countdown steps', () {
      final payload = buildBackgroundCountdownNotificationPayload(
        baseTitle: '録画再生を一時停止中（nasne 接続維持）',
        summary: '番組',
        pausedAt: DateTime(2026, 12, 6, 23, 59),
        releaseMinutes: 1,
      );
      expect(payload.initialBody, contains('00:00'));
      expect(payload.countdownUpdates, isEmpty);
    });

    test('release off carries no countdown or release time', () {
      final payload = buildBackgroundCountdownNotificationPayload(
        baseTitle: 'TV 視聴を一時停止中（nasne 接続維持）',
        summary: 'テスト局',
        pausedAt: DateTime(2026, 12, 6, 12, 0),
        releaseMinutes: 0,
      );
      expect(payload.countdownUpdates, isEmpty);
      expect(payload.initialBody, isNot(contains('自動解放（あと')));
    });
  });

  group('auto-release delay', () {
    test('choices normalise, corrupt values read as the default', () {
      expect(normalizeBackgroundIdleReleaseMinutes(1), 1);
      expect(normalizeBackgroundIdleReleaseMinutes(0), 0);
      expect(normalizeBackgroundIdleReleaseMinutes(7), 3);
      expect(normalizeBackgroundIdleReleaseMinutes(null), 3);
      expect(parseBackgroundIdleReleaseMinutes('5'), 5);
      expect(parseBackgroundIdleReleaseMinutes('bogus'), 3);
      expect(parseBackgroundIdleReleaseMinutes(null), 3);
      expect(formatBackgroundIdleReleaseLabel(0), '自動解放なし');
      expect(formatBackgroundIdleReleaseLabel(10), '10分で解放');
    });

    test('elapsed check fires only past the delay', () {
      final pausedAt = DateTime(2026, 12, 6, 12, 0);
      expect(
        shouldAutoReleaseForBackgroundElapsed(
          backgroundPausedAt: pausedAt,
          now: pausedAt.add(const Duration(minutes: 2, seconds: 59)),
          releaseMinutes: 3,
        ),
        isFalse,
      );
      expect(
        shouldAutoReleaseForBackgroundElapsed(
          backgroundPausedAt: pausedAt,
          now: pausedAt.add(const Duration(minutes: 3)),
          releaseMinutes: 3,
        ),
        isTrue,
      );
      expect(
        shouldAutoReleaseForBackgroundElapsed(
          backgroundPausedAt: pausedAt,
          now: pausedAt.add(const Duration(hours: 1)),
          releaseMinutes: 0,
        ),
        isFalse,
      );
      expect(
        shouldAutoReleaseForBackgroundElapsed(
          backgroundPausedAt: null,
          now: pausedAt,
          releaseMinutes: 3,
        ),
        isFalse,
      );
    });

    test('the setting defaults to 3 and persists a change', () async {
      final store = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      expect(container.read(backgroundIdleReleaseMinutesProvider), 3);
      await container
          .read(backgroundIdleReleaseMinutesProvider.notifier)
          .set(10);
      expect(container.read(backgroundIdleReleaseMinutesProvider), 10);
      expect(await store.read('background_idle_release_minutes'), '10');

      final restored = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(restored.dispose);
      expect(restored.read(backgroundIdleReleaseMinutesProvider), 3);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(restored.read(backgroundIdleReleaseMinutesProvider), 10);
    });
  });

  group('method-channel bridge', () {
    const channel = MethodChannel('test/local_notifications');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('unsupported platforms are a silent no-op', () async {
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls++;
            return true;
          });
      final notifier = BackgroundSessionNotifier(
        channel: channel,
        hasPlatformImplementationOverride: false,
      );
      expect(notifier.isSupported, isFalse);
      expect(await notifier.requestPermission(), isFalse);
      await notifier.showBackgroundSessionNotification(
        title: 't',
        body: 'b',
        releaseMinutes: 3,
      );
      await notifier.cancelBackgroundSessionNotifications();
      await notifier.beginBackgroundGraceTask();
      await notifier.endBackgroundGraceTask();
      expect(calls, 0);
    });

    test('a missing native hub falls back silently', () async {
      // No mock handler: every invoke raises
      // MissingPluginException, which must not escape.
      final notifier = BackgroundSessionNotifier(
        channel: channel,
        hasPlatformImplementationOverride: true,
      );
      expect(await notifier.requestPermission(), isFalse);
      await notifier.showBackgroundSessionNotification(
        title: 't',
        body: 'b',
        releaseMinutes: 3,
        countdownUpdates: const [(delaySeconds: 60, title: 't2', body: 'b2')],
        releasedTitle: 'rt',
        releasedBody: 'rb',
      );
      await notifier.cancelBackgroundSessionNotifications();
    });

    test('the countdown payload crosses the channel intact', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return call.method == 'requestPermission' ? true : null;
          });
      final notifier = BackgroundSessionNotifier(
        channel: channel,
        hasPlatformImplementationOverride: true,
      );
      expect(await notifier.requestPermission(), isTrue);
      final payload = buildBackgroundCountdownNotificationPayload(
        baseTitle: 'TV 視聴を一時停止中（nasne 接続維持）',
        summary: 'テスト局',
        pausedAt: DateTime(2026, 12, 6, 12, 0),
        releaseMinutes: 3,
      );
      await notifier.showBackgroundSessionNotification(
        title: 'TV 視聴を一時停止中（nasne 接続維持）',
        body: payload.initialBody,
        releaseMinutes: 3,
        countdownUpdates: payload.countdownUpdates,
        releasedTitle: payload.releasedTitle,
        releasedBody: payload.releasedBody,
      );
      await notifier.cancelBackgroundSessionNotifications();
      expect(calls.map((c) => c.method), [
        'requestPermission',
        'showBackgroundSessionNotification',
        'cancelBackgroundSessionNotifications',
      ]);
      final args = calls[1].arguments as Map<Object?, Object?>;
      expect(args['releaseMinutes'], 3);
      final updates = args['countdownUpdates'] as List<Object?>;
      expect(updates, hasLength(2));
      final first = updates.first as Map<Object?, Object?>;
      expect(first['delaySeconds'], 60);
      expect(first['title'], contains('あと 2 分'));
    });
  });
}
