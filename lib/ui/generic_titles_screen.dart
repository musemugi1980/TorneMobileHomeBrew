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

/// The recordings list body the titles tab embeds for a
/// generic DTCP-IP device.
class GenericTitlesBody extends ConsumerStatefulWidget {
  const GenericTitlesBody({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  ConsumerState<GenericTitlesBody> createState() => _GenericTitlesBodyState();
}

class _GenericTitlesBodyState extends ConsumerState<GenericTitlesBody> {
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

  @override
  Widget build(BuildContext context) {
    final registration = widget.registration;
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
                _RecordingRow(
                  item: items[index],
                  starting: items[index].id == _startingId,
                  onTap: () => _play(items[index]),
                ),
          ),
        );
      },
      onRetry: () =>
          ref.invalidate(genericRecordingsProvider(registration)),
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
