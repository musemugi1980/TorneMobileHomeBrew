/// REGZA reservation models (docs/regza-reservation-design.md).
///
/// The shapes are the ones measured on a DBR-T1007's official
/// web UI (ネットdeナビ) on 2026-12-23: the JSON of
/// LoadReserveList.php / LoadChannelList.php /
/// LoadDialogInitializationData.php under /torunavi/.
/// Values the device sends as numbers arrive as JSON numbers;
/// `ch` is the zero-padded channel number string ("051").
library;

/// One channel from `LoadChannelList.php`.
///
/// [network] is the device's own numbering: 0 = terrestrial,
/// 1 = BS, 2 = CS. [name] is empty for BS / CS on the measured
/// unit (the list endpoint carries no satellite names).
class RegzaChannel {
  const RegzaChannel({
    required this.network,
    required this.channelNumber,
    required this.name,
    required this.networkId,
    required this.serviceId,
  });

  final int network;
  final String channelNumber;
  final String name;
  final int networkId;
  final int serviceId;

  /// Display label: the station name when the device gave one,
  /// the channel number otherwise.
  String get displayName => name.isNotEmpty ? name : channelNumber;
}

/// One reservation from `LoadReserveList.php`.
class RegzaSchedule {
  const RegzaSchedule({
    required this.id,
    required this.enabled,
    required this.option,
    required this.title,
    required this.network,
    required this.channelNumber,
    required this.repeatMask,
    required this.start,
    required this.durationSeconds,
    required this.recording,
    required this.raw,
  });

  /// The device's schedule id (the `schid` of the write calls).
  final String id;

  /// The `exec` flag: false is a skipped (disabled) reservation.
  final bool enabled;

  /// The raw `option` bits (0x01 = time-based, 0x10 = おまかせ;
  /// the reservations measured on the unit all carried 2).
  final int option;

  /// The `eventname`: for a manual reservation the unit fills
  /// in the programme name it resolved, so this is the stored
  /// title, not necessarily what the creator typed.
  final String title;

  /// 0 = terrestrial, 1 = BS, 2 = CS.
  final int network;

  /// Zero-padded channel number string ("051").
  final String channelNumber;

  /// Weekday repeat bitmask: Sun 1, Mon 2, Tue 4, Wed 8,
  /// Thu 16, Fri 32, Sat 64. Zero is a one-off reservation.
  final int repeatMask;

  /// The next (or current) recording start, device-local time.
  final DateTime start;
  final int durationSeconds;

  /// True while this reservation is being recorded.
  final bool recording;

  /// The list item exactly as decoded, kept so the delete call
  /// can rebuild the `reserveInfo[...]` form the device expects
  /// (DeleteReserve.php takes the full item, not just the id —
  /// measured 2026-12-23).
  final Map<String, dynamic> raw;

  DateTime get end => start.add(Duration(seconds: durationSeconds));

  bool get isRepeating => repeatMask != 0;

  factory RegzaSchedule.fromJson(Map<String, dynamic> json) {
    return RegzaSchedule(
      id: '${json['id']}',
      enabled: (json['exec'] as num? ?? 1) != 0,
      option: (json['option'] as num? ?? 0).toInt(),
      title: (json['eventname'] as String?) ?? '',
      network: (json['network'] as num? ?? 0).toInt(),
      channelNumber: (json['ch'] as String?) ?? '',
      repeatMask: (json['repeat'] as num? ?? 0).toInt(),
      start: DateTime.fromMillisecondsSinceEpoch(
        ((json['datetime'] as num? ?? 0).toInt()) * 1000,
      ),
      durationSeconds: (json['duration'] as num? ?? 0).toInt(),
      recording: (json['recording'] as num? ?? 0) != 0,
      raw: json,
    );
  }
}

/// A new manual (time-based) reservation to create.
class NewRegzaSchedule {
  const NewRegzaSchedule({
    required this.channel,
    required this.start,
    required this.durationSeconds,
    this.title = '',
    this.repeatMask = 0,
    this.driveId = 0,
    this.folderId = 0,
  });

  final RegzaChannel channel;
  final DateTime start;
  final int durationSeconds;

  /// May be empty: the unit fills in the programme name it
  /// resolves for the slot (measured 2026-12-23).
  final String title;

  /// A weekday bitmask, or one of the device's own presets
  /// (62 = Mon–Fri, 126 = Mon–Sat, 124 = Tue–Sat, 127 = daily)
  /// as offered by [RegzaEditorOptions.repeatPresets].
  final int repeatMask;

  final int driveId;
  final int folderId;
}

/// One repeat choice from the editor's `day_select`.
class RegzaRepeatPreset {
  const RegzaRepeatPreset({required this.mask, required this.label});

  final int mask;
  final String label;
}

/// One recording folder from the editor's `disc_select`.
class RegzaFolder {
  const RegzaFolder({required this.id, required this.name});

  final int id;
  final String name;
}

/// One recording drive from the editor's `disc_select`.
class RegzaDrive {
  const RegzaDrive({
    required this.id,
    required this.name,
    required this.folders,
  });

  final int id;
  final String name;
  final List<RegzaFolder> folders;
}

/// The editor options of `LoadDialogInitializationData.php`:
/// the repeat presets and the drives with their folders. The
/// response carries nothing else (file-verified 2026-12-23) —
/// in particular no draft reservation fields.
class RegzaEditorOptions {
  const RegzaEditorOptions({
    required this.repeatPresets,
    required this.drives,
  });

  final List<RegzaRepeatPreset> repeatPresets;
  final List<RegzaDrive> drives;

  factory RegzaEditorOptions.fromJson(Map<String, dynamic> json) {
    final selection = json['selectionInfo'] as Map<String, dynamic>?;
    final presets = <RegzaRepeatPreset>[];
    final daySelect = selection?['day_select'] as List<dynamic>?;
    if (daySelect != null) {
      for (final entry in daySelect) {
        if (entry is Map<String, dynamic>) {
          presets.add(RegzaRepeatPreset(
            mask: (entry['num'] as num? ?? 0).toInt(),
            label: (entry['str'] as String?) ?? '',
          ));
        }
      }
    }
    final drives = <RegzaDrive>[];
    final discSelect = selection?['disc_select'] as List<dynamic>?;
    if (discSelect != null) {
      for (final entry in discSelect) {
        if (entry is Map<String, dynamic>) {
          final folders = <RegzaFolder>[];
          final folderSelect = entry['folder_select'] as List<dynamic>?;
          if (folderSelect != null) {
            for (final folder in folderSelect) {
              if (folder is Map<String, dynamic>) {
                folders.add(RegzaFolder(
                  id: (folder['folder_id'] as num? ?? 0).toInt(),
                  name: (folder['str'] as String?) ?? '',
                ));
              }
            }
          }
          drives.add(RegzaDrive(
            id: (entry['drive_id'] as num? ?? 0).toInt(),
            name: (entry['str'] as String?) ?? '',
            folders: folders,
          ));
        }
      }
    }
    return RegzaEditorOptions(repeatPresets: presets, drives: drives);
  }
}

/// Parses the `network_channel_list` of `LoadChannelList.php`
/// into a flat channel list in the device's order (terrestrial,
/// BS, CS). [netdenavi] is the decoded `NETdeNAVI` object.
List<RegzaChannel> parseRegzaChannels(Map<String, dynamic> netdenavi) {
  final networks = netdenavi['network_channel_list'] as List<dynamic>?;
  if (networks == null) return const [];
  final channels = <RegzaChannel>[];
  for (var network = 0; network < networks.length; network++) {
    final entry = networks[network];
    if (entry is! Map<String, dynamic>) continue;
    final services = entry['service'] as List<dynamic>?;
    if (services == null) continue;
    for (final service in services) {
      if (service is! Map<String, dynamic>) continue;
      channels.add(RegzaChannel(
        network: network,
        channelNumber: (service['channelNr'] as String?) ?? '',
        name: (service['channelName'] as String?) ?? '',
        networkId: (service['networkId'] as num? ?? 0).toInt(),
        serviceId: (service['serviceId'] as num? ?? 0).toInt(),
      ));
    }
  }
  return channels;
}

/// Parses the `torunaviInfo` list of `LoadReserveList.php`,
/// in start order. [netdenavi] is the decoded `NETdeNAVI`
/// object.
List<RegzaSchedule> parseRegzaSchedules(Map<String, dynamic> netdenavi) {
  final items = netdenavi['torunaviInfo'] as List<dynamic>?;
  if (items == null) return const [];
  final schedules = <RegzaSchedule>[
    for (final item in items)
      if (item is Map<String, dynamic>) RegzaSchedule.fromJson(item),
  ];
  schedules.sort((a, b) => a.start.compareTo(b.start));
  return schedules;
}
