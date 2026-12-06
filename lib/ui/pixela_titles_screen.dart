/// The PIXELA recordings list (design section 11): the
/// 録画済み tab's body when a PIXELA tuner is selected.
/// The detail page plays a recording back (section 13)
/// and deletes it (section 14).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'error_messages.dart';
import 'format.dart';
import 'playback_launcher.dart';
import 'player_screen.dart';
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
                  builder: (_) => PixelaRecordingDetailPage(
                      registration: registration, recording: r),
                ),
              ),
            );
          },
        );
      }, onRetry: () => ref.invalidate(pixelaRecordingsProvider(registration))),
    );
  }
}

/// One PIXELA recording: its reported fields, plus
/// playback (design section 13) when the item carries
/// an atDRM resource.
class PixelaRecordingDetailPage extends ConsumerStatefulWidget {
  const PixelaRecordingDetailPage({
    super.key,
    required this.registration,
    required this.recording,
  });

  final RegisteredPixela registration;
  final PixelaRecording recording;

  @override
  ConsumerState<PixelaRecordingDetailPage> createState() =>
      _PixelaRecordingDetailPageState();
}

class _PixelaRecordingDetailPageState
    extends ConsumerState<PixelaRecordingDetailPage> {
  bool _starting = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.recording;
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
          if (r.res.atdrmRes != null) ...[
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _starting ? null : _play,
              icon: const Icon(Icons.play_arrow),
              label: const Text('再生'),
            ),
            const SizedBox(height: 8),
            const Text('再生には PIXELA 資格情報が必要です (設定画面からインポートできます)。'),
          ],
          const SizedBox(height: 24),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _deleting ? null : _delete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('削除'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool _deleting = false;

  Future<void> _delete() async {
    if (_deleting) return;
    final r = widget.recording;
    final ok = await confirmDialog(
      context,
      title: '録画を削除',
      message: '「${r.title}」を削除しますか？',
    );
    if (!ok) return;
    setState(() => _deleting = true);
    try {
      await ref
          .read(pixelaRecordingServiceProvider(widget.registration))
          .deleteRecording(r.id);
    } on NasneError catch (e) {
      if (mounted) {
        setState(() => _deleting = false);
        showSnack(context, userMessageForError(e));
      }
      return;
    }
    ref.invalidate(pixelaRecordingsProvider(widget.registration));
    if (mounted) {
      showSnack(context, '録画を削除しました');
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }

  Future<void> _play() async {
    if (_starting) return;
    final r = widget.recording;
    final engine = ref.read(pixelaPlaybackEngineProvider(widget.registration));
    setState(() => _starting = true);
    try {
      await startPlaybackAndShowPlayer(
        context: context,
        ref: ref,
        start: () => engine.startRecordingPlayback(r),
        buildPlayer: (session) => PlayerScreen(
          title: r.title,
          session: session,
          live: false,
        ),
        unsupportedSubject: '録画再生',
        startFailureMessage: '再生を開始できませんでした',
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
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
