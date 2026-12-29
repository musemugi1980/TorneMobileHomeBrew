/// Device / registration / information models (plan 12.5).
library;

import 'dart:convert';

import '../json_util.dart';
import '../token.dart';

/// One UPnP service entry from a device description, with its control
/// URL already resolved to an absolute URL.
class UpnpServiceInfo {
  const UpnpServiceInfo({
    required this.serviceType,
    required this.controlUrl,
    this.scpdUrl,
    this.eventSubUrl,
  });

  final String serviceType;
  final Uri controlUrl;
  final Uri? scpdUrl;
  final Uri? eventSubUrl;
}

/// A UPnP device that answered discovery, identified by its description.
///
/// Identification as a nasne is by description content, not by SSDP
/// headers: the real device's SSDP response carries no USN for the DMS
/// device (plan 11.2), so the description is the source of truth.
/// serviceType URN of the PIXELA tuner control service. Its
/// presence in a description identifies a PIXELA tuner across all
/// model variants (docs/pixela-support-design.md section 2).
const String pixelaAirTunerControlServiceType =
    'urn:schemas-pixela.jp:service:X_AirTunerControl:1';

/// serviceType URN of the standard UPnP ContentDirectory service.
/// Its presence is what makes a media server a candidate generic
/// DTCP-IP device (docs/generic-dtcp-live-design.md section 2).
const String contentDirectoryServiceType =
    'urn:schemas-upnp-org:service:ContentDirectory:1';

class NasneDevice {
  const NasneDevice({
    required this.host,
    required this.descriptionUrl,
    required this.friendlyName,
    required this.modelName,
    required this.manufacturer,
    required this.udn,
    required this.services,
    this.serialNumber,
  });

  /// Host name / IP address the description was fetched from.
  final String host;

  final Uri descriptionUrl;
  final String friendlyName;
  final String modelName;
  final String manufacturer;
  final String udn;

  /// `<serialNumber>` from the description, when the device
  /// publishes one (PIXELA tuners do; nasne does not).
  final String? serialNumber;

  /// serviceType URN -> service info.
  final Map<String, UpnpServiceInfo> services;

  bool get isNasne => modelName == 'nasne';

  /// A PIXELA tuner is identified by the X_AirTunerControl
  /// service, not by a modelName list (design section 2.1).
  bool get isPixela => services.containsKey(pixelaAirTunerControlServiceType);

  /// A generic DTCP-IP device: a media server that is neither a
  /// nasne nor a PIXELA tuner but does expose a ContentDirectory
  /// (docs/generic-dtcp-live-design.md section 2). This is only
  /// the discovery filter; registration additionally proves a
  /// live band exists, so an unrelated media server (a PC share
  /// and the like) never becomes a registration.
  bool get isGenericDtcp =>
      !isNasne &&
      !isPixela &&
      services.containsKey(contentDirectoryServiceType);

  Uri? controlUrl(String serviceType) => services[serviceType]?.controlUrl;

  /// Builds a device handle for a manually entered address, using the
  /// measured fallback control URL forms (plan 12.2 / 12.3). Used when
  /// SSDP discovery is unavailable; the description can still be fetched
  /// and [DiscoveryService.describe] preferred whenever possible.
  factory NasneDevice.direct(String host) {
    Uri url(int port, String path) => Uri(
          scheme: 'http',
          host: host,
          port: port,
          path: path,
        );
    return NasneDevice(
      host: host,
      descriptionUrl: url(58888, '/'),
      friendlyName: 'nasne',
      modelName: 'nasne',
      manufacturer: '',
      udn: '',
      services: {
        'urn:schemas-xsrs-org:service:X_ScheduledRecording:2':
            UpnpServiceInfo(
          serviceType: 'urn:schemas-xsrs-org:service:X_ScheduledRecording:2',
          controlUrl: url(64230, '/XSRS'),
        ),
        'urn:schemas-s-bras-org:service:X_PvrControl:1': UpnpServiceInfo(
          serviceType: 'urn:schemas-s-bras-org:service:X_PvrControl:1',
          controlUrl: url(64230, '/X_PvrControl'),
        ),
        'urn:schemas-upnp-org:service:ContentDirectory:1': UpnpServiceInfo(
          serviceType: 'urn:schemas-upnp-org:service:ContentDirectory:1',
          controlUrl: url(58888, '/MediaServer_ContentDirectory/control'),
        ),
        'urn:schemas-upnp-org:service:ConnectionManager:1': UpnpServiceInfo(
          serviceType: 'urn:schemas-upnp-org:service:ConnectionManager:1',
          controlUrl: url(58888, '/MediaServer_ConnectionManager/control'),
        ),
      },
    );
  }
}

/// A registered nasne: what the app persists after a successful
/// PINVerify (plan 5.2 / 5.5). The PIN itself is never stored; it is
/// derived from [macAddr] on demand.
class RegisteredNasne {
  const RegisteredNasne({
    required this.host,
    required this.udn,
    required this.friendlyName,
    required this.macAddr,
    this.registeredAt,
  });

  final String host;
  final String udn;
  final String friendlyName;

  /// MAC address as returned by `status/networkIfInfoGet`
  /// (the PIN derivation source, plan 11.5).
  final String macAddr;

  final DateTime? registeredAt;

  String get pin => TokenProvider.derivePin(macAddr);

  TokenProvider get tokenProvider => TokenProvider(pin);

  Map<String, dynamic> toJson() => {
        'host': host,
        'udn': udn,
        'friendlyName': friendlyName,
        'macAddr': macAddr,
        if (registeredAt != null)
          'registeredAt': registeredAt!.toIso8601String(),
      };

  factory RegisteredNasne.fromJson(Map<String, dynamic> json) {
    return RegisteredNasne(
      host: reqString(json, 'host', 'store:RegisteredNasne'),
      udn: optString(json, 'udn') ?? '',
      friendlyName: optString(json, 'friendlyName') ?? 'nasne',
      macAddr: reqString(json, 'macAddr', 'store:RegisteredNasne'),
      registeredAt: switch (optString(json, 'registeredAt')) {
        null => null,
        final s => DateTime.tryParse(s),
      },
    );
  }
}

/// A registered PIXELA tuner: what the app persists after the
/// read-only `X_GetStateVersatile` check succeeds
/// (docs/pixela-support-design.md section 2.2). Holds no secrets;
/// pairing sessions live elsewhere (design section 3).
class RegisteredPixela {
  const RegisteredPixela({
    required this.host,
    required this.udn,
    required this.friendlyName,
    required this.modelName,
    this.serialNumber,
    this.registeredAt,
  });

  final String host;
  final String udn;
  final String friendlyName;
  final String modelName;
  final String? serialNumber;
  final DateTime? registeredAt;

  Map<String, dynamic> toJson() => {
        'host': host,
        'udn': udn,
        'friendlyName': friendlyName,
        'modelName': modelName,
        if (serialNumber != null) 'serialNumber': serialNumber,
        if (registeredAt != null)
          'registeredAt': registeredAt!.toIso8601String(),
      };

  factory RegisteredPixela.fromJson(Map<String, dynamic> json) {
    return RegisteredPixela(
      host: reqString(json, 'host', 'store:RegisteredPixela'),
      udn: optString(json, 'udn') ?? '',
      friendlyName:
          optString(json, 'friendlyName') ?? 'PIXELA Digital TV Tuner',
      modelName: optString(json, 'modelName') ?? '',
      serialNumber: optString(json, 'serialNumber'),
      registeredAt: switch (optString(json, 'registeredAt')) {
        null => null,
        final s => DateTime.tryParse(s),
      },
    );
  }
}

/// A registered generic DTCP-IP device: what the app persists
/// after the live-band Browse check succeeds
/// (docs/generic-dtcp-live-design.md sections 2 / 3). Holds no
/// secrets.
///
/// Unlike the PIXELA record, this one also persists the
/// description URL: a generic media-server stack has no single
/// measured description path (the XA401's description carries
/// no URLBase and only relative control URLs, measured
/// 2026-12-10), so the URL captured from the SSDP LOCATION at
/// discovery time is the only reliable way back to the device
/// for re-verification and, later, browsing and playback.
/// One live band's location on a generic DTCP-IP device: the
/// ContentDirectory container that holds its channels, as
/// found by the band walk. Remembered in the registration
/// record so the live catalog can go straight to the bands
/// instead of walking the container tree on every open —
/// the walk is slow on real recorders, whose trees carry
/// the whole recordings library (field reports, 2026-12-10).
class GenericLiveBandRef {
  const GenericLiveBandRef({required this.containerId, required this.title});

  final String containerId;
  final String title;

  Map<String, dynamic> toJson() => {
        'containerId': containerId,
        'title': title,
      };

  factory GenericLiveBandRef.fromJson(Map<String, dynamic> json) {
    return GenericLiveBandRef(
      containerId: reqString(json, 'containerId', 'store:GenericLiveBandRef'),
      title: optString(json, 'title') ?? '',
    );
  }
}

class RegisteredGenericDtcp {
  const RegisteredGenericDtcp({
    required this.host,
    required this.udn,
    required this.friendlyName,
    required this.modelName,
    required this.manufacturer,
    required this.descriptionUrl,
    this.serialNumber,
    this.registeredAt,
    this.liveBands = const [],
  });

  final String host;
  final String udn;
  final String friendlyName;
  final String modelName;
  final String manufacturer;

  /// The device description URL as discovered (SSDP LOCATION)
  /// or entered manually, kept verbatim.
  final String descriptionUrl;

  final String? serialNumber;
  final DateTime? registeredAt;

  /// The live band locations the band walk found, remembered
  /// at registration (and refreshed whenever a catalog walk
  /// runs). Empty when the record predates the field or no
  /// walk has completed yet; the catalog then walks once and
  /// fills it in.
  final List<GenericLiveBandRef> liveBands;

  /// Whether this device is a REGZA (Toshiba) unit, the gate
  /// for the ネットdeナビ reservation feature
  /// (docs/regza-reservation-design.md section 3-4). The
  /// comparison is on the description's manufacturer string,
  /// case-insensitively; the measured unit reports "TOSHIBA".
  bool get isRegza => manufacturer.trim().toUpperCase() == 'TOSHIBA';

  /// A copy of this record with the remembered band
  /// locations replaced.
  RegisteredGenericDtcp withLiveBands(List<GenericLiveBandRef> bands) {
    return RegisteredGenericDtcp(
      host: host,
      udn: udn,
      friendlyName: friendlyName,
      modelName: modelName,
      manufacturer: manufacturer,
      descriptionUrl: descriptionUrl,
      serialNumber: serialNumber,
      registeredAt: registeredAt,
      liveBands: bands,
    );
  }

  Map<String, dynamic> toJson() => {
        'host': host,
        'udn': udn,
        'friendlyName': friendlyName,
        'modelName': modelName,
        'manufacturer': manufacturer,
        'descriptionUrl': descriptionUrl,
        if (serialNumber != null) 'serialNumber': serialNumber,
        if (registeredAt != null)
          'registeredAt': registeredAt!.toIso8601String(),
        if (liveBands.isNotEmpty)
          'liveBands': [for (final band in liveBands) band.toJson()],
      };

  factory RegisteredGenericDtcp.fromJson(Map<String, dynamic> json) {
    return RegisteredGenericDtcp(
      host: reqString(json, 'host', 'store:RegisteredGenericDtcp'),
      udn: optString(json, 'udn') ?? '',
      friendlyName: optString(json, 'friendlyName') ?? '',
      modelName: optString(json, 'modelName') ?? '',
      manufacturer: optString(json, 'manufacturer') ?? '',
      descriptionUrl:
          reqString(json, 'descriptionUrl', 'store:RegisteredGenericDtcp'),
      serialNumber: optString(json, 'serialNumber'),
      registeredAt: switch (optString(json, 'registeredAt')) {
        null => null,
        final s => DateTime.tryParse(s),
      },
      liveBands: switch (json['liveBands']) {
        final List list => [
            for (final entry in list)
              if (entry is Map<String, dynamic>)
                GenericLiveBandRef.fromJson(entry),
          ],
        _ => const [],
      },
    );
  }
}

/// The longest viewer-chosen display name kept for a device.
const int nasneDisplayNameMaxLength = 64;

/// The stable key a viewer's display name for [reg] is stored
/// under: the UDN when the device reported one, else its MAC
/// address, else its host. Host alone would lose the name
/// when the device's address changes, so it is the last
/// resort. Display names live in their own key-value entry,
/// apart from the registration record itself (adopted from
/// tak's torne mobile HB KAI): a corrupt or unreadable names
/// value can only lose the names, never a registration.
String nasneDisplayNameKey(RegisteredNasne reg) {
  if (reg.udn.trim().isNotEmpty) return 'udn:${reg.udn.trim()}';
  if (reg.macAddr.trim().isNotEmpty) {
    return 'mac:${reg.macAddr.trim().toLowerCase()}';
  }
  return 'host:${reg.host.trim()}';
}

/// Normalises a viewer-entered display name: trimmed and
/// length-capped; empty means "no custom name".
String normalizeNasneDisplayName(String raw) {
  final trimmed = raw.trim();
  if (trimmed.length <= nasneDisplayNameMaxLength) return trimmed;
  return trimmed.substring(0, nasneDisplayNameMaxLength).trim();
}

/// Parses the stored display-names value (a JSON object of
/// key to name). Anything unreadable answers an empty map —
/// the names are a display convenience and their loss must
/// never take the registrations with them.
Map<String, String> parseNasneDisplayNames(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const {};
    return Map.unmodifiable({
      for (final entry in decoded.entries)
        if (entry.key.toString().isNotEmpty &&
            normalizeNasneDisplayName(entry.value.toString()).isNotEmpty)
          entry.key.toString(): normalizeNasneDisplayName(
            entry.value.toString(),
          ),
    });
  } catch (_) {
    return const {};
  }
}

String encodeNasneDisplayNames(Map<String, String> names) => jsonEncode({
  for (final entry in names.entries)
    if (normalizeNasneDisplayName(entry.value).isNotEmpty)
      entry.key: normalizeNasneDisplayName(entry.value),
});

/// The name [reg] is shown under: the viewer's display name
/// when one is set, else the name the device itself reports.
String resolveNasneDisplayName(
  RegisteredNasne reg,
  Map<String, String> displayNames,
) {
  final custom = displayNames[nasneDisplayNameKey(reg)]?.trim() ?? '';
  if (custom.isNotEmpty) return custom;
  final friendly = reg.friendlyName.trim();
  return friendly.isNotEmpty ? friendly : 'nasne';
}

/// The registrations whose display name, device name or host
/// contains [query] (case-insensitive). An empty query keeps
/// every registration. This only narrows what a list shows;
/// it never changes the selected device or merges devices.
List<RegisteredNasne> filterRegistrations(
  List<RegisteredNasne> registrations,
  Map<String, String> displayNames,
  String query,
) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return registrations;
  return [
    for (final reg in registrations)
      if (resolveNasneDisplayName(
            reg,
            displayNames,
          ).toLowerCase().contains(needle) ||
          reg.friendlyName.toLowerCase().contains(needle) ||
          reg.host.toLowerCase().contains(needle))
        reg,
  ];
}

/// Aggregated device information from the `status/*Get` reads (plan 12.5).
class DeviceInfo {
  const DeviceInfo({
    required this.name,
    required this.softwareVersion,
    this.backdatedVersion,
    this.currDate,
    this.areaIdentifierCode,
    this.pref,
    this.zipCode,
    this.finishSetup,
    this.updateExists,
  });

  final String name;
  final String softwareVersion;
  final String? backdatedVersion;

  /// Raw `currDate` string (ISO form) as returned by the device.
  final String? currDate;
  final String? areaIdentifierCode;
  final String? pref;
  final String? zipCode;
  final bool? finishSetup;
  final bool? updateExists;
}

/// One entry of `status/HDDListGet`.
///
/// Entries are told apart by [id]: id 0 is the internal drive and
/// any other id is an external one (plan 89.8). The response's
/// `internalFlag` does not follow its name — the internal drive
/// reports 0 and an external drive reported 1 — so [internal]
/// keeps the raw flag value and must not be used to tell the
/// drives apart (plan 116).
class HddEntry {
  const HddEntry({
    required this.id,
    required this.internal,
    required this.mounted,
    required this.registered,
  });

  final int id;

  /// Raw `internalFlag` value; inverted from its name (see the
  /// class doc). Use [id] to tell internal from external.
  final bool internal;
  final bool mounted;
  final bool registered;

  factory HddEntry.fromJson(Map<String, dynamic> json) {
    const src = 'webapi:/status/HDDListGet';
    return HddEntry(
      id: reqInt(json, 'id', src),
      internal: flag(json, 'internalFlag'),
      mounted: (optInt(json, 'mountStatus') ?? 0) != 0,
      registered: flag(json, 'registerFlag'),
    );
  }
}

/// Detail of one HDD from `status/HDDInfoGet` (sizes are bytes).
///
/// [serialNumber] identifies the physical drive; per plan section 7 it
/// must be masked in displays and records outside the device itself.
class HddInfo {
  const HddInfo({
    required this.id,
    required this.internal,
    required this.format,
    required this.name,
    this.vendorId,
    this.productId,
    this.serialNumber,
    required this.usedBytes,
    required this.freeBytes,
    required this.totalBytes,
  });

  final int id;
  final bool internal;
  final String format;
  final String name;
  final String? vendorId;
  final String? productId;
  final String? serialNumber;
  final int usedBytes;
  final int freeBytes;
  final int totalBytes;

  factory HddInfo.fromJson(Map<String, dynamic> json) {
    const src = 'webapi:/status/HDDInfoGet';
    return HddInfo(
      id: reqInt(json, 'id', src),
      internal: flag(json, 'internalFlag'),
      format: optString(json, 'format') ?? '',
      name: optString(json, 'name') ?? '',
      vendorId: optString(json, 'vendorID'),
      productId: optString(json, 'productID'),
      serialNumber: optString(json, 'serialNumber'),
      usedBytes: reqInt(json, 'usedVolumeSize', src),
      freeBytes: reqInt(json, 'freeVolumeSize', src),
      totalBytes: reqInt(json, 'totalVolumeSize', src),
    );
  }
}

/// `status/networkIfInfoGet` (plan 11.4). [macAddr] is the PIN source.
class NetworkInfo {
  const NetworkInfo({
    required this.macAddr,
    required this.ipv4Addr,
    this.gateway,
    this.subnetMask,
    this.primaryDns,
    this.secondaryDns,
    this.dhcpEnabled = false,
  });

  final String macAddr;
  final String ipv4Addr;
  final String? gateway;
  final String? subnetMask;
  final String? primaryDns;
  final String? secondaryDns;
  final bool dhcpEnabled;

  factory NetworkInfo.fromJson(Map<String, dynamic> json) {
    const src = 'webapi:/status/networkIfInfoGet';
    return NetworkInfo(
      macAddr: reqString(json, 'macAddr', src),
      ipv4Addr: reqString(json, 'ipv4Addr', src),
      gateway: optString(json, 'gateway'),
      subnetMask: optString(json, 'subnetMask'),
      primaryDns: optString(json, 'primaryDNS'),
      secondaryDns: optString(json, 'secondaryDNS'),
      dhcpEnabled: flag(json, 'enableDHCPFlag'),
    );
  }
}

/// `status/BCASInfoGet`. [cardId] identifies the B-CAS card; mask it in
/// displays and records (plan section 7 convention).
class BcasInfo {
  const BcasInfo({
    this.cardId,
    this.info,
    this.returnCode,
    this.status,
    this.sw,
  });

  final String? cardId;
  final String? info;
  final String? returnCode;
  final String? status;
  final String? sw;

  factory BcasInfo.fromJson(Map<String, dynamic> json) {
    return BcasInfo(
      cardId: optString(json, 'cardId'),
      info: optString(json, 'info'),
      returnCode: optString(json, 'returnCode'),
      status: optString(json, 'status'),
      sw: optString(json, 'sw'),
    );
  }
}

/// The requesting client's own registration record, as returned by
/// `status/requestClientInfoGet` (measured working in phase 0).
class ClientInfo {
  const ClientInfo({
    this.ipv4Addr,
    this.macAddr,
    this.registered = false,
    this.name,
    this.userAgent,
    this.lastAccessDate,
  });

  final String? ipv4Addr;
  final String? macAddr;
  final bool registered;
  final String? name;
  final String? userAgent;
  final String? lastAccessDate;

  factory ClientInfo.fromJson(Map<String, dynamic> json) {
    return ClientInfo(
      ipv4Addr: optString(json, 'ipv4Addr'),
      macAddr: optString(json, 'macAddr'),
      registered: flag(json, 'registerFlag'),
      name: optString(json, 'name'),
      userAgent: optString(json, 'userAgent'),
      lastAccessDate: optString(json, 'lastAccessDate'),
    );
  }
}
