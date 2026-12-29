/// Recording-destination selection for the reservation form
/// (plan 89.12 / 89.14).
///
/// The landing drive of a recording follows the reservation's
/// `recordDestinationID` ('HDD' internal / 'USBHDD' external),
/// measured on the real device with four recordings (plan
/// 89.12): the value decides where the recording lands, so the
/// form lets the user pick it directly instead of deriving it
/// from anything else. The external choice exists only while
/// an external HDD is registered and mounted.
library;

import 'dart:convert';

import '../core/core.dart';

/// `recordDestinationID` of the internal HDD.
const String recordDestinationInternal = 'HDD';

/// `recordDestinationID` of the external (USB) HDD.
const String recordDestinationExternal = 'USBHDD';

/// True when an external HDD is registered and mounted, i.e.
/// the 'USBHDD' destination can actually be recorded to.
///
/// Entries are told apart by id: id 0 is the internal drive and
/// any other id is an external one (HDDListGet, plan 89.8). The
/// response's `internalFlag` does not follow its name — the
/// internal drive reports 0 and the external SSD reported 1 —
/// so [HddEntry.internal] is not used here.
bool externalDestinationAvailable(List<HddEntry> hdds) =>
    hdds.any((e) => e.id != 0 && e.mounted && e.registered);

/// The destination a create request may carry: the external
/// choice stands only while the external HDD is available;
/// anything else (including unknown values) falls back to the
/// internal HDD.
String effectiveRecordDestination(
  String selected, {
  required bool externalAvailable,
}) {
  if (selected == recordDestinationExternal && externalAvailable) {
    return recordDestinationExternal;
  }
  return recordDestinationInternal;
}

/// Display label of a destination value in the form.
String recordDestinationLabel(String destinationId) => switch (destinationId) {
  recordDestinationExternal => '外付け',
  _ => '内蔵',
};

// ---------------------------------------------------------------------------
// Per-device memory of the destination choice (plan 191)
// ---------------------------------------------------------------------------

/// True when [value] is one of the two destination ids the form
/// can offer. Anything else is not a memory the form may restore.
bool isRecordDestinationId(String? value) =>
    value == recordDestinationInternal || value == recordDestinationExternal;

/// The destination a form for [reg] starts from: the remembered
/// choice for that device when one is stored, else the internal
/// HDD (the historical start). The remembered external choice is
/// only a *starting selection*; whether a create may actually
/// carry it is still decided by [effectiveRecordDestination]
/// against the device's current HDD list, so a drive that has
/// since been removed falls back to internal for that creation
/// without erasing the memory.
String initialRecordDestination(
  Map<String, String> memory,
  RegisteredNasne reg,
) {
  final remembered = memory[nasneDisplayNameKey(reg)];
  return isRecordDestinationId(remembered)
      ? remembered!
      : recordDestinationInternal;
}

/// Parses the stored destination-memory value (a JSON object of
/// device key — see [nasneDisplayNameKey] — to destination id).
/// Anything unreadable answers an empty map, and entries whose
/// value is not a destination id are dropped: a corrupt memory
/// degrades to "no memory" and can never break the form or a
/// registration (the display-names rule, plan 191).
Map<String, String> parseRecordDestinationMemory(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const {};
    return Map.unmodifiable({
      for (final entry in decoded.entries)
        if (entry.key.toString().isNotEmpty &&
            isRecordDestinationId(entry.value?.toString()))
          entry.key.toString(): entry.value.toString(),
    });
  } catch (_) {
    return const {};
  }
}

/// Serializes the destination memory for the key-value store.
String encodeRecordDestinationMemory(Map<String, String> memory) => jsonEncode({
  for (final entry in memory.entries)
    if (isRecordDestinationId(entry.value)) entry.key: entry.value,
});
