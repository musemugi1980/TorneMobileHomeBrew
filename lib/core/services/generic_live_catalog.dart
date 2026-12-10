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
/// bound. Both readers share the band definition, the
/// bounds and the first-page traversal: the registration
/// proof ([hasLiveBand]) stops at the first band, and the
/// catalog ([browseLiveBands]) collects them all, reading
/// each band fully for its complete channel list. Neither
/// may wait on a recorder's whole library tree.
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

/// Walks the container tree under [rootId] and collects the
/// live bands in device order (breadth-first, each level in
/// listed order).
///
/// Traversal reads only the first page of each container:
/// a container whose first page holds live channel items is
/// a band, and only then is it read fully (the complete
/// channel list); a container holding non-channel items is
/// a library leaf and is not descended into; a container
/// holding only sub-containers is a branch and the walk
/// descends. Fully paging every container made the walk
/// crawl on the real DBR-T1007 (the recordings library and
/// the computed genre views share the tree; the TV tab never
/// finished loading, field report 2026-12-10) — with this
/// shape the whole walk is a handful of single calls plus
/// one full read per band.
Future<List<LiveBand>> browseLiveBands(
  DlnaMetadataService metadata, {
  String rootId = '0',
}) async {
  final bands = <LiveBand>[];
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
        // A band: read it fully for the complete channel
        // list (the first page only proves it is one).
        if (browses >= genericLiveBandMaxBrowses) return bands;
        browses++;
        final full = await metadata.browse(container.id);
        bands.add(
          LiveBand(
            containerId: container.id,
            title: container.title,
            channels: [
              for (final item in full.items)
                if (isLiveChannelItem(item)) liveChannelFromDidl(item),
            ],
          ),
        );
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

/// The registration proof's walk: breadth-first like
/// [browseLiveBands] over the same bounds, but reads only
/// the first page of each container and returns as soon as
/// one band is found. The full walk proved far too slow on
/// the real DBR-T1007 (its level-3 containers include the
/// recordings library and the computed genre views; the
/// registration button stayed disabled for the whole walk,
/// field report 2026-12-10), while the proof answers in
/// about ten Browse calls. The trade-off: a branch whose
/// child containers appear only beyond a container's first
/// page is missed — the measured devices list a handful of
/// containers per level, far under one page.
Future<bool> hasLiveBand(
  DlnaMetadataService metadata, {
  String rootId = '0',
}) async {
  var browses = 0;
  Future<DidlDocument?> browse(String id) async {
    if (browses >= genericLiveBandMaxBrowses) return null;
    browses++;
    return metadata.browsePage(id);
  }

  final root = await browse(rootId);
  if (root == null) return false;
  var level = root.containers;
  for (
    var depth = 1;
    level.isNotEmpty && depth <= genericLiveBandMaxDepth;
    depth++
  ) {
    final next = <DidlContainer>[];
    for (final container in level) {
      final doc = await browse(container.id);
      if (doc == null) return false;
      if (doc.items.any(isLiveChannelItem)) return true;
      if (depth < genericLiveBandMaxDepth) next.addAll(doc.containers);
    }
    level = next;
  }
  return false;
}

/// LiveCatalogService implementation for generic DTCP-IP
/// devices: describe the registered device afresh (its
/// stored description URL is the way back) and read the
/// bands with [browseLiveBands].
class GenericLiveCatalogService implements LiveCatalogService {
  GenericLiveCatalogService({
    required this.registration,
    required this.discovery,
    SoapTransport? soap,
  }) : _soap = soap ?? SoapTransport();

  final RegisteredGenericDtcp registration;
  final GenericDtcpDiscoveryService discovery;
  final SoapTransport _soap;

  @override
  Future<List<LiveBand>> listLiveChannels() async {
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
    return browseLiveBands(metadata);
  }
}
