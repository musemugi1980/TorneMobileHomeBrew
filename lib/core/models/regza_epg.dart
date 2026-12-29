/// REGZA programme guide models (docs/regza-reservation-
/// design.md, EPG phase): the shapes measured on a DBR-T1007's
/// ネットdeナビ /epg/ API on 2026-12-29.
///
/// The guide comes in windows: `GetEpgSetting.php` resolves the
/// request (network / area / date) into a parameter object, and
/// `GetEpgOutput.php` answers the programmes for a 240-minute
/// window starting at the resolved start time. Times in the
/// output are UTC ISO-8601 strings; rendering converts to JST
/// wall clock (ui/format.dart), as everywhere else. The unit
/// returns at most 8 channels per window on the measured unit
/// (terrestrial had 12 in the setting list) and no client-side
/// variation — channel selection, reordering, trimming — changed
/// that; the official web UI has the same behaviour (its channel
/// selection is fixed to "ALL", unimplemented upstream).
library;

/// One channel entry of the setting response: the unit's full
/// channel list for the network, in device order.
class RegzaEpgChannel {
  const RegzaEpgChannel({
    required this.code,
    required this.number,
    required this.name,
  });

  /// The device's channel code ("G7FE00400").
  final String code;

  /// The remote-control channel number string ("011").
  final String number;

  /// The station name, in the device's full-width notation.
  final String name;
}

/// One programme in a guide window.
class RegzaEpgProgram {
  const RegzaEpgProgram({
    required this.programId,
    required this.title,
    required this.start,
    required this.durationMinutes,
    this.genre,
    this.genreId = 0,
    this.rsvFlag = 0,
    this.rsvId,
  });

  /// The device's programme id (a long numeric string).
  final String programId;
  final String title;

  /// Start instant (absolute; the broadcast wall time is JST).
  final DateTime start;
  final int durationMinutes;
  DateTime get end => start.add(Duration(minutes: durationMinutes));

  /// The device's genre label ("国内ロック・ポップス"), when sent.
  final String? genre;

  /// The device's genre id (8020000 and the like). Its leading
  /// digit matches the ARIB genre level-1 in every measured
  /// pair (8020000 = 自然・動物・環境 → 8, 4000000 =
  /// 国内ロック・ポップス → 4), so [genreLevel1] reads it
  /// that way for the guide tile colour; the packing beyond
  /// the leading digit is not confirmed.
  final int genreId;
  int get genreLevel1 => genreId ~/ 1000000;

  /// Reservation marker from the unit: 0 = none. [rsvId] is the
  /// reservation's id when the programme is reserved.
  final int rsvFlag;
  final String? rsvId;
  bool get isReserved => rsvFlag != 0;
}

/// The programmes of one channel in a guide window.
class RegzaEpgChannelGuide {
  const RegzaEpgChannelGuide({
    required this.channel,
    required this.programs,
  });

  final RegzaEpgChannel channel;
  final List<RegzaEpgProgram> programs;
}

/// One fetched guide window.
class RegzaEpgGuide {
  const RegzaEpgGuide({
    required this.network,
    required this.areaCode,
    required this.startTime,
    required this.durationMinutes,
    required this.channels,
  });

  /// The network label the unit resolved ("地上").
  final String network;

  /// The area code the detail endpoint needs ("Y100000018").
  final String areaCode;

  /// The window start (absolute instant).
  final DateTime startTime;
  final int durationMinutes;
  DateTime get endTime => startTime.add(Duration(minutes: durationMinutes));

  final List<RegzaEpgChannelGuide> channels;

  int get programCount =>
      channels.fold(0, (sum, c) => sum + c.programs.length);
}

/// A programme's detail (GetEpgDetail.php): the long description
/// the guide window itself does not carry.
class RegzaEpgDetail {
  const RegzaEpgDetail({
    required this.programId,
    required this.title,
    this.description,
    this.genre,
    this.category,
    this.channelName,
    this.displayNumber,
  });

  final String programId;
  final String title;
  final String? description;
  final String? genre;
  final String? category;
  final String? channelName;

  /// The on-screen channel number label ("011"), when sent.
  final String? displayNumber;
}

String? _stringOrNull(Object? v) =>
    v is String && v.isNotEmpty ? v : null;

/// The unit sends some numbers as JSON strings (`top_duration`
/// is "240", measured) and others as JSON numbers; accept both.
int _intOrZero(Object? v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

String _stringOrEmpty(Object? v) => v is String ? v : '';

/// Parses the `GetEpgSetting.php` response's channel list.
List<RegzaEpgChannel> parseRegzaEpgChannels(Map<String, dynamic> navi) {
  final raw = navi['channel'];
  if (raw is! List) return const [];
  return [
    for (final entry in raw)
      if (entry is Map<String, dynamic>)
        RegzaEpgChannel(
          code: _stringOrEmpty(entry['channel_id']),
          number: _stringOrEmpty(entry['channel_no']),
          name: _stringOrEmpty(entry['channel_name']),
        ),
  ];
}

/// Parses a `GetEpgOutput.php` response into a guide window.
/// [settingNavi] is the setting response the output was fetched
/// with (channel names / order and the area code live there;
/// the output's own `letter` name is the fallback).
RegzaEpgGuide parseRegzaEpgGuide(
  Map<String, dynamic> outputNavi,
  Map<String, dynamic> settingNavi,
) {
  final channels = parseRegzaEpgChannels(settingNavi);
  final byCode = {for (final c in channels) c.code: c};
  final rawEpg = outputNavi['epg'];
  final guides = <RegzaEpgChannelGuide>[];
  if (rawEpg is List) {
    for (final entry in rawEpg) {
      if (entry is! Map<String, dynamic>) continue;
      final code = _stringOrEmpty(entry['channelCode']);
      final channel = byCode[code] ??
          RegzaEpgChannel(
            code: code,
            number: '',
            name: _stringOrEmpty(entry['letter']),
          );
      final programs = <RegzaEpgProgram>[];
      final rawPrograms = entry['programs'];
      if (rawPrograms is List) {
        for (final p in rawPrograms) {
          if (p is! Map<String, dynamic>) continue;
          final from = DateTime.tryParse(_stringOrEmpty(p['from']));
          if (from == null) continue;
          final rsvId = p['rsv_id'];
          programs.add(RegzaEpgProgram(
            programId: _stringOrEmpty(p['programId']),
            title: _stringOrEmpty(p['title']),
            start: from,
            durationMinutes: _intOrZero(p['duration']),
            genre: _stringOrNull(p['genre']),
            genreId: _intOrZero(p['genreId']),
            rsvFlag: _intOrZero(p['rsv_flag']),
            rsvId: rsvId == null ? null : '$rsvId',
          ));
        }
      }
      programs.sort((a, b) => a.start.compareTo(b.start));
      guides.add(RegzaEpgChannelGuide(channel: channel, programs: programs));
    }
  }
  // Keep the setting list's channel order for any channel the
  // output carried out of order.
  final order = {for (var i = 0; i < channels.length; i++) channels[i].code: i};
  guides.sort((a, b) => (order[a.channel.code] ?? 1 << 30)
      .compareTo(order[b.channel.code] ?? 1 << 30));
  final startRaw = _stringOrEmpty(outputNavi['top_start_time']);
  return RegzaEpgGuide(
    network: _stringOrEmpty(outputNavi['top_network']),
    areaCode: _stringOrEmpty(settingNavi['area_code']),
    startTime: DateTime.tryParse(startRaw) ??
        DateTime.tryParse(_stringOrEmpty(settingNavi['start_time'])) ??
        DateTime.now().toUtc(),
    durationMinutes: _intOrZero(outputNavi['top_duration']),
    channels: guides,
  );
}

/// Parses a `GetEpgDetail.php` response.
RegzaEpgDetail parseRegzaEpgDetail(Map<String, dynamic> navi) {
  return RegzaEpgDetail(
    programId: _stringOrEmpty(navi['programId']),
    title: _stringOrEmpty(navi['title']),
    description: _stringOrNull(navi['description']),
    genre: _stringOrNull(navi['genre']),
    category: _stringOrNull(navi['category']),
    channelName: _stringOrNull(navi['channelName']),
    displayNumber: _stringOrNull(navi['displayNumber']),
  );
}
