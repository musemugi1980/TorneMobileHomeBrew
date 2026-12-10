/// GenericDtcpRegistrationService implementation
/// (docs/generic-dtcp-live-design.md sections 2 / 3).
///
/// Registration proof is a read-only ContentDirectory Browse
/// walk: the root's child containers are browsed one level down
/// and at least one must directly hold a live channel item.
/// Nothing on the device changes, and the persisted record
/// holds no secrets.
library;

import 'package:http/http.dart' as http;

import '../errors.dart';
import '../models/device.dart';
import '../models/didl.dart';
import '../transport/soap_transport.dart';
import 'discovery.dart';
import 'interfaces.dart';
import 'metadata.dart';

class BrowseGenericDtcpRegistrationService
    implements GenericDtcpRegistrationService {
  BrowseGenericDtcpRegistrationService({
    http.Client? client,
    SoapTransport? soap,
    GenericDtcpDiscoveryService? describer,
  })  : _soap = soap ?? SoapTransport(client: client),
        _describer = describer ?? SsdpDiscoveryService(client: client);

  final SoapTransport _soap;
  final GenericDtcpDiscoveryService _describer;

  /// Whether [item] is a live channel: a DIDL item whose
  /// upnp:class carries the videoBroadcast subclass (measured
  /// on the XA401, 2026-12-10:
  /// `object.item.videoItem.videoBroadcast`; plain recordings
  /// are `object.item.videoItem` without the suffix).
  static bool isLiveChannelItem(DidlItem item) =>
      (item.properties['upnp:class'] ?? '').contains('videoBroadcast');

  /// The live-band proof: browse the root, then each child
  /// container, and accept when a live channel item carrying at
  /// least one resource appears. A stack that puts channels
  /// directly under the root is covered by the same check.
  Future<bool> _hasLiveBand(NasneDevice device) async {
    final cdsUrl = device.controlUrl(contentDirectoryServiceType);
    if (cdsUrl == null) {
      throw NasneError.validation(
        'generic:register',
        'ContentDirectory service is missing',
      );
    }
    final metadata = DlnaMetadataService(soap: _soap, controlUrl: cdsUrl);
    bool hasChannel(DidlDocument doc) => doc.items
        .any((item) => isLiveChannelItem(item) && item.res.isNotEmpty);
    final root = await metadata.browse('0');
    if (hasChannel(root)) return true;
    for (final container in root.containers) {
      if (hasChannel(await metadata.browse(container.id))) return true;
    }
    return false;
  }

  @override
  Future<RegisteredGenericDtcp> register(NasneDevice device) async {
    if (!device.isGenericDtcp) {
      throw NasneError.validation(
        'generic:register',
        'not a generic DTCP-IP device (a nasne, a PIXELA tuner, '
            'or no ContentDirectory service)',
      );
    }
    // Throws NasneError (http / soapFault / unreachable) when the
    // device does not answer the Browse calls.
    if (!await _hasLiveBand(device)) {
      throw NasneError.validation(
        'generic:register',
        'no live band found (no videoBroadcast channel items)',
      );
    }
    return RegisteredGenericDtcp(
      host: device.host,
      udn: device.udn,
      friendlyName: device.friendlyName,
      modelName: device.modelName,
      manufacturer: device.manufacturer,
      descriptionUrl: device.descriptionUrl.toString(),
      serialNumber: device.serialNumber,
      registeredAt: DateTime.now(),
    );
  }

  @override
  Future<bool> verify(RegisteredGenericDtcp registration) async {
    final NasneDevice device;
    try {
      device =
          await _describer.describe(Uri.parse(registration.descriptionUrl));
    } on NasneError catch (e) {
      // Same discipline as the PIXELA verification: a device
      // that refuses the description read or answers with an
      // error is a failed verification; one that cannot be
      // reached at all is not a verification result.
      if (e.category == NasneErrorCategory.http ||
          e.category == NasneErrorCategory.parse) {
        return false;
      }
      rethrow;
    }
    if (!device.isGenericDtcp) return false;
    if (registration.udn.isNotEmpty &&
        device.udn.isNotEmpty &&
        device.udn != registration.udn) {
      return false;
    }
    try {
      return await _hasLiveBand(device);
    } on NasneError catch (e) {
      if (e.category == NasneErrorCategory.http ||
          e.category == NasneErrorCategory.soapFault) {
        return false;
      }
      rethrow;
    }
  }
}
