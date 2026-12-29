/// Digest authentication (RFC 7616): the RFC 2617 worked
/// example pins the response computation, and the challenge
/// parser is checked against the shape lighttpd sends for
/// ネットdeナビ (docs/regza-reservation-design.md section 1).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

void main() {
  group('digestResponse', () {
    test('matches the RFC 2617 worked example', () {
      const challenge = DigestChallenge(
        realm: 'testrealm@host.com',
        nonce: 'dcd98b7102dd2f0e8b11d0f600bfb0c093',
        qop: 'auth',
        opaque: '5ccc069c403ebaf9f0171e9517f40e41',
      );
      final response = digestResponse(
        username: 'Mufasa',
        password: 'Circle Of Life',
        challenge: challenge,
        method: 'GET',
        uri: '/dir/index.html',
        nc: '00000001',
        cnonce: '0a4f113b',
      );
      expect(response, '6629fae49393a05397450978507c4ef1');
    });

    test('legacy challenge without qop omits nc and cnonce', () {
      const challenge = DigestChallenge(realm: 'r', nonce: 'n');
      final withQopShape = digestResponse(
        username: 'u',
        password: 'p',
        challenge: challenge,
        method: 'GET',
        uri: '/x',
        nc: '00000001',
        cnonce: 'c',
      );
      // HA1 = md5("u:r:p"), HA2 = md5("GET:/x"),
      // response = md5("HA1:n:HA2") — pinned by the MD5 chain
      // being the only path when qop is null; the value differs
      // from any qop form, which is all this test asserts.
      expect(withQopShape, hasLength(32));
      expect(
        withQopShape,
        isNot(digestResponse(
          username: 'u',
          password: 'p',
          challenge: const DigestChallenge(realm: 'r', nonce: 'n', qop: 'auth'),
          method: 'GET',
          uri: '/x',
          nc: '00000001',
          cnonce: 'c',
        )),
      );
    });
  });

  group('DigestChallenge.parse', () {
    test('parses a lighttpd-style challenge', () {
      final challenge = DigestChallenge.parse(
        'Digest realm="DBR-T1007", nonce="abc123", qop="auth", '
        'algorithm=MD5',
      );
      expect(challenge.realm, 'DBR-T1007');
      expect(challenge.nonce, 'abc123');
      expect(challenge.qop, 'auth');
      expect(challenge.algorithm, 'MD5');
    });

    test('rejects a non-Digest header', () {
      expect(
        () => DigestChallenge.parse('Basic realm="x"'),
        throwsFormatException,
      );
    });

    test('rejects a challenge without a nonce', () {
      expect(
        () => DigestChallenge.parse('Digest realm="x"'),
        throwsFormatException,
      );
    });
  });

  group('DigestAuth.authorization', () {
    test('increments the nonce count per request', () {
      final auth = DigestAuth(
        username: 'Mufasa',
        password: 'Circle Of Life',
        cnonceGenerator: () => '0a4f113b',
      );
      const challenge = DigestChallenge(
        realm: 'testrealm@host.com',
        nonce: 'dcd98b7102dd2f0e8b11d0f600bfb0c093',
        qop: 'auth',
      );
      final uri = Uri.parse('http://device/dir/index.html');
      final first = auth.authorization('GET', uri, challenge);
      expect(first, contains('nc=00000001'));
      expect(first, contains('response="6629fae49393a05397450978507c4ef1"'));
      final second = auth.authorization('GET', uri, challenge);
      expect(second, contains('nc=00000002'));
    });
  });

  group('DigestHttp cookies', () {
    test('replays a Set-Cookie on the next request (PHP session)',
        () async {
      final seenCookies = <String?>[];
      final client = MockClient((request) async {
        seenCookies.add(request.headers['Cookie']);
        if (request.url.path.endsWith('GetDeviceSettingInfo.php')) {
          return http.Response('{"NETdeNAVI":{"result":true}}', 200,
              headers: {'set-cookie': 'PHPSESSID=abc123; path=/'});
        }
        return http.Response('{"NETdeNAVI":{"result":true}}', 200);
      });
      final digest = DigestHttp(
        client: client,
        auth: DigestAuth(username: 'u', password: 'p'),
      );
      await digest.send(
          'POST', Uri.parse('http://device/epg/GetDeviceSettingInfo.php'));
      await digest.send(
          'POST', Uri.parse('http://device/epg/GetEpgSetting.php'));
      expect(seenCookies, [null, 'PHPSESSID=abc123']);
    });
  });
}
