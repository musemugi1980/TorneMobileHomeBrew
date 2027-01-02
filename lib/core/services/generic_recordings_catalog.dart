/// The recordings list walk for generic DTCP-IP devices
/// (docs/generic-dtcp-live-design.md section 0), and the choice
/// of what to play from a listed recording (section 9).
///
/// The recordings library shares the ContentDirectory tree
/// with the live bands, and its shape differs per maker: on
/// the measured XA401 the recordings sit directly in the
/// `0/rec` container (title 録画一覧); the REGZA DBR-T1007
/// nests them four levels down (root/video/ → HDD → 録画番組
/// → すべて, with genre and per-series containers beside the
/// all-recordings one). The walk descends breadth-first and
/// treats a container whose first page holds non-live items
/// as a recordings leaf; among the leaves the all-recordings
/// view wins — by title (すべて, then 録画一覧), then by the
/// first page's item count — so a per-series or genre leaf is
/// only ever the fallback. Containers holding live channel
/// items are bands, not branches: the walk never descends
/// into them.
library;

import '../errors.dart';
import '../models/device.dart';
import '../models/didl.dart';
import '../models/title.dart';
import '../parsing/didl.dart';
import '../transport/soap_transport.dart';
import 'interfaces.dart';
import 'metadata.dart';

/// The deepest container level below the root the recordings
/// walk descends; the root's children are level 1. The
/// measured devices nest their recordings at levels 1 (XA401)
/// and 4 (DBR-T1007).
const int genericRecordingsMaxDepth = 4;

/// The most Browse calls one walk performs — the same
/// defensive bound as the live band walk.
const int genericRecordingsMaxBrowses = 64;

/// Finds the container that lists a device's recordings:
/// the all-recordings leaf of the walk described above, or
/// null when the tree holds no recordings leaf.
Future<DidlContainer?> findRecordingsContainer(
  DlnaMetadataService metadata, {
  String rootId = '0',
}) async {
  var browses = 0;
  Future<DidlDocument?> browsePage(String id) async {
    if (browses >= genericRecordingsMaxBrowses) return null;
    browses++;
    return metadata.browsePage(id);
  }

  final leaves = <(DidlContainer, int)>[];
  final root = await browsePage(rootId);
  if (root == null) return null;
  if (root.items.any((item) => !isLiveChannelItem(item))) {
    return DidlContainer(id: rootId, parentId: '', title: '');
  }
  var level = root.containers;
  for (
    var depth = 1;
    level.isNotEmpty && depth <= genericRecordingsMaxDepth;
    depth++
  ) {
    final next = <DidlContainer>[];
    for (final container in level) {
      final page = await browsePage(container.id);
      if (page == null) break;
      final recordings = page.items
          .where((item) => !isLiveChannelItem(item))
          .length;
      if (recordings > 0) {
        leaves.add((container, recordings));
      } else if (page.items.isEmpty && depth < genericRecordingsMaxDepth) {
        next.addAll(page.containers);
      }
      // A container holding only live channel items is a
      // band: not a leaf, and not descended into.
    }
    level = next;
  }
  if (leaves.isEmpty) return null;
  for (final title in ['すべて', '録画一覧']) {
    for (final leaf in leaves) {
      if (leaf.$1.title == title) return leaf.$1;
    }
  }
  var best = leaves.first;
  for (final leaf in leaves.skip(1)) {
    if (leaf.$2 > best.$2) best = leaf;
  }
  return best.$1;
}

/// The resource a listed recording plays from: its original
/// among the DTCP-IP ones, or null when it offers none.
TitleRes? genericRecordingRes(DidlItem item) => [
  for (final res in item.res)
    if (res.protocolInfo.toLowerCase().contains('application/x-dtcp1')) res,
].originalRes;

final RegExp _timeSeekOperation = RegExp(r'DLNA\.ORG_OP=1[01]');

/// The recording's length when it can only be moved by time: the
/// device advertises the DLNA time seek but no cleartext size, so
/// the byte-based seek has nothing to work from. Null otherwise.
Duration? genericTimeSeekDuration(TitleRes res) {
  final duration = res.duration;
  if (res.cleartextSize != null ||
      duration == null ||
      duration <= Duration.zero ||
      !_timeSeekOperation.hasMatch(res.protocolInfo)) {
    return null;
  }
  return duration;
}

/// The ContentDirectory root, where the folder view starts.
const String genericRecordingsRootId = '0';

/// GenericRecordingsCatalogService implementation: describe
/// the registered device afresh, walk to the recordings
/// container, and read it fully (all pages).
class BrowseGenericRecordingsCatalogService
    implements GenericRecordingsCatalogService {
  BrowseGenericRecordingsCatalogService({
    required this.registration,
    required this.discovery,
    SoapTransport? soap,
  }) : _soap = soap ?? SoapTransport();

  final RegisteredGenericDtcp registration;
  final GenericDtcpDiscoveryService discovery;
  final SoapTransport _soap;

  Future<DlnaMetadataService> _metadata() async {
    final device =
        await discovery.describe(Uri.parse(registration.descriptionUrl));
    final cdsUrl = device.controlUrl(contentDirectoryServiceType);
    if (cdsUrl == null) {
      throw NasneError.validation(
        'generic:recordings',
        'ContentDirectory service is missing',
      );
    }
    return DlnaMetadataService(soap: _soap, controlUrl: cdsUrl);
  }

  @override
  Future<DidlDocument> browseFolder(String folderId) async {
    final full = await (await _metadata()).browse(folderId);
    final bands = {for (final band in registration.liveBands) band.containerId};
    return DidlDocument(
      containers: [
        for (final container in full.containers)
          if (!bands.contains(container.id)) container,
      ],
      items: [
        for (final item in full.items)
          if (!isLiveChannelItem(item)) item,
      ],
    );
  }

  @override
  Future<List<DidlItem>> listRecordings() async {
    final metadata = await _metadata();
    final container = await findRecordingsContainer(metadata);
    if (container == null) return const [];
    final full = await metadata.browse(container.id);
    return [
      for (final item in full.items)
        if (!isLiveChannelItem(item)) item,
    ];
  }
}
