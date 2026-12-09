/// PIXELA recorded titles (docs/pixela-support-design.md
/// section 11): the recordings container of the tuner's
/// ContentDirectory, listed over Browse without pairing.
/// Playback is section 13; deletion (DestroyObject,
/// also without pairing) is section 14.
library;

import '../errors.dart';
import '../models/device.dart';
import '../models/pixela_recording.dart';
import '../parsing/didl.dart';
import '../transport/soap_transport.dart';
import 'interfaces.dart';
import 'pixela_registration.dart';

const String _contentDirectoryServiceType =
    'urn:schemas-upnp-org:service:ContentDirectory:1';

/// The recordings container's ObjectID when the root
/// listing does not name one (measured on the
/// SB-TV06-WRIP; design section 11.1).
const String pixelaRecordingsFallbackContainerId = '20';

class PixelaRecordingService {
  PixelaRecordingService({
    required this.registration,
    required this.discovery,
    SoapTransport? soap,
  }) : _soap = soap ?? SoapTransport();

  final RegisteredPixela registration;
  final PixelaDiscoveryService discovery;
  final SoapTransport _soap;

  static const int _pageSize = 100;

  Future<({String result, int total})> _browse(
    Uri cdsUrl,
    String objectId,
    String flag,
    int start,
  ) async {
    final resp = await _soap.call(
      controlUrl: cdsUrl,
      serviceType: _contentDirectoryServiceType,
      action: 'Browse',
      args: {
        'ObjectID': objectId,
        'BrowseFlag': flag,
        'Filter': '*',
        'StartingIndex': '$start',
        'RequestedCount': flag == 'BrowseDirectChildren' ? '$_pageSize' : '0',
        'SortCriteria': '',
      },
    );
    final result = resp.values['Result'];
    if (result == null) {
      throw NasneError.parse('pixela:recordings', cause: 'missing Result');
    }
    return (
      result: result,
      total: int.tryParse(resp.values['TotalMatches'] ?? '') ?? 0,
    );
  }

  /// The device's ContentDirectory control URL.
  Future<Uri> _cdsUrl() async {
    final device = await discovery.describe(
        SoapPixelaRegistrationService.descriptionUrl(registration.host));
    final cdsUrl = device.controlUrl(_contentDirectoryServiceType);
    if (cdsUrl == null) {
      throw NasneError.parse('pixela:recordings',
          cause: 'ContentDirectory service not in the description');
    }
    return cdsUrl;
  }

  /// Deletes one recording (design section 14): the
  /// measured DestroyObject, which the device accepts
  /// without pairing.
  Future<void> deleteRecording(String id) async {
    final cdsUrl = await _cdsUrl();
    await _soap.call(
      controlUrl: cdsUrl,
      serviceType: _contentDirectoryServiceType,
      action: 'DestroyObject',
      args: {'ObjectID': id},
    );
  }

  /// Every recording in the tuner's recordings
  /// container, newest first (by the reported recording
  /// date; undated items keep their listed order last).
  Future<List<PixelaRecording>> listRecordings() async {
    final cdsUrl = await _cdsUrl();
    var containerId = pixelaRecordingsFallbackContainerId;
    try {
      final root = await _browse(cdsUrl, '0', 'BrowseDirectChildren', 0);
      final doc = parseDidl(root.result, 'pixela:recordings');
      for (final container in doc.containers) {
        if (container.title.contains('録画')) {
          containerId = container.id;
          break;
        }
      }
    } on NasneError {
      // The measured fallback id stands.
    }
    final recordings = <PixelaRecording>[];
    var start = 0;
    while (true) {
      final page =
          await _browse(cdsUrl, containerId, 'BrowseDirectChildren', start);
      final doc = parseDidl(page.result, 'pixela:recordings');
      recordings.addAll(doc.items.map(pixelaRecordingFromDidl));
      start += doc.items.length;
      if (doc.items.isEmpty || start >= page.total) break;
    }
    recordings.sort((a, b) {
      final at = a.recordedAt;
      final bt = b.recordedAt;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });
    return recordings;
  }
}
