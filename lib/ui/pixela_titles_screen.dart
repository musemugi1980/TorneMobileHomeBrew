/// The PIXELA recordings list (design section 11): the
/// 録画済み tab's body when a PIXELA tuner is selected.
/// Display only — playback and deletion are unmeasured
/// on this device family, so the detail page offers no
/// actions.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/state.dart';
import '../core/core.dart';
import 'format.dart';
import 'widgets.dart';

class PixelaTitlesScreen extends ConsumerWidget {
  const PixelaTitlesScreen({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordings = ref.watch(pixelaRecordingsProvider(registration));
    return Scaffold(
      appBar: AppBar(
        title: const Text('録画済み'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '更新',
            onPressed: () =>
                ref.invalidate(pixelaRecordingsProvider(registration)),
          ),
        ],
      ),
      body: asyncSection(recordings, (list) {
        if (list.isEmpty) {
          return const Center(child: Text('録画済みはありません'));
        }
        return ListView.builder(
          itemCount: list.length,
          itemBuilder: (context, i) {
            final r = list[i];
            return ListTile(
              leading: const Icon(Icons.movie_outlined),
              title: Text(
                r.title.isEmpty ? '（タイトルなし）' : r.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (r.recordedAt != null)
                    formatDateTimeWithWeekdayJst(r.recordedAt!),
                  if (r.channelName != null) r.channelName!,
                  if (r.duration != null)
                    formatDurationSeconds(r.duration!.inSeconds),
                ].join(' '),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PixelaRecordingDetailPage(recording: r),
                ),
              ),
            );
          },
        );
      }, onRetry: () => ref.invalidate(pixelaRecordingsProvider(registration))),
    );
  }
}

/// One PIXELA recording: its reported fields, display
/// only.
class PixelaRecordingDetailPage extends StatelessWidget {
  const PixelaRecordingDetailPage({super.key, required this.recording});

  final PixelaRecording recording;

  @override
  Widget build(BuildContext context) {
    final r = recording;
    return Scaffold(
      appBar: AppBar(title: const Text('録画の詳細')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            r.title.isEmpty ? '（タイトルなし）' : r.title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          if (r.channelName != null)
            FieldRow(label: 'チャンネル', value: r.channelName!),
          if (r.recordedAt != null)
            FieldRow(
              label: '録画日時',
              value: formatDateTimeWithWeekdayJst(r.recordedAt!),
            ),
          if (r.duration != null)
            FieldRow(
              label: '長さ',
              value: formatDurationSeconds(r.duration!.inSeconds),
            ),
          if (r.sizeBytes != null)
            FieldRow(label: 'サイズ', value: _formatSize(r.sizeBytes!)),
          if (r.genre != null) FieldRow(label: 'ジャンル', value: r.genre!),
          if (r.description != null && r.description!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(r.description!),
          ],
        ],
      ),
    );
  }
}

String _formatSize(int bytes) {
  if (bytes >= 1000 * 1000 * 1000) {
    return '${(bytes / (1000 * 1000 * 1000)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1000 * 1000) {
    return '${(bytes / (1000 * 1000)).toStringAsFixed(0)} MB';
  }
  return '$bytes B';
}
