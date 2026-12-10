/// GenericDtcpRegistrationService implementation
/// (docs/generic-dtcp-live-design.md sections 2 / 3).
///
/// Registration proof is the read-only ContentDirectory band
/// walk: at least one live band must exist. The walk also
/// locates every band, and the locations are remembered in
/// the registration record so later catalog reads skip the
/// walk entirely. Nothing on the device changes, and the
/// persisted record holds no secrets.
library;

import 'package:http/http.dart' as http;

import '../errors.dart';
import '../models/device.dart';
import '../models/didl.dart';
import '../transport/soap_transport.dart';
import 'discovery.dart';
import 'generic_live_catalog.dart';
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

  /// The live-band walk over [device]'s ContentDirectory:
  /// the band containers it finds (empty when the device
  /// serves no live channels).
  Future<List<DidlContainer>> _liveBandContainers(NasneDevice device) async {
    final cdsUrl = device.controlUrl(contentDirectoryServiceType);
    if (cdsUrl == null) {
      throw NasneError.validation(
        'generic:register',
        'ContentDirectory service is missing',
      );
    }
    final metadata = DlnaMetadataService(soap: _soap, controlUrl: cdsUrl);
    return browseLiveBandContainers(metadata);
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
    final bands = await _liveBandContainers(device);
    if (bands.isEmpty) {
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
      liveBands: [
        for (final band in bands)
          GenericLiveBandRef(containerId: band.id, title: band.title),
      ],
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
      return (await _liveBandContainers(device)).isNotEmpty;
    } on NasneError catch (e) {
      if (e.category == NasneErrorCategory.http ||
          e.category == NasneErrorCategory.soapFault) {
        return false;
      }
      rethrow;
    }
  }
}
