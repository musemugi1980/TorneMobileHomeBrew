/// Periodic nasne health monitoring controller (adopted
/// from nullpon19's fork, mod.16).
///
/// The config (off by default) persists in the settings
/// key-value store; the volatile check state lives in
/// memory here and, on Android, in the background
/// runner's own native store — the two volatilities never
/// share a file. Checks are one small request per
/// interval against the selected unit; on Android the
/// native alarm runner is the notifier (it also runs
/// while the app is closed) and this foreground checker
/// only keeps the status line fresh, so the viewer is
/// never notified twice for one transition. On iOS the
/// foreground checker notifies; elsewhere the status line
/// is the whole surface.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/core.dart';
import 'diagnostics_platform.dart';
import 'providers.dart';
import 'state.dart';

final diagnosticsPlatformProvider = Provider<DiagnosticsPlatform>(
  (ref) => DiagnosticsPlatform(),
);

class NasneHealthView {
  const NasneHealthView({
    this.config = const NasneHealthConfig(),
    this.state = NasneHealthState.unknown,
    this.lastCheckedAt,
    this.restored = false,
  });

  final NasneHealthConfig config;
  final NasneHealthState state;
  final DateTime? lastCheckedAt;

  /// Whether the stored config has been read yet; the UI
  /// shows the default (off) until then, and no check
  /// runs before the stored opt-in is known.
  final bool restored;

  NasneHealthView copyWith({
    NasneHealthConfig? config,
    NasneHealthState? state,
    DateTime? lastCheckedAt,
    bool? restored,
  }) => NasneHealthView(
    config: config ?? this.config,
    state: state ?? this.state,
    lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    restored: restored ?? this.restored,
  );
}

class NasneHealthNotifier extends Notifier<NasneHealthView> {
  static const _configKey = 'nasne_health_config';

  Timer? _timer;
  int _failures = 0;
  DateTime? _lastAbnormalNotifiedAt;
  DateTime? _lastRecoveryNotifiedAt;
  bool _checking = false;

  DiagnosticsPlatform get _platform => ref.read(diagnosticsPlatformProvider);

  @override
  NasneHealthView build() {
    ref.onDispose(() => _timer?.cancel());
    // A different selected unit is a different target:
    // re-sync the background runner and restart the
    // foreground cadence against it.
    ref.listen(selectedRegistrationProvider, (_, _) {
      if (state.restored) unawaited(_applyConfig(checkNow: false));
    });
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final config = NasneHealthConfig.decode(await store.read(_configKey));
      if (!ref.mounted) return;
      state = state.copyWith(config: config, restored: true);
      await _applyConfig(checkNow: config.enabled);
    });
    return const NasneHealthView();
  }

  Future<void> setConfig(NasneHealthConfig config) async {
    state = state.copyWith(config: config, restored: true);
    await ref.read(keyValueStoreProvider).write(_configKey, config.encode());
    await _applyConfig(checkNow: config.enabled);
  }

  Future<void> _applyConfig({required bool checkNow}) async {
    _timer?.cancel();
    _timer = null;
    final config = state.config;
    final reg = ref.read(selectedRegistrationProvider);
    await _platform.syncBackgroundHealth(
      config: config,
      host: reg?.host,
      friendlyName: reg?.friendlyName ?? '',
    );
    if (!config.enabled) {
      _failures = 0;
      if (ref.mounted) {
        state = state.copyWith(state: NasneHealthState.unknown);
      }
      return;
    }
    _timer = Timer.periodic(
      Duration(minutes: config.intervalMinutes),
      (_) => unawaited(checkNowForeground()),
    );
    if (checkNow) await checkNowForeground();
  }

  /// One foreground check. Also the settings screen's
  /// manual refresh. Never overlaps itself.
  Future<void> checkNowForeground() async {
    if (_checking || !state.config.enabled) return;
    final reg = ref.read(selectedRegistrationProvider);
    if (reg == null) return;
    _checking = true;
    try {
      final reachable = await _probe(reg.host);
      if (!ref.mounted) return;
      final now = DateTime.now();
      final decision = decideNasneHealth(
        previous: state.state,
        previousFailures: _failures,
        reachable: reachable,
        now: now,
        lastAbnormalNotifiedAt: _lastAbnormalNotifiedAt,
        lastRecoveryNotifiedAt: _lastRecoveryNotifiedAt,
      );
      _failures = decision.consecutiveFailures;
      state = state.copyWith(state: decision.state, lastCheckedAt: now);
      // On Android the background runner owns
      // notifications; notifying here too would double
      // every transition while the app is open.
      if (_platform.isAndroid) return;
      if (decision.notifyAbnormal) {
        _lastAbnormalNotifiedAt = now;
        await _platform.showHealthNotification(
          title: 'nasne に接続できません',
          body: '${reg.friendlyName} が応答しません。電源やネットワークをご確認ください。',
          abnormal: true,
          sound: state.config.sound,
        );
      } else if (decision.notifyRecovery) {
        _lastRecoveryNotifiedAt = now;
        await _platform.showHealthNotification(
          title: 'nasne が復旧しました',
          body: '${reg.friendlyName} への接続が回復しました。',
          abnormal: false,
          sound: state.config.sound,
        );
      }
    } finally {
      _checking = false;
    }
  }

  /// Refreshes the status line from the Android
  /// background runner (its checks may be newer than the
  /// foreground ones, e.g. after the app was closed).
  Future<void> refreshBackgroundState() async {
    final background = await _platform.backgroundHealthState();
    if (background == null || !ref.mounted) return;
    final foregroundAt = state.lastCheckedAt;
    if (background.lastCheckedAt != null &&
        (foregroundAt == null ||
            background.lastCheckedAt!.isAfter(foregroundAt))) {
      state = state.copyWith(
        state: background.state,
        lastCheckedAt: background.lastCheckedAt,
      );
    }
  }

  Future<bool> _probe(String host) async {
    try {
      final uri = Uri(
        scheme: 'http',
        host: host,
        port: WebApiTransport.port,
        path: WebApiEndpoints.currDateGet.path,
      );
      final response = await ref
          .read(httpClientProvider)
          .get(uri)
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}

final nasneHealthProvider =
    NotifierProvider<NasneHealthNotifier, NasneHealthView>(
      NasneHealthNotifier.new,
    );
