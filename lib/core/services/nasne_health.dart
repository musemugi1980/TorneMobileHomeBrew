/// Periodic nasne health monitoring (adopted from
/// nullpon19's fork, mod.16): a low-frequency reachability
/// check with abnormal / recovery notifications.
///
/// Load discipline, by design:
/// - Off by default; nothing runs until the viewer opts in.
/// - One small request per interval (5 minutes at the
///   fastest), against the selected unit only.
/// - Notifications fire on state transitions only, after
///   two consecutive failures (one dropped probe is not an
///   outage), with a cooldown so a flapping unit cannot
///   spam.
/// - No tuner, antenna, or playback endpoint is touched,
///   so monitoring never contends with viewing/recording.
library;

import 'dart:convert';

/// Intervals the viewer may pick, in minutes.
const nasneHealthIntervalChoices = [5, 10, 15, 30, 60];

/// Notification sound choice. Platforms without a choice
/// (or without notifications at all) fall back to their
/// normal presentation; the setting is still stored.
enum NasneHealthSound {
  standard,
  silent,
  alarm;

  static NasneHealthSound fromStorage(String? raw) => switch (raw) {
    'silent' => NasneHealthSound.silent,
    'alarm' => NasneHealthSound.alarm,
    _ => NasneHealthSound.standard,
  };

  String get label => switch (this) {
    NasneHealthSound.standard => '標準の通知音',
    NasneHealthSound.silent => '無音',
    NasneHealthSound.alarm => 'アラーム音',
  };
}

class NasneHealthConfig {
  const NasneHealthConfig({
    this.enabled = false,
    this.intervalMinutes = 15,
    this.sound = NasneHealthSound.standard,
  });

  final bool enabled;
  final int intervalMinutes;
  final NasneHealthSound sound;

  NasneHealthConfig copyWith({
    bool? enabled,
    int? intervalMinutes,
    NasneHealthSound? sound,
  }) => NasneHealthConfig(
    enabled: enabled ?? this.enabled,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    sound: sound ?? this.sound,
  );

  String encode() => jsonEncode({
    'enabled': enabled,
    'intervalMinutes': intervalMinutes,
    'sound': sound.name,
  });

  /// A corrupt or foreign value reads as the default
  /// (off), never as an error and never as enabled.
  static NasneHealthConfig decode(String? raw) {
    if (raw == null) return const NasneHealthConfig();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const NasneHealthConfig();
      final interval = decoded['intervalMinutes'];
      return NasneHealthConfig(
        enabled: decoded['enabled'] == true,
        intervalMinutes: nasneHealthIntervalChoices.contains(interval)
            ? interval as int
            : 15,
        sound: NasneHealthSound.fromStorage(decoded['sound'] as String?),
      );
    } catch (_) {
      return const NasneHealthConfig();
    }
  }
}

enum NasneHealthState { unknown, online, offline }

/// What one check decided: the new state, and whether the
/// viewer should be notified about it.
class NasneHealthDecision {
  const NasneHealthDecision({
    required this.state,
    required this.consecutiveFailures,
    required this.notifyAbnormal,
    required this.notifyRecovery,
  });

  final NasneHealthState state;
  final int consecutiveFailures;
  final bool notifyAbnormal;
  final bool notifyRecovery;
}

/// Minimum spacing between two notifications of the same
/// kind, so a flapping unit stays quiet.
const nasneHealthNotifyCooldown = Duration(minutes: 30);

/// Consecutive failures required before the unit reads as
/// offline.
const nasneHealthFailureThreshold = 2;

/// Pure transition logic shared by the foreground checker
/// and (mirrored in) the Android background runner.
NasneHealthDecision decideNasneHealth({
  required NasneHealthState previous,
  required int previousFailures,
  required bool reachable,
  required DateTime now,
  DateTime? lastAbnormalNotifiedAt,
  DateTime? lastRecoveryNotifiedAt,
}) {
  if (reachable) {
    final recovered = previous == NasneHealthState.offline;
    final cooled =
        lastRecoveryNotifiedAt == null ||
        now.difference(lastRecoveryNotifiedAt) >= nasneHealthNotifyCooldown;
    return NasneHealthDecision(
      state: NasneHealthState.online,
      consecutiveFailures: 0,
      notifyAbnormal: false,
      notifyRecovery: recovered && cooled,
    );
  }
  final failures = previousFailures + 1;
  if (failures < nasneHealthFailureThreshold) {
    // Not yet an outage: keep the previous state (an
    // unknown stays unknown, an online stays online).
    return NasneHealthDecision(
      state: previous,
      consecutiveFailures: failures,
      notifyAbnormal: false,
      notifyRecovery: false,
    );
  }
  final becameOffline = previous != NasneHealthState.offline;
  final cooled =
      lastAbnormalNotifiedAt == null ||
      now.difference(lastAbnormalNotifiedAt) >= nasneHealthNotifyCooldown;
  return NasneHealthDecision(
    state: NasneHealthState.offline,
    consecutiveFailures: failures,
    // The first determination from unknown also notifies:
    // the viewer opted in to hear about a unit that is
    // down, and two failed probes are the evidence.
    notifyAbnormal: becameOffline && cooled,
    notifyRecovery: false,
  );
}

/// Viewer-facing status line for the settings screen.
String nasneHealthStatusLabel({
  required NasneHealthConfig config,
  required NasneHealthState state,
  required DateTime? lastCheckedAt,
}) {
  if (!config.enabled) return 'オフ (定期確認は行いません)';
  final stateText = switch (state) {
    NasneHealthState.unknown => '未確認',
    NasneHealthState.online => '正常',
    NasneHealthState.offline => '応答なし',
  };
  final checked = lastCheckedAt == null
      ? ''
      : ' / 最終確認 ${_two(lastCheckedAt.hour)}:${_two(lastCheckedAt.minute)}';
  return '$stateText (${config.intervalMinutes}分ごと)$checked';
}

String _two(int value) => value.toString().padLeft(2, '0');
