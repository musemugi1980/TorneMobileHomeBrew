/// Tests for the antenna measurement session discipline
/// (antenna_session.dart): Start, Get, and Stop are all
/// addressed by the same physical channel, and the
/// session leaves a diagnostic trail.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/antenna_session.dart';

const _channel = Channel(
  broadcastingType: 2,
  networkId: 1,
  transportStreamId: 1,
  serviceId: 100,
  serviceType: 1,
  channelNumber: 31,
  serviceName: 'テスト放送',
  freqChannelNo: '40',
);

class _FakeInfo implements DeviceInfoService {
  final List<String> calls = [];
  int getCalls = 0;

  @override
  Future<void> startPhysicalInfo(Channel channel) async {
    calls.add('start:${channel.freqChannelNo}');
  }

  @override
  Future<AntennaSignalSample> getPhysicalInfo(Channel channel) async {
    calls.add('get:${channel.freqChannelNo}');
    getCalls++;
    if (getCalls == 2) throw StateError('HTTP 400');
    return const AntennaSignalSample(antennaLevel: 69, ber: 0, strength: -5014);
  }

  @override
  Future<void> stopPhysicalInfo(Channel channel) async {
    calls.add('stop:${channel.freqChannelNo}');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('session addresses Get and Stop by the opened channel', () async {
    final info = _FakeInfo();
    final lines = <String>[];
    final categories = <DiagCategory>[];
    final session = AntennaMeasurementSession(
      info,
      diag: DiagLog((category, message) {
        categories.add(category);
        lines.add(message);
      }, (_) => true),
    );

    final samples = await session.measure(
      _channel,
      samples: 3,
      settle: Duration.zero,
      interval: Duration.zero,
    );

    expect(samples, hasLength(2));
    expect(info.calls, [
      'start:40',
      'get:40',
      'get:40',
      'get:40',
      'stop:40',
    ]);
    expect(session.sampleCount, 2);
    expect(session.failureCount, 1);
    expect(lines.join('\n'), contains('antenna measurement start:'));
    expect(lines.join('\n'), contains('antenna measurement get:'));
    expect(lines.join('\n'), contains('antenna measurement get failed:'));
    expect(lines.join('\n'), contains('antenna measurement stop:'));
    expect(lines.join('\n'), contains('antenna measurement result:'));
    expect(lines.join('\n'), contains('samples=2 failures=1'));
    expect(categories.toSet(), {DiagCategory.antenna});
  });
}
