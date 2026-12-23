/// The REGZA reservation service (docs/regza-reservation-design.md):
/// the official web UI ネットdeナビ's PHP API under /torunavi/,
/// behind HTTP Digest authentication. Measured end to end on a
/// DBR-T1007 on 2026-12-23 (list / create / delete round trip);
/// the write calls reproduce the verified reference scripts'
/// exact sequence — the dialog-initialisation call that opens
/// the unit's edit session first, then the form POST — because
/// a write without it is refused with result 24
/// (ERR_EXCLUSIVE).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../errors.dart';
import '../models/device.dart';
import '../models/regza_schedule.dart';
import '../transport/digest_auth.dart';
import 'regza_navi_credentials.dart';

/// One navi HTTP round trip: returns the status and body. The
/// seam for tests; the default goes through [DigestHttp] with
/// the stored credentials.
typedef RegzaNaviCall = Future<RegzaNaviResponse> Function(
  String method,
  String path, {
  Map<String, String>? query,
  Map<String, String>? form,
});

class RegzaNaviResponse {
  const RegzaNaviResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

/// The outcome of a write call. `result` 0 is a plain success;
/// 3–9 are success with a device warning (the programme was
/// not found so the reservation was stored as time-based, a
/// conflict, the carry-out limit — torunavi.js's table). Any
/// other result is thrown as a [NasneError] instead.
class RegzaWriteResult {
  const RegzaWriteResult({
    required this.result,
    required this.reason,
    this.schid,
  });

  final int result;
  final String reason;

  /// The id the unit assigned (create only).
  final String? schid;

  bool get isWarning => result >= 3 && result <= 9;
}

class RegzaNaviScheduleService {
  RegzaNaviScheduleService({
    required this.registration,
    required this.credentialStore,
    http.Client? client,
    this.naviCall,
  }) : _client = client ?? http.Client();

  final RegisteredGenericDtcp registration;
  final RegzaNaviCredentialStore credentialStore;
  final http.Client _client;

  /// The HTTP seam (tests); null uses the Digest default.
  final RegzaNaviCall? naviCall;

  String get _base => 'http://${registration.host}/torunavi';

  Map<String, String> get _headers => {
        'Accept': 'text/plain, */*; q=0.01',
        'X-Requested-With': 'XMLHttpRequest',
        'Referer': '$_base/torunavi.html',
      };

  /// Runs one call through the seam or the Digest default.
  /// [credentials] is only consulted by the default path.
  Future<RegzaNaviResponse> _call(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? form,
    RegzaNaviCredentials? credentials,
    DigestHttp? digest,
  }) async {
    if (naviCall != null) {
      return naviCall!(method, path, query: query, form: form);
    }
    final creds = credentials;
    if (creds == null) {
      throw NasneError.validation(
        'regza-navi:auth',
        'ネットdeナビの資格情報が未設定です',
      );
    }
    final http_ = digest ??
        DigestHttp(
          client: _client,
          auth: DigestAuth(username: creds.username, password: creds.password),
        );
    final url = Uri.parse('$_base/$path').replace(queryParameters: query);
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
      throw NasneError.unreachable('regza-navi:$path', cause: e);
    }
  }

  /// Loads the stored credentials or throws the validation
  /// error the UI turns into the "set credentials" guidance.
  Future<RegzaNaviCredentials> _requireCredentials() async {
    final creds = await credentialStore.load(registration.udn);
    if (creds == null) {
      throw NasneError.validation(
        'regza-navi:auth',
        'ネットdeナビの資格情報が未設定です',
      );
    }
    return creds;
  }

  /// Decodes a navi JSON body to its `NETdeNAVI` object,
  /// mapping transport and device errors onto [NasneError].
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
    return navi;
  }

  /// Every reservation on the unit, in start order.
  Future<List<RegzaSchedule>> listSchedules() async {
    final creds = await _requireCredentials();
    final digest = DigestHttp(
      client: _client,
      auth: DigestAuth(username: creds.username, password: creds.password),
    );
    final response = await _call(
      'GET',
      'LoadReserveList.php',
      query: {'_': '${DateTime.now().millisecondsSinceEpoch}'},
      credentials: creds,
      digest: digest,
    );
    final navi = _decode(response, 'regza-navi:LoadReserveList');
    _throwOnDeviceResult(navi, 'regza-navi:LoadReserveList');
    return parseRegzaSchedules(navi);
  }

  /// Every channel the unit knows, in the device's order.
  /// Terrestrial entries carry names; BS / CS names are empty
  /// on the measured unit.
  Future<List<RegzaChannel>> listChannels() async {
    final creds = await _requireCredentials();
    final response = await _call('GET', 'LoadChannelList.php',
        credentials: creds);
    final navi = _decode(response, 'regza-navi:LoadChannelList');
    _throwOnDeviceResult(navi, 'regza-navi:LoadChannelList');
    return parseRegzaChannels(navi);
  }

  /// Opens the unit's edit session for [schId] ('0' for a new
  /// reservation) and returns the editor options the response
  /// carries. The call itself is the point — it sends the
  /// 録画予約編集通知 to the recorder; without a preceding one
  /// the write calls are refused (design section 1.2). The
  /// write methods below call it themselves, immediately
  /// before their POST, exactly as the verified scripts did;
  /// the create form calls it on open to fill its folder and
  /// repeat choices.
  Future<RegzaEditorOptions> openEditor(String schId) async {
    final creds = await _requireCredentials();
    final response = await _call(
      'GET',
      'LoadDialogInitializationData.php',
      query: {'schId': schId},
      credentials: creds,
    );
    final navi = _decode(response, 'regza-navi:LoadDialogInitializationData');
    _throwOnDeviceResult(navi, 'regza-navi:LoadDialogInitializationData');
    return RegzaEditorOptions.fromJson(navi);
  }

  /// Creates a manual reservation. Runs the edit-session call
  /// first (schId=0), then the form POST, in the verified
  /// order. The unit may store different times than requested
  /// (design section 1.4); callers re-read the list and show
  /// the stored values.
  Future<RegzaWriteResult> createSchedule(NewRegzaSchedule schedule) async {
    final creds = await _requireCredentials();
    final digest = DigestHttp(
      client: _client,
      auth: DigestAuth(username: creds.username, password: creds.password),
    );
    await _call(
      'GET',
      'LoadDialogInitializationData.php',
      query: {'schId': '0'},
      credentials: creds,
      digest: digest,
    );
    final response = await _call(
      'POST',
      'DoReserve.php',
      form: buildRegzaCreateForm(schedule),
      credentials: creds,
      digest: digest,
    );
    final navi = _decode(response, 'regza-navi:DoReserve');
    return _writeResult(navi, 'regza-navi:DoReserve');
  }

  /// Deletes [schedule]. The form is rebuilt from the listed
  /// item (the endpoint takes the full item, not just the id),
  /// preceded by the edit-session call for that id.
  Future<RegzaWriteResult> deleteSchedule(RegzaSchedule schedule) async {
    final creds = await _requireCredentials();
    final digest = DigestHttp(
      client: _client,
      auth: DigestAuth(username: creds.username, password: creds.password),
    );
    await _call(
      'GET',
      'LoadDialogInitializationData.php',
      query: {'schId': schedule.id},
      credentials: creds,
      digest: digest,
    );
    final response = await _call(
      'POST',
      'DeleteReserve.php',
      form: buildRegzaDeleteForm(schedule),
      credentials: creds,
      digest: digest,
    );
    final navi = _decode(response, 'regza-navi:DeleteReserve');
    return _writeResult(navi, 'regza-navi:DeleteReserve');
  }

  /// The read endpoints carry a `result` field only on error
  /// (the web UI checks it the same way); a nonzero one is a
  /// device refusal, mapped like a write result.
  void _throwOnDeviceResult(Map<String, dynamic> navi, String source) {
    final result = navi['result'];
    if (result is num && result != 0) {
      throw _resultError(result.toInt(), navi, source);
    }
  }

  RegzaWriteResult _writeResult(Map<String, dynamic> navi, String source) {
    final result = (navi['result'] as num? ?? -1).toInt();
    final reason = (navi['reason'] as String?) ?? '';
    if (result == 0 || (result >= 3 && result <= 9)) {
      final schid = navi['schid'];
      return RegzaWriteResult(
        result: result,
        reason: reason,
        schid: schid == null ? null : '$schid',
      );
    }
    throw _resultError(result, navi, source);
  }

  NasneError _resultError(
    int result,
    Map<String, dynamic> navi,
    String source,
  ) {
    final reason = (navi['reason'] as String?) ?? '';
    if (result == 24 || reason == 'ERR_EXCLUSIVE') {
      return NasneError(
        category: NasneErrorCategory.webapi,
        source: source,
        messageKey: 'error.regzaExclusive',
        code: '$result',
        detail: reason,
      );
    }
    return NasneError(
      category: NasneErrorCategory.webapi,
      source: source,
      messageKey: 'error.webapi',
      code: '$result',
      detail: reason,
    );
  }
}

/// The `reserveInfo[...]` form of a create POST, in the exact
/// field set the official UI sends (captured 2026-12-23 and
/// verified against the unit).
Map<String, String> buildRegzaCreateForm(NewRegzaSchedule schedule) {
  final channel = schedule.channel;
  return {
    'reserveInfo[id]': '',
    'reserveInfo[exec]': '1',
    'reserveInfo[option]': '2',
    'reserveInfo[eventname]': schedule.title,
    'reserveInfo[network]': '${channel.network}',
    'reserveInfo[chnum]': '${int.tryParse(channel.channelNumber) ?? 0}',
    'reserveInfo[branchnum]': '0',
    'reserveInfo[branchexists]': '0',
    'reserveInfo[ch]': channel.channelNumber,
    'reserveInfo[repeat]': '${schedule.repeatMask}',
    'reserveInfo[datetime]':
        '${schedule.start.millisecondsSinceEpoch ~/ 1000}',
    'reserveInfo[duration]': '${schedule.durationSeconds}',
    'reserveInfo[conflictstart]': '0',
    'reserveInfo[conflictend]': '0',
    'reserveInfo[drive_id]': '${schedule.driveId}',
    'reserveInfo[folder_id]': '${schedule.folderId}',
    'reserveInfo[recmode]': '0',
    'reserveInfo[mochidashi]': '0',
    'reserveInfo[video_es]': '0',
    'reserveInfo[audio_es]': '0',
    'reserveInfo[data_es]': '0',
    'reserveInfo[recording]': '0',
  };
}

/// The `reserveInfo[...]` form of a delete POST: the listed
/// item's own values, with the fields the UI zeroes on delete
/// (drive / folder / recmode and the ES flags) sent as 0 —
/// the verified script's construction.
Map<String, String> buildRegzaDeleteForm(RegzaSchedule schedule) {
  final raw = schedule.raw;
  String field(String key, String fallback) {
    final value = raw[key];
    return value == null ? fallback : '$value';
  }

  return {
    'reserveInfo[id]': schedule.id,
    'reserveInfo[exec]': field('exec', '1'),
    'reserveInfo[option]': field('option', '2'),
    'reserveInfo[eventname]': schedule.title,
    'reserveInfo[network]': field('network', '0'),
    'reserveInfo[chnum]':
        '${int.tryParse(schedule.channelNumber) ?? 0}',
    'reserveInfo[branchnum]': '0',
    'reserveInfo[branchexists]': '0',
    'reserveInfo[ch]': schedule.channelNumber,
    'reserveInfo[repeat]': field('repeat', '0'),
    'reserveInfo[datetime]': field('datetime', '0'),
    'reserveInfo[duration]': field('duration', '0'),
    'reserveInfo[conflictstart]': field('conflictstart', '0'),
    'reserveInfo[conflictend]': field('conflictend', '0'),
    'reserveInfo[drive_id]': '0',
    'reserveInfo[folder_id]': '0',
    'reserveInfo[recmode]': '0',
    'reserveInfo[mochidashi]': '0',
    'reserveInfo[video_es]': '0',
    'reserveInfo[audio_es]': '0',
    'reserveInfo[data_es]': '0',
    'reserveInfo[recording]': field('recording', '0'),
  };
}
