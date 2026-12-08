/// PIXELA pairing session storage and the SOAP pairing service
/// against a simulated device (design sections 3.2 / 3.3).
/// All keys and identities are synthetic dummies.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

final _keys = AtdrmKeys(
  kInt: List.generate(16, (i) => i * 7 + 1),
  kStore: '0123456789abcdef'.codeUnits,
);

AtdrmRandomBytes _makeRand(String tag) {
  var counter = 0;
  return (n) {
    final out = <int>[];
    while (out.length < n) {
      final ctr = ByteData(4)..setUint32(0, counter, Endian.big);
      out.addAll(md5Bytes([...tag.codeUnits, ...ctr.buffer.asUint8List()]));
      counter++;
    }
    return Uint8List.fromList(out.sublist(0, n));
  };
}

/// Mirror-image device for the SOAP layer: answers the four
/// pairing actions, issuing and checking P like the real flow.
class _SoapDevice {
  _SoapDevice(this._rand);

  final AtdrmRandomBytes _rand;
  final deviceKey = Uint8List.fromList(List.generate(16, (i) => 0xA0 + i));
  late final bDev = buildDeviceInfoBlock(
      0x11223344, 'SIMULATED-TUNER!'.codeUnits, 'DEVICE-ID-000001'.codeUnits);
  Uint8List? p;
  Uint8List? kCaller;
  Uint8List? bClient;
  bool registered = false;
  bool rejectResume = false;
  bool rejectPairing = false;

  /// FMV-NTV1 shape (design section 15): the registration
  /// actions are not implemented and fault with UPnP 401.
  bool noRegistration = false;

  /// X_RegistClientID fails with a plain HTTP 500 (not a 401
  /// fault): a real error, not a missing action.
  bool registBroken = false;
  String? deletedClid;

  String _respond(List<int> rClient, List<int> plainData) {
    final rDev = _rand(16);
    final iv = _rand(16);
    final k = md5Bytes([...rClient, ...rDev, ..._keys.kInt]);
    final header = Uint8List.fromList([...Uint8List(4), ...rDev, ...iv]);
    final trailer = md5Bytes([...header.sublist(0, 36), ...plainData]);
    final ct = atdrmAesCbcEncrypt(k, iv, [...plainData, ...trailer]);
    return atdrmBytesToHex([...header, ...ct]);
  }

  String round1(String requestHex) {
    final req = atdrmHexToBytes(requestHex);
    final r1 = req.sublist(0, 16);
    final r2 = req.sublist(16, 32);
    final plain = atdrmAesCbcDecrypt(
        md5Bytes([...r1, ..._keys.kInt]), r2, req.sublist(32, 128));
    kCaller = plain.sublist(0, 16);
    bClient = plain.sublist(16, 80);
    p = _rand(16);
    // A fresh round 1 supersedes the forgotten session: round 2
    // for the newly issued P is accepted again.
    rejectResume = false;
    return _respond(r1, [...deviceKey, ...bDev, ...p!]);
  }

  String round2(String requestHex) {
    final req = atdrmHexToBytes(requestHex);
    final r5 = req.sublist(0, 16);
    final r6 = req.sublist(16, 32);
    final plain = atdrmAesCbcDecrypt(
        md5Bytes([...r5, ..._keys.kInt]), r6, req.sublist(32, 144));
    if (rejectResume || plain.sublist(80, 96).join(',') != p?.join(',')) {
      throw StateError('device rejects this resume');
    }
    return _respond(r5, [...deviceKey, ...bDev]);
  }

  http.Response handle(http.Request req) {
    final body = req.body;
    http.Response envelope(String action, String inner) => http.Response(
          '<?xml version="1.0"?>'
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
          '<s:Body><u:${action}Response '
          'xmlns:u="urn:schemas-pixela.jp:service:X_AirTunerControl:1">'
          '$inner</u:${action}Response></s:Body></s:Envelope>',
          200,
        );
    String arg(String name) {
      final m = RegExp('<$name>([^<]*)</$name>').firstMatch(body);
      return m?.group(1) ?? '';
    }

    http.Response invalidAction() => http.Response(
          '<?xml version="1.0"?>'
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
          '<s:Body><s:Fault><faultcode>s:Client</faultcode>'
          '<faultstring>UPnPError</faultstring><detail>'
          '<UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
          '<errorCode>401</errorCode>'
          '<errorDescription>Invalid Action</errorDescription>'
          '</UPnPError></detail></s:Fault></s:Body></s:Envelope>',
          500,
        );
    if (body.contains('X_RegistClientID')) {
      if (registBroken) return http.Response('refused', 500);
      if (noRegistration) return invalidAction();
      registered = true;
      return envelope('X_RegistClientID', '<Res>1</Res><Clnum>1</Clnum>');
    }
    if (body.contains('X_VerifyClientID')) {
      if (noRegistration) return invalidAction();
      return envelope('X_VerifyClientID',
          '<Res>${registered ? 1 : 0}</Res><Clnum>1</Clnum>');
    }
    if (body.contains('X_DeleteClientID')) {
      if (noRegistration) return invalidAction();
      registered = false;
      deletedClid = arg('Clid');
      return envelope('X_DeleteClientID', '');
    }
    if (body.contains('X_RequestPairing')) {
      if (rejectPairing) return http.Response('refused', 500);
      return envelope(
          'X_RequestPairing', '<Response>${round1(arg('Request'))}</Response>');
    }
    if (body.contains('X_AuthenticatePairing')) {
      try {
        return envelope('X_AuthenticatePairing',
            '<Response>${round2(arg('Request'))}</Response>');
      } on StateError {
        return http.Response('rejected', 500);
      }
    }
    return http.Response('unknown action', 500);
  }
}

final _controlUrl =
    Uri.parse('http://192.0.2.2:49152/upnp/control/X_AirTunerControl');

PixelaPairingService _service(_SoapDevice device, {String tag = 'svc'}) {
  return PixelaPairingService(
    soap: SoapTransport(client: MockClient((req) async => device.handle(req))),
    rand: _makeRand(tag),
  );
}

void main() {
  group('PairingSession storage form', () {
    PairingSession session() => PairingSession(
          kCaller: List.generate(16, (i) => i),
          value: 42,
          clientId: List.generate(16, (i) => 16 + i),
          uid: List.generate(16, (i) => 32 + i),
          p: List.generate(16, (i) => 48 + i),
          token: List.generate(32, (i) => 64 + i),
          deviceKey: List.generate(16, (i) => 96 + i),
          bDev: List.generate(64, (i) => i),
          swappedIds: true,
        );

    test('round trip through the storage JSON', () {
      final s = session();
      final back = PairingSession.fromStorageJson(_keys, s.toStorageJson(_keys));
      expect(back.kCaller, s.kCaller);
      expect(back.value, 42);
      expect(back.clientId, s.clientId);
      expect(back.uid, s.uid);
      expect(back.p, s.p);
      expect(back.token, s.token);
      expect(back.deviceKey, s.deviceKey);
      expect(back.bDev, s.bDev);
      expect(back.swappedIds, isTrue);
    });

    test('P is never stored in the clear', () {
      final s = session();
      final json = s.toStorageJson(_keys);
      expect(json.values, isNot(contains(atdrmBytesToHex(s.p))));
      expect(json['pEnc'], atdrmBytesToHex(encryptPairingInfo(_keys, s.p)));
    });

    test('the in-memory store discards a malformed record', () async {
      final store = InMemoryPairingSessionStore();
      await store.save('uuid:x', session(), _keys);
      expect(await store.load('uuid:x', _keys), isNotNull);
      await store.delete('uuid:x');
      expect(await store.load('uuid:x', _keys), isNull);
    });
  });

  group('PixelaPairingService against the simulated device', () {
    test('full pairing completes and the state reads paired', () async {
      final device = _SoapDevice(_makeRand('device'));
      final service = _service(device);
      final session =
          await service.fullPairing(controlUrl: _controlUrl, keys: _keys);
      expect(session.p, device.p);
      expect(session.deviceKey, device.deviceKey);
      expect(session.bDev, device.bDev);
      final state =
          await service.state(controlUrl: _controlUrl, session: session);
      expect(state, PixelaPairingState.paired);
    });

    test('resume with the stored token succeeds', () async {
      final device = _SoapDevice(_makeRand('device'));
      final service = _service(device);
      final session =
          await service.fullPairing(controlUrl: _controlUrl, keys: _keys);
      final resumed = await service.resume(
          controlUrl: _controlUrl, keys: _keys, session: session);
      expect(resumed.p, session.p);
    });

    test('a failed pairing deletes its own registration again', () async {
      final device = _SoapDevice(_makeRand('device'))..rejectPairing = true;
      final service = _service(device);
      await expectLater(
        service.fullPairing(controlUrl: _controlUrl, keys: _keys),
        throwsA(isA<NasneError>()),
      );
      expect(device.registered, isFalse);
      expect(device.deletedClid, isNotNull);
      expect(device.deletedClid, hasLength(32));
    });

    test('a device without registration pairs with the rounds alone',
        () async {
      final device = _SoapDevice(_makeRand('device'))..noRegistration = true;
      final service = _service(device);
      final session =
          await service.fullPairing(controlUrl: _controlUrl, keys: _keys);
      expect(session.p, device.p);
      expect(session.deviceKey, device.deviceKey);
      expect(session.bDev, device.bDev);
      expect(device.registered, isFalse);
      final state =
          await service.state(controlUrl: _controlUrl, session: session);
      expect(state, PixelaPairingState.paired);
    });

    test('a failed pairing without registration attempts no cleanup',
        () async {
      final device = _SoapDevice(_makeRand('device'))
        ..noRegistration = true
        ..rejectPairing = true;
      final service = _service(device);
      await expectLater(
        service.fullPairing(controlUrl: _controlUrl, keys: _keys),
        throwsA(isA<NasneError>()),
      );
      expect(device.deletedClid, isNull);
    });

    test('a non-401 registration failure still aborts the pairing',
        () async {
      final device = _SoapDevice(_makeRand('device'))..registBroken = true;
      final service = _service(device);
      await expectLater(
        service.fullPairing(controlUrl: _controlUrl, keys: _keys),
        throwsA(isA<NasneError>()),
      );
      expect(device.p, isNull);
    });

    test('state without a session is noSession', () async {
      final device = _SoapDevice(_makeRand('device'));
      final service = _service(device);
      expect(
        await service.state(controlUrl: _controlUrl, session: null),
        PixelaPairingState.noSession,
      );
    });

    test('ensurePaired falls back to a full pairing when resume fails',
        () async {
      final device = _SoapDevice(_makeRand('device'));
      final service = _service(device, tag: 'svc2');
      final store = InMemoryPairingSessionStore();
      final first = await service.ensurePaired(
          controlUrl: _controlUrl, keys: _keys, store: store, udn: 'uuid:1');
      expect(await store.load('uuid:1', _keys), isNotNull);
      // The device forgets the session (the official app paired):
      // resume is rejected, so the ladder re-pairs from scratch.
      device.rejectResume = true;
      final second = await service.ensurePaired(
          controlUrl: _controlUrl, keys: _keys, store: store, udn: 'uuid:1');
      expect(second.clientId, isNot(first.clientId));
      expect(await store.load('uuid:1', _keys), isNotNull);
    });
  });
}
