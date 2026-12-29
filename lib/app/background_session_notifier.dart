/// Background-pause session notifications (fork import,
/// mod.15): while playback sits paused in the background
/// holding the unit's tuner / stream slot, a local
/// notification says so, counts down the minutes left
/// before the automatic release one minute at a time, and
/// confirms the release when it happens. The native side
/// is hand-written per platform behind the
/// `com.markun.tmhb/local_notifications` method channel
/// (iOS: scheduled UNUserNotificationCenter requests, so
/// the countdown survives the app being suspended;
/// Android: NotificationManager posts driven by a handler
/// while the process lives), following the app's other
/// hand-written channels — no notification plugin.
///
/// Every call is a safe no-op where notifications are
/// unavailable (desktop, TV, permission refused, a host
/// without the channel): the background pause and its
/// automatic release behave exactly as they do with the
/// notification, only silently.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The auto-release delays (minutes) the viewer can pick
/// for a background pause; 0 disables the automatic
/// release (the session is held until the viewer returns
/// or ends it from the notification).
const List<int> backgroundIdleReleaseMinuteChoices = [1, 3, 5, 10, 0];

/// The default auto-release delay: long enough to answer a
/// message and come back, short enough that a forgotten
/// viewing does not hold the tuner.
const int backgroundIdleReleaseDefaultMinutes = 3;

/// Normalises a stored / picked delay to a choice; anything
/// unrecognised reads as the default, never as "off" — a
/// corrupt value must not silently hold the tuner forever.
int normalizeBackgroundIdleReleaseMinutes(int? minutes) =>
    backgroundIdleReleaseMinuteChoices.contains(minutes)
    ? minutes!
    : backgroundIdleReleaseDefaultMinutes;

/// Parses a stored delay; missing or corrupt reads as the
/// default (see [normalizeBackgroundIdleReleaseMinutes]).
int parseBackgroundIdleReleaseMinutes(String? raw) =>
    normalizeBackgroundIdleReleaseMinutes(
      raw == null ? null : int.tryParse(raw),
    );

/// The settings label for a delay choice.
String formatBackgroundIdleReleaseLabel(int minutes) =>
    minutes <= 0 ? '自動解放なし' : '$minutes分で解放';

/// Whether a background pause that began at
/// [backgroundPausedAt] has run past its auto-release
/// delay by [now]. The player checks this on returning to
/// the foreground as well as on its timer: a suspended app
/// may not run its timer, but the elapsed time is a fact
/// either way.
bool shouldAutoReleaseForBackgroundElapsed({
  required DateTime? backgroundPausedAt,
  required DateTime now,
  required int releaseMinutes,
}) {
  if (releaseMinutes <= 0 || backgroundPausedAt == null) return false;
  return now.difference(backgroundPausedAt) >=
      Duration(minutes: releaseMinutes);
}

/// One countdown step: at [delaySeconds] after the pause,
/// replace the notification with [title] / [body].
typedef BackgroundCountdownUpdate = ({
  int delaySeconds,
  String title,
  String body,
});

/// The notification texts for one background pause: the
/// initial body, the one-minute countdown updates, and
/// the released confirmation. Pure, so the wording and
/// the step arithmetic are testable without a platform.
({
  String initialBody,
  List<BackgroundCountdownUpdate> countdownUpdates,
  String releasedTitle,
  String releasedBody,
})
buildBackgroundCountdownNotificationPayload({
  required String baseTitle,
  required String summary,
  required DateTime pausedAt,
  required int releaseMinutes,
}) {
  if (releaseMinutes <= 0) {
    return (
      initialBody: '$summary — アプリに戻ると再開できます（通知から終了で nasne 解放）',
      countdownUpdates: const [],
      releasedTitle: 'nasne との接続を解放しました',
      releasedBody: '$summary — バックグラウンド一時停止を終了しました。',
    );
  }
  final releaseAt = pausedAt.add(Duration(minutes: releaseMinutes));
  final releaseTime =
      '${releaseAt.hour.toString().padLeft(2, '0')}:'
      '${releaseAt.minute.toString().padLeft(2, '0')}';
  return (
    initialBody:
        '$summary — $releaseTime に自動解放'
        '（あと $releaseMinutes 分・長押しで今すぐ解放）',
    countdownUpdates: [
      for (var remaining = releaseMinutes - 1; remaining >= 1; remaining--)
        (
          delaySeconds: (releaseMinutes - remaining) * 60,
          title: '$baseTitle（あと $remaining 分）',
          body: '$summary — $releaseTime に自動解放（長押しで今すぐ解放）',
        ),
    ],
    releasedTitle: 'nasne との接続を自動解放しました',
    releasedBody:
        '$summary — バックグラウンド一時停止が $releaseMinutes 分を'
        '超えたため、視聴を終了しました。',
  );
}

/// The method-channel bridge to the native notification
/// hubs. Constructed with an override channel / support
/// flag in tests; production uses the platform default.
class BackgroundSessionNotifier {
  BackgroundSessionNotifier({
    MethodChannel? channel,
    bool? hasPlatformImplementationOverride,
  }) : _channel = channel ?? const MethodChannel(_channelName),
       // ignore: prefer_initializing_formals
       _hasPlatformImplementationOverride = hasPlatformImplementationOverride;

  static const String _channelName = 'com.markun.tmhb/local_notifications';

  final MethodChannel _channel;
  final bool? _hasPlatformImplementationOverride;

  /// Whether this platform has a native hub: iOS and
  /// Android (the TV edition's Dart side never constructs
  /// the flow; the Android hub itself is harmless there).
  bool get isSupported =>
      _hasPlatformImplementationOverride ??
      (!kIsWeb && (Platform.isIOS || Platform.isAndroid));

  /// Registers the notification's "end viewing now"
  /// action handler (iOS long-press action; Android posts
  /// carry no action and never call this). Null clears it.
  void setOnStopRequested(FutureOr<void> Function()? handler) {
    if (!isSupported) return;
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onBackgroundStopRequested') {
        await handler();
      }
      return null;
    });
  }

  /// Asks for notification permission where the platform
  /// requires it; answers whether notifications may post.
  /// A refusal is not an error — the pause simply proceeds
  /// silently.
  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Posts the paused notification and schedules its
  /// one-minute countdown updates and the released
  /// confirmation [releaseMinutes] out (0: no countdown,
  /// no scheduled release confirmation).
  Future<void> showBackgroundSessionNotification({
    required String title,
    required String body,
    int releaseMinutes = 0,
    List<BackgroundCountdownUpdate> countdownUpdates = const [],
    String? releasedTitle,
    String? releasedBody,
  }) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('showBackgroundSessionNotification', {
        'title': title,
        'body': body,
        'releaseMinutes': releaseMinutes,
        if (countdownUpdates.isNotEmpty)
          'countdownUpdates': [
            for (final update in countdownUpdates)
              {
                'delaySeconds': update.delaySeconds,
                'title': update.title,
                'body': update.body,
              },
          ],
        'releasedTitle': ?releasedTitle,
        'releasedBody': ?releasedBody,
      });
    } on MissingPluginException {
      // No native hub on this host: proceed silently.
    } on PlatformException {
      // Non-fatal: the pause must not fail over a notice.
    }
  }

  /// Cancels the paused notification, its pending
  /// countdown steps and the scheduled release
  /// confirmation (the viewer came back, or ended the
  /// viewing themselves).
  Future<void> cancelBackgroundSessionNotifications() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('cancelBackgroundSessionNotifications');
    } on MissingPluginException {
      // Proceed silently, as above.
    } on PlatformException {
      // Non-fatal.
    }
  }

  /// Begins a short OS background grace task (iOS) so the
  /// release work can finish while the app is on its way
  /// out; a no-op elsewhere.
  Future<void> beginBackgroundGraceTask() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('beginBackgroundGraceTask');
    } on MissingPluginException {
      // Proceed silently, as above.
    } on PlatformException {
      // Non-fatal.
    }
  }

  /// Ends the grace task [beginBackgroundGraceTask] began.
  Future<void> endBackgroundGraceTask() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('endBackgroundGraceTask');
    } on MissingPluginException {
      // Proceed silently, as above.
    } on PlatformException {
      // Non-fatal.
    }
  }
}
