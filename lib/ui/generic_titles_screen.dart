/// Generic DTCP-IP recordings list
/// (docs/generic-dtcp-live-design.md section 0, amended
/// 2026-12-29): the titles tab body for a generic device.
/// Listing only — tapping a row does nothing, because
/// recording playback is not in scope for generic devices.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/state.dart';
import '../core/core.dart';
import 'format.dart';
import 'widgets.dart';

/// The recordings list body the titles tab embeds for a
/// generic DTCP-IP device.
class GenericTitlesBody extends ConsumerWidget {
  const GenericTitlesBody({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordings = ref.watch(genericRecordingsProvider(registration));
    return asyncSection(
      recordings,
      (items) {
        if (items.isEmpty) {
          return EmptyView(
            message: '録画がありません',
            onReload: () =>
                ref.invalidate(genericRecordingsProvider(registration)),
          );
        }
        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(genericRecordingsProvider(registration));
            await ref.read(genericRecordingsProvider(registration).future);
          },
          child: ListView.builder(
            itemCount: items.length,
            itemBuilder: (context, index) =>
                _RecordingRow(item: items[index]),
          ),
        );
      },
      onRetry: () =>
          ref.invalidate(genericRecordingsProvider(registration)),
    );
  }
}

class _RecordingRow extends StatelessWidget {
  const _RecordingRow({required this.item});

  final DidlItem item;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[];
    final date = item.date == null ? null : DateTime.tryParse(item.date!);
    if (date != null) parts.add(formatDateTimeWithWeekdayJst(date));
    if (item.channelName != null && item.channelName!.isNotEmpty) {
      parts.add(item.channelName!);
    }
    final duration = item.res
        .map((r) => r.duration)
        .whereType<Duration>()
        .firstOrNull;
    if (duration != null) {
      parts.add(formatDurationSeconds(duration.inSeconds));
    }
    return ListTile(
      title: Text(item.title),
      subtitle: parts.isEmpty ? null : Text(parts.join(' · ')),
      isThreeLine: false,
    );
  }
}

/// The full-screen recordings list for a generic DTCP-IP
/// device (the titles tab's branch).
class GenericTitlesScreen extends StatelessWidget {
  const GenericTitlesScreen({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('録画済み')),
      body: GenericTitlesBody(registration: registration),
    );
  }
}
