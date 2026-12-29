/// nasne communication speed test (adopted from
/// nullpon19's fork, mod.16), reimplemented on this
/// project's terms:
///
/// - Manual runs only; nothing here starts on its own.
/// - The download phase streams the EPG binary transfer
///   (an existing, measured WebAPI path), never a DTCP-IP
///   playback stream, so the test cannot take a viewing
///   slot, move a resume point, or contend for the tuner.
/// - A run refuses to start while the unit is recording,
///   is about to record, or has DTCP-IP clients connected,
///   because even a tuner-free transfer shares the LAN
///   with playback and recording traffic.
/// - Every phase is cancellable; cancelling closes the
///   transfer instead of letting it run out.
library;

import 'dart:async';

/// Cooperative cancellation for one speed-test run.
class SpeedTestCancelToken {
  bool _cancelled = false;
  final Completer<void> _done = Completer<void>();

  bool get isCancelled => _cancelled;

  /// Completes when [cancel] is called; stream readers
  /// race their reads against this.
  Future<void> get whenCancelled => _done.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _done.complete();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const SpeedTestCancelled();
  }
}

class SpeedTestCancelled implements Exception {
  const SpeedTestCancelled();
  @override
  String toString() => 'SpeedTestCancelled';
}

/// Why a run may not start, in viewer terms. Null from
/// [speedTestBlockReason] means the run may start.
String? speedTestBlockReason({
  required bool recordingNow,
  required Duration? untilNextRecording,
  required int dtcpClientCount,
}) {
  if (recordingNow) {
    return '録画中のため実行できません。録画が終わってからお試しください。';
  }
  if (untilNextRecording != null &&
      untilNextRecording <= const Duration(minutes: 2)) {
    return 'まもなく録画が始まるため実行できません。録画が終わってからお試しください。';
  }
  if (dtcpClientCount > 0) {
    return '視聴中の端末があるため実行できません。視聴を終えてからお試しください。';
  }
  return null;
}

/// Round-trip summary over the probe samples.
class RttSummary {
  const RttSummary({
    required this.minMs,
    required this.avgMs,
    required this.maxMs,
    required this.jitterMs,
    required this.samples,
  });

  final double minMs;
  final double avgMs;
  final double maxMs;

  /// Mean absolute difference between consecutive probes.
  final double jitterMs;
  final int samples;
}

RttSummary? summarizeRtt(List<double> rttsMs) {
  if (rttsMs.isEmpty) return null;
  var min = rttsMs.first;
  var max = rttsMs.first;
  var sum = 0.0;
  var jitterSum = 0.0;
  for (var i = 0; i < rttsMs.length; i++) {
    final v = rttsMs[i];
    if (v < min) min = v;
    if (v > max) max = v;
    sum += v;
    if (i > 0) jitterSum += (v - rttsMs[i - 1]).abs();
  }
  return RttSummary(
    minMs: min,
    avgMs: sum / rttsMs.length,
    maxMs: max,
    jitterMs: rttsMs.length < 2 ? 0 : jitterSum / (rttsMs.length - 1),
    samples: rttsMs.length,
  );
}

/// What a measured throughput means for viewing. The
/// thresholds are guidance, not a guarantee: the EPG
/// transfer shares the path with playback but is not the
/// playback stream itself, and the screen says so.
enum SpeedTestVerdict { drAll, drTerrestrial, compressed, mobile, insufficient }

extension SpeedTestVerdictText on SpeedTestVerdict {
  String get title => switch (this) {
    SpeedTestVerdict.drAll => 'DR (最高画質) まで快適な速度です',
    SpeedTestVerdict.drTerrestrial => '地デジ DR / 圧縮画質が快適な速度です',
    SpeedTestVerdict.compressed => '3倍 / モバイル高画質に適した速度です',
    SpeedTestVerdict.mobile => 'モバイル画質での視聴をおすすめします',
    SpeedTestVerdict.insufficient => '帯域が不足している可能性があります',
  };

  String get detail => switch (this) {
    SpeedTestVerdict.drAll => '実効 25 Mbps 以上あります。無変換の DR でも安定して視聴できる見込みです。',
    SpeedTestVerdict.drTerrestrial =>
      '実効 15 Mbps 以上あります。地デジ DR や BS/CS の圧縮画質で安定視聴できる見込みです。',
    SpeedTestVerdict.compressed => '実効 6〜15 Mbps です。DR は回線の変動で途切れる場合があります。',
    SpeedTestVerdict.mobile => '実効 2〜6 Mbps です。モバイル画質 (低〜標準) が無難です。',
    SpeedTestVerdict.insufficient =>
      '実効 2 Mbps 未満です。Wi-Fi の電波や、VPN 経由の通信経路をご確認ください。',
  };
}

SpeedTestVerdict speedTestVerdict(double mbps) {
  if (mbps >= 25) return SpeedTestVerdict.drAll;
  if (mbps >= 15) return SpeedTestVerdict.drTerrestrial;
  if (mbps >= 6) return SpeedTestVerdict.compressed;
  if (mbps >= 2) return SpeedTestVerdict.mobile;
  return SpeedTestVerdict.insufficient;
}

/// One finished run.
class SpeedTestResult {
  const SpeedTestResult({
    required this.rtt,
    required this.mbps,
    required this.bytes,
    required this.downloadSeconds,
  });

  final RttSummary rtt;
  final double mbps;
  final int bytes;
  final double downloadSeconds;

  SpeedTestVerdict get verdict => speedTestVerdict(mbps);
}

/// Progress of a running test, for the screen.
enum SpeedTestPhase { probing, downloading }

/// Runs one test over injected transports so the logic is
/// testable without a unit: [probe] performs one small
/// request and returns its round-trip milliseconds;
/// [download] streams payload bytes (the EPG transfer in
/// production) and must stop promptly when the token is
/// cancelled — the runner also stops consuming at the
/// byte/time caps and cancels the subscription.
class NasneSpeedTester {
  NasneSpeedTester({
    required this.probe,
    required this.download,
    this.probeCount = 8,
    this.maxBytes = 16 * 1024 * 1024,
    this.maxDownloadDuration = const Duration(seconds: 8),
  });

  final Future<double> Function(SpeedTestCancelToken token) probe;
  final Stream<List<int>> Function(SpeedTestCancelToken token) download;
  final int probeCount;
  final int maxBytes;
  final Duration maxDownloadDuration;

  Future<SpeedTestResult> run(
    SpeedTestCancelToken token, {
    void Function(SpeedTestPhase phase, int bytes)? onProgress,
  }) async {
    onProgress?.call(SpeedTestPhase.probing, 0);
    final rtts = <double>[];
    for (var i = 0; i < probeCount; i++) {
      token.throwIfCancelled();
      rtts.add(await probe(token));
    }
    token.throwIfCancelled();
    final rtt = summarizeRtt(rtts);
    if (rtt == null) {
      throw StateError('no RTT samples');
    }
    onProgress?.call(SpeedTestPhase.downloading, 0);
    var bytes = 0;
    final stopwatch = Stopwatch();
    var started = false;
    await for (final chunk in download(token)) {
      token.throwIfCancelled();
      if (!started) {
        // Throughput is measured from the first payload
        // byte, so the unit's time-to-first-byte does not
        // dilute the transfer rate.
        started = true;
        stopwatch.start();
      }
      bytes += chunk.length;
      onProgress?.call(SpeedTestPhase.downloading, bytes);
      if (bytes >= maxBytes || stopwatch.elapsed >= maxDownloadDuration) {
        break;
      }
    }
    token.throwIfCancelled();
    stopwatch.stop();
    final seconds = stopwatch.elapsedMicroseconds / 1e6;
    if (bytes == 0 || seconds <= 0) {
      throw StateError('no payload transferred');
    }
    return SpeedTestResult(
      rtt: rtt,
      mbps: bytes * 8 / seconds / 1e6,
      bytes: bytes,
      downloadSeconds: seconds,
    );
  }
}
