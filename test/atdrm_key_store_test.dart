/// Tests for the PIXELA credential (atDRM) key store validation
/// and the in-memory store. All values are synthetic dummies.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

final katKInt = Uint8List.fromList(
  List<int>.generate(16, (i) => i * 17 % 256),
);
final katKStore = Uint8List.fromList('0123456789abcdef'.codeUnits);

void main() {
  group('AtdrmKeys validation', () {
    test('accepts 16-byte keys with a printable K_STORE', () {
      final keys = AtdrmKeys(kInt: katKInt, kStore: katKStore);
      expect(keys.kInt, hasLength(16));
      expect(keys.kStore, hasLength(16));
    });

    test('rejects a short K_int', () {
      expect(
        () => AtdrmKeys(kInt: [1, 2, 3], kStore: katKStore),
        throwsA(isA<NasneError>()),
      );
    });

    test('rejects a short K_STORE', () {
      expect(
        () => AtdrmKeys(kInt: katKInt, kStore: [0x41]),
        throwsA(isA<NasneError>()),
      );
    });

    test('rejects a non-printable K_STORE', () {
      final bad = Uint8List.fromList(List<int>.filled(16, 0x01));
      expect(
        () => AtdrmKeys(kInt: katKInt, kStore: bad),
        throwsA(isA<NasneError>()),
      );
    });
  });

  group('InMemoryAtdrmKeyStore', () {
    test('save / load / delete round trip', () async {
      final store = InMemoryAtdrmKeyStore();
      expect(await store.hasKeys, isFalse);
      expect(await store.load(), isNull);

      await store.save(kInt: katKInt, kStore: katKStore);
      expect(await store.hasKeys, isTrue);
      final loaded = await store.load();
      expect(loaded!.kInt, katKInt);
      expect(loaded.kStore, katKStore);

      await store.delete();
      expect(await store.hasKeys, isFalse);
      expect(await store.load(), isNull);
    });

    test('save validates before storing', () async {
      final store = InMemoryAtdrmKeyStore();
      await expectLater(
        store.save(kInt: [1], kStore: katKStore),
        throwsA(isA<NasneError>()),
      );
      expect(await store.hasKeys, isFalse);
    });

    test('validates() mirrors save() without storing', () async {
      final store = InMemoryAtdrmKeyStore();
      expect(store.validates(kInt: katKInt, kStore: katKStore), isTrue);
      expect(store.validates(kInt: [1], kStore: katKStore), isFalse);
      expect(await store.hasKeys, isFalse);
    });
  });
}
