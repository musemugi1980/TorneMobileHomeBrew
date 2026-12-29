/// HTTP Digest authentication (RFC 7616, MD5), for the REGZA
/// ネットdeナビ web UI (docs/regza-reservation-design.md).
///
/// The unit answers with a `Digest` challenge (realm is the
/// model name, e.g. "DBR-T1007"); the verified reference
/// clients (the official web UI, and the 2026-12-23 Python
/// probes using urllib's digest handler) speak the standard
/// qop=auth form implemented here. The credentials themselves
/// never appear in the header — only MD5 hashes do — and this
/// file never logs them.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

String _md5Hex(String input) => md5.convert(utf8.encode(input)).toString();

/// A parsed `WWW-Authenticate: Digest ...` challenge.
class DigestChallenge {
  const DigestChallenge({
    required this.realm,
    required this.nonce,
    this.qop,
    this.opaque,
    this.algorithm = 'MD5',
  });

  final String realm;
  final String nonce;

  /// The first offered qop value ("auth" when offered), or null
  /// for a legacy RFC 2069 challenge without qop.
  final String? qop;
  final String? opaque;
  final String algorithm;

  /// Parses a `WWW-Authenticate` header value. Throws a
  /// [FormatException] when it is not a Digest challenge or a
  /// required field is missing.
  factory DigestChallenge.parse(String header) {
    final trimmed = header.trim();
    if (!trimmed.toLowerCase().startsWith('digest')) {
      throw FormatException('not a Digest challenge', header);
    }
    final params = <String, String>{};
    final pattern = RegExp(r'(\w+)\s*=\s*(?:"([^"]*)"|([^,\s]+))');
    for (final match in pattern.allMatches(trimmed.substring(6))) {
      params[match.group(1)!.toLowerCase()] = match.group(2) ?? match.group(3)!;
    }
    final realm = params['realm'];
    final nonce = params['nonce'];
    if (realm == null || nonce == null) {
      throw FormatException('Digest challenge lacks realm/nonce', header);
    }
    String? qop;
    final offered = params['qop'];
    if (offered != null) {
      final values = offered.split(',').map((v) => v.trim()).toList();
      qop = values.contains('auth') ? 'auth' : values.first;
    }
    return DigestChallenge(
      realm: realm,
      nonce: nonce,
      qop: qop,
      opaque: params['opaque'],
      algorithm: (params['algorithm'] ?? 'MD5').toUpperCase(),
    );
  }
}

/// The `response` value of a Digest Authorization header.
/// Exposed for tests (the RFC 2617 worked example).
String digestResponse({
  required String username,
  required String password,
  required DigestChallenge challenge,
  required String method,
  required String uri,
  required String nc,
  required String cnonce,
}) {
  final ha1 = _md5Hex('$username:${challenge.realm}:$password');
  final ha2 = _md5Hex('$method:$uri');
  final qop = challenge.qop;
  if (qop == null) return _md5Hex('$ha1:${challenge.nonce}:$ha2');
  return _md5Hex('$ha1:${challenge.nonce}:$nc:$cnonce:$qop:$ha2');
}

/// Holds one credential pair and produces Authorization
/// headers against the challenges a server sends. The nonce
/// count increments per request against the same nonce, as
/// RFC 7616 requires.
class DigestAuth {
  DigestAuth({
    required this.username,
    required this.password,
    String Function()? cnonceGenerator,
  }) : _cnonceGenerator = cnonceGenerator ?? _randomCnonce;

  final String username;
  final String password;
  final String Function() _cnonceGenerator;

  String? _nonce;
  int _nonceCount = 0;

  static String _randomCnonce() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// The `Authorization` header value for [method] on [uri]
  /// (path + query, as it appears in the request line).
  String authorization(String method, Uri uri, DigestChallenge challenge) {
    if (challenge.algorithm != 'MD5') {
      throw FormatException(
        'unsupported Digest algorithm: ${challenge.algorithm}',
      );
    }
    if (_nonce != challenge.nonce) {
      _nonce = challenge.nonce;
      _nonceCount = 0;
    }
    _nonceCount++;
    final nc = _nonceCount.toRadixString(16).padLeft(8, '0');
    final cnonce = _cnonceGenerator();
    final requestUri = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
    final response = digestResponse(
      username: username,
      password: password,
      challenge: challenge,
      method: method,
      uri: requestUri,
      nc: nc,
      cnonce: cnonce,
    );
    final buffer = StringBuffer()
      ..write('Digest username="$username", realm="${challenge.realm}", ')
      ..write('nonce="${challenge.nonce}", uri="$requestUri", ')
      ..write('response="$response"');
    if (challenge.qop != null) {
      buffer.write(', qop=${challenge.qop}, nc=$nc, cnonce="$cnonce"');
    }
    if (challenge.opaque != null) {
      buffer.write(', opaque="${challenge.opaque}"');
    }
    buffer.write(', algorithm=MD5');
    return buffer.toString();
  }
}

/// Sends requests through [client], answering Digest
/// challenges with [auth]: the first request goes out bare,
/// a 401 is retried once with the computed Authorization
/// header, and later requests pre-emptively carry the header
/// for the challenge already seen. Only idempotent-shaped
/// calls are made through here (the navi API's GETs and its
/// form POSTs, whose bodies are plain strings and can be
/// replayed verbatim).
///
/// Cookies are kept per instance and replayed the same way
/// (measured 2026-12-29: the /epg/ endpoints run on a PHP
/// session — GetDeviceSettingInfo.php answers with a
/// PHPSESSID Set-Cookie, and GetEpgSetting.php refuses with
/// reason "error-localparam" when the cookie does not come
/// back). One instance therefore models one navi session;
/// callers that run a multi-call sequence share one instance
/// across it. Cookie values are session tokens: they are
/// never logged.
class DigestHttp {
  DigestHttp({required http.Client client, required this.auth})
      : _client = client;

  final http.Client _client;
  final DigestAuth auth;
  DigestChallenge? _challenge;

  /// Session cookies by name (single navi host per instance).
  final Map<String, String> _cookies = {};

  void _storeCookies(http.Response response) {
    final header = response.headers['set-cookie'];
    if (header == null || header.isEmpty) return;
    // A combined Set-Cookie header joins cookies with ", ";
    // split only where a fresh `name=` pair begins (an expires
    // date's comma is not followed by one before its ';').
    for (final part in header.split(RegExp(r',\s*(?=[^;,=]+?=)'))) {
      final first = part.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      final name = first.substring(0, eq).trim();
      final value = first.substring(eq + 1).trim();
      if (value.isEmpty) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }

  Future<http.Response> send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    String? body,
  }) async {
    Future<http.Response> attempt({required bool withAuth}) {
      final merged = <String, String>{...?headers};
      final challenge = _challenge;
      if (withAuth && challenge != null) {
        merged['Authorization'] = auth.authorization(method, url, challenge);
      }
      if (_cookies.isNotEmpty && !merged.containsKey('Cookie')) {
        merged['Cookie'] =
            _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
      }
      return switch (method) {
        'POST' => _client.post(url, headers: merged, body: body),
        _ => _client.get(url, headers: merged),
      };
    }

    var response = await attempt(withAuth: _challenge != null);
    _storeCookies(response);
    if (response.statusCode == 401) {
      final authenticate = response.headers['www-authenticate'];
      if (authenticate != null) {
        _challenge = DigestChallenge.parse(authenticate);
        response = await attempt(withAuth: true);
        _storeCookies(response);
      }
    }
    return response;
  }
}
