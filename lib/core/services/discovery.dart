/// DiscoveryService implementation: SSDP + device description
/// (plan 5.2 / 11.2 / 12.1).
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../errors.dart';
import '../models/device.dart';
import '../transport/ssdp_transport.dart';
import '../transport/xml_util.dart';
import 'interfaces.dart';

class SsdpDiscoveryService
    implements
        DiscoveryService,
        PixelaDiscoveryService,
        GenericDtcpDiscoveryService {
  SsdpDiscoveryService({
    SsdpTransport? ssdp,
    http.Client? client,
    MulticastLockGuard? lockGuard,
    this.httpTimeout = const Duration(seconds: 10),
  })  : _ssdp = ssdp ?? SsdpTransport(lockGuard: lockGuard),
        _client = client ?? http.Client();

  final SsdpTransport _ssdp;
  final http.Client _client;
  final Duration httpTimeout;

  static const String mediaServerSearchTarget =
      'urn:schemas-upnp-org:device:MediaServer:1';

  /// One SSDP search + description pass, keeping the devices
  /// [matches] accepts. Every discovery entry point is this same
  /// walk with a different identification filter; identification
  /// is always by description content, never by SSDP headers.
  Future<List<NasneDevice>> _discoverWhere(
    bool Function(NasneDevice device) matches, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final responses = await _ssdp.search(mediaServerSearchTarget,
        timeout: timeout);
    final locations = <String>{};
    for (final r in responses) {
      final loc = r.location;
      if (loc != null && loc.isNotEmpty) locations.add(loc);
    }
    final devices = <NasneDevice>[];
    for (final loc in locations) {
      try {
        final device = await describe(Uri.parse(loc));
        if (matches(device)) devices.add(device);
      } on NasneError {
        // Not a match (or gone): discovery skips it by design.
        continue;
      }
    }
    return devices;
  }

  @override
  Future<List<NasneDevice>> discover({
    Duration timeout = const Duration(seconds: 3),
  }) =>
      _discoverWhere((device) => device.isNasne, timeout: timeout);

  /// Discovers PIXELA tuners on the LAN: the same SSDP search and
  /// description parse as [discover], filtered by
  /// [NasneDevice.isPixela] instead of [NasneDevice.isNasne]
  /// (design section 2.1). This is the SSDP implementation only;
  /// the PIXELA subnet scan (design section 18) is a separate
  /// implementation, and the two are composed in the provider.
  @override
  Future<List<NasneDevice>> discoverPixela({
    Duration timeout = const Duration(seconds: 3),
  }) =>
      _discoverWhere((device) => device.isPixela, timeout: timeout);

  /// Discovers generic DTCP-IP media servers on the LAN: the
  /// same walk, filtered by [NasneDevice.isGenericDtcp]
  /// (docs/generic-dtcp-live-design.md section 2). The filter is
  /// deliberately wide — registration, not discovery, proves the
  /// device actually serves live channels.
  @override
  Future<List<NasneDevice>> discoverGeneric({
    Duration timeout = const Duration(seconds: 3),
  }) =>
      _discoverWhere((device) => device.isGenericDtcp,
          timeout: timeout);

  @override
  Future<NasneDevice> describeHost(String host) async {
    NasneError? lastError;
    for (final location in genericDescriptionCandidates(host)) {
      try {
        return await describe(location);
      } on NasneError catch (e) {
        lastError = e;
      }
    }
    throw lastError ??
        NasneError.unreachable(
          'ssdp:describeHost',
          cause: 'no description candidates',
        );
  }

  @override
  Future<NasneDevice> describe(Uri location) async {
    final http.Response resp;
    try {
      resp = await _client.get(location).timeout(httpTimeout);
    } catch (e) {
      throw NasneError.unreachable('ssdp:describe', cause: e);
    }
    if (resp.statusCode != 200) {
      throw NasneError.http(resp.statusCode, 'ssdp:describe');
    }
    return parseDeviceDescription(
        utf8.decode(resp.bodyBytes, allowMalformed: true), location);
  }
}

/// Description locations tried for a bare-host manual
/// registration, in order. Both are measured forms: the DiXiM
/// DMS location the REGZA DBR-T1007 answers SSDP with
/// (measured 2026-12-23), and the /description.xml form on
/// port 55200 the manual form has always shown as its example.
List<Uri> genericDescriptionCandidates(String host) => [
      Uri.parse('http://$host:55247/dms/'),
      Uri.parse('http://$host:55200/description.xml'),
    ];

/// Parses a UPnP device description document into a [NasneDevice].
/// Exposed for fixture tests; [location] is the URL the document was
/// fetched from and the base for resolving relative control URLs.
NasneDevice parseDeviceDescription(String xmlText, Uri location) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xmlText);
  } catch (e) {
    throw NasneError.parse('ssdp:describe', cause: e);
  }
  final deviceElement = firstDescendant(doc.rootElement, 'device');
  if (deviceElement == null) {
    throw NasneError.parse('ssdp:describe', cause: 'no <device> element');
  }
  String text(String name) => childText(deviceElement, name) ?? '';

  final services = <String, UpnpServiceInfo>{};
  final serviceList = firstChild(deviceElement, 'serviceList');
  if (serviceList != null) {
    for (final service in childElements(serviceList, 'service')) {
      final type = childText(service, 'serviceType');
      final control = childText(service, 'controlURL');
      if (type == null || control == null) continue;
      Uri? resolve(String? value) =>
          value == null ? null : location.resolve(value);
      services[type] = UpnpServiceInfo(
        serviceType: type,
        controlUrl: location.resolve(control),
        scpdUrl: resolve(childText(service, 'SCPDURL')),
        eventSubUrl: resolve(childText(service, 'eventSubURL')),
      );
    }
  }

  return NasneDevice(
    host: location.host,
    descriptionUrl: location,
    friendlyName: text('friendlyName'),
    modelName: text('modelName'),
    manufacturer: text('manufacturer'),
    udn: text('UDN'),
    services: services,
    serialNumber: childText(deviceElement, 'serialNumber'),
  );
}
