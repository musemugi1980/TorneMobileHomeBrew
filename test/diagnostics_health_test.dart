/// Tests for the diagnostics / health import (fork
/// mod.16): antenna Pro statistics and diagnosis, the
/// beep pitch mapping, the speed-test logic and gate,
/// and the health transition/cooldown rules.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/ui/antenna_monitor_screen.dart';
import 'package:tmhb/ui/settings_screen.dart';
import 'package:tmhb/core/core.dart';

AntennaSignalSample _sample(int? level, {double? ber, int? strength}) =>
    AntennaSignalSample(antennaLevel: level, ber: ber, strength: strength);

void main() {
  group('antennaRunStats', () {
    test('computes peak, mean, median, spread, and BER range', () {
      final stats = antennaRunStats([
        _sample(40, ber: 1e-7, strength: 60),
        _sample(50, ber: 2e-6, strength: 70),
        _sample(60, ber: 5e-7, strength: 65),
        _sample(null),
      ]);
      expect(stats.sampleCount, 4);
      expect(stats.levelMin, 40);
      expect(stats.levelMax, 60);
      expect(stats.levelMean, 50);
      expect(stats.levelMedian, 50);
      expect(stats.levelStdDev, closeTo(8.16, 0.01));
      expect(stats.levelRange, 20);
      expect(stats.berMin, 1e-7);
      expect(stats.berMax, 2e-6);
      expect(stats.strengthMin, 60);
      expect(stats.strengthMax, 70);
    });

    test('an empty run has no statistics', () {
      final stats = antennaRunStats(const []);
      expect(stats.sampleCount, 0);
      expect(stats.levelMax, isNull);
      expect(stats.berMax, isNull);
    });
  });

  group('diagnoseAntennaRun', () {
    test('low level reads as a power-side problem', () {
      final d = diagnoseAntennaRun([
        _sample(10, ber: 0),
        _sample(12, ber: 0),
      ], 80);
      expect(d.levelBand, AntennaAxisBand.poor);
      expect(d.headline, contains('レベルが低い'));
    });

    test('healthy level with bad BER reads as a quality problem', () {
      final d = diagnoseAntennaRun([
        _sample(60, ber: 1e-3),
        _sample(62, ber: 5e-4),
      ], 80);
      expect(d.levelBand, AntennaAxisBand.good);
      expect(d.berBand, AntennaAxisBand.poor);
      expect(d.headline, contains('BER'));
    });

    test('healthy level and BER read good', () {
      final d = diagnoseAntennaRun([_sample(60, ber: 0)], 80);
      expect(d.headline, contains('良好'));
    });

    test('no samples cannot be judged', () {
      final d = diagnoseAntennaRun(const [], 80);
      expect(d.levelBand, AntennaAxisBand.unknown);
      expect(d.berBand, AntennaAxisBand.unknown);
    });
  });

  group('antennaBeepFrequencyHz', () {
    test('pitch rises with level, 440 Hz to 1320 Hz', () {
      expect(antennaBeepFrequencyHz(0, 80), 440);
      expect(antennaBeepFrequencyHz(80, 80), closeTo(1320, 0.001));
      final mid = antennaBeepFrequencyHz(40, 80)!;
      expect(mid, greaterThan(440));
      expect(mid, lessThan(1320));
    });

    test('a missing level has no pitch', () {
      expect(antennaBeepFrequencyHz(null, 80), isNull);
    });

    test('out-of-range levels clamp', () {
      expect(antennaBeepFrequencyHz(999, 80), closeTo(1320, 0.001));
      expect(antennaBeepFrequencyHz(-5, 80), 440);
    });
  });

  test('formatBerEngineering', () {
    expect(formatBerEngineering(null), '—');
    expect(formatBerEngineering(0), '0');
    expect(formatBerEngineering(1.2e-5), '1.20×10^-5');
    expect(formatBerEngineering(3.4e-6), '3.40×10^-6');
  });

  group('speedTestBlockReason', () {
    test('recording now blocks', () {
      expect(
        speedTestBlockReason(
          recordingNow: true,
          untilNextRecording: null,
          dtcpClientCount: 0,
        ),
        contains('録画中'),
      );
    });

    test('a recording within two minutes blocks', () {
      expect(
        speedTestBlockReason(
          recordingNow: false,
          untilNextRecording: const Duration(minutes: 1),
          dtcpClientCount: 0,
        ),
        contains('まもなく録画'),
      );
    });

    test('a connected viewer blocks', () {
      expect(
        speedTestBlockReason(
          recordingNow: false,
          untilNextRecording: const Duration(hours: 1),
          dtcpClientCount: 1,
        ),
        contains('視聴中'),
      );
    });

    test('an idle unit may run', () {
      expect(
        speedTestBlockReason(
          recordingNow: false,
          untilNextRecording: const Duration(hours: 1),
          dtcpClientCount: 0,
        ),
        isNull,
      );
    });
  });

  test('summarizeRtt and verdict thresholds', () {
    final rtt = summarizeRtt([10, 12, 11])!;
    expect(rtt.minMs, 10);
    expect(rtt.maxMs, 12);
    expect(rtt.avgMs, 11);
    expect(rtt.jitterMs, 1.5);
    expect(summarizeRtt(const []), isNull);
    expect(speedTestVerdict(30), SpeedTestVerdict.drAll);
    expect(speedTestVerdict(20), SpeedTestVerdict.drTerrestrial);
    expect(speedTestVerdict(10), SpeedTestVerdict.compressed);
    expect(speedTestVerdict(3), SpeedTestVerdict.mobile);
    expect(speedTestVerdict(1), SpeedTestVerdict.insufficient);
  });

  group('NasneSpeedTester', () {
    test('measures RTT and throughput from the first byte', () async {
      final tester = NasneSpeedTester(
        probe: (_) async => 5,
        download: (_) => Stream.fromIterable([
          List<int>.filled(100000, 0),
          List<int>.filled(100000, 0),
        ]),
      );
      final result = await tester.run(SpeedTestCancelToken());
      expect(result.rtt.samples, 8);
      expect(result.bytes, 200000);
      expect(result.mbps, greaterThan(0));
    });

    test('cancellation during download aborts the run', () async {
      final token = SpeedTestCancelToken();
      final controller = StreamController<List<int>>();
      final tester = NasneSpeedTester(
        probe: (_) async => 5,
        download: (_) => controller.stream,
      );
      final future = tester.run(token);
      // Let the probes finish and the download start.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.add(List<int>.filled(1000, 0));
      token.cancel();
      controller.add(List<int>.filled(1000, 0));
      await expectLater(future, throwsA(isA<SpeedTestCancelled>()));
      await controller.close();
    });

    test('the byte cap ends the download early', () async {
      var yielded = 0;
      final tester = NasneSpeedTester(
        probe: (_) async => 5,
        maxBytes: 1500,
        download: (_) async* {
          for (var i = 0; i < 10; i++) {
            yielded++;
            yield List<int>.filled(1000, 0);
          }
        },
      );
      final result = await tester.run(SpeedTestCancelToken());
      expect(result.bytes, 2000);
      expect(yielded, lessThan(10));
    });
  });

  group('NasneHealthConfig', () {
    test('defaults are off', () {
      const config = NasneHealthConfig();
      expect(config.enabled, isFalse);
      expect(config.intervalMinutes, 15);
    });

    test('encode/decode round-trips', () {
      const config = NasneHealthConfig(
        enabled: true,
        intervalMinutes: 30,
        sound: NasneHealthSound.alarm,
      );
      final decoded = NasneHealthConfig.decode(config.encode());
      expect(decoded.enabled, isTrue);
      expect(decoded.intervalMinutes, 30);
      expect(decoded.sound, NasneHealthSound.alarm);
    });

    test('corrupt values read as off', () {
      expect(NasneHealthConfig.decode('not json').enabled, isFalse);
      expect(NasneHealthConfig.decode(null).enabled, isFalse);
      expect(
        NasneHealthConfig.decode('{"enabled":true,"intervalMinutes":1}')
            .intervalMinutes,
        15,
      );
    });
  });

  group('decideNasneHealth', () {
    final now = DateTime(2026, 12, 6, 12);

    test('one failure is not an outage yet', () {
      final d = decideNasneHealth(
        previous: NasneHealthState.online,
        previousFailures: 0,
        reachable: false,
        now: now,
      );
      expect(d.state, NasneHealthState.online);
      expect(d.notifyAbnormal, isFalse);
    });

    test('two failures notify abnormal once', () {
      final d = decideNasneHealth(
        previous: NasneHealthState.online,
        previousFailures: 1,
        reachable: false,
        now: now,
      );
      expect(d.state, NasneHealthState.offline);
      expect(d.notifyAbnormal, isTrue);
      final again = decideNasneHealth(
        previous: NasneHealthState.offline,
        previousFailures: 2,
        reachable: false,
        now: now,
        lastAbnormalNotifiedAt: now,
      );
      expect(again.notifyAbnormal, isFalse);
    });

    test('recovery notifies, subject to cooldown', () {
      final d = decideNasneHealth(
        previous: NasneHealthState.offline,
        previousFailures: 3,
        reachable: true,
        now: now,
      );
      expect(d.state, NasneHealthState.online);
      expect(d.notifyRecovery, isTrue);
      final cooled = decideNasneHealth(
        previous: NasneHealthState.offline,
        previousFailures: 3,
        reachable: true,
        now: now,
        lastRecoveryNotifiedAt: now.subtract(const Duration(minutes: 5)),
      );
      expect(cooled.notifyRecovery, isFalse);
    });

    test('a healthy check from unknown is silent', () {
      final d = decideNasneHealth(
        previous: NasneHealthState.unknown,
        previousFailures: 0,
        reachable: true,
        now: now,
      );
      expect(d.state, NasneHealthState.online);
      expect(d.notifyAbnormal, isFalse);
      expect(d.notifyRecovery, isFalse);
    });
  });
  // The Android health notices are Kotlin-side and
  // there is no Kotlin unit-test harness, so the badge
  // fix (plan 214) is guarded by reading the native
  // sources: a leftover notice is what kept the
  // launcher badge up after a manual launch.
  group('Android health notification clearing (plan 214)', () {
    final health = File(
      'android/app/src/main/kotlin/com/markun/tmhb/DiagnosticsHealth.kt',
    ).readAsStringSync();
    final activity = File(
      'android/app/src/main/kotlin/com/markun/tmhb/MainActivity.kt',
    ).readAsStringSync();

    test('notification ids are named constants', () {
      expect(health, contains('NOTIFICATION_ID_ABNORMAL = 4201'));
      expect(health, contains('NOTIFICATION_ID_RECOVERY = 4202'));
      expect(health, isNot(contains('4201 else 4202')));
    });

    test('cancelNotifications clears both notices', () {
      expect(health, contains('fun cancelNotifications(context: Context)'));
      expect(
        health,
        contains('cancelNotification(context, NOTIFICATION_ID_ABNORMAL)'),
      );
      expect(
        health,
        contains('cancelNotification(context, NOTIFICATION_ID_RECOVERY)'),
      );
    });

    test('opening the app clears the notices (badge)', () {
      expect(activity, contains('override fun onResume()'));
      expect(activity, contains('DiagnosticsHealth.cancelNotifications(this)'));
    });

    test('disabling monitoring clears leftover notices', () {
      final sync = health.substring(
        health.indexOf('fun syncConfig'),
        health.indexOf('private fun pendingIntent'),
      );
      expect(sync, contains('if (!enabled)'));
      expect(sync, contains('cancelNotifications(context)'));
    });

    test('a transition clears the opposite notice first', () {
      final check = health.substring(
        health.indexOf('fun runCheck'),
        health.indexOf('private fun probe'),
      );
      // Recovery path clears the abnormal notice, the
      // abnormal path clears the recovery notice, and
      // a reachable check with no notice still clears
      // the stale abnormal one.
      expect(
        'cancelNotification(context, NOTIFICATION_ID_ABNORMAL)'
            .allMatches(check)
            .length,
        greaterThanOrEqualTo(2),
      );
      expect(
        'cancelNotification(context, NOTIFICATION_ID_RECOVERY)'
            .allMatches(check)
            .length,
        greaterThanOrEqualTo(2),
      );
    });
  });

  testWidgets('antenna Pro mode shows diagnosis in landscape', (tester) async {
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const reg = RegisteredNasne(
      host: '192.0.2.10',
      udn: 'uuid:test',
      friendlyName: 'nasne',
      macAddr: '00:11:22:33:44:55',
    );
    final bundle = DeviceServices(
      deviceInfo: _FakeDeviceInfo(),
      settings: _Unused(),
      schedules: _FakeSchedules(),
      titles: _Unused(),
      metadata: _Unused(),
      live: _Unused(),
      playback: _Unused(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [deviceServicesProvider.overrideWith((ref, r) => bundle)],
        child: const MaterialApp(home: AntennaMonitorScreen(reg: reg)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('ビープ音 OFF'), findsOneWidget);
    await tester.tap(find.text('Pro'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('まだ判定できません'), findsOneWidget);
    expect(find.text('統計をリセット'), findsOneWidget);
    // Before measurement starts the level bar rests empty;
    // it must not animate as if a reading were loading.
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0);
  });

  testWidgets('health monitoring setting is off by default', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ListView(children: const [NasneHealthSetting()]),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('nasne 定期ヘルス監視'), findsOneWidget);
    expect(find.textContaining('オフ'), findsOneWidget);
    final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(tile.value, isFalse);
  });
}

class _FakeDeviceInfo implements DeviceInfoService {
  @override
  Future<List<Channel>> listChannels(int broadcastingType) async => const [
    Channel(
      broadcastingType: 2,
      networkId: 1,
      transportStreamId: 1,
      serviceId: 100,
      serviceType: 1,
      channelNumber: 27,
      serviceName: 'テスト放送',
      freqChannelNo: '27',
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSchedules implements ScheduleService {
  @override
  Future<List<RecordSchedule>> listSchedules({
    int startingIndex = 0,
    int requestedCount = 50,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Unused
    implements
        SettingsService,
        TitleCatalogService,
        MetadataService,
        LiveCatalogService,
        PlaybackEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
