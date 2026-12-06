/// A PIXELA recorded title (docs/pixela-support-design.md
/// section 11): one item of the tuner's recordings
/// container, as listed by ContentDirectory Browse. The
/// PIXELA counterpart of the nasne [RecordedTitle]; the
/// two devices' listings share nothing but the DIDL
/// envelope, so the model is separate.
///
/// Playback and deletion are unmeasured on this device
/// family, so the model carries display data only.
library;

import 'didl.dart';
import 'title.dart';

class PixelaRecording {
  const PixelaRecording({
    required this.id,
    required this.title,
    this.recordedAt,
    this.duration,
    this.sizeBytes,
    this.channelName,
    this.genre,
    this.description,
    this.res = const [],
  });

  /// The DIDL item id.
  final String id;
  final String title;

  /// The recording instant (DIDL `dc:date`), when the
  /// device reported one. Kept as the parsed instant;
  /// the value the device writes is local time.
  final DateTime? recordedAt;

  /// The first resource's duration, when reported.
  final Duration? duration;

  /// The first resource's size in bytes (its cleartext
  /// size when present, else the plain size attribute).
  final int? sizeBytes;

  final String? channelName;

  /// Genre text from DIDL `upnp:genre`.
  final String? genre;

  final String? description;

  /// The item's resources, kept for a future playback
  /// phase; nothing reads them yet.
  final List<TitleRes> res;
}

/// Converts one recordings-container DIDL item into a
/// [PixelaRecording]. Only the fields the device was
/// measured to report (design section 11.1) are read.
PixelaRecording pixelaRecordingFromDidl(DidlItem item) {
  // The main resource is the atDRM one when the item
  // offers it (design section 12), else the first.
  final mainRes = item.res.atdrmRes ??
      (item.res.isEmpty ? null : item.res.first);
  return PixelaRecording(
    id: item.id,
    title: item.title,
    recordedAt: item.date == null ? null : DateTime.tryParse(item.date!),
    duration: mainRes?.duration,
    sizeBytes: mainRes?.cleartextSize ?? mainRes?.size,
    channelName: item.channelName,
    genre: item.properties['upnp:genre'],
    description: item.description,
    res: item.res,
  );
}
