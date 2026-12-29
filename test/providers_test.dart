/// Composition-root swap proof (plan 12.9 step 5): the providers can
/// be overridden with mock implementations of the domain interfaces,
/// and consumers receive the mocks without any other change.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';

class _FakeDiscovery implements DiscoveryService {
  @override
  Future<List<NasneDevice>> discover({Duration? timeout}) async =>
      [NasneDevice.direct('192.0.2.99')];

  @override
  Future<NasneDevice> describe(Uri location) async =>
      NasneDevice.direct('192.0.2.99');
}

class _FakeRegistration implements RegistrationService {
  @override
  Future<RegisteredNasne> register(NasneDevice device) async =>
      const RegisteredNasne(
        host: '192.0.2.99',
        udn: 'uuid:fake',
        friendlyName: 'nasne',
        macAddr: '00:11:22:33:44:55',
      );

  @override
  Future<bool> verify(RegisteredNasne device) async => true;
}

void main() {
  test('interface providers swap to mocks via overrides', () async {
    final container = ProviderContainer(overrides: [
      discoveryServiceProvider.overrideWithValue(_FakeDiscovery()),
      registrationServiceProvider.overrideWithValue(_FakeRegistration()),
      registrationStoreProvider
          .overrideWithValue(InMemoryRegistrationStore()),
    ]);
    addTearDown(container.dispose);

    final discovery = container.read(discoveryServiceProvider);
    expect(discovery, isA<_FakeDiscovery>());
    final found = await discovery.discover();
    expect(found.single.host, '192.0.2.99');

    final registration = container.read(registrationServiceProvider);
    final reg = await registration.register(found.single);
    expect(reg.udn, 'uuid:fake');
    expect(await registration.verify(reg), isTrue);

    // The store provider is swappable the same way.
    final store = container.read(registrationStoreProvider);
    await store.save(reg);
    expect((await store.loadAll()).single.host, '192.0.2.99');
  });

  test('default graph assembles per-device services from a registration',
      () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const reg = RegisteredNasne(
      host: '192.0.2.1',
      udn: 'uuid:x',
      friendlyName: 'nasne',
      macAddr: '00:11:22:33:44:55',
    );
    final services = container.read(deviceServicesProvider(reg));
    expect(services.deviceInfo, isA<WebApiDeviceInfoService>());
    expect(services.schedules, isA<SoapScheduleService>());
    expect(services.titles, isA<SoapTitleCatalogService>());
    expect(services.metadata, isA<CompositeMetadataService>());
    expect(services.playback, isA<DtcpPlaybackEngine>());
    expect(services.playback.isSupported, isTrue);
  });

  test('antenna Start and Stop carry X-DTVToken through deviceInfo',
      () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode({'errorcode': 0, 'antennaLevel': 42}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    const reg = RegisteredNasne(
      host: '192.0.2.1',
      udn: 'uuid:x',
      friendlyName: 'nasne',
      macAddr: '00:11:22:33:44:55',
    );
    final services = assembleDeviceServices(reg, client: client);
    const channel = Channel(
      broadcastingType: 2,
      networkId: 1,
      transportStreamId: 2,
      serviceId: 3,
      serviceType: 1,
      channelNumber: 31,
      serviceName: 'test',
      freqChannelNo: '31',
    );

    await services.deviceInfo.startPhysicalInfo(channel);
    final sample = await services.deviceInfo.getPhysicalInfo(channel);
    await services.deviceInfo.stopPhysicalInfo(channel);

    expect(sample.antennaLevel, 42);
    expect(
      requests.map((request) => request.url.path),
      [
        '/status/channelPhysicalInfoGetStart',
        '/status/channelPhysicalInfoGet',
        '/status/channelPhysicalInfoGetStop',
      ],
    );
    expect(requests[0].method, 'POST');
    expect(requests[0].headers['X-DTVToken'], isNotEmpty);
    expect(requests[1].method, 'GET');
    expect(requests[1].headers.containsKey('X-DTVToken'), isFalse);
    // Get and Stop are keyed by the same physical channel
    // as Start; without it the unit answers HTTP 400.
    expect(requests[1].url.queryParameters, {
      'broadcastingType': '2',
      'freqChannelNo': '31',
    });
    expect(requests[2].method, 'POST');
    expect(requests[2].headers['X-DTVToken'], isNotEmpty);
    expect(Uri.splitQueryString(requests[2].body), {
      'broadcastingType': '2',
      'freqChannelNo': '31',
    });
  });
}
