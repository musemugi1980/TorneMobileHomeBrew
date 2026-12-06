/// The PIXELA `X_ScheduledRecording` item codec (design
/// section 10): parses the `<scheduleList>` / `<srs>` Result
/// documents and builds the `<recordScheduleParts>` Elements
/// for a create. The item shape is a device dialect of the
/// UPnP ScheduledRecording template, measured on the real
/// tuner (browse / create / delete all work without
/// pairing).
library;

import 'package:xml/xml.dart';

import '../errors.dart';
import '../models/pixela_schedule.dart';
import '../transport/xml_util.dart';

const String _source = 'pixela:schedules';

/// Parses a Browse (`<scheduleList>`) or Create (`<srs>`)
/// Result document into its items, in document order.
List<PixelaRecordSchedule> parsePixelaScheduleResult(String xmlText) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xmlText);
  } catch (e) {
    throw NasneError.parse(_source, cause: e);
  }
  return [
    for (final item in descendants(doc.rootElement, 'item'))
      _parseItem(item),
  ];
}

PixelaRecordSchedule _parseItem(XmlElement item) {
  String text(String name) => childText(item, name)?.trim() ?? '';
  int? hexOrNull(String name) {
    final t = text(name);
    return t.isEmpty ? null : _parseHex(t);
  }

  return PixelaRecordSchedule(
    id: item.getAttribute('id') ?? '',
    title: text('title'),
    label: text('label'),
    scheduleClass: text('class'),
    desiredPriority: text('desiredPriority'),
    desiredRecordQuality: text('desiredRecordQuality'),
    eventId: hexOrNull('scheduledEventID'),
    networkId: hexOrNull('scheduledNetworkID'),
    transportStreamId: hexOrNull('scheduledTransportStreamID'),
    serviceId: hexOrNull('scheduledServiceID'),
    objectType: text('objectType').isEmpty ? null : text('objectType'),
    start: _instantFromJstWall(text('scheduledStartDateTime')),
    durationSeconds: int.tryParse(text('scheduledDuration')) ?? 0,
    totalDesiredRecordCount:
        int.tryParse(text('totalDesiredRecordCount')) ?? 1,
    timeMigration: int.tryParse(text('timeMigration')) ?? 0,
    scheduleState: text('scheduleState'),
    currentRecordCount: int.tryParse(text('currentRecordCount')) ?? 0,
    failRecordCount: int.tryParse(text('failRecordCount')) ?? 0,
    failRecordState: text('failRecordState'),
    repeatDayOfTheWeek: _parseHex(text('repeatDayOfTheWeek')),
  );
}

int _parseHex(String text) {
  final t = text.trim();
  if (t.startsWith('0x') || t.startsWith('0X')) {
    return int.tryParse(t.substring(2), radix: 16) ?? 0;
  }
  return int.tryParse(t) ?? 0;
}

String _hex4(int value) =>
    '0x${value.toRadixString(16).padLeft(4, '0')}';

/// The device text is JST wall clock with no offset
/// (`2026-12-06T19:00:00`); the instant is the same fields
/// read as UTC, minus nine hours.
DateTime _instantFromJstWall(String text) {
  final naive = DateTime.parse(text);
  return DateTime.utc(naive.year, naive.month, naive.day, naive.hour,
          naive.minute, naive.second)
      .subtract(const Duration(hours: 9));
}

/// Inverse of [_instantFromJstWall]: the JST wall-clock
/// text for a true instant.
String _jstWallText(DateTime instant) {
  final wall = instant.toUtc().add(const Duration(hours: 9));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${wall.year.toString().padLeft(4, '0')}-${two(wall.month)}-'
      '${two(wall.day)}T${two(wall.hour)}:${two(wall.minute)}:'
      '${two(wall.second)}';
}

/// Builds the Elements fragment for an event-based create,
/// in exactly the shape the device accepted in the
/// measurement (design section 10.1): the writable fields
/// of a browsed item, with the fixed values the official
/// flow uses (quality `AVC-HI-RES`, priority `default`,
/// count 1, time migration on, the measured one-off repeat
/// value).
String buildPixelaScheduleElements({
  required String title,
  required int eventId,
  required int networkId,
  required int transportStreamId,
  required int serviceId,
  required String objectType,
  required DateTime start,
  required int durationSeconds,
}) {
  final fields = <String, String>{
    'title': title,
    'label': '',
    'class': 'epg',
    'desiredPriority': 'default',
    'desiredRecordQuality': 'AVC-HI-RES',
    'scheduledEventID': _hex4(eventId),
    'scheduledNetworkID': _hex4(networkId),
    'scheduledTransportStreamID': _hex4(transportStreamId),
    'scheduledServiceID': _hex4(serviceId),
    'arib:objectType': objectType,
    'scheduledStartDateTime': _jstWallText(start),
    'scheduledDuration': '$durationSeconds',
    'totalDesiredRecordCount': '1',
    'timeMigration': '1',
    'repeatDayOfTheWeek': '0x00000001',
  };
  final inner = fields.entries
      .map((e) => '<${e.key}>${escapeXmlText(e.value)}</${e.key}>')
      .join('\n');
  return '<recordScheduleParts>\n$inner\n</recordScheduleParts>';
}
