/// Tests for the live-start failure diagnosis
/// (live_diagnostics.dart): stage 1 verdicts come from
/// the cheap reads, stage 2 measures the failed channel
/// and separates a poor signal from a healthy one, and
/// every inconclusive check falls through instead of
/// producing a verdict.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/live_diagnostics.dart';

const _liveChannel = LiveChannel(
  id: '0/video/LiveTuner/DTTB/ch?nid=1&tsid=1&svid=64',
  bandId: 'DTTB',
  networkId: 1,
  transportStreamId: 1,
  serviceId: 100,
  programTitle: '番組',
);

const _webChannel = Channel(
  broadcastingType: 2,
  networkId: 1,
  transportStreamId: 1,
  serviceId: 100,
  serviceType: 1,
  channelNumber: 27,
  serviceName: 'テスト放送',
  freqChannelNo: '27',
);

class _Unused {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('not used by this test');
}

/// A device info fake whose knobs each scenario sets:
/// every read defaults to healthy.
class _FakeInfo extends _Unused implements DeviceInfoService {
  bool liveStatusThrows = false;
  BcasInfo bcas = const BcasInfo(cardId: '0000');
  int dtcpClients = 0;
  List<Channel> channels = const [_webChannel];
  List<AntennaSignalSample> samples = const [];
  int stopCalls = 0;
  int _sampleIndex = 0;

  @override
  Future<LiveStatus> getLiveStatus() async {
    if (liveStatusThrows) throw StateError('unreachable');
    return const LiveStatus(sections: {}, raw: {});
  }

  @override
  Future<BcasInfo> getBcasInfo() async => bcas;

  @override
  Future<int> countDtcpClients() async => dtcpClients;

  @override
  Future<List<Channel>> listChannels(int broadcastingType) async =>
      broadcastingType == 2 ? channels : const [];

  @override
  Future<void> startPhysicalInfo(Channel channel) async {}

  @override
  Future<AntennaSignalSample> getPhysicalInfo(Channel channel) async =>
      samples[_sampleIndex++ % samples.length];

  @override
  Future<void> stopPhysicalInfo(Channel channel) async {
    stopCalls++;
  }
}

Future<LiveDiagnosis> _diagnose(_FakeInfo info, {LiveChannel? channel}) {
  return diagnoseLiveStartFailure(
    info: info,
    channel: channel ?? _liveChannel,
    sampleSettle: Duration.zero,
    sampleInterval: Duration.zero,
  );
}

void main() {
  test('an unanswered unit reads as unreachable', () async {
    final info = _FakeInfo()..liveStatusThrows = true;
    final diagnosis = await _diagnose(info);
    expect(diagnosis.cause, LiveDiagnosisCause.networkUnreachable);
  });

  test('a B-CAS card that does not read is a B-CAS verdict', () async {
    final info = _FakeInfo()..bcas = const BcasInfo();
    final diagnosis = await _diagnose(info);
    expect(diagnosis.cause, LiveDiagnosisCause.bcasError);
    expect(bcasReadingHasError(const BcasInfo(cardId: 'x')), isFalse);
    expect(
      bcasReadingHasError(const BcasInfo(cardId: 'x', status: 'error 5')),
      isTrue,
    );
  });

  test('another connected client reads as tuner contention', () async {
    final info = _FakeInfo()..dtcpClients = 1;
    final diagnosis = await _diagnose(info);
    expect(diagnosis.cause, LiveDiagnosisCause.tunerBusy);
  });

  test('a poor measured level reads as an antenna problem', () async {
    final info = _FakeInfo()
      ..samples = const [
        AntennaSignalSample(antennaLevel: 9),
        AntennaSignalSample(antennaLevel: 11),
        AntennaSignalSample(antennaLevel: 10),
      ];
    final diagnosis = await _diagnose(info);
    expect(diagnosis.cause, LiveDiagnosisCause.antennaSignalPoor);
    expect(diagnosis.suggestsAntennaScreen, isTrue);
    // The session was closed after the run.
    expect(info.stopCalls, 1);
  });

  test('a healthy measured level clears the antenna', () async {
    final info = _FakeInfo()
      ..samples = const [
        AntennaSignalSample(antennaLevel: 62),
        AntennaSignalSample(antennaLevel: 60),
        AntennaSignalSample(antennaLevel: 61),
      ];
    final diagnosis = await _diagnose(info);
    expect(diagnosis.cause, LiveDiagnosisCause.antennaSignalHealthy);
    expect(info.stopCalls, 1);
  });

  test('a channel with no identity cannot be measured', () async {
    final info = _FakeInfo();
    final diagnosis = await _diagnose(
      info,
      channel: const LiveChannel(id: 'x', bandId: 'DTTB', programTitle: '番組'),
    );
    expect(diagnosis.cause, LiveDiagnosisCause.unknown);
    expect(info.stopCalls, 0);
  });
}
