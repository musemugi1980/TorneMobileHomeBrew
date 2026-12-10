import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';

/// The unified device selection with the third kind
/// (docs/generic-dtcp-live-design.md section 3): a generic
/// DTCP-IP device resolves on its own, is picked when its kind
/// is selected, and is the last fallback otherwise.
void main() {
  const nasne = RegisteredNasne(
    host: '192.0.2.10',
    udn: 'uuid:nasne-1',
    friendlyName: 'nasne A',
    macAddr: '00:11:22:33:44:55',
  );
  const generic = RegisteredGenericDtcp(
    host: '192.0.2.30',
    udn: 'uuid:xa401-1',
    friendlyName: 'J:COM LINK XA401',
    modelName: 'XA401',
    manufacturer: 'KDDI',
    descriptionUrl: 'http://192.0.2.30/description.xml',
  );

  ProviderContainer container({
    List<RegisteredNasne> nasnes = const [],
    List<RegisteredGenericDtcp> generics = const [],
    InMemoryKeyValueStore? keyValues,
  }) {
    final c = ProviderContainer(
      overrides: [
        keyValueStoreProvider
            .overrideWithValue(keyValues ?? InMemoryKeyValueStore()),
        registrationStoreProvider
            .overrideWithValue(InMemoryRegistrationStore(nasnes)),
        genericDtcpRegistrationStoreProvider.overrideWithValue(
            InMemoryGenericDtcpRegistrationStore(generics)),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> settle(ProviderContainer c) async {
    await c.read(registrationsProvider.future);
    await c.read(pixelaRegistrationsProvider.future);
    await c.read(genericDtcpRegistrationsProvider.future);
    c.read(selectedDeviceProvider);
    await pumpEventQueue();
  }

  test('a generic device alone is the device', () async {
    final c = container(generics: [generic]);
    await settle(c);
    final device = c.read(selectedDeviceProvider);
    expect(device, isA<SelectedGenericDtcpDevice>());
    expect((device as SelectedGenericDtcpDevice).registration.host,
        generic.host);
  });

  test('selecting the generic kind picks it over a nasne', () async {
    final c = container(nasnes: [nasne], generics: [generic]);
    await settle(c);
    await c
        .read(selectedDeviceKindProvider.notifier)
        .select(SelectedDeviceKind.genericDtcp);
    final device = c.read(selectedDeviceProvider);
    expect(device, isA<SelectedGenericDtcpDevice>());
  });

  test('the generic kind persists across a restore', () async {
    final kv = InMemoryKeyValueStore();
    final c = container(nasnes: [nasne], generics: [generic], keyValues: kv);
    await settle(c);
    await c
        .read(selectedDeviceKindProvider.notifier)
        .select(SelectedDeviceKind.genericDtcp);
    expect(await kv.read('selected_device_kind'), 'genericDtcp');

    final restored =
        container(nasnes: [nasne], generics: [generic], keyValues: kv);
    await settle(restored);
    expect(restored.read(selectedDeviceKindProvider),
        SelectedDeviceKind.genericDtcp);
    expect(restored.read(selectedDeviceProvider),
        isA<SelectedGenericDtcpDevice>());
  });

  test('with the nasne kind selected, a generic device is the fallback',
      () async {
    final c = container(generics: [generic]);
    await settle(c);
    expect(c.read(selectedDeviceKindProvider), SelectedDeviceKind.nasne);
    expect(c.read(selectedDeviceProvider), isA<SelectedGenericDtcpDevice>());
  });
}
