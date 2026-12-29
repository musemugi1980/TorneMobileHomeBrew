/// Offloading the programme guide's CPU-bound stages to a
/// worker isolate (plan 189.2).
///
/// The version-table walk and the inflate + EIT parse of an
/// `EPGGet` response are pure functions of byte lists and the
/// channel list, but they walk the whole dataset: on the CS
/// form the version-table walk alone steps over the table
/// record by record, and a full guide inflates and parses
/// every section of eight days. Run on the UI isolate they
/// blocked it for seconds at startup and on guide display
/// (measured on the marukomemaster fork, plan 189 survey).
///
/// Both stages therefore run through [Isolate.run]. Only
/// plain data crosses the boundary — byte lists, [Channel]
/// rows and the resulting [EpgServiceRef] / [EpgGuide]
/// values, all immutable field-only objects — so nothing
/// needs a bespoke serialisation. The network fetches and
/// the persistent guide cache stay on the caller's isolate
/// (services/epg.dart); this file owns no I/O.
///
/// Each entry point has a synchronous twin used as the
/// fallback when the worker isolate cannot run: a guide
/// that arrives late is still better than no guide, and
/// the failure is reported through the returned stage
/// result / the caller's diagnostics instead of being
/// hidden.
library;

import 'dart:isolate';
import 'dart:typed_data';

import '../models/channel.dart';
import '../models/epg.dart';
import 'epg.dart';

/// The outcome of the version-table stage: the enumerated
/// services and the `EPGGet` request body built from them.
class EpgRequestPreparation {
  const EpgRequestPreparation({
    required this.services,
    required this.body,
    required this.offloaded,
  });

  final List<EpgServiceRef> services;
  final Uint8List body;

  /// Whether the stage actually ran on a worker isolate
  /// (false when it fell back to the synchronous twin).
  final bool offloaded;
}

/// The outcome of the response stage: the parsed guide,
/// already completed with the satellite channel columns
/// for the satellite bands.
class EpgResponseParse {
  const EpgResponseParse({required this.guide, required this.offloaded});

  final EpgGuide guide;
  final bool offloaded;
}

/// Arguments of the version-table worker. A single
/// field-only object keeps the [Isolate.run] closure free
/// of captured mutable state.
class _VersionWalkArgs {
  const _VersionWalkArgs(this.versionTable, this.channels, this.isSatellite);

  final Uint8List versionTable;
  final List<Channel> channels;
  final bool isSatellite;
}

List<EpgServiceRef> _walkVersionTable(_VersionWalkArgs args) =>
    args.isSatellite
        ? parseSatelliteEpgVersionServices(args.versionTable, args.channels)
        : parseEpgVersionServices(args.versionTable);

/// Enumerates the version table's services and builds the
/// `EPGGet` body on a worker isolate. Falls back to the
/// synchronous walk when the isolate fails to run.
Future<EpgRequestPreparation> prepareEpgRequestInIsolate(
  List<int> versionTable,
  List<Channel> channels, {
  required bool isSatellite,
}) async {
  final args = _VersionWalkArgs(
    versionTable is Uint8List
        ? versionTable
        : Uint8List.fromList(versionTable),
    channels,
    isSatellite,
  );
  try {
    final services = await Isolate.run(() => _walkVersionTable(args));
    return EpgRequestPreparation(
      services: services,
      body: buildEpgGetBody(services),
      offloaded: true,
    );
  } catch (_) {
    final services = _walkVersionTable(args);
    return EpgRequestPreparation(
      services: services,
      body: buildEpgGetBody(services),
      offloaded: false,
    );
  }
}

/// Arguments of the response worker.
class _ResponseParseArgs {
  const _ResponseParseArgs(this.raw, this.channels, this.broadcastingType);

  final Uint8List raw;
  final List<Channel> channels;
  final int broadcastingType;
}

EpgGuide _parseResponse(_ResponseParseArgs args) {
  final plain = inflateEpgResponse(args.raw);
  final parsed = parseEpgGuide(
    plain,
    args.channels,
    broadcastingType: args.broadcastingType,
  );
  return (args.broadcastingType == 3 || args.broadcastingType == 4)
      ? completeSatelliteEpgGuide(parsed, args.channels)
      : parsed;
}

/// Inflates and parses an `EPGGet` response on a worker
/// isolate (with the satellite completion applied for the
/// satellite bands). Falls back to the synchronous parse
/// when the isolate fails to run; a parse failure of the
/// payload itself propagates from either path.
Future<EpgResponseParse> parseEpgResponseInIsolate(
  List<int> raw,
  List<Channel> channels, {
  required int broadcastingType,
}) async {
  final args = _ResponseParseArgs(
    raw is Uint8List ? raw : Uint8List.fromList(raw),
    channels,
    broadcastingType,
  );
  try {
    final guide = await Isolate.run(() => _parseResponse(args));
    return EpgResponseParse(guide: guide, offloaded: true);
  } catch (_) {
    // Isolate.run also forwards a payload parse failure as
    // an error; re-running synchronously would only repeat
    // it, so only a spawn/transfer failure should reach
    // here in practice. The synchronous twin keeps the
    // outcome identical either way: its own parse error
    // propagates to the caller exactly as before.
    final guide = _parseResponse(args);
    return EpgResponseParse(guide: guide, offloaded: false);
  }
}
