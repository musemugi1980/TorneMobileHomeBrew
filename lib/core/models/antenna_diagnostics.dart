/// Antenna Pro-mode diagnostics (adopted from nullpon19's
/// fork, mod.16): statistics and a two-axis reading over the
/// samples the existing antenna screen already collects.
///
/// Everything here is derived from the unit's own reported
/// level / BER / strength. No estimated RF unit (dBμV, dBm,
/// C/N) is invented: this project has not measured a
/// conversion for these readings, so Pro mode shows the
/// reported values and their spread, labelled as such.
library;

import 'dart:math' as math;

import 'antenna.dart';

/// Summary statistics over one measurement run.
class AntennaRunStats {
  const AntennaRunStats({
    required this.sampleCount,
    this.levelMin,
    this.levelMax,
    this.levelMean,
    this.levelMedian,
    this.levelStdDev,
    this.berMin,
    this.berMax,
    this.strengthMin,
    this.strengthMax,
  });

  final int sampleCount;
  final int? levelMin;

  /// Peak hold: the highest level seen in the run.
  final int? levelMax;
  final double? levelMean;
  final double? levelMedian;

  /// Population standard deviation of the level — the
  /// run's stability in level points.
  final double? levelStdDev;
  final double? berMin;
  final double? berMax;
  final int? strengthMin;
  final int? strengthMax;

  int? get levelRange =>
      levelMin == null || levelMax == null ? null : levelMax! - levelMin!;
}

AntennaRunStats antennaRunStats(List<AntennaSignalSample> samples) {
  final levels = [
    for (final s in samples)
      if (s.antennaLevel != null) s.antennaLevel!,
  ]..sort();
  final bers = [
    for (final s in samples)
      if (s.ber != null && s.ber!.isFinite) s.ber!,
  ]..sort();
  final strengths = [
    for (final s in samples)
      if (s.strength != null) s.strength!,
  ]..sort();
  double? mean;
  double? median;
  double? stdDev;
  if (levels.isNotEmpty) {
    mean = levels.reduce((a, b) => a + b) / levels.length;
    final mid = levels.length ~/ 2;
    median = levels.length.isOdd
        ? levels[mid].toDouble()
        : (levels[mid - 1] + levels[mid]) / 2;
    var squares = 0.0;
    for (final level in levels) {
      squares += (level - mean) * (level - mean);
    }
    stdDev = math.sqrt(squares / levels.length);
  }
  return AntennaRunStats(
    sampleCount: samples.length,
    levelMin: levels.isEmpty ? null : levels.first,
    levelMax: levels.isEmpty ? null : levels.last,
    levelMean: mean,
    levelMedian: median,
    levelStdDev: stdDev,
    berMin: bers.isEmpty ? null : bers.first,
    berMax: bers.isEmpty ? null : bers.last,
    strengthMin: strengths.isEmpty ? null : strengths.first,
    strengthMax: strengths.isEmpty ? null : strengths.last,
  );
}

/// Qualitative band of one axis of the diagnosis.
enum AntennaAxisBand { unknown, poor, caution, good }

/// The two-axis diagnosis: received level (power side) and
/// BER (quality side) judged separately, because the fix
/// differs — a low level points at the antenna / cabling /
/// amplifier, while a healthy level with a bad BER points
/// at interference or multipath rather than raw power.
class AntennaDiagnosis {
  const AntennaDiagnosis({
    required this.levelBand,
    required this.berBand,
    required this.headline,
    required this.detail,
  });

  final AntennaAxisBand levelBand;
  final AntennaAxisBand berBand;
  final String headline;
  final String detail;
}

/// Level band from the median level against the band scale:
/// under a quarter reads poor (the same line the live-start
/// diagnosis uses), under a half caution.
AntennaAxisBand antennaLevelBand(double? medianLevel, int maxScale) {
  if (medianLevel == null || maxScale <= 0) return AntennaAxisBand.unknown;
  if (medianLevel * 4 < maxScale) return AntennaAxisBand.poor;
  if (medianLevel * 2 < maxScale) return AntennaAxisBand.caution;
  return AntennaAxisBand.good;
}

/// BER band from the worst BER in the run. The thresholds
/// are the conventional digital-TV reading of the reported
/// (post-correction style) figure: at or below 1e-6 the
/// stream is effectively error-free, 1e-4 and above is
/// visibly breaking up. They judge the reported number
/// only; no unit conversion is implied.
AntennaAxisBand antennaBerBand(double? worstBer) {
  if (worstBer == null || !worstBer.isFinite) return AntennaAxisBand.unknown;
  if (worstBer <= 1e-6) return AntennaAxisBand.good;
  if (worstBer < 1e-4) return AntennaAxisBand.caution;
  return AntennaAxisBand.poor;
}

AntennaDiagnosis diagnoseAntennaRun(
  List<AntennaSignalSample> samples,
  int maxScale,
) {
  final stats = antennaRunStats(samples);
  final level = antennaLevelBand(stats.levelMedian, maxScale);
  final ber = antennaBerBand(stats.berMax);
  if (level == AntennaAxisBand.unknown && ber == AntennaAxisBand.unknown) {
    return AntennaDiagnosis(
      levelBand: level,
      berBand: ber,
      headline: 'まだ判定できません',
      detail: '測定を開始すると、受信レベルと BER の両面から状態を表示します。',
    );
  }
  if (level == AntennaAxisBand.poor) {
    return AntennaDiagnosis(
      levelBand: level,
      berBand: ber,
      headline: '受信レベルが低い状態です',
      detail:
          'アンテナの向き・接続・分配やブースターの有無など、'
          '電波の強さ側を確認してください。',
    );
  }
  if (ber == AntennaAxisBand.poor) {
    return AntennaDiagnosis(
      levelBand: level,
      berBand: ber,
      headline: 'レベルはありますが BER が悪い状態です',
      detail:
          '強さは届いていても誤りが多い状態です。干渉やマルチパス、'
          '接続部の劣化など、品質側の要因が考えられます。',
    );
  }
  if (level == AntennaAxisBand.caution || ber == AntennaAxisBand.caution) {
    return AntennaDiagnosis(
      levelBand: level,
      berBand: ber,
      headline: '受信はできていますが余裕は少なめです',
      detail: '天候や時間帯で変動すると、映像の乱れにつながる場合があります。',
    );
  }
  return AntennaDiagnosis(
    levelBand: level,
    berBand: ber,
    headline: '受信状態は良好です',
    detail: '受信レベルと BER のどちらも、安定して視聴できる範囲にあります。',
  );
}

/// Beep pitch for a level: a continuous tone whose pitch
/// rises with the level, so the antenna can be aimed by ear
/// without watching the screen. The mapping is exponential
/// (equal level steps sound like equal pitch steps) from
/// 440 Hz at zero to 1320 Hz at full scale. A missing level
/// has no pitch — the caller keeps the beep silent rather
/// than sounding a made-up value.
double? antennaBeepFrequencyHz(int? level, int maxScale) {
  if (level == null || maxScale <= 0) return null;
  final fraction = (level / maxScale).clamp(0.0, 1.0);
  return 440.0 * math.pow(3.0, fraction).toDouble();
}

/// BER in engineering notation (`1.20×10^-5`), the form
/// antenna work is usually read in. Zero and subnormal
/// values read as `0`.
String formatBerEngineering(double? ber) {
  if (ber == null || !ber.isFinite) return '—';
  if (ber <= 0) return '0';
  final exponent = (math.log(ber) / math.ln10).floor();
  final mantissa = ber / math.pow(10, exponent);
  return '${mantissa.toStringAsFixed(2)}×10^$exponent';
}
