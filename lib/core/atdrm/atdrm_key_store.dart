/// Storage for the user's PIXELA credentials (the atDRM key pair
/// K_int / K_STORE).
///
/// The pair is kept only in the OS vault (iOS Keychain / Android
/// Keystore) through flutter_secure_storage, exactly like the
/// DTCP-IP credential pair: it is never written to a plain file,
/// never logged, and never included in cloud backup. It is stored
/// independently of the DTCP-IP pair — importing or deleting one
/// never touches the other.
///
/// Unlike a DTLA pair, an atDRM pair cannot be verified locally:
/// the only validation possible here is shape — both keys are
/// 16 bytes and K_STORE's bytes are printable ASCII. Whether the
/// pair is genuine is decided by the first successful pairing
/// against a real tuner.
library;

import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../errors.dart';

/// A validated PIXELA credential pair. Construction throws a
/// [NasneError] of category validation when the shape is wrong;
/// the error names the problem only, never the values.
class AtdrmKeys {
  AtdrmKeys({required List<int> kInt, required List<int> kStore})
    : kInt = Uint8List.fromList(kInt),
      kStore = Uint8List.fromList(kStore) {
    if (this.kInt.length != 16) {
      throw NasneError.validation(
        'atdrm:store',
        'ATDRM_K_INT must be 16 bytes, got ${this.kInt.length}',
      );
    }
    if (this.kStore.length != 16) {
      throw NasneError.validation(
        'atdrm:store',
        'ATDRM_K_STORE must be 16 bytes, got ${this.kStore.length}',
      );
    }
    for (final b in this.kStore) {
      if (b < 0x20 || b > 0x7e) {
        throw NasneError.validation(
          'atdrm:store',
          'ATDRM_K_STORE must be printable ASCII bytes',
        );
      }
    }
  }

  /// K_int: the atDRM core key (16 bytes).
  final Uint8List kInt;

  /// K_STORE: the atDRM storage key (16 printable-ASCII bytes).
  final Uint8List kStore;
}

/// Vault access for the PIXELA credential pair. The production
/// implementation is [SecureAtdrmKeyStore]; tests use
/// [InMemoryAtdrmKeyStore].
abstract interface class AtdrmKeyStore {
  /// The stored pair, or null when nothing has been imported.
  /// Throws a validation error when stored bytes no longer pass
  /// the shape validation (corrupted vault contents).
  Future<AtdrmKeys?> load();

  /// Validates and stores the pair. An existing pair is removed
  /// first, so a failed import never leaves a half-written pair
  /// behind.
  Future<void> save({required List<int> kInt, required List<int> kStore});

  /// Whether the pair would pass the same validation [save]
  /// applies, without storing anything. The Downloads scan lists
  /// only files that can actually be imported, and routing its
  /// check through the store keeps the listing and the save from
  /// ever disagreeing.
  bool validates({required List<int> kInt, required List<int> kStore});

  /// Removes the pair from the vault.
  Future<void> delete();

  Future<bool> get hasKeys;
}

/// flutter_secure_storage-backed store, with the same vault
/// options as the DTCP-IP credential store (first-unlock,
/// this-device-only on iOS; legacy login keychain on macOS —
/// see SecureCredentialStore for why).
class SecureAtdrmKeyStore implements AtdrmKeyStore {
  SecureAtdrmKeyStore()
    : _storage = const FlutterSecureStorage(
        iOptions: IOSOptions(
          accessibility: KeychainAccessibility.first_unlock_this_device,
        ),
        mOptions: MacOsOptions(usesDataProtectionKeychain: false),
      );

  final FlutterSecureStorage _storage;

  static const String _kIntKey = 'atdrm_k_int';
  static const String _kStoreKey = 'atdrm_k_store';

  static String _encode(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _decode(String hex) {
    if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) {
      throw NasneError.validation(
        'atdrm:store',
        'stored credential data is corrupted',
      );
    }
    final bytes = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return bytes;
  }

  @override
  Future<AtdrmKeys?> load() async {
    final kIntHex = await _storage.read(key: _kIntKey);
    final kStoreHex = await _storage.read(key: _kStoreKey);
    if (kIntHex == null && kStoreHex == null) return null;
    if (kIntHex == null || kStoreHex == null) {
      throw NasneError.validation(
        'atdrm:store',
        'stored credential data is incomplete',
      );
    }
    return AtdrmKeys(kInt: _decode(kIntHex), kStore: _decode(kStoreHex));
  }

  @override
  Future<void> save({
    required List<int> kInt,
    required List<int> kStore,
  }) async {
    // Validation first: AtdrmKeys throws on any problem and
    // nothing is written in that case.
    AtdrmKeys(kInt: kInt, kStore: kStore);
    await delete();
    await _storage.write(key: _kIntKey, value: _encode(kInt));
    await _storage.write(key: _kStoreKey, value: _encode(kStore));
  }

  @override
  bool validates({required List<int> kInt, required List<int> kStore}) {
    try {
      AtdrmKeys(kInt: kInt, kStore: kStore);
      return true;
    } on NasneError {
      return false;
    }
  }

  @override
  Future<void> delete() async {
    // Delete each key only when it is actually stored, for the
    // same macOS keychain reason documented on
    // SecureCredentialStore.delete.
    if (await _storage.read(key: _kIntKey) != null) {
      await _storage.delete(key: _kIntKey);
    }
    if (await _storage.read(key: _kStoreKey) != null) {
      await _storage.delete(key: _kStoreKey);
    }
  }

  @override
  Future<bool> get hasKeys async =>
      (await _storage.read(key: _kIntKey)) != null;
}

/// Test-only in-memory store (same validation behaviour).
class InMemoryAtdrmKeyStore implements AtdrmKeyStore {
  AtdrmKeys? _keys;

  @override
  Future<AtdrmKeys?> load() async => _keys;

  @override
  Future<void> save({
    required List<int> kInt,
    required List<int> kStore,
  }) async {
    _keys = AtdrmKeys(kInt: kInt, kStore: kStore);
  }

  @override
  bool validates({required List<int> kInt, required List<int> kStore}) {
    try {
      AtdrmKeys(kInt: kInt, kStore: kStore);
      return true;
    } on NasneError {
      return false;
    }
  }

  @override
  Future<void> delete() async => _keys = null;

  @override
  Future<bool> get hasKeys async => _keys != null;
}
