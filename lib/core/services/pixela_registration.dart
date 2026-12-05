/// PixelaRegistrationService implementation
/// (docs/pixela-support-design.md section 2.2).
///
/// Registration verification is a single read-only SOAP call,
/// `X_GetStateVersatile` on the X_AirTunerControl service, which
/// the device answers without pairing (measured). No state on
/// the device changes, and the persisted record holds no secrets.
library;

import 'package:http/http.dart' as http;

import '../errors.dart';
import '../models/device.dart';
import '../transport/soap_transport.dart';
import 'discovery.dart';
import 'interfaces.dart';

class SoapPixelaRegistrationService implements PixelaRegistrationService {
  SoapPixelaRegistrationService({
    http.Client? client,
    SoapTransport? soap,
    DiscoveryService? describer,
  })  : _soap = soap ?? SoapTransport(client: client),
        _describer = describer ?? SsdpDiscoveryService(client: client);

  final SoapTransport _soap;
  final DiscoveryService _describer;

  /// The measured description path for manual registration and
  /// re-verification (design section 2.2). No fallback form is
  /// fabricated when this does not answer.
  static Uri descriptionUrl(String host) => Uri(
        scheme: 'http',
        host: host,
        port: 49152,
        path: '/description.xml',
      );

  Future<void> _checkState(NasneDevice device) async {
    final controlUrl = device.controlUrl(pixelaAirTunerControlServiceType);
    if (controlUrl == null) {
      throw NasneError.validation(
        'pixela:register',
        'X_AirTunerControl service is missing',
      );
    }
    await _soap.call(
      controlUrl: controlUrl,
      serviceType: pixelaAirTunerControlServiceType,
      action: 'X_GetStateVersatile',
    );
  }

  @override
  Future<RegisteredPixela> register(NasneDevice device) async {
    if (!device.isPixela) {
      throw NasneError.validation(
        'pixela:register',
        'not a PIXELA tuner (X_AirTunerControl service is missing)',
      );
    }
    // Throws NasneError (http / soapFault / unreachable) when the
    // device does not answer the read-only state call.
    await _checkState(device);
    return RegisteredPixela(
      host: device.host,
      udn: device.udn,
      friendlyName: device.friendlyName,
      modelName: device.modelName,
      serialNumber: device.serialNumber,
      registeredAt: DateTime.now(),
    );
  }

  @override
  Future<bool> verify(RegisteredPixela registration) async {
    final NasneDevice device;
    try {
      device = await _describer.describe(descriptionUrl(registration.host));
    } on NasneError catch (e) {
      // A device that refuses the description read or answers
      // with an error is a failed verification; one that cannot
      // be reached at all is not a verification result.
      if (e.category == NasneErrorCategory.http ||
          e.category == NasneErrorCategory.parse) {
        return false;
      }
      rethrow;
    }
    if (!device.isPixela) return false;
    try {
      await _checkState(device);
      return true;
    } on NasneError catch (e) {
      if (e.category == NasneErrorCategory.http ||
          e.category == NasneErrorCategory.soapFault) {
        return false;
      }
      rethrow;
    }
  }
}
