/// One antenna measurement session, with the discipline
/// the channelPhysicalInfo endpoints demand (adopted
/// from nullpon19's fork): Start opens the session on one
/// physical channel, the first sample is read only after
/// the reading settles, and Stop closes the session on
/// every exit path — a session left open holds the tuner.
///
/// Start, Get, and Stop are all addressed by the same
/// physical channel. Get or Stop without that address is
/// rejected with HTTP 400 (measured on CECH-ZNR2J
/// firmware 2.60), so the session keeps the channel it
/// opened and passes it to every call.
///
/// Both the monitor screen and the live-start diagnosis
/// measure through this class, so the discipline lives in
/// exactly one place.
library;

import 'dart:async';

import '../core/core.dart';

class AntennaMeasurementSession {
  AntennaMeasurementSession(this._info, {this._diag = const DiagLog.none()});

  final DeviceInfoService _info;
  final DiagLog _diag;
  Channel? _channel;
  int _sampleCount = 0;
  int _failureCount = 0;

  /// Whether a session is currently open.
  bool get isOpen => _channel != null;

  /// Samples successfully read in this session.
  int get sampleCount => _sampleCount;

  /// Sample reads that failed in this session.
  int get failureCount => _failureCount;

  String _label(Channel channel) =>
      'type=${channel.broadcastingType} '
      'physical=${formatPhysicalChannelLabel(channel)}';

  /// Opens the session on [channel]'s physical channel.
  Future<void> start(Channel channel) async {
    _diag(DiagCategory.antenna, 'antenna measurement start: ${_label(channel)}');
    try {
      await _info.startPhysicalInfo(channel);
    } catch (e) {
      _diag(
        DiagCategory.antenna,
        'antenna measurement start failed: ${_label(channel)} error=$e',
      );
      rethrow;
    }
    _channel = channel;
    _sampleCount = 0;
    _failureCount = 0;
    _diag(DiagCategory.antenna, 'antenna measurement started: ${_label(channel)}');
  }

  /// Reads the current sample of the open session.
  Future<AntennaSignalSample> sample() async {
    final channel = _channel;
    if (channel == null) {
      throw StateError('antenna measurement session is not open');
    }
    try {
      final sample = await _info.getPhysicalInfo(channel);
      if (sample.antennaLevel == null) {
        _failureCount++;
        _diag(
          DiagCategory.antenna,
          'antenna measurement get returned no level: '
          '${_label(channel)} failures=$_failureCount '
          'ber=${sample.ber} strength=${sample.strength}',
        );
      } else {
        _sampleCount++;
        _diag(
          DiagCategory.antenna,
          'antenna measurement get: ${_label(channel)} '
          'samples=$_sampleCount level=${sample.antennaLevel} '
          'ber=${sample.ber} strength=${sample.strength}',
        );
      }
      return sample;
    } catch (e) {
      _failureCount++;
      _diag(
        DiagCategory.antenna,
        'antenna measurement get failed: ${_label(channel)} '
        'failures=$_failureCount error=$e',
      );
      rethrow;
    }
  }

  /// Closes the session. A failed close is not retried
  /// and not surfaced: the session is a measurement, not
  /// data, and the unit reclaims it when the next session
  /// starts or the tuner is next used. Safe to call when
  /// no session is open, and more than once.
  Future<void> stop() async {
    final channel = _channel;
    if (channel == null) return;
    _channel = null;
    try {
      await _info.stopPhysicalInfo(channel);
      _diag(
        DiagCategory.antenna,
        'antenna measurement stop: ${_label(channel)} '
        'samples=$_sampleCount failures=$_failureCount',
      );
    } catch (e) {
      _diag(
        DiagCategory.antenna,
        'antenna measurement stop failed: ${_label(channel)} '
        'samples=$_sampleCount failures=$_failureCount error=$e',
      );
      // Best effort by design (see above).
    }
  }

  /// Measures [channel]: opens a session, waits for the
  /// reading to settle, takes [samples] samples about a
  /// second apart, and closes the session whatever
  /// happens. A sample that fails to read is skipped, not
  /// fatal — the run's remaining samples still speak.
  /// [onProgress] reports how many samples are in, for a
  /// progress display.
  Future<List<AntennaSignalSample>> measure(
    Channel channel, {
    int samples = 6,
    Duration settle = const Duration(milliseconds: 900),
    Duration interval = const Duration(seconds: 1),
    void Function(int done)? onProgress,
  }) async {
    final out = <AntennaSignalSample>[];
    try {
      await start(channel);
      await Future<void>.delayed(settle);
      for (var i = 0; i < samples; i++) {
        if (i > 0) await Future<void>.delayed(interval);
        try {
          final sample = await this.sample();
          if (sample.antennaLevel != null) out.add(sample);
        } catch (_) {
          // One unread sample does not end the run.
        }
        onProgress?.call(out.length);
      }
    } finally {
      await stop();
    }
    _diag(
      DiagCategory.antenna,
      'antenna measurement result: ${_label(channel)} '
      'samples=${out.length} failures=$_failureCount',
    );
    return out;
  }
}
