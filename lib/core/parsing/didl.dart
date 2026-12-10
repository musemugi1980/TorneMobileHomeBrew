/// DIDL-Lite parsing (plan 11.8 / 12.5).
library;

import 'package:xml/xml.dart';

import '../broadcast_text.dart';
import '../errors.dart';
import '../models/didl.dart';
import '../models/live_channel.dart';
import '../models/title.dart';
import '../transport/xml_util.dart';

/// Parses a DIDL-Lite document string (the `Result` of a Browse).
DidlDocument parseDidl(String xmlText, String source) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xmlText);
  } catch (e) {
    // Some firmware returns DIDL that is not well-formed
    // XML (PIX-BR310W 1.0.1 puts raw double quotes inside
    // the res protocolInfo attribute; design section 12).
    // Fall back to a regex extraction in the same shape;
    // only when that finds nothing is the document
    // rejected.
    final fallback = _parseDidlFallback(xmlText);
    if (fallback.containers.isEmpty && fallback.items.isEmpty) {
      throw NasneError.parse(source, cause: e);
    }
    return fallback;
  }
  final root = doc.rootElement;
  if (root.name.local != 'DIDL-Lite') {
    throw NasneError.parse(source, cause: 'root element is not <DIDL-Lite>');
  }

  final containers = <DidlContainer>[];
  for (final el in childElements(root, 'container')) {
    containers.add(DidlContainer(
      id: el.getAttribute('id') ?? '',
      parentId: el.getAttribute('parentID') ?? '',
      title: normalizeBroadcastText(childText(el, 'title') ?? ''),
      childCount: int.tryParse(el.getAttribute('childCount') ?? ''),
    ));
  }

  final items = <DidlItem>[];
  for (final el in childElements(root, 'item')) {
    items.add(_parseItem(el));
  }
  return DidlDocument(containers: containers, items: items);
}

DidlItem _parseItem(XmlElement el) {
  final properties = <String, String>{};
  final resList = <TitleRes>[];
  String? description;
  String? longDescription;
  String? channelName;
  int? channelNr;
  int? cogCount;

  for (final child in el.childElements) {
    final qualified = child.name.qualified;
    final text = child.innerText;
    switch (child.name.local) {
      case 'res':
        resList.add(_parseRes(child));
      case 'description':
        description = normalizeBroadcastText(text);
        properties[qualified] = text;
      case 'longDescription':
        // Two entries exist (synopsis / credits); keep both, joined.
        longDescription = longDescription == null
            ? normalizeBroadcastText(text)
            : '$longDescription\n${normalizeBroadcastText(text)}';
        properties.putIfAbsent(qualified, () => text);
      case 'channelName':
        channelName = normalizeBroadcastText(text);
        properties[qualified] = text;
      case 'channelNr':
        channelNr = int.tryParse(text.trim());
        properties[qualified] = text;
      case 'COGCount':
        cogCount = int.tryParse(text.trim());
        properties[qualified] = text;
      default:
        properties.putIfAbsent(qualified, () => text);
    }
  }

  return DidlItem(
    id: el.getAttribute('id') ?? '',
    parentId: el.getAttribute('parentID') ?? '',
    title: normalizeBroadcastText(childText(el, 'title') ?? ''),
    date: properties['dc:date'],
    description: description,
    longDescription: longDescription,
    channelName: channelName,
    channelNr: channelNr,
    copyCountRemaining: cogCount,
    res: resList,
    properties: properties,
  );
}

/// Whether [item] is a live channel item: its upnp:class
/// carries the videoBroadcast subclass (measured on the
/// XA401 and the REGZA DBR-T1007, 2026-12-10:
/// `object.item.videoItem.videoBroadcast`; plain recordings
/// are `object.item.videoItem` without the suffix).
bool isLiveChannelItem(DidlItem item) =>
    (item.properties['upnp:class'] ?? '').contains('videoBroadcast');

/// Converts one LiveTuner DIDL item into a [LiveChannel]
/// (plan 39). The channel identity rides in the item id's query
/// (`ch?nid=7880&tsid=7880&svid=de00`, hex — the same space as
/// `channelListGet`'s decimal ids, verified in the live survey;
/// the XA401 writes the same parameters with '_' separators,
/// `ch?nid=7fe0_tsid=7fe0_svid=400`, measured 2026-12-10);
/// the current programme's genre and scheduled times ride in the
/// `upnp:` properties the generic item parse retains.
LiveChannel liveChannelFromDidl(DidlItem item) {
  int? hexParam(String name) {
    final q = item.id.indexOf('?');
    if (q < 0) return null;
    // The pair separator is '&' on the nasne and '_' on the
    // XA401 (measured: `ch?nid=7fe0_tsid=7fe0_svid=400`,
    // 2026-12-10); the values are hex in both forms, so
    // splitting on either is unambiguous.
    for (final pair in item.id.substring(q + 1).split(RegExp(r'[&_]'))) {
      final eq = pair.indexOf('=');
      if (eq > 0 && pair.substring(0, eq) == name) {
        return int.tryParse(pair.substring(eq + 1), radix: 16);
      }
    }
    return null;
  }

  // PIXELA items carry the identity as at: elements instead of
  // the id query (measured on the SB-TV06-WRIP:
  // at:networkID / at:transportStreamID / at:serviceID, hex
  // with a 0x prefix).
  int? atProp(String key) {
    final raw = item.properties[key];
    if (raw == null) return null;
    final text = raw.trim();
    return int.tryParse(
        text.startsWith('0x') || text.startsWith('0X')
            ? text.substring(2)
            : text,
        radix: 16);
  }

  DateTime? timeProp(String key) {
    final raw = item.properties[key];
    return raw == null ? null : DateTime.tryParse(raw.trim());
  }

  return LiveChannel(
    id: item.id,
    bandId: item.parentId,
    networkId: hexParam('nid') ?? atProp('at:networkID'),
    transportStreamId: hexParam('tsid') ?? atProp('at:transportStreamID'),
    serviceId: hexParam('svid') ?? atProp('at:serviceID'),
    channelName: item.channelName,
    channelNr: item.channelNr,
    genre: item.properties['upnp:genre'],
    programTitle: item.title,
    description: item.description,
    longDescription: item.longDescription,
    programStart: timeProp('upnp:scheduledStartTime'),
    programEnd: timeProp('upnp:scheduledEndTime'),
    res: item.res,
  );
}

TitleRes _parseRes(XmlElement el) => _buildRes(
      url: el.innerText.trim(),
      protocolInfo: el.getAttribute('protocolInfo') ?? '',
      durationText: el.getAttribute('duration'),
      cleartextText: el.getAttribute('dlna:cleartextSize') ??
          el.getAttribute('cleartextSize'),
      sizeText: el.getAttribute('size'),
    );

TitleRes _buildRes({
  required String url,
  required String protocolInfo,
  String? durationText,
  String? cleartextText,
  String? sizeText,
}) {
  String? protocolParam(String name) {
    final m = RegExp('$name=([^;:]*)').firstMatch(protocolInfo);
    return m?.group(1);
  }

  Duration? duration;
  if (durationText != null) {
    final parts = durationText.split(':');
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final s = double.tryParse(parts[2]);
      if (h != null && m != null && s != null) {
        duration = Duration(
          hours: h,
          minutes: m,
          seconds: s.floor(),
          milliseconds: ((s - s.floor()) * 1000).round(),
        );
      }
    }
  }

  String? quality;
  final uri = Uri.tryParse(url);
  if (uri != null) quality = uri.queryParameters['quality'];

  return TitleRes(
    url: url,
    protocolInfo: protocolInfo,
    dtcpHost: protocolParam('DTCP1HOST'),
    dtcpPort: int.tryParse(protocolParam('DTCP1PORT') ?? ''),
    duration: duration,
    cleartextSize: int.tryParse(cleartextText ?? ''),
    size: int.tryParse(sizeText ?? ''),
    quality: quality,
  );
}

/// The regex fallback for DIDL that is not well-formed
/// XML (design section 12; the same approach as the
/// tunerctl reference). Attribute values are cut out
/// with a naive pattern, so a value carrying raw quotes
/// (the broken protocolInfo) comes out truncated — the
/// fields the app reads (the X-atd1 marker early in
/// protocolInfo, the res URL text, duration / size
/// attributes) survive it, as verified against the real
/// PIX-BR310W listing.
DidlDocument _parseDidlFallback(String xmlText) {
  final containers = <DidlContainer>[];
  final items = <DidlItem>[];
  final blockRe =
      RegExp(r'<(item|container)\s([^>]*)>(.*?)</\1>', dotAll: true);
  for (final m in blockRe.allMatches(xmlText)) {
    final attrs = _fallbackAttrs(m.group(2)!);
    final body = m.group(3)!;
    if (m.group(1) == 'container') {
      containers.add(DidlContainer(
        id: attrs['id'] ?? '',
        parentId: attrs['parentID'] ?? '',
        title: normalizeBroadcastText(_fallbackTitle(body)),
        childCount: int.tryParse(attrs['childCount'] ?? ''),
      ));
    } else {
      items.add(_fallbackItem(attrs, body));
    }
  }
  return DidlDocument(containers: containers, items: items);
}

Map<String, String> _fallbackAttrs(String text) {
  final out = <String, String>{};
  for (final m in RegExp(r'([\w:.-]+)="([^"]*)"').allMatches(text)) {
    out.putIfAbsent(m.group(1)!, () => _unescapeXml(m.group(2)!));
  }
  return out;
}

String _fallbackTitle(String body) {
  for (final m
      in RegExp(r'<([\w:.-]+)(?:\s[^>]*)?>([^<]*)</[\w:.-]+>', dotAll: true)
          .allMatches(body)) {
    if (m.group(1)!.split(':').last == 'title') {
      return _unescapeXml(m.group(2)!);
    }
  }
  return '';
}

DidlItem _fallbackItem(Map<String, String> attrs, String body) {
  final properties = <String, String>{};
  final resList = <TitleRes>[];
  String? title;
  String? description;
  String? longDescription;
  String? channelName;
  int? channelNr;
  int? cogCount;

  for (final m in RegExp(r'<res\b([^>]*)>([^<]*)</res>', dotAll: true)
      .allMatches(body)) {
    final resAttrs = _fallbackAttrs(m.group(1)!);
    resList.add(_buildRes(
      url: _unescapeXml(m.group(2)!).trim(),
      protocolInfo: resAttrs['protocolInfo'] ?? '',
      durationText: resAttrs['duration'],
      cleartextText:
          resAttrs['dlna:cleartextSize'] ?? resAttrs['cleartextSize'],
      sizeText: resAttrs['size'],
    ));
  }

  for (final m
      in RegExp(r'<([\w:.-]+)(?:\s[^>]*)?>([^<]*)</[\w:.-]+>', dotAll: true)
          .allMatches(body)) {
    final qualified = m.group(1)!;
    final local = qualified.split(':').last;
    if (local == 'res') continue;
    final text = _unescapeXml(m.group(2)!);
    switch (local) {
      case 'title':
        title = normalizeBroadcastText(text);
        properties[qualified] = text;
      case 'description':
        description = normalizeBroadcastText(text);
        properties[qualified] = text;
      case 'longDescription':
        longDescription = longDescription == null
            ? normalizeBroadcastText(text)
            : '$longDescription\n${normalizeBroadcastText(text)}';
        properties.putIfAbsent(qualified, () => text);
      case 'channelName':
        channelName = normalizeBroadcastText(text);
        properties[qualified] = text;
      case 'channelNr':
        channelNr = int.tryParse(text.trim());
        properties[qualified] = text;
      case 'COGCount':
        cogCount = int.tryParse(text.trim());
        properties[qualified] = text;
      default:
        properties.putIfAbsent(qualified, () => text);
    }
  }

  return DidlItem(
    id: attrs['id'] ?? '',
    parentId: attrs['parentID'] ?? '',
    title: title ?? '',
    date: properties['dc:date'],
    description: description,
    longDescription: longDescription,
    channelName: channelName,
    channelNr: channelNr,
    copyCountRemaining: cogCount,
    res: resList,
    properties: properties,
  );
}

/// XML entity decoding for the fallback parser (the
/// strict parser decodes these itself). `&amp;` is
/// decoded last so an escaped escape stays literal.
String _unescapeXml(String text) {
  var out = text
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");
  out = out.replaceAllMapped(RegExp(r'&#(x[0-9a-fA-F]+|\d+);'), (m) {
    final body = m.group(1)!;
    final code = body.startsWith('x')
        ? int.tryParse(body.substring(1), radix: 16)
        : int.tryParse(body);
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
  return out.replaceAll('&amp;', '&');
}
