import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';

/// The unified device selection (design section 8.2): the
/// selected kind's device, the other kind as the fallback,
/// and the kind's persistence.
void main() {
  const nasne = RegisteredNasne(
    host: '192.0.2.10',
    udn: 'uuid:nasne-1',
    friendlyName: 'nasne A',
    macAddr: '00:11:22:33:44:55',
  );
  const pixela = RegisteredPixela(
    host: '192.0.2.20',
    udn: 'uuid:pixela-1',
    friendlyName: 'PIXELA A',
    modelName: 'POE-BR310L-SB1',
  );

  ProviderContainer container({
    List<RegisteredNasne> nasnes = const [],
    List<RegisteredPixela> pixelas = const [],
    InMemoryKeyValueStore? keyValues,
  }) {
    final c = ProviderContainer(
      overrides: [
        keyValueStoreProvider
            .overrideWithValue(keyValues ?? InMemoryKeyValueStore()),
        registrationStoreProvider
            .overrideWithValue(InMemoryRegistrationStore(nasnes)),
        pixelaRegistrationStoreProvider
            .overrideWithValue(InMemoryPixelaRegistrationStore(pixelas)),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  /// Lets the async registration loads and the kind restore
  /// land before reading the resolved selection.
  Future<void> settle(ProviderContainer c) async {
    await c.read(registrationsProvider.future);
    await c.read(pixelaRegistrationsProvider.future);
    // Builds the selection chain so the kind's asynchronous
    // restore is pending, then lets it land.
    c.read(selectedDeviceProvider);
    await pumpEventQueue();
  }

  test('nothing registered resolves to no device', () async {
    final c = container();
    await settle(c);
    expect(c.read(selectedDeviceProvider), isNull);
  });

  test('a nasne alone is the device (the default kind)', () async {
    final c = container(nasnes: [nasne]);
    await settle(c);
    final device = c.read(selectedDeviceProvider);
    expect(device, isA<SelectedNasneDevice>());
    expect((device as SelectedNasneDevice).registration.host, nasne.host);
  });

  test('a PIXELA alone is the device despite the default kind',
      () async {
    final c = container(pixelas: [pixela]);
    await settle(c);
    final device = c.read(selectedDeviceProvider);
    expect(device, isA<SelectedPixelaDevice>());
    expect((device as SelectedPixelaDevice).registration.host, pixela.host);
  });

  test('the kind chooses between the two kinds', () async {
    final c = container(nasnes: [nasne], pixelas: [pixela]);
    await settle(c);
    expect(c.read(selectedDeviceProvider), isA<SelectedNasneDevice>());
    await c
        .read(selectedDeviceKindProvider.notifier)
        .select(SelectedDeviceKind.pixela);
    expect(c.read(selectedDeviceProvider), isA<SelectedPixelaDevice>());
    await c
        .read(selectedDeviceKindProvider.notifier)
        .select(SelectedDeviceKind.nasne);
    expect(c.read(selectedDeviceProvider), isA<SelectedNasneDevice>());
  });

  test('the kind persists across containers', () async {
    final keyValues = InMemoryKeyValueStore();
    final first = container(
      nasnes: [nasne],
      pixelas: [pixela],
      keyValues: keyValues,
    );
    await settle(first);
    await first
        .read(selectedDeviceKindProvider.notifier)
        .select(SelectedDeviceKind.pixela);
    expect(await keyValues.read('selected_device_kind'), 'pixela');

    final second = container(
      nasnes: [nasne],
      pixelas: [pixela],
      keyValues: keyValues,
    );
    await settle(second);
    expect(second.read(selectedDeviceKindProvider),
        SelectedDeviceKind.pixela);
    expect(second.read(selectedDeviceProvider), isA<SelectedPixelaDevice>());
  });
}
