/// The REGZA programme guide service (docs/regza-reservation-
/// design.md, EPG phase): the official web UI ネットdeナビ's
/// PHP API under /epg/, behind HTTP Digest authentication.
/// Measured end to end on a DBR-T1007 on 2026-12-29.
///
/// The fetch sequence reproduces the official page's own flow:
/// `GetDeviceSettingInfo.php` first (without it the setting
/// call answers without a channel list), then
/// `GetEpgSetting.php` resolves the request into a parameter
/// object, which is posted back verbatim — plus the
/// `channel_origin` array the page's RunEpg adds — to
/// `GetEpgOutput.php`. Programme details come from
/// `GetEpgDetail.php` with (program_id, area_code, channel_code).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../diagnostics.dart';
import '../errors.dart';
import '../models/device.dart';
import '../models/regza_epg.dart';
import '../transport/digest_auth.dart';
import 'regza_navi_credentials.dart';
import 'regza_navi_schedules.dart' show RegzaNaviCall, RegzaNaviResponse;

/// Flattens a JSON-like value tree into the bracketed form
/// keys jQuery.param produces (`i_param[channel][0][...]`),
/// which is what the navi PHP endpoints parse.
Map<String, String> flattenNaviForm(String prefix, Object? value) {
  final out = <String, String>{};
  void walk(String key, Object? v) {
    if (v is Map) {
      for (final e in v.entries) {
        walk('$key[${e.key}]', e.value);
      }
    } else if (v is List) {
      for (var i = 0; i < v.length; i++) {
        walk('$key[$i]', v[i]);
      }
    } else {
      out[key] = v == null ? '' : '$v';
    }
  }

  walk(prefix, value);
  return out;
}

class RegzaNaviEpgService {
  RegzaNaviEpgService({
    required this.registration,
    required this.credentialStore,
    http.Client? client,
    this.naviCall,
    DiagLog? diag,
  })  : _client = client ?? http.Client(),
        _diag = diag ?? const DiagLog.none();

  final RegisteredGenericDtcp registration;
  final RegzaNaviCredentialStore credentialStore;
  final http.Client _client;

  /// The HTTP seam (tests); null uses the Digest default.
  final RegzaNaviCall? naviCall;

  final DiagLog _diag;

  String get _base => 'http://${registration.host}/epg';

  Map<String, String> get _headers => {
        'Accept': 'text/plain, */*; q=0.01',
        'X-Requested-With': 'XMLHttpRequest',
        'Referer': '$_base/epg.html',
      };

  Future<RegzaNaviResponse> _call(
    String method,
    String path, {
    Map<String, String>? form,
    RegzaNaviCredentials? credentials,
    DigestHttp? digest,
  }) async {
    if (naviCall != null) {
      return naviCall!(method, path, form: form);
    }
    final creds = credentials;
    if (creds == null) {
      throw NasneError.validation(
        'regza-epg:auth',
        'ネットdeナビの資格情報が未設定です',
      );
    }
    final http_ = digest ??
        DigestHttp(
          client: _client,
          auth: DigestAuth(username: creds.username, password: creds.password),
        );
    final url = Uri.parse('$_base/$path');
    try {
      final response = await http_.send(
        method,
        url,
        headers: form == null
            ? _headers
            : {
                ..._headers,
                'Content-Type':
                    'application/x-www-form-urlencoded; charset=UTF-8',
                'Origin': 'http://${registration.host}',
              },
        body: form == null ? null : Uri(queryParameters: form).query,
      );
      return RegzaNaviResponse(response.statusCode, response.body);
    } catch (e) {
      throw NasneError.unreachable('regza-epg:$path', cause: e);
    }
  }

  Future<RegzaNaviCredentials> _requireCredentials() async {
    final creds = await credentialStore.load(registration.udn);
    if (creds == null) {
      throw NasneError.validation(
        'regza-epg:auth',
        'ネットdeナビの資格情報が未設定です',
      );
    }
    return creds;
  }

  Map<String, dynamic> _decode(RegzaNaviResponse response, String source) {
    if (response.statusCode == 401) {
      throw NasneError(
        category: NasneErrorCategory.http,
        source: source,
        messageKey: 'error.regzaAuth',
        code: '401',
        detail: 'ネットdeナビの認証に失敗しました',
      );
    }
    if (response.statusCode != 200) {
      throw NasneError.http(response.statusCode, source);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (e) {
      throw NasneError.parse(source, cause: e);
    }
    if (decoded is! Map<String, dynamic>) {
      throw NasneError.parse(source);
    }
    final navi = decoded['NETdeNAVI'];
    if (navi is! Map<String, dynamic>) {
      throw NasneError.parse(source);
    }
    if (navi['result'] == false) {
      // The /epg/ endpoints answer a boolean result (the
      // /torunavi/ ones use numeric codes); false carries a
      // `reason` string.
      throw NasneError(
        category: NasneErrorCategory.webapi,
        source: source,
        messageKey: 'error.webapi',
        detail: '${navi['reason'] ?? ''}',
      );
    }
    return navi;
  }

  /// One guide window. [windowStart] null asks for the unit's
  /// current window; otherwise the window starting at that
  /// instant (the unit resolves it to its own start time).
  /// Terrestrial only in this phase, like the reservation v1:
  /// the setting call goes out with an empty network, which the
  /// unit resolves to its default (terrestrial on the measured
  /// unit).
  Future<RegzaEpgGuide> fetchGuide({DateTime? windowStart}) async {
    try {
      return await _fetchGuide(windowStart);
    } on NasneError catch (e) {
      _diag(DiagCategory.regzaEpg,
          'fetchGuide failed category=${e.category.name} source=${e.source} code=${e.code} detail=${e.detail}');
      rethrow;
    } catch (e) {
      _diag(DiagCategory.regzaEpg, 'fetchGuide failed error=$e');
      rethrow;
    }
  }

  Future<RegzaEpgGuide> _fetchGuide(DateTime? windowStart) async {
    final creds = await _requireCredentials();
    final digest = DigestHttp(
      client: _client,
      auth: DigestAuth(username: creds.username, password: creds.password),
    );
    _diag(DiagCategory.regzaEpg,
        'fetchGuide start host=${registration.host} window=${windowStart?.toUtc().toIso8601String() ?? 'now'}');

    final infoResponse = await _call(
      'POST',
      'GetDeviceSettingInfo.php',
      credentials: creds,
      digest: digest,
    );
    _diag(DiagCategory.regzaEpg,
        'GetDeviceSettingInfo status=${infoResponse.statusCode}');
    _decode(infoResponse, 'regza-epg:GetDeviceSettingInfo');

    final settingResponse = await _call(
      'POST',
      'GetEpgSetting.php',
      form: {
        'i_network': '',
        'i_area_code': '',
        'i_ch_select': '',
        'i_date': windowStart == null
            ? ''
            : windowStart.toUtc().toIso8601String(),
      },
      credentials: creds,
      digest: digest,
    );
    _diag(DiagCategory.regzaEpg,
        'GetEpgSetting status=${settingResponse.statusCode}');
    final setting = _decode(settingResponse, 'regza-epg:GetEpgSetting');
    final channels = parseRegzaEpgChannels(setting);
    _diag(DiagCategory.regzaEpg,
        'setting resolved channels=${channels.length} start=${setting['start_time']} duration=${setting['duration']}');

    // The page posts the whole setting object back, adding
    // channel_origin (the pre-remap channel ids; the measured
    // unit's ids are never remapped, so this is the id list).
    final paramIn = Map<String, dynamic>.of(setting);
    paramIn['channel_origin'] = [for (final c in channels) c.code];
    final outputResponse = await _call(
      'POST',
      'GetEpgOutput.php',
      form: flattenNaviForm('i_param', paramIn),
      credentials: creds,
      digest: digest,
    );
    _diag(DiagCategory.regzaEpg,
        'GetEpgOutput status=${outputResponse.statusCode}');
    final output = _decode(outputResponse, 'regza-epg:GetEpgOutput');
    final guide = parseRegzaEpgGuide(output, setting);
    _diag(DiagCategory.regzaEpg,
        'guide channels=${guide.channels.length} programs=${guide.programCount} start=${guide.startTime.toUtc().toIso8601String()}');
    return guide;
  }

  /// The long description of one programme.
  Future<RegzaEpgDetail> fetchDetail({
    required String programId,
    required String areaCode,
    required String channelCode,
  }) async {
    final creds = await _requireCredentials();
    final digest = DigestHttp(
      client: _client,
      auth: DigestAuth(username: creds.username, password: creds.password),
    );
    _diag(DiagCategory.regzaEpg, 'fetchDetail program=$programId');
    final infoResponse = await _call(
      'POST',
      'GetDeviceSettingInfo.php',
      credentials: creds,
      digest: digest,
    );
    _decode(infoResponse, 'regza-epg:GetDeviceSettingInfo');
    final response = await _call(
      'POST',
      'GetEpgDetail.php',
      form: flattenNaviForm('i_param', {
        'program_id': programId,
        'area_code': areaCode,
        'channel_code': channelCode,
      }),
      credentials: creds,
      digest: digest,
    );
    final navi = _decode(response, 'regza-epg:GetEpgDetail');
    final detail = parseRegzaEpgDetail(navi);
    _diag(DiagCategory.regzaEpg,
        'detail title=${detail.title} desc=${detail.description?.length ?? 0} chars');
    return detail;
  }
}
