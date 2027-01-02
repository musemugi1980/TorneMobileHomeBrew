/// Generic DTCP-IP recordings list
/// (docs/generic-dtcp-live-design.md sections 0 and 9): the
/// titles tab body for a generic device. Tapping a row plays
/// the recording.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'format.dart';
import 'playback_launcher.dart';
import 'player_screen.dart';
import 'widgets.dart';

/// Every recording of a generic DTCP-IP device in one list.
class GenericTitlesBody extends ConsumerWidget {
  const GenericTitlesBody({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = genericRecordingsProvider(registration);
    return asyncSection(
      ref.watch(provider),
      (items) => _RecordingsList(
        registration: registration,
        items: items,
        onReload: () => ref.invalidate(provider),
        onRefresh: () => ref.refresh(provider.future),
      ),
      onRetry: () => ref.invalidate(provider),
    );
  }
}

/// One folder of the device's own recordings tree.
class GenericFolderBody extends ConsumerWidget {
  const GenericFolderBody({
    super.key,
    required this.registration,
    this.folderId = genericRecordingsRootId,
  });

  final RegisteredGenericDtcp registration;
  final String folderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = genericRecordingsFolderProvider((registration, folderId));
    return asyncSection(
      ref.watch(provider),
      (page) => _RecordingsList(
        registration: registration,
        folders: page.containers,
        items: page.items,
        onReload: () => ref.invalidate(provider),
        onRefresh: () => ref.refresh(provider.future),
      ),
      onRetry: () => ref.invalidate(provider),
    );
  }
}

/// Folders, then recordings; a folder opens, a recording plays.
class _RecordingsList extends ConsumerStatefulWidget {
  const _RecordingsList({
    required this.registration,
    this.folders = const [],
    required this.items,
    required this.onReload,
    required this.onRefresh,
  });

  final RegisteredGenericDtcp registration;
  final List<DidlContainer> folders;
  final List<DidlItem> items;
  final VoidCallback onReload;
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<_RecordingsList> createState() => _RecordingsListState();
}

class _RecordingsListState extends ConsumerState<_RecordingsList> {
  /// The recording whose playback is starting; taps are ignored
  /// meanwhile, so two starts never compete for the device.
  String? _startingId;

  Future<void> _play(DidlItem item) async {
    if (_startingId != null) return;
    final engine = ref.read(playbackEngineProvider);
    if (!engine.isSupported) {
      await showPlaybackUnsupportedDialog(context, subject: '録画の再生');
      return;
    }
    final log = ref.read(diagLogProvider);
    final res = genericRecordingRes(item);
    if (res == null) {
      log(
        DiagCategory.genericRecording,
        'no DTCP-IP resource among ${item.res.length}',
      );
      showSnack(context, '再生可能なコンテンツがありません');
      return;
    }
    final timeSeekDuration = genericTimeSeekDuration(res);
    final operation = RegExp(
      r'DLNA\.ORG_OP=\d+',
    ).stringMatch(res.protocolInfo);
    log(
      DiagCategory.genericRecording,
      'start: resources=${item.res.length} '
      'duration=${res.duration?.inSeconds ?? 'none'}s '
      'cleartextSize=${res.cleartextSize ?? 'none'} '
      'operation=${operation ?? 'none'} '
      'timeSeekOnly=${timeSeekDuration != null}',
    );
    setState(() => _startingId = item.id);
    try {
      await startPlaybackAndShowPlayer(
        context: context,
        ref: ref,
        unsupportedSubject: '録画の再生',
        start: () async {
          try {
            return await engine.startPlayback(
              RecordedTitle(
                id: item.id,
                title: item.title,
                channelName: item.channelName,
                description: item.description,
                res: [res],
              ),
              res,
            );
          } finally {
            // The player or an error dialog takes over here.
            if (mounted) setState(() => _startingId = null);
          }
        },
        buildPlayer: (session) => PlayerScreen(
          title: item.title,
          session: session,
          timeSeekDuration: timeSeekDuration,
        ),
        onStartFailed: () async =>
            log(DiagCategory.genericRecording, 'start failed'),
      );
    } finally {
      log(DiagCategory.genericRecording, 'end');
    }
  }

  void _openFolder(DidlContainer folder) {
    if (_startingId != null) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(folder.title)),
          body: GenericFolderBody(
            registration: widget.registration,
            folderId: folder.id,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final folders = widget.folders;
    final items = widget.items;
    if (folders.isEmpty && items.isEmpty) {
      return EmptyView(message: '録画がありません', onReload: widget.onReload);
    }
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView.builder(
        itemCount: folders.length + items.length,
        itemBuilder: (context, index) {
          if (index < folders.length) {
            final folder = folders[index];
            return ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(folder.title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openFolder(folder),
            );
          }
          final item = items[index - folders.length];
          return _RecordingRow(
            item: item,
            starting: item.id == _startingId,
            onTap: () => _play(item),
          );
        },
      ),
    );
  }
}

class _RecordingRow extends StatelessWidget {
  const _RecordingRow({
    required this.item,
    required this.starting,
    required this.onTap,
  });

  final DidlItem item;
  final bool starting;
  final VoidCallback onTap;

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
      trailing: starting
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: onTap,
    );
  }
}

/// The titles tab for a generic DTCP-IP device: every recording
/// in one list, or the device's own folders.
class GenericTitlesScreen extends StatefulWidget {
  const GenericTitlesScreen({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  State<GenericTitlesScreen> createState() => _GenericTitlesScreenState();
}

class _GenericTitlesScreenState extends State<GenericTitlesScreen> {
  bool _byFolder = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('録画済み')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('すべて')),
                ButtonSegment(value: true, label: Text('フォルダ')),
              ],
              selected: {_byFolder},
              onSelectionChanged: (selection) =>
                  setState(() => _byFolder = selection.first),
            ),
          ),
          Expanded(
            child: _byFolder
                ? GenericFolderBody(registration: widget.registration)
                : GenericTitlesBody(registration: widget.registration),
          ),
        ],
      ),
    );
  }
}
