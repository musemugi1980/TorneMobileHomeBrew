/// Hand-rolled platform channel for the diagnostics /
/// health features adopted from nullpon19's fork (mod.16):
/// the antenna beep tone and health notifications.
///
/// No package dependency, following the wakelock / share /
/// app-icon channels. Android carries the full surface
/// (beep, notifications, background health schedule);
/// iOS carries the beep and foreground notifications;
/// every other platform answers its safe default and the
/// UI falls back to plain in-app display.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';

class DiagnosticsPlatform {
  DiagnosticsPlatform({
    MethodChannel? channel,
    bool? androidOverride,
    bool? iosOverride,
  }) : _channel = channel ?? const MethodChannel(_channelName),
       // ignore: prefer_initializing_formals
       _androidOverride = androidOverride,
       // ignore: prefer_initializing_formals
       _iosOverride = iosOverride;

  static const String _channelName = 'com.markun.tmhb/diagnostics';

  final MethodChannel _channel;
  final bool? _androidOverride;
  final bool? _iosOverride;

  bool get isAndroid => _androidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get isIos => _iosOverride ?? (!kIsWeb && Platform.isIOS);

  /// Whether the continuous beep can sound here.
  bool get beepSupported => isAndroid || isIos;

  /// Whether OS notifications can be shown here.
  bool get notificationsSupported => isAndroid || isIos;

  /// Whether the OS can keep checking while the app is
  /// closed (Android alarm runner). Elsewhere checks run
  /// only while the app is in the foreground.
  bool get backgroundHealthSupported => isAndroid;

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    if (!beepSupported && !notificationsSupported) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Starts (or retunes) the continuous beep at
  /// [frequencyHz]. Returns whether the platform took it.
  Future<bool> beepStart(double frequencyHz) async =>
      await _invoke<bool>('beepStart', {'frequencyHz': frequencyHz}) ?? false;

  /// Stops the beep. Safe to call when silent, and on
  /// unsupported platforms.
  Future<void> beepStop() async {
    await _invoke<void>('beepStop');
  }

  Future<bool> hasNotificationPermission() async =>
      await _invoke<bool>('hasNotificationPermission') ?? false;

  Future<bool> requestNotificationPermission() async =>
      await _invoke<bool>('requestNotificationPermission') ?? false;

  /// Opens the OS notification settings for this app.
  Future<bool> openNotificationSettings() async =>
      await _invoke<bool>('openNotificationSettings') ?? false;

  /// Shows one health notification now (foreground path;
  /// on Android the background runner notifies for itself
  /// and this is only used for the manual test of the
  /// settings, if at all).
  Future<bool> showHealthNotification({
    required String title,
    required String body,
    required bool abnormal,
    required NasneHealthSound sound,
  }) async =>
      await _invoke<bool>('showHealthNotification', {
        'title': title,
        'body': body,
        'abnormal': abnormal,
        'sound': sound.name,
      }) ??
      false;

  /// Hands the health config + target to the Android
  /// background runner, which persists it natively and
  /// (re)schedules or cancels its alarm. A null [host]
  /// (no registration) cancels the schedule.
  Future<void> syncBackgroundHealth({
    required NasneHealthConfig config,
    required String? host,
    required String friendlyName,
  }) async {
    if (!isAndroid) return;
    await _invoke<void>('syncBackgroundHealth', {
      'enabled': config.enabled && host != null,
      'intervalMinutes': config.intervalMinutes,
      'sound': config.sound.name,
      'host': host ?? '',
      'friendlyName': friendlyName,
    });
  }

  /// The background runner's last known state, for the
  /// settings status line. Null when unavailable.
  Future<({NasneHealthState state, DateTime? lastCheckedAt})?>
  backgroundHealthState() async {
    if (!isAndroid) return null;
    final raw = await _invoke<Map<dynamic, dynamic>>('backgroundHealthState');
    if (raw == null) return null;
    final state = switch (raw['state']) {
      'online' => NasneHealthState.online,
      'offline' => NasneHealthState.offline,
      _ => NasneHealthState.unknown,
    };
    final checkedMs = raw['lastCheckedAtMs'];
    return (
      state: state,
      lastCheckedAt: checkedMs is num && checkedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(checkedMs.toInt())
          : null,
    );
  }
}
