/// The antenna signal level screen (adopted from
/// nullpon19's fork; Pro mode, beep, and the landscape
/// layout from mod.16): pick a band and a physical
/// channel, and the unit's antenna level and BER read out
/// live, with a scrolling graph of the last minute.
///
/// Pro mode adds run statistics (peak hold, mean/median,
/// spread, BER range), a two-axis level/BER diagnosis,
/// and timer/statistics controls. The continuous beep
/// (off by default) sounds a pitch that rises with the
/// level for aiming by ear; it stops on screen exit,
/// measurement stop, app backgrounding, a recording
/// starting, and after two minutes without being
/// re-enabled, so it can never be left sounding.
///
/// The measurement runs through AntennaMeasurementSession
/// (antenna_session.dart): Start opens a session that
/// holds the tuner, so leaving the screen, switching the
/// band or the channel, a recording starting, and the
/// five-minute limit all close it. While a session is
/// open the tuner is busy — the screen says so, because
/// viewing and recording can contend with the measurement.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/diagnostics_platform.dart';
import '../app/health_monitor.dart';
import '../app/providers.dart';
import '../core/core.dart';
import 'antenna_session.dart';
import 'error_messages.dart';

/// How long one measurement may run before it stops
/// itself: the session holds the tuner, and an open-ended
/// measurement would block viewing and recording.
const antennaMonitorAutoStop = Duration(minutes: 5);

/// Samples kept for the graph: about a minute at the
/// one-second polling interval.
const antennaMonitorHistorySize = 60;

/// How long the beep may sound continuously before it
/// switches itself off (the forgotten-beep guard). The
/// viewer can switch it back on.
const antennaBeepAutoOff = Duration(minutes: 2);

/// Consecutive unread samples before the screen gives up
/// and says so, instead of spinning forever. At the
/// one-second polling interval this is about five
/// seconds without a reading.
const antennaMonitorMaxConsecutiveFailures = 5;

class AntennaMonitorScreen extends ConsumerStatefulWidget {
  const AntennaMonitorScreen({super.key, required this.reg});

  final RegisteredNasne reg;

  @override
  ConsumerState<AntennaMonitorScreen> createState() =>
      _AntennaMonitorScreenState();
}

class _AntennaMonitorScreenState extends ConsumerState<AntennaMonitorScreen>
    with WidgetsBindingObserver {
  int _band = 2;
  List<Channel>? _channels;
  String? _loadError;
  Channel? _selected;
  AntennaMeasurementSession? _session;
  Timer? _timer;
  Timer? _beepTimer;
  bool _measuring = false;
  bool _sampling = false;
  bool _proMode = false;
  bool _beepEnabled = false;
  int _elapsedSeconds = 0;
  int _consecutiveFailures = 0;
  AntennaSignalSample? _latest;
  String? _notice;
  final List<AntennaSignalSample> _history = [];

  /// Every sample of the current run (capped at the
  /// auto-stop length), for the Pro statistics.
  final List<AntennaSignalSample> _runSamples = [];

  /// Cached in initState: dispose must silence the beep
  /// without touching ref (unsafe once unmounting).
  late final DiagnosticsPlatform _platform;

  DeviceInfoService get _info =>
      ref.read(deviceServicesProvider(widget.reg)).deviceInfo;

  @override
  void initState() {
    super.initState();
    _platform = ref.read(diagnosticsPlatformProvider);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadBand(_band));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _beepTimer?.cancel();
    unawaited(_platform.beepStop());
    final session = _session;
    _session = null;
    if (session != null) unawaited(session.stop());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The beep never sounds from the background. A full
    // pause also ends the measurement: the session holds
    // the tuner, and nobody is watching the reading.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      unawaited(_setBeep(false));
    }
    if (state == AppLifecycleState.paused) {
      unawaited(_stopMeasurement());
    }
  }

  Future<void> _loadBand(int band) async {
    await _stopMeasurement();
    if (!mounted) return;
    setState(() {
      _band = band;
      _channels = null;
      _loadError = null;
      _selected = null;
      _latest = null;
      _history.clear();
      _runSamples.clear();
    });
    try {
      final channels = groupPhysicalAntennaChannels(
        await _info.listChannels(band),
      );
      if (!mounted) return;
      setState(() {
        _channels = channels;
        _selected = channels.isEmpty ? null : channels.first;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = userMessageForError(e));
    }
  }

  /// Whether a recording is running or starts within a
  /// minute. A failed check reads as "unknown" (null):
  /// the measurement was already possible without this
  /// guard, so a schedule fetch failure does not invent
  /// a recording — it just skips this round.
  Future<bool?> _recordingImminent() async {
    try {
      final schedules = await ref
          .read(deviceServicesProvider(widget.reg))
          .schedules
          .listSchedules(requestedCount: 100);
      final now = DateTime.now();
      for (final schedule in schedules) {
        if (!schedule.start.isAfter(now) && schedule.end.isAfter(now)) {
          return true;
        }
        if (schedule.start.isAfter(now) &&
            schedule.start.difference(now) <= const Duration(minutes: 1)) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return null;
    }
  }

  Future<void> _startMeasurement() async {
    final channel = _selected;
    if (channel == null || _measuring) return;
    if (await _recordingImminent() == true) {
      if (!mounted) return;
      setState(() => _notice = '録画中または録画開始直前のため、測定を開始しませんでした。');
      return;
    }
    if (!mounted) return;
    final session = AntennaMeasurementSession(
      _info,
      diag: ref.read(diagLogProvider),
    );
    setState(() {
      _measuring = true;
      _history.clear();
      _runSamples.clear();
      _latest = null;
      _notice = null;
      _elapsedSeconds = 0;
      _consecutiveFailures = 0;
    });
    try {
      await session.start(channel);
    } catch (e) {
      if (!mounted) return;
      setState(() => _measuring = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(userMessageForError(e))));
      return;
    }
    _session = session;
    // The reading settles before the first sample means
    // anything (the session discipline in
    // antenna_session.dart); then one sample a second.
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted || _session != session) return;
    await _takeSample();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _elapsedSeconds++;
      if (_elapsedSeconds >= antennaMonitorAutoStop.inSeconds) {
        unawaited(_stopMeasurement());
        return;
      }
      // A recording starting mid-measurement takes the
      // tuner back: stop (and silence the beep) instead
      // of contending with it.
      if (_elapsedSeconds % 15 == 0) {
        unawaited(() async {
          if (await _recordingImminent() == true && mounted && _measuring) {
            setState(() => _notice = '録画が始まるため、測定を停止しました。');
            await _stopMeasurement();
          }
        }());
      }
      unawaited(_takeSample());
    });
  }

  Future<void> _takeSample() async {
    final session = _session;
    if (session == null || _sampling) return;
    _sampling = true;
    try {
      final sample = await session.sample();
      if (!mounted || _session != session) return;
      if (sample.antennaLevel == null) {
        await _noteSampleFailure(session, '受信レベルを取得できませんでした。測定を停止しました。');
        return;
      }
      _consecutiveFailures = 0;
      setState(() {
        _latest = sample;
        _history.add(sample);
        if (_history.length > antennaMonitorHistorySize) {
          _history.removeAt(0);
        }
        _runSamples.add(sample);
        if (_runSamples.length > antennaMonitorAutoStop.inSeconds) {
          _runSamples.removeAt(0);
        }
      });
      unawaited(_retuneBeep(sample));
    } catch (e) {
      if (!mounted || _session != session) return;
      await _noteSampleFailure(
        session,
        '受信レベルを取得できませんでした (${userMessageForError(e)})。'
        '測定を停止しました。',
      );
    } finally {
      _sampling = false;
    }
  }

  /// Counts one unread sample. A single failure is
  /// retried on the next tick; a run of them stops the
  /// measurement with [message] on screen, so the bar
  /// never spins without a reading or an explanation.
  Future<void> _noteSampleFailure(
    AntennaMeasurementSession session,
    String message,
  ) async {
    _consecutiveFailures++;
    if (_consecutiveFailures < antennaMonitorMaxConsecutiveFailures) return;
    if (!mounted || _session != session) return;
    setState(() => _notice = message);
    await _stopMeasurement();
  }

  Future<void> _retuneBeep(AntennaSignalSample sample) async {
    if (!_beepEnabled || !_measuring) return;
    final frequency = antennaBeepFrequencyHz(
      sample.antennaLevel,
      antennaLevelMaxScale(_band),
    );
    if (frequency == null) {
      await _platform.beepStop();
    } else {
      await _platform.beepStart(frequency);
    }
  }

  Future<void> _setBeep(bool enabled) async {
    _beepTimer?.cancel();
    _beepTimer = null;
    if (mounted && _beepEnabled != enabled) {
      setState(() => _beepEnabled = enabled);
    } else {
      _beepEnabled = enabled;
    }
    if (!enabled) {
      await _platform.beepStop();
      return;
    }
    _beepTimer = Timer(antennaBeepAutoOff, () => unawaited(_setBeep(false)));
    final latest = _latest;
    if (latest != null) await _retuneBeep(latest);
  }

  /// Stops the measurement, silences the beep, and closes
  /// the session. Serialized by [_session]: a second call
  /// while one is in flight finds nothing to do.
  Future<void> _stopMeasurement() async {
    _timer?.cancel();
    _timer = null;
    await _setBeep(false);
    final session = _session;
    _session = null;
    if (mounted && _measuring) setState(() => _measuring = false);
    if (session != null) await session.stop();
  }

  @override
  Widget build(BuildContext context) {
    final maxScale = antennaLevelMaxScale(_band);
    final level = _latest?.antennaLevel;
    final stats = antennaRunStats(_runSamples);
    final diagnosis = diagnoseAntennaRun(_runSamples, maxScale);
    final beepSupported = ref.watch(diagnosticsPlatformProvider).beepSupported;

    final controls = <Widget>[
      SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 2, label: Text('地デジ')),
          ButtonSegment(value: 3, label: Text('BS')),
          ButtonSegment(value: 4, label: Text('CS')),
        ],
        selected: {_band},
        onSelectionChanged: (selection) =>
            unawaited(_loadBand(selection.first)),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('標準')),
              ButtonSegment(value: true, label: Text('Pro')),
            ],
            selected: {_proMode},
            onSelectionChanged: (selection) =>
                setState(() => _proMode = selection.first),
          ),
          const SizedBox(width: 12),
          FilterChip(
            label: Text(_beepEnabled ? 'ビープ音 ON' : 'ビープ音 OFF'),
            selected: _beepEnabled,
            onSelected: beepSupported
                ? (value) => unawaited(_setBeep(value))
                : null,
          ),
        ],
      ),
      if (!beepSupported)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('この環境ではビープ音に対応していません。'),
        ),
      const SizedBox(height: 16),
      if (_loadError != null)
        Text(_loadError!)
      else if (_channels == null)
        const Center(child: CircularProgressIndicator())
      else if (_channels!.isEmpty)
        const Text('測定できるチャンネルがありません')
      else ...[
        DropdownButton<Channel>(
          value: _selected,
          isExpanded: true,
          items: [
            for (final channel in _channels!)
              DropdownMenuItem(
                value: channel,
                child: Text(
                  '${formatPhysicalChannelLabel(channel)} '
                  '${channel.serviceName}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: _measuring
              ? null
              : (channel) => setState(() {
                  _selected = channel;
                  _latest = null;
                  _history.clear();
                  _runSamples.clear();
                }),
        ),
        const SizedBox(height: 24),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              level == null ? '—' : '$level',
              style: Theme.of(context).textTheme.displayMedium,
            ),
            const SizedBox(width: 8),
            Text('/ $maxScale'),
            if (_proMode && stats.levelMax != null) ...[
              const SizedBox(width: 16),
              Text('ピーク ${stats.levelMax}'),
            ],
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          // Before the first reading of a running
          // measurement the bar is indeterminate; before
          // measurement starts (and after it stops without
          // a reading) it rests empty instead of moving.
          value: level != null
              ? (level / maxScale).clamp(0, 1)
              : _measuring
              ? null
              : 0,
          minHeight: 12,
        ),
        const SizedBox(height: 8),
        Text('BER: ${formatBerEngineering(_latest?.ber)}'),
        if (_latest?.strength != null) Text('強度: ${_latest!.strength}'),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _selected == null
              ? null
              : _measuring
              ? () => unawaited(_stopMeasurement())
              : () => unawaited(_startMeasurement()),
          child: Text(_measuring ? '測定を停止' : '測定を開始'),
        ),
        if (_notice != null) ...[const SizedBox(height: 12), Text(_notice!)],
      ],
      const SizedBox(height: 16),
      const Text(
        '測定中はチューナーを使うため、視聴や録画と競合する場合があります。'
        '測定は5分で自動的に停止し、録画が始まる場合も停止します。'
        'ビープ音は既定でオフで、2分で自動的に止まります。',
      ),
    ];

    final detail = <Widget>[
      SizedBox(
        height: 140,
        child: CustomPaint(
          painter: _AntennaGraphPainter(
            levels: [for (final sample in _history) sample.antennaLevel],
            maxScale: maxScale,
            peakLevel: _proMode ? stats.levelMax : null,
            lineColor: Theme.of(context).colorScheme.primary,
            gridColor: Theme.of(context).dividerColor,
          ),
          child: const SizedBox.expand(),
        ),
      ),
      if (_proMode) ...[
        const SizedBox(height: 16),
        Text(
          diagnosis.headline,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(diagnosis.detail),
        const SizedBox(height: 12),
        _statRow('サンプル数', '${stats.sampleCount}'),
        _statRow(
          'レベル 最小 / 最大 (ピーク)',
          stats.levelMin == null
              ? '—'
              : '${stats.levelMin} / ${stats.levelMax}',
        ),
        _statRow(
          'レベル 平均 / 中央値',
          stats.levelMean == null
              ? '—'
              : '${stats.levelMean!.toStringAsFixed(1)} / '
                    '${stats.levelMedian!.toStringAsFixed(1)}',
        ),
        _statRow(
          'レベル 変動 (標準偏差 / 幅)',
          stats.levelStdDev == null
              ? '—'
              : '${stats.levelStdDev!.toStringAsFixed(1)} / ${stats.levelRange}',
        ),
        _statRow(
          'BER 最良 / 最悪',
          '${formatBerEngineering(stats.berMin)} / '
              '${formatBerEngineering(stats.berMax)}',
        ),
        if (stats.strengthMin != null)
          _statRow('強度 最小 / 最大', '${stats.strengthMin} / ${stats.strengthMax}'),
        _statRow(
          '経過 / 自動停止まで',
          _measuring
              ? '$_elapsedSeconds秒 / '
                    '${antennaMonitorAutoStop.inSeconds - _elapsedSeconds}秒'
              : '—',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: _measuring
                  ? () => setState(() => _elapsedSeconds = 0)
                  : null,
              child: const Text('自動停止を延長'),
            ),
            OutlinedButton(
              onPressed: _runSamples.isEmpty
                  ? null
                  : () => setState(() {
                      _runSamples.clear();
                      _history.clear();
                    }),
              child: const Text('統計をリセット'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text('Pro 表示の数値は nasne の報告値とその統計です。推定の電波単位は表示しません。'),
      ],
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('アンテナ受信レベル')),
      body: LayoutBuilder(
        builder: (context, constraints) {
          // Landscape / wide screens (TV, desktop, tablet)
          // get controls and diagnostics side by side so
          // the graph and Pro statistics stay visible
          // without scrolling.
          if (constraints.maxWidth >= 720) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: controls,
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: detail,
                  ),
                ),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [...controls, const SizedBox(height: 16), ...detail],
          );
        },
      ),
    );
  }

  Widget _statRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );
}

/// The scrolling level graph: the last
/// [antennaMonitorHistorySize] samples as a polyline
/// against the band's scale, newest at the right edge,
/// with the Pro peak-hold line when given. Samples
/// without a level break the line instead of inventing a
/// value.
class _AntennaGraphPainter extends CustomPainter {
  const _AntennaGraphPainter({
    required this.levels,
    required this.maxScale,
    required this.peakLevel,
    required this.lineColor,
    required this.gridColor,
  });

  final List<int?> levels;
  final int maxScale;
  final int? peakLevel;
  final Color lineColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final fraction in [0.25, 0.5, 0.75, 1.0]) {
      final y = size.height * (1 - fraction);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final peak = peakLevel;
    if (peak != null && maxScale > 0) {
      final y = size.height * (1 - (peak / maxScale).clamp(0, 1));
      final peakPaint = Paint()
        ..color = lineColor.withValues(alpha: 0.45)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), peakPaint);
    }
    if (levels.length < 2) return;
    final stepX = size.width / (antennaMonitorHistorySize - 1);
    final startX = size.width - stepX * (levels.length - 1);
    final line = Paint()
      ..color = lineColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final path = Path();
    var penDown = false;
    for (var i = 0; i < levels.length; i++) {
      final level = levels[i];
      if (level == null) {
        penDown = false;
        continue;
      }
      final x = startX + stepX * i;
      final y = size.height * (1 - (level / maxScale).clamp(0, 1));
      if (!penDown) {
        path.moveTo(x, y);
        penDown = true;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(_AntennaGraphPainter oldDelegate) =>
      oldDelegate.levels != levels ||
      oldDelegate.maxScale != maxScale ||
      oldDelegate.peakLevel != peakLevel;
}
