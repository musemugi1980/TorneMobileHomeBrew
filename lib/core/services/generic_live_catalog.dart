/// LiveCatalogService implementation for generic DTCP-IP
/// devices (docs/generic-dtcp-live-design.md section 4).
///
/// The band layout differs per maker, so the catalog assumes
/// no fixed container path: it browses the root and treats
/// every child container that directly holds live channel
/// items as a band. On the measured XA401 those are
/// 0/tb / 0/bs / 0/remux. The recordings container (0/rec)
/// holds only sub-containers, so it never becomes a band and
/// its children are not walked — the catalog stays on the
/// live side of the tree, as the live-only scope requires.
library;

import '../errors.dart';
import '../models/device.dart';
import '../models/live_channel.dart';
import '../parsing/didl.dart';
import '../transport/soap_transport.dart';
import 'generic_registration.dart';
import 'interfaces.dart';
import 'metadata.dart';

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
    final root = await metadata.browse('0');
    final bands = <LiveBand>[];
    for (final container in root.containers) {
      final doc = await metadata.browse(container.id);
      final channels = [
        for (final item in doc.items)
          if (BrowseGenericDtcpRegistrationService.isLiveChannelItem(item))
            liveChannelFromDidl(item),
      ];
      if (channels.isEmpty) continue;
      bands.add(
        LiveBand(
          containerId: container.id,
          title: container.title,
          channels: channels,
        ),
      );
    }
    return bands;
  }
}
