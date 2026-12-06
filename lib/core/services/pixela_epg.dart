/// The PIXELA programme guide (docs/pixela-support-design.md
/// section 9): fetches the tuner's per-TS EPG database over a
/// plain GET (no pairing) and converts it to the shared
/// [EpgGuide] model. Terrestrial only, like the live catalog;
/// view-only — the tuner's reservation surface is unmeasured.
library;

import 'package:http/http.dart' as http;

import '../atdrm/epg_db.dart';
import '../broadcast_text.dart';
import '../errors.dart';
import '../models/channel.dart';
import '../models/device.dart';
import '../models/epg.dart';
import '../models/live_channel.dart';

/// WebAPI numeric broadcasting type for terrestrial (the
/// [Channel] model's measured value; the app layer's
/// terrestrialBroadcastingType is the same number).
const int _terrestrialBroadcastingType = 2;

/// Fetches one EPG database file. The service's seam for tests;
/// the default performs the plain GET.
typedef PixelaEpgFetcher = Future<List<int>> Function(Uri url);

class PixelaEpgGuideService {
  PixelaEpgGuideService({
    required this.registration,
    http.Client? client,
    this.fetcher,
  }) : _client = client ?? http.Client();

  final RegisteredPixela registration;
  final http.Client _client;

  /// The fetch seam (tests); null performs the plain GET.
  final PixelaEpgFetcher? fetcher;

  /// The measured URL shape: one database per transport
  /// stream, the wave segment and the network id in lowercase
  /// hex (the channel items' at:epg URLs have exactly this
  /// form).
  Uri epgUrl(int networkId) => Uri.parse(
      'http://${registration.host}:49152/epg/tb/0x${networkId.toRadixString(16)}');

  Future<List<int>> _get(Uri url) async {
    if (fetcher != null) return fetcher!(url);
    final http.Response resp;
    try {
      resp = await _client
          .get(url, headers: {'Connection': 'close'})
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw NasneError.unreachable('pixela:epg', cause: e);
    }
    if (resp.statusCode != 200) {
      throw NasneError.http(resp.statusCode, 'pixela:epg');
    }
    return resp.bodyBytes;
  }

  /// Builds the guide for the terrestrial [channels] of the
  /// live catalog. A TS whose database cannot be fetched or
  /// parsed contributes its channels with no events; only when
  /// every TS fails does the fetch fail as a whole.
  Future<EpgGuide> fetchGuide(List<LiveChannel> channels) async {
    final identified = [
      for (final ch in channels)
        if (ch.networkId != null && ch.serviceId != null) ch,
    ];
    final byNetwork = <int, List<LiveChannel>>{};
    for (final ch in identified) {
      byNetwork.putIfAbsent(ch.networkId!, () => []).add(ch);
    }
    final eventsByChannel = <LiveChannel, List<EpgEvent>>{
      for (final ch in identified) ch: const [],
    };
    var failures = 0;
    for (final entry in byNetwork.entries) {
      final List<PixelaEpgRecord> records;
      try {
        final body = await _get(epgUrl(entry.key));
        records = PixelaEpgDatabase.parse(body,
                transportStreamId:
                    entry.value.first.transportStreamId ?? entry.key)
            .records;
      } catch (_) {
        failures++;
        continue;
      }
      for (final ch in entry.value) {
        eventsByChannel[ch] = [
          for (final r in records)
            if (r.serviceId == ch.serviceId)
              EpgEvent(
                eventId: r.eventId,
                start: r.start,
                duration: Duration(seconds: r.durationSec),
                title: r.title.isEmpty
                    ? null
                    : normalizeBroadcastText(r.title),
                description: r.description.isEmpty
                    ? null
                    : normalizeBroadcastText(r.description),
                // The record trailer's primary genre slot,
                // split into its ARIB level-1 / level-2
                // nibbles, like the nasne parser's events.
                genreLevel1:
                    r.primaryGenre == null ? null : r.primaryGenre! >> 4,
                genreLevel2:
                    r.primaryGenre == null ? null : r.primaryGenre! & 0xf,
              ),
        ];
      }
    }
    if (byNetwork.isNotEmpty && failures == byNetwork.length) {
      throw NasneError.unreachable('pixela:epg',
          cause: 'every TS database fetch failed');
    }
    return EpgGuide(
      broadcastingType: _terrestrialBroadcastingType,
      services: [
        for (final ch in identified)
          EpgServiceGuide(
            channel: Channel(
              broadcastingType: _terrestrialBroadcastingType,
              networkId: ch.networkId!,
              transportStreamId: ch.transportStreamId ?? ch.networkId!,
              serviceId: ch.serviceId!,
              // The catalog items are video broadcasts
              // (at:serviceType 0x0001 where present).
              serviceType: 1,
              channelNumber: ch.channelNr ?? 0,
              serviceName: ch.channelName ?? '',
            ),
            events: eventsByChannel[ch] ?? const [],
          ),
      ],
    );
  }
}
