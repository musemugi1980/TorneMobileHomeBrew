/// atDRM pairing sessions and the SOAP pairing client
/// (docs/pixela-support-design.md sections 3.2 / 3.3).
///
/// One session per device, keyed by the device UDN in secure
/// storage. P is stored AES-ECB-encrypted under K_STORE, the
/// official app's own persistence scheme, so the vault holds it
/// double-wrapped. A session that no longer decrypts (the
/// credentials were replaced, say) is discarded and pairing
/// starts over — a normal state, not an error. Session values
/// are never logged.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../errors.dart';
import '../models/device.dart';
import '../transport/soap_transport.dart';
import 'atdrm_crypto.dart';
import 'atdrm_key_store.dart';

/// The pairing material for one device, as generated and
/// obtained by a full pairing (design section 3.2).
class PairingSession {
  PairingSession({
    required List<int> kCaller,
    required this.value,
    required List<int> clientId,
    required List<int> uid,
    required List<int> p,
    required List<int> token,
    required List<int> deviceKey,
    required List<int> bDev,
    this.swappedIds = false,
  })  : kCaller = Uint8List.fromList(kCaller),
        clientId = Uint8List.fromList(clientId),
        uid = Uint8List.fromList(uid),
        p = Uint8List.fromList(p),
        token = Uint8List.fromList(token),
        deviceKey = Uint8List.fromList(deviceKey),
        bDev = Uint8List.fromList(bDev);

  final Uint8List kCaller;
  final int value;
  final Uint8List clientId;
  final Uint8List uid;
  final Uint8List p;
  final Uint8List token;
  final Uint8List deviceKey;
  final Uint8List bDev;

  /// Whether the device-info block carries (UID, ClientID)
  /// instead of (ClientID, UID) — decided by which order the
  /// device accepted during the full pairing.
  final bool swappedIds;

  ({Uint8List id1, Uint8List id2}) get idOrder =>
      swappedIds ? (id1: uid, id2: clientId) : (id1: clientId, id2: uid);

  PairingSession copyWith(
      {List<int>? p, List<int>? token, List<int>? deviceKey, List<int>? bDev}) {
    return PairingSession(
      kCaller: kCaller,
      value: value,
      clientId: clientId,
      uid: uid,
      p: p ?? this.p,
      token: token ?? this.token,
      deviceKey: deviceKey ?? this.deviceKey,
      bDev: bDev ?? this.bDev,
      swappedIds: swappedIds,
    );
  }

  /// The persisted form: hex fields, with P present only as its
  /// K_STORE-encrypted blob (never in the clear).
  Map<String, dynamic> toStorageJson(AtdrmKeys keys) => {
        'kCaller': atdrmBytesToHex(kCaller),
        'value': value,
        'clientId': atdrmBytesToHex(clientId),
        'uid': atdrmBytesToHex(uid),
        'pEnc': atdrmBytesToHex(encryptPairingInfo(keys, p)),
        'token': atdrmBytesToHex(token),
        'deviceKey': atdrmBytesToHex(deviceKey),
        'bDev': atdrmBytesToHex(bDev),
        'swappedIds': swappedIds,
      };

  /// Throws on any malformed field or an undecryptable P; the
  /// store treats that as "no usable session".
  factory PairingSession.fromStorageJson(
      AtdrmKeys keys, Map<String, dynamic> json) {
    Uint8List field(String name, int length) {
      final raw = json[name];
      if (raw is! String) {
        throw const AtdrmException(-1, 'missing session field');
      }
      final bytes = atdrmHexToBytes(raw);
      if (bytes.length != length) {
        throw const AtdrmException(-1, 'bad session field length');
      }
      return bytes;
    }

    final value = json['value'];
    if (value is! int) {
      throw const AtdrmException(-1, 'missing session value');
    }
    return PairingSession(
      kCaller: field('kCaller', 16),
      value: value,
      clientId: field('clientId', 16),
      uid: field('uid', 16),
      p: decryptPairingInfo(keys, field('pEnc', 16)),
      token: field('token', 32),
      deviceKey: field('deviceKey', 16),
      bDev: field('bDev', 64),
      swappedIds: json['swappedIds'] == true,
    );
  }
}

/// Per-device session persistence (design section 3.2).
abstract interface class PairingSessionStore {
  /// The stored session, or null when none exists or the stored
  /// form no longer decrypts under [keys] (it is discarded then).
  Future<PairingSession?> load(String udn, AtdrmKeys keys);

  Future<void> save(String udn, PairingSession session, AtdrmKeys keys);

  /// Local-only removal; the device side is never touched
  /// (design section 3.3).
  Future<void> delete(String udn);
}

class InMemoryPairingSessionStore implements PairingSessionStore {
  final Map<String, Map<String, dynamic>> _byUdn = {};

  @override
  Future<PairingSession?> load(String udn, AtdrmKeys keys) async {
    final json = _byUdn[udn];
    if (json == null) return null;
    try {
      return PairingSession.fromStorageJson(keys, json);
    } on AtdrmException {
      _byUdn.remove(udn);
      return null;
    }
  }

  @override
  Future<void> save(
      String udn, PairingSession session, AtdrmKeys keys) async {
    _byUdn[udn] = session.toStorageJson(keys);
  }

  @override
  Future<void> delete(String udn) async {
    _byUdn.remove(udn);
  }
}

/// Secure-storage backed store: one JSON record per device UDN.
class SecurePairingSessionStore implements PairingSessionStore {
  SecurePairingSessionStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              iOptions:
                  IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
              mOptions: MacOsOptions(usesDataProtectionKeychain: false),
            );

  final FlutterSecureStorage _storage;

  static String _key(String udn) => 'atdrm_session_$udn';

  @override
  Future<PairingSession?> load(String udn, AtdrmKeys keys) async {
    final raw = await _storage.read(key: _key(udn));
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const AtdrmException(-1, 'not an object');
      return PairingSession.fromStorageJson(
          keys, decoded.cast<String, dynamic>());
    } catch (_) {
      // Undecryptable or malformed: discard and let pairing
      // start over (design section 3.2).
      await _storage.delete(key: _key(udn));
      return null;
    }
  }

  @override
  Future<void> save(
      String udn, PairingSession session, AtdrmKeys keys) async {
    await _storage.write(
        key: _key(udn), value: jsonEncode(session.toStorageJson(keys)));
  }

  @override
  Future<void> delete(String udn) async {
    await _storage.delete(key: _key(udn));
  }
}

/// Pairing state as shown for a registered device (design
/// section 3.3). [needsRepairing] is a normal state: the official
/// app's own pairing wipes other clients' registrations.
enum PixelaPairingState { noSession, paired, needsRepairing }

/// The SOAP pairing client: registration, both pairing rounds,
/// token resume, state reads and the recovery ladder.
class PixelaPairingService {
  PixelaPairingService({SoapTransport? soap, AtdrmRandomBytes? rand})
      : _soap = soap ?? SoapTransport(),
        _rand = rand ?? secureRandomBytes;

  final SoapTransport _soap;
  final AtdrmRandomBytes _rand;

  Future<Map<String, String>> _call(
      Uri controlUrl, String action, Map<String, String> args) async {
    final resp = await _soap.call(
      controlUrl: controlUrl,
      serviceType: pixelaAirTunerControlServiceType,
      action: action,
      args: args,
    );
    return resp.values;
  }

  /// X_VerifyClientID: (Res, Clnum) for our ClientID. The Clid
  /// argument is uppercase hex (the device accepts it; the app
  /// used uppercase for registration).
  Future<({int res, int clnum})> verifyClientId(
      Uri controlUrl, List<int> clientId) async {
    final values = await _call(controlUrl, 'X_VerifyClientID', {
      'Clid': atdrmBytesToHex(clientId).toUpperCase(),
    });
    return (
      res: int.tryParse(values['Res'] ?? '') ?? 0,
      clnum: int.tryParse(values['Clnum'] ?? '') ?? 0,
    );
  }

  /// X_RegistClientID: the device answers with its own
  /// (Res, Clnum) out-arguments — Res < 1 means the registration
  /// was refused (the client table can be full). Measured on the
  /// real device 2026-12-05: a refused registration still returns
  /// HTTP 200, and only the following X_VerifyClientID showed
  /// Res=0, so the regist reply itself must be read.
  Future<({int res, int clnum})> registClientId(
      Uri controlUrl, List<int> clientId) async {
    final values = await _call(controlUrl, 'X_RegistClientID', {
      'Clid': atdrmBytesToHex(clientId).toUpperCase(),
    });
    return (
      res: int.tryParse(values['Res'] ?? '') ?? 0,
      clnum: int.tryParse(values['Clnum'] ?? '') ?? 0,
    );
  }

  /// X_DeleteClientID for one of our own registrations. Used
  /// only to clean up a registration this service just made when
  /// the pairing that follows it fails: the client table is
  /// small (6 slots, measured) and an orphaned registration
  /// blocks future pairings. The design's local-only unpairing
  /// (section 3.3) is about the user's own session removal; this
  /// is failure cleanup of a registration that never paired.
  Future<void> deleteClientId(Uri controlUrl, List<int> clientId) async {
    await _call(controlUrl, 'X_DeleteClientID', {
      'Clid': atdrmBytesToHex(clientId).toUpperCase(),
    });
  }

  Future<String> _pairingCall(Uri controlUrl, String action, String request) async {
    final values = await _call(controlUrl, action, {'Request': request});
    final response = values['Response'];
    if (response == null) {
      throw NasneError.parse('atdrm:$action', cause: 'missing Response');
    }
    return response;
  }

  PairingProtocol _protocol(AtdrmKeys keys, PairingSession session) {
    final order = session.idOrder;
    return PairingProtocol(
      keys,
      kCaller: session.kCaller,
      value: session.value,
      id1: order.id1,
      id2: order.id2,
      rand: _rand,
    );
  }

  /// Whether [error] is the UPnP 401 (Invalid Action) fault: the
  /// action is not implemented on this device at all.
  static bool _isInvalidAction(Object error) =>
      error is NasneError && error.code == '401';

  /// Full pairing from a fresh identity: register, verify, round
  /// 1 and round 2. The device-info block's id order is tried as
  /// (ClientID, UID) first and retried swapped, as measured; the
  /// accepted order is kept in the session.
  ///
  /// Devices without client registration (design section 15,
  /// measured on the FMV-NTV1) fault X_RegistClientID with
  /// Invalid Action; registration and verification are skipped
  /// there and the rounds stand alone, as the official client
  /// for that device does them.
  Future<PairingSession> fullPairing({
    required Uri controlUrl,
    required AtdrmKeys keys,
  }) async {
    final kCaller = _rand(16);
    final valueBytes = _rand(4);
    final value =
        ByteData.sublistView(valueBytes).getUint32(0, Endian.big);
    final ids = createClientIdUid(keys, kCaller, rand: _rand);
    var registered = false;
    try {
      final reg = await registClientId(controlUrl, ids.clientId);
      if (reg.res < 1) {
        throw NasneError.parse('atdrm:X_RegistClientID',
            cause: 'registration refused '
                '(regist Res=${reg.res}, Clnum=${reg.clnum})');
      }
      registered = true;
    } on NasneError catch (e) {
      if (!_isInvalidAction(e)) rethrow;
      // No client registration on this device: the pairing
      // rounds stand alone (section 15).
    }
    try {
      if (registered) {
        final check = await verifyClientId(controlUrl, ids.clientId);
        if (check.res < 1) {
          throw NasneError.parse('atdrm:X_VerifyClientID',
              cause: 'registration did not take '
                  '(verify Res=${check.res}, Clnum=${check.clnum})');
        }
      }
      AtdrmException? lastError;
      for (final swapped in [false, true]) {
        final session = PairingSession(
          kCaller: kCaller,
          value: value,
          clientId: ids.clientId,
          uid: ids.uid,
          p: Uint8List(16),
          token: Uint8List(32),
          deviceKey: Uint8List(16),
          bDev: Uint8List(64),
          swappedIds: swapped,
        );
        final protocol = _protocol(keys, session);
        try {
          final resp1 = await _pairingCall(
              controlUrl, 'X_RequestPairing', protocol.buildRequest1());
          final token = protocol.parseResponse1(resp1);
          final resp2 = await _pairingCall(controlUrl,
              'X_AuthenticatePairing', protocol.buildRequest2(token));
          protocol.parseResponse2(resp2);
          return session.copyWith(
            p: protocol.p,
            token: token,
            deviceKey: protocol.deviceKey,
            bDev: protocol.bDev,
          );
        } on AtdrmException catch (e) {
          lastError = e;
        }
      }
      throw lastError!;
    } catch (_) {
      // The registration took but the pairing did not complete:
      // remove the registration again so it does not sit in the
      // device's small client table as an orphan. Best effort —
      // the original failure is what the caller needs to see.
      // Devices without registration have nothing to clean up
      // (and no X_DeleteClientID to clean it with).
      if (registered) {
        try {
          await deleteClientId(controlUrl, ids.clientId);
        } catch (_) {
          // Ignored: cleanup must not mask the pairing failure.
        }
      }
      rethrow;
    }
  }

  /// Session resume: round 2 only, with the stored token (the
  /// official app's session start, as captured).
  Future<PairingSession> resume({
    required Uri controlUrl,
    required AtdrmKeys keys,
    required PairingSession session,
  }) async {
    final protocol = _protocol(keys, session);
    final resp = await _pairingCall(controlUrl, 'X_AuthenticatePairing',
        protocol.buildRequest2(session.token));
    protocol.parseResponse2(resp);
    return session.copyWith(
      p: protocol.p,
      deviceKey: protocol.deviceKey,
      bDev: protocol.bDev,
    );
  }

  /// The pairing state for display: no local session, the device
  /// still knows our ClientID, or it no longer does.
  ///
  /// Devices without client registration (section 15) fault the
  /// verify with Invalid Action; a stored session is all that
  /// can be known there, so it reads as paired and the recovery
  /// ladder decides at view time.
  Future<PixelaPairingState> state({
    required Uri controlUrl,
    required PairingSession? session,
  }) async {
    if (session == null) return PixelaPairingState.noSession;
    try {
      final check = await verifyClientId(controlUrl, session.clientId);
      return check.res >= 1
          ? PixelaPairingState.paired
          : PixelaPairingState.needsRepairing;
    } on NasneError catch (e) {
      if (_isInvalidAction(e)) return PixelaPairingState.paired;
      rethrow;
    }
  }

  /// The recovery ladder (design section 3.3): resume with the
  /// stored session; when that fails, a full pairing; the result
  /// is persisted either way. Throws when both rungs fail.
  Future<PairingSession> ensurePaired({
    required Uri controlUrl,
    required AtdrmKeys keys,
    required PairingSessionStore store,
    required String udn,
  }) async {
    final existing = await store.load(udn, keys);
    if (existing != null) {
      try {
        final resumed = await resume(
            controlUrl: controlUrl, keys: keys, session: existing);
        await store.save(udn, resumed, keys);
        return resumed;
      } catch (_) {
        // Fall through to a full pairing.
      }
    }
    final fresh = await fullPairing(controlUrl: controlUrl, keys: keys);
    await store.save(udn, fresh, keys);
    return fresh;
  }
}
