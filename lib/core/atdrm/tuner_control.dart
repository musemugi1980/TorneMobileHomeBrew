/// The X_AirTunerControl actions the live path uses
/// (docs/pixela-support-design.md sections 4 / 5): read the
/// transcode setting, tune, and read the OFDM lock state. All
/// three work without pairing (hardware-measured); the values
/// are read fresh from the device on every start, never assumed.
/// Section 17 adds the X_ExchangeInfo stream keep-alive, the
/// one action here that runs under a pairing session.
library;

import '../errors.dart';
import '../models/device.dart';
import '../transport/soap_transport.dart';

/// The device's transcode setting, verbatim (design section 4).
class PixelaTranscodeSetting {
  const PixelaTranscodeSetting({
    required this.resolution,
    required this.videoBitrate,
    required this.dualMono,
  });

  final String resolution;

  /// The full comma-separated bitrate list, as the device
  /// reports it (the stream query carries it whole).
  final String videoBitrate;

  /// The device's DualMonoral value. The stream query's
  /// dualMono is fixed to LL by measurement (design section 4);
  /// this field is kept for completeness of the read.
  final String dualMono;
}

class PixelaTunerControl {
  PixelaTunerControl({SoapTransport? soap}) : _soap = soap ?? SoapTransport();

  final SoapTransport _soap;

  Future<Map<String, String>> _call(
      Uri controlUrl, String action, Map<String, String> args) async {
    final resp = await _soap.call(
      controlUrl: controlUrl,
      serviceType: pixelaAirTunerControlServiceType,
      action: action,
      args: args,
    );
    return resp.values;
  }

  /// X_GetTranscodeSetting. The device returns its values
  /// regardless of the Mode argument (measured); 'live' is the
  /// mode this read serves.
  Future<PixelaTranscodeSetting> getTranscodeSetting(Uri controlUrl) async {
    final values = await _call(controlUrl, 'X_GetTranscodeSetting', {
      'Mode': 'live',
    });
    return PixelaTranscodeSetting(
      resolution: values['Resolution'] ?? '',
      videoBitrate: values['VideoBitrate'] ?? '',
      dualMono: values['DualMonoral'] ?? '',
    );
  }

  /// X_SetTuning with the frequency in MHz (measured:
  /// terrestrial ch27 = 557).
  Future<void> setTuning(
    Uri controlUrl, {
    required String broadcastWave,
    required int frequencyMHz,
  }) async {
    await _call(controlUrl, 'X_SetTuning', {
      'BroadcastWave': broadcastWave,
      'Frequency': '$frequencyMHz',
    });
  }

  /// X_GetOfdmTunerInfo's C/N value; null when the device did
  /// not report a parseable one. A nonzero C/N is the lock
  /// signal the measured flow polls for.
  ///
  /// Called with NO arguments: that is the measured-good form.
  /// The SCPD lists a BroadcastWave in-argument, but the real
  /// device faults (501 Action Failed) when it is sent
  /// (confirmed on the TV06, 2026-12-05).
  Future<double?> getOfdmCn(Uri controlUrl) async {
    final values = await _call(controlUrl, 'X_GetOfdmTunerInfo', {});
    return double.tryParse(values['Cn'] ?? '');
  }

  /// X_ExchangeInfo (design section 17): sends one
  /// ClientInformation built by the mutual-auth state
  /// machine and returns the device's ServerInformation
  /// for verification. The exchange itself is stateless
  /// here; the session state lives in AtdrmMutualAuth.
  Future<String> exchangeInfo(
      Uri controlUrl, String clientInformation) async {
    final values = await _call(controlUrl, 'X_ExchangeInfo', {
      'ClientInformation': clientInformation,
    });
    final server = values['ServerInformation'];
    if (server == null || server.isEmpty) {
      throw NasneError.parse('pixela:exchange-info',
          cause: 'missing ServerInformation');
    }
    return server;
  }
}
