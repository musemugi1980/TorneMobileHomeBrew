/// Storage for the ネットdeナビ credentials of REGZA devices
/// (docs/regza-reservation-design.md sections 0 / 3-7).
///
/// One username/password pair per registered device, keyed by
/// the device UDN, kept only in the OS vault (iOS Keychain /
/// Android Keystore) through flutter_secure_storage — exactly
/// like the DTCP-IP and PIXELA credential pairs (AGENTS.md
/// section 5): never written to a plain file, never logged,
/// never included in cloud backup. The values are the ones the
/// user set on the unit itself for ネットdeナビ; the app ships
/// with none.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A ネットdeナビ username/password pair for one device.
class RegzaNaviCredentials {
  const RegzaNaviCredentials({
    required this.username,
    required this.password,
  });

  final String username;
  final String password;
}

/// Vault access for the per-device navi credentials. The
/// production implementation is [SecureRegzaNaviCredentialStore];
/// tests use [InMemoryRegzaNaviCredentialStore].
abstract interface class RegzaNaviCredentialStore {
  /// The stored pair for the device with [udn], or null when
  /// none has been entered.
  Future<RegzaNaviCredentials?> load(String udn);

  /// Stores [credentials] for the device with [udn], replacing
  /// any pair already stored for it.
  Future<void> save(String udn, RegzaNaviCredentials credentials);

  /// Removes the pair stored for the device with [udn].
  Future<void> delete(String udn);

  /// Whether a pair is stored for the device with [udn].
  Future<bool> hasCredentials(String udn);
}

String _usernameKey(String udn) => 'regza_navi.username.$udn';
String _passwordKey(String udn) => 'regza_navi.password.$udn';

/// The production store, backed by the OS vault.
class SecureRegzaNaviCredentialStore implements RegzaNaviCredentialStore {
  SecureRegzaNaviCredentialStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<RegzaNaviCredentials?> load(String udn) async {
    final username = await _storage.read(key: _usernameKey(udn));
    final password = await _storage.read(key: _passwordKey(udn));
    if (username == null || password == null) return null;
    return RegzaNaviCredentials(username: username, password: password);
  }

  @override
  Future<void> save(String udn, RegzaNaviCredentials credentials) async {
    await _storage.write(key: _usernameKey(udn), value: credentials.username);
    await _storage.write(key: _passwordKey(udn), value: credentials.password);
  }

  @override
  Future<void> delete(String udn) async {
    await _storage.delete(key: _usernameKey(udn));
    await _storage.delete(key: _passwordKey(udn));
  }

  @override
  Future<bool> hasCredentials(String udn) async =>
      (await load(udn)) != null;
}

/// In-memory store for tests.
class InMemoryRegzaNaviCredentialStore implements RegzaNaviCredentialStore {
  final Map<String, RegzaNaviCredentials> _byUdn = {};

  @override
  Future<RegzaNaviCredentials?> load(String udn) async => _byUdn[udn];

  @override
  Future<void> save(String udn, RegzaNaviCredentials credentials) async {
    _byUdn[udn] = credentials;
  }

  @override
  Future<void> delete(String udn) async {
    _byUdn.remove(udn);
  }

  @override
  Future<bool> hasCredentials(String udn) async => _byUdn.containsKey(udn);
}
