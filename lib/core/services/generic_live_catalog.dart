/// The live band walk and catalog for generic DTCP-IP
/// devices (docs/generic-dtcp-live-design.md section 4).
///
/// The band layout differs per maker, so the walk assumes no
/// fixed container path: it descends the container tree
/// breadth-first and treats every container that directly
/// holds live channel items as a band. On the measured XA401
/// the bands sit directly under the root (0/tb / 0/bs /
/// 0/remux); the REGZA DBR-T1007 nests them three levels down
/// (root/video/ → LIVE_TUNER/ → TB/). A container holding
/// channels is a band and is not descended into, so the walk
/// stays on the live side of the tree — the recordings
/// library that shares it is never entered beyond the depth
/// bound.
///
/// Traversal reads only the first page of each container,
/// and the band locations it finds are remembered in the
/// registration record: the catalog goes straight to the
/// remembered bands on later opens and walks only when
/// nothing is remembered (or a remembered band no longer
/// serves channels). Even the first-page walk is slow on a
/// real recorder — every Browse is a device round trip and
/// the tree carries the whole library — so it must not be
/// the per-open cost (field reports, 2026-12-10).
library;

import '../errors.dart';
import '../models/device.dart';
import '../models/didl.dart';
import '../models/live_channel.dart';
import '../parsing/didl.dart';
import '../transport/soap_transport.dart';
import 'interfaces.dart';
import 'metadata.dart';

/// The deepest container level below the root the band walk
/// descends; the root's children are level 1. The measured
/// devices nest their bands at levels 1 (XA401) and 3
/// (DBR-T1007). Deeper shapes are unmeasured.
const int genericLiveBandMaxDepth = 3;

/// The most Browse calls one walk performs — a defensive
/// bound for wide unmeasured trees. The measured devices
/// need well under twenty.
const int genericLiveBandMaxBrowses = 64;

/// Walks the container tree under [rootId] breadth-first
/// and returns the band containers in device order (each
/// level in listed order). A container whose first page
/// holds live channel items is a band; a container holding
/// non-channel items is a library leaf and is not descended
/// into; a container holding only sub-containers is a
/// branch and the walk descends.
Future<List<DidlContainer>> browseLiveBandContainers(
  DlnaMetadataService metadata, {
  String rootId = '0',
}) async {
  final bands = <DidlContainer>[];
  var browses = 0;
  Future<DidlDocument?> browsePage(String id) async {
    if (browses >= genericLiveBandMaxBrowses) return null;
    browses++;
    return metadata.browsePage(id);
  }

  final root = await browsePage(rootId);
  if (root == null) return bands;
  var level = root.containers;
  for (
    var depth = 1;
    level.isNotEmpty && depth <= genericLiveBandMaxDepth;
    depth++
  ) {
    final next = <DidlContainer>[];
    for (final container in level) {
      final page = await browsePage(container.id);
      if (page == null) return bands;
      if (page.items.any(isLiveChannelItem)) {
        bands.add(container);
      } else if (page.items.isEmpty && depth < genericLiveBandMaxDepth) {
        next.addAll(page.containers);
      }
      // A container holding non-channel items is a library
      // leaf: not a band, and not descended into.
    }
    level = next;
  }
  return bands;
}

/// Reads one band container fully (all pages) into a
/// [LiveBand]: the complete channel list.
Future<LiveBand> _readBand(
  DlnaMetadataService metadata,
  String containerId,
  String title,
) async {
  final full = await metadata.browse(containerId);
  return LiveBand(
    containerId: containerId,
    title: title,
    channels: [
      for (final item in full.items)
        if (isLiveChannelItem(item)) liveChannelFromDidl(item),
    ],
  );
}

/// Walks the tree and reads every band fully: the catalog's
/// fallback when no band locations are remembered.
Future<List<LiveBand>> browseLiveBands(
  DlnaMetadataService metadata, {
  String rootId = '0',
}) async {
  final containers = await browseLiveBandContainers(metadata, rootId: rootId);
  return [
    for (final container in containers)
      await _readBand(metadata, container.id, container.title),
  ];
}

/// LiveCatalogService implementation for generic DTCP-IP
/// devices: describe the registered device afresh (its
/// stored description URL is the way back), then read the
/// bands — directly from the remembered locations when the
/// registration carries them, by the walk otherwise.
class GenericLiveCatalogService implements LiveCatalogService {
  GenericLiveCatalogService({
    required this.registration,
    required this.discovery,
    SoapTransport? soap,
  }) : _soap = soap ?? SoapTransport();

  final RegisteredGenericDtcp registration;
  final GenericDtcpDiscoveryService discovery;
  final SoapTransport _soap;

  /// [onWalked] is awaited with the bands when the walk ran
  /// (the remembered locations were missing or stale), so
  /// the caller can refresh the registration record's
  /// remembered locations from them before the bands are
  /// handed to the UI.
  @override
  Future<List<LiveBand>> listLiveChannels({
    Future<void> Function(List<LiveBand> bands)? onWalked,
  }) async {
    final device =
        await discovery.describe(Uri.parse(registration.descriptionUrl));
    final cdsUrl = device.controlUrl(contentDirectoryServiceType);
    if (cdsUrl == null) {
      throw NasneError.validation(
        'generic:live',
        'ContentDirectory service is missing',
      );
    }
    final metadata = DlnaMetadataService(soap: _soap, controlUrl: cdsUrl);
    final remembered = registration.liveBands;
    if (remembered.isNotEmpty) {
      final bands = <LiveBand>[];
      var allHit = true;
      for (final ref in remembered) {
        final band = await _readBand(metadata, ref.containerId, ref.title);
        if (band.channels.isEmpty) {
          allHit = false;
          break;
        }
        bands.add(band);
      }
      if (allHit) return bands;
      // A remembered band no longer serves channels: the
      // tree changed, so fall through to the walk.
    }
    final bands = await browseLiveBands(metadata);
    if (onWalked != null) await onWalked(bands);
    return bands;
  }
}
