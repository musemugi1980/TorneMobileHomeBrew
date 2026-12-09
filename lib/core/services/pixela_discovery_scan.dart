/// PIXELA subnet-scan discovery (design section 18): a unicast
/// alternative to SSDP for environments where the SSDP search
/// does not reach the tuner — on multi-NIC machines the single
/// any-address multicast socket's egress interface is chosen by
/// the OS routing table, and a virtual or VPN interface winning
/// that choice means the M-SEARCH never reaches the physical
/// LAN. The nasne side carries the same insurance (plan 16.3);
/// this is its PIXELA counterpart.
///
/// The scan derives the /24 subnets of this device's own private
/// IPv4 addresses (every interface, so every attached LAN is
/// covered), probes every host for the measured description URL
/// (`http://<host>:49152/description.xml`, the manual-registration
/// path), and identifies candidates by the parsed description —
/// the same identification rule as SSDP discovery (the
/// X_AirTunerControl service, design section 2.1). There is no
/// cheaper probe to mirror the nasne WebAPI filter with: the
/// description fetch is both probe and identification, and port
/// 49152 is quiet enough on a home LAN that this costs nothing
/// extra in practice.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/device.dart';
import 'discovery.dart';
import 'discovery_scan.dart';
import 'interfaces.dart';
import 'pixela_registration.dart';

/// Discovery of PIXELA tuners by unicast subnet scan. See the
/// library comment.
class PixelaSubnetScanDiscoveryService implements PixelaDiscoveryService {
  PixelaSubnetScanDiscoveryService({
    http.Client? client,
    this.probeTimeout = const Duration(milliseconds: 800),
    this.concurrency = 64,
    SubnetBaseProvider? subnetBases,
    this._describer,
  })  : _client = client ?? http.Client(),
        _subnetBases = subnetBases ?? localSubnetBases;

  final http.Client _client;

  /// Used for [describe] (manual registration's transport);
  /// defaults to the SSDP service's `describe`, mirroring
  /// [SubnetScanDiscoveryService].
  final DiscoveryService? _describer;

  DiscoveryService get _describeService =>
      _describer ?? SsdpDiscoveryService(client: _client);

  /// Per-host probe timeout. One /24 sweep costs at most
  /// ceil(254 / [concurrency]) × [probeTimeout] (~3.2 s at the
  /// defaults); hosts that refuse or answer return far sooner.
  /// The bounds match the nasne scan (plan 16.3).
  final Duration probeTimeout;

  /// Number of hosts probed in parallel.
  final int concurrency;

  final SubnetBaseProvider _subnetBases;

  @override
  Future<List<NasneDevice>> discoverPixela({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    // [timeout] is the SSDP search window in the sibling
    // implementation; the scan is bounded by probeTimeout ×
    // batches instead and ignores it.
    //
    // Subnets are scanned one at a time and the scan stops at
    // the first subnet that yields a device — the nasne scan's
    // rule (plan 16.3), kept so dead virtual subnets do not add
    // their sweep time after a tuner has already been found.
    final bases = await _subnetBases();
    for (final base in bases) {
      final devices = await _scanSubnet(base);
      if (devices.isNotEmpty) return devices;
    }
    return const [];
  }

  Future<List<NasneDevice>> _scanSubnet(String base) async {
    final hosts = [for (var i = 1; i <= 254; i++) '$base.$i'];
    final devices = <NasneDevice>[];
    for (var start = 0; start < hosts.length; start += concurrency) {
      final batch = hosts.skip(start).take(concurrency);
      final results = await Future.wait([
        for (final host in batch) _probe(host),
      ]);
      for (final device in results) {
        if (device != null) devices.add(device);
      }
    }
    return devices;
  }

  /// Fetches the host's device description and returns it when
  /// it identifies as a PIXELA tuner. Anything else — no answer,
  /// a non-200 answer, an unparseable document, a non-PIXELA
  /// device — is simply not a candidate.
  Future<NasneDevice?> _probe(String host) async {
    final url = SoapPixelaRegistrationService.descriptionUrl(host);
    try {
      final resp = await _client.get(url).timeout(probeTimeout);
      if (resp.statusCode != 200) return null;
      final device = parseDeviceDescription(
        utf8.decode(resp.bodyBytes, allowMalformed: true),
        url,
      );
      return device.isPixela ? device : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<NasneDevice> describe(Uri location) =>
      _describeService.describe(location);
}

/// Runs every PIXELA discovery implementation in order and
/// merges their results, deduplicated by host — the shape of
/// [CompositeDiscoveryService] on the nasne side (plan 16.3).
/// The scan always runs, even when SSDP found something: a
/// tuner that stays silent on SSDP (or sits behind the wrong
/// multicast egress interface) is missed if the scan only runs
/// as a fallback. The settings screen shows its searching state
/// for the duration.
class CompositePixelaDiscoveryService implements PixelaDiscoveryService {
  const CompositePixelaDiscoveryService(this._chain);

  final List<PixelaDiscoveryService> _chain;

  @override
  Future<List<NasneDevice>> discoverPixela({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final byHost = <String, NasneDevice>{};
    for (final service in _chain) {
      final found = await service.discoverPixela(timeout: timeout);
      for (final device in found) {
        byHost.putIfAbsent(device.host, () => device);
      }
    }
    return byHost.values.toList();
  }

  @override
  Future<NasneDevice> describe(Uri location) => _chain.first.describe(location);
}
