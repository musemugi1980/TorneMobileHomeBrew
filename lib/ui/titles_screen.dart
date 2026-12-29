/// Recorded titles screen (plan 5.6 item 3): the title list with
/// remaining copy counts and protection state, and a detail view
/// with the additional information. Playback goes through the
/// PlaybackEngine boundary only; the v1 stub reports "unsupported"
/// and the UI turns that into the not-implemented notice
/// (plan 1.2 item 5, 5.7).
///
/// Plan 86: when the nasne holds a resume position for a title,
/// the detail view asks whether to continue from it or start at
/// the beginning, and the choice reaches the player as its open
/// start. Before this the position was display-only (plan 85
/// item 1).
///
/// Plan 86.6: list rows and the detail view show the title's
/// thumbnail when the unit provides one. Before this the
/// endpoint was defined but never called (plan 85 item 6).
/// Real-unit measurement (plan 97 / 99) showed the map
/// carries no image — it is a position index — and the
/// actual frames live behind recordedContentThumbnailGet,
/// AES-128-CBC encrypted with an app-common key and stored
/// as 360x240 UYVY; fetchThumbnail decodes them (plan 99).
///
/// Plan 86.5: the list can be searched by title, sorted, and
/// filtered by channel / genre / unwatched; the genre comes
/// from the DIDL merge (upnp:genre). Before this the list was
/// the raw fetch order only (plan 85 item 5).
///
/// Plan 86.3: titles can be deleted from the detail view (and
/// by long-pressing a list row), behind a confirmation.
/// Protected and currently-recording titles are refused with
/// the reason, before any confirmation. Before this the app
/// had no title deletion at all (plan 85 item 3).
///
/// Plan 98: the detail view's protection switch flips the
/// unit's titleProtectFlag (X_UpdateTitle, the shape verified
/// in plan 86.3). A delete the unit still refuses with error
/// 877 — the title was protected after the list in hand was
/// fetched — is explained as protection and resynced, not
/// reported as a generic failure.
///
/// Plan 100: the list loads progressively. The first chunk
/// (20 titles) is shown as soon as it arrives and the rest
/// follows page by page, instead of the screen waiting for
/// every page plus the DIDL Browse before showing anything.
/// While a stage is incomplete the screen says so beside the
/// filters, and an empty filtered result shows as still
/// loading, never as "no match" — search, filtering and
/// sorting are whole-set operations, and only the complete
/// stage settles them.
///
/// Plan 104 follow-up: a viewing's resume report (plan 102)
/// is reflected in the loaded list at once, the same
/// one-title patch as a protection update (plan 103). The
/// detail the viewer returns to shows the position just
/// recorded — or none, after a completed viewing cleared
/// it — instead of the snapshot from before the playback.
/// The unit already held the new point; only the display
/// lagged, which made the recording look unrecorded.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../app/variant.dart';
import '../core/core.dart';
import 'channel_badge.dart';
import 'epg_title_badges.dart';
import 'error_messages.dart';
import 'format.dart';
import 'generic_dtcp_device_screen.dart';
import 'pixela_titles_screen.dart';
import 'playback_launcher.dart';
import 'player_chase_policy.dart';
import 'player_next_episode_policy.dart';
import 'player_playlist_policy.dart';
import 'player_screen.dart';
import 'title_list_filter.dart';
import 'title_selection_policy.dart';
import 'schedules_screen.dart' show twoPaneBreakpoint;
import 'tv_focus.dart';
import 'tv_long_press.dart';
import 'widgets.dart';

/// The resume start a title offers (plan 86): the position the
/// nasne recorded, as a duration, or null when there is nothing
/// to resume from (never played, or playback reached the start).
Duration? resumeStartOf(RecordedTitle title) {
  final seconds = title.resumePointSeconds;
  if (seconds == null || seconds <= 0) return null;
  return Duration(seconds: seconds);
}

/// How far before the recorded position a resume actually
/// starts (plan 98; the mechanism corrected by plan 102).
///
/// Plan 98 assumed the unit derives the position from what
/// it served, read-ahead included, and the rewind corrected
/// for the overshoot. Plan 102 measured otherwise: serving
/// alone never moves the unit's point — the point is what
/// the last client to play the title reported from its own
/// playhead when its playback ended (the official client's
/// write, and now this app's, plan 102). The recorded
/// position is therefore a watched position, and the rewind
/// is kept as a context rewind: a resume replays a few
/// seconds so the viewer picks the thread back up, and any
/// small overshoot in how a client reports is absorbed.
/// The choice dialog still names the recorded position —
/// that is what was watched to; only the open start moves.
const Duration resumeRewind = Duration(seconds: 10);

/// The start a "continue" choice opens at (plan 98): the
/// recorded position rewound by [resumeRewind], clamped at
/// the beginning. Zero when the title offers no resume.
Duration resumePlaybackStartOf(RecordedTitle title) {
  final recorded = resumeStartOf(title);
  if (recorded == null) return Duration.zero;
  final start = recorded - resumeRewind;
  return start < Duration.zero ? Duration.zero : start;
}

/// Asks whether to continue from [resumeStart] or start over
/// (plan 86). Returns true for "continue", false for "from the
/// beginning", and null when the dialog was dismissed without a
/// choice (the caller then does not start playback).
Future<bool?> showResumeChoiceDialog(
  BuildContext context,
  Duration resumeStart,
) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('前回の続きがあります'),
      content: Text(
        '前回は ${formatDurationSeconds(resumeStart.inSeconds)} まで観ました。'
        '続きから再生しますか？',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('最初から再生'),
        ),
        // TV: focus starts on the primary choice; without an
        // autofocus element the dialog opens with no focus in
        // it at all (plan 134; the plan 131 observation).
        FilledButton(
          autofocus: isTvVariant(context),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('続きから再生'),
        ),
      ],
    ),
  );
}

/// The title deletion flow (plan 86.3), shared by the detail
/// view's delete button and the list's long-press. Protected
/// titles (the unit's guard against accidental deletion) and
/// titles still being recorded are refused with the reason and
/// never reach the confirmation. Anything else asks first —
/// deletion cannot be undone — then deletes, refreshes the
/// list and counts, and reports. [onDeleted] runs after a
/// successful deletion (the detail page uses it to go back to
/// the list; the two-pane layout needs nothing, its selection
/// simply stops resolving).
Future<void> deleteRecordedTitle({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required RecordedTitle title,
  VoidCallback? onDeleted,
}) async {
  if (title.protectFlag) {
    await _showDeleteRefusal(context, 'このタイトルは保護されているため削除できません。');
    return;
  }
  if (title.recordingFlag) {
    await _showDeleteRefusal(context, '録画中のタイトルは削除できません。');
    return;
  }
  final confirmed = await confirmDialog(
    context,
    title: 'タイトルを削除',
    message: '「${title.title}」を削除しますか？\n削除した録画は元に戻せません。',
    confirmLabel: '削除',
  );
  if (!confirmed || !context.mounted) return;
  try {
    await ref.read(deviceServicesProvider(reg)).titles.deleteTitle(title.id);
  } on NasneError catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title delete failed: $e');
    if (!context.mounted) return;
    if (e.code == '877') {
      // The unit refused: the title is protected there even
      // though the list in hand said otherwise (plan 86.3 —
      // protection can be set from another client after the
      // list was fetched). Resync the list and explain it the
      // same way as the up-front refusal.
      ref.invalidate(titlesProvider(reg));
      await _showDeleteRefusal(context, 'このタイトルは保護されているため削除できません。');
      return;
    }
    showSnack(context, userMessageForError(e));
    return;
  } catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title delete failed: $e');
    if (context.mounted) showSnack(context, '削除できませんでした');
    return;
  }
  ref.invalidate(titlesProvider(reg));
  ref.invalidate(titleCountsProvider(reg));
  if (!context.mounted) return;
  showSnack(context, '削除しました');
  onDeleted?.call();
}

/// Deletes several recorded titles in one flow (adopted
/// from nullpon19's fork): a confirmation that names its
/// targets (see bulkDeleteConfirmMessage in
/// title_selection_policy.dart), a progress dialog while
/// the deletions run one by one, and a closing report.
///
/// The deletions are sequential and independent: one
/// title's failure never stops the rest, and the report
/// names every title that was not deleted and why —
/// including [skipped], the titles the caller resolved
/// out of the targets because they stopped being
/// deletable (protected after selection, say) before the
/// flow started. The list and the counts refresh once at
/// the end, not per title.
Future<void> deleteRecordedTitlesBulk({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required List<RecordedTitle> targets,
  List<RecordedTitle> skipped = const [],
}) async {
  if (targets.isEmpty && skipped.isEmpty) return;
  if (targets.isNotEmpty) {
    final confirmed = await confirmDialog(
      context,
      title: '複数タイトルを削除',
      message: bulkDeleteConfirmMessage(targets),
      confirmLabel: '削除',
    );
    if (!confirmed || !context.mounted) return;
  }
  final failures = <(RecordedTitle, String)>[
    for (final title in skipped)
      (title, titleBulkDeleteExclusionReason(title) ?? '対象外のため削除しませんでした'),
  ];
  var deleted = 0;
  if (targets.isNotEmpty) {
    final progress = ValueNotifier<int>(0);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _BulkDeleteProgressDialog(
          progress: progress,
          total: targets.length,
        ),
      ),
    );
    final titles = ref.read(deviceServicesProvider(reg)).titles;
    for (final title in targets) {
      try {
        await titles.deleteTitle(title.id);
        deleted++;
      } on NasneError catch (e) {
        // Error 877 is the unit protecting the title
        // (protected after it was selected): the closing
        // list refresh re-syncs, and the report says so,
        // like the single deletion does.
        failures.add((
          title,
          e.code == '877'
              ? 'このタイトルは保護されているため削除できませんでした'
              : userMessageForError(e),
        ));
      } catch (e) {
        failures.add((title, '削除できませんでした'));
      }
      progress.value = deleted + failures.length - skipped.length;
    }
    if (context.mounted) Navigator.of(context).pop();
    progress.dispose();
  }
  ref.invalidate(titlesProvider(reg));
  ref.invalidate(titleCountsProvider(reg));
  if (!context.mounted) return;
  if (failures.isEmpty) {
    showSnack(context, '$deleted 件を削除しました');
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('一括削除の結果'),
      content: SingleChildScrollView(
        child: Text(
          [
            '$deleted 件を削除しました。',
            '削除できなかったタイトル:',
            for (final (title, reason) in failures) '・${title.title}\n　$reason',
          ].join('\n'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// The progress dialog of a bulk deletion: how many of
/// the targets are settled, with a linear indicator.
/// Non-dismissible — the deletions behind it are already
/// committed one by one, and there is no cancel that
/// could give a deleted title back.
class _BulkDeleteProgressDialog extends StatelessWidget {
  const _BulkDeleteProgressDialog({
    required this.progress,
    required this.total,
  });

  final ValueListenable<int> progress;
  final int total;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('削除しています'),
      content: ValueListenableBuilder<int>(
        valueListenable: progress,
        builder: (context, done, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(value: total == 0 ? null : done / total),
            const SizedBox(height: 12),
            Text('$done / $total 件'),
          ],
        ),
      ),
    );
  }
}

/// The protection toggle flow (plan 98), driven by the title
/// detail's switch: sends the X_UpdateTitle the unit expects
/// (the shape verified in plan 86.3), then rewrites the one
/// title's flag in the loaded list (plan 103). No refetch: the
/// whole list costs more the larger the library grows, and the
/// unit's title list may keep answering with the pre-update
/// flag for a while anyway (device-observed after plan 98), so
/// a refetch could not be trusted to settle the switch either.
/// The patched list state is what the row's lock icon and the
/// detail's switch both read, so both settle at once. A failure
/// changes nothing and surfaces the error. Returns whether the
/// unit accepted the update.
Future<bool> setRecordedTitleProtection({
  required BuildContext context,
  required WidgetRef ref,
  required RegisteredNasne reg,
  required RecordedTitle title,
  required bool protect,
}) async {
  try {
    await ref
        .read(deviceServicesProvider(reg))
        .titles
        .setTitleProtection(title, protect: protect);
  } on NasneError catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title protect failed: $e');
    if (context.mounted) showSnack(context, userMessageForError(e));
    return false;
  } catch (e) {
    ref.read(diagLogProvider)(DiagCategory.ui, 'title protect failed: $e');
    if (context.mounted) showSnack(context, '保護を変更できませんでした');
    return false;
  }
  ref.read(titlesProvider(reg).notifier).applyProtection(title.id, protect);
  if (!context.mounted) return true;
  showSnack(context, protect ? '保護しました' : '保護を解除しました');
  return true;
}

/// The resume report a closing player makes (plan 102), and
/// its reflection in the loaded list (plan 104 follow-up).
///
/// The unit is told where the viewing stopped; on success
/// the one title's resume point in the loaded list is
/// rewritten with the reported value — the same one-title
/// patch as a protection update (plan 103) — so the detail
/// the viewer returns to shows the position that was just
/// recorded, and a completed viewing's clear (a reported
/// zero) shows as no position. A failure throws before the
/// patch: the display keeps the old value, and the player's
/// teardown logs the failed report. No refetch either way.
Future<void> reportResumePosition({
  required WidgetRef ref,
  required RegisteredNasne reg,
  required String titleId,
  required Duration position,
}) async {
  await ref
      .read(deviceServicesProvider(reg))
      .titles
      .setResumePosition(titleId, position);
  ref
      .read(titlesProvider(reg).notifier)
      .applyResumePoint(titleId, position.inSeconds);
}

Future<void> _showDeleteRefusal(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('削除できません'),
      content: Text(message),
      actions: [
        TextButton(
          autofocus: isTvVariant(context),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}

class TitlesScreen extends ConsumerStatefulWidget {
  const TitlesScreen({super.key});

  @override
  ConsumerState<TitlesScreen> createState() => _TitlesScreenState();
}

class _TitlesScreenState extends ConsumerState<TitlesScreen> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    // A selected PIXELA tuner shows its own recordings
    // list (design section 11).
    final device = ref.watch(selectedDeviceProvider);
    if (device is SelectedPixelaDevice) {
      return PixelaTitlesScreen(registration: device.registration);
    }
    // Generic DTCP-IP devices are live-only: no recording
    // list (docs/generic-dtcp-live-design.md section 0).
    if (device is SelectedGenericDtcpDevice) {
      return Scaffold(
        appBar: AppBar(title: const Text('録画済み')),
        body: const GenericDtcpUnsupportedView(feature: '録画済み'),
      );
    }
    final reg = switch (device) {
      SelectedNasneDevice(:final registration) => registration,
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('録画済み'),
        actions: [
          if (reg != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () {
                ref.invalidate(titlesProvider(reg));
                ref.invalidate(titleCountsProvider(reg));
              },
            ),
        ],
      ),
      body: reg == null
          ? NoDeviceView(
              onRegister: () =>
                  ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
            )
          : _TitleList(
              reg: reg,
              selectedId: _selectedId,
              onSelect: (title, twoPane) {
                if (twoPane) {
                  setState(() => _selectedId = title.id);
                } else {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          TitleDetailPage(reg: reg, titleId: title.id),
                    ),
                  );
                }
              },
            ),
    );
  }
}

class _TitleList extends ConsumerStatefulWidget {
  const _TitleList({
    required this.reg,
    required this.selectedId,
    required this.onSelect,
  });

  final RegisteredNasne reg;
  final String? selectedId;
  final void Function(RecordedTitle title, bool twoPane) onSelect;

  @override
  ConsumerState<_TitleList> createState() => _TitleListState();
}

class _TitleListState extends ConsumerState<_TitleList> {
  /// Series folders currently expanded inline (fork import):
  /// group keys from groupRecordedTitles. Expansion is view
  /// state only; it is not persisted.
  final Set<String> _expandedGroups = <String>{};

  final _searchController = TextEditingController();
  String _query = '';
  TitleSortOrder _sort = TitleSortOrder.recordedNewest;
  String? _channelKey;
  String? _genre;
  bool _unwatchedOnly = false;

  /// Multi-selection, shared by the bulk deletion and
  /// continuous playback (see title_selection_policy.dart
  /// and player_playlist_policy.dart): while [_selecting]
  /// the rows carry checkboxes instead of thumbnails and a
  /// tap toggles the title's membership in [_selectedIds]
  /// instead of opening its detail. What a selected title
  /// may undergo is each action's own rule, validated at
  /// each action's start.
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  /// A continuous-playlist start is in flight: the first
  /// title's session takes a second or more to begin, and
  /// a second tap in that window must not start a second
  /// playlist (the same re-entrancy guard as the detail
  /// view's playback start, plan 35).
  bool _playlistStarting = false;

  /// The playlist title currently on screen, tracked so
  /// the player's resume report — a single sink fixed when
  /// the screen is built — lands on the title actually
  /// being watched as the queue advances. Set at the
  /// playlist's start and by each advance's starter.
  RecordedTitle? _playlistCurrent;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// The quick menu of one title (adopted from nullpon19's
  /// fork): opened by a long press or a right click on the
  /// row. Before this the long press deleted directly
  /// (plan 86.3); the menu keeps that deletion one tap
  /// further in, next to the protection toggle it relates
  /// to and the way into multi-selection.
  Future<void> _showTitleQuickMenu(RecordedTitle title) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('削除'),
              onTap: () => Navigator.of(sheetContext).pop('delete'),
            ),
            ListTile(
              leading: const Icon(Icons.checklist),
              title: const Text('複数選択'),
              onTap: () => Navigator.of(sheetContext).pop('select'),
            ),
            ListTile(
              leading: Icon(
                title.protectFlag ? Icons.lock_open : Icons.lock_outline,
              ),
              title: Text(title.protectFlag ? '保護を解除' : '保護する'),
              onTap: () => Navigator.of(sheetContext).pop('protect'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'delete':
        await deleteRecordedTitle(
          context: context,
          ref: ref,
          reg: widget.reg,
          title: title,
        );
      case 'select':
        _enterSelection(title);
      case 'protect':
        await setRecordedTitleProtection(
          context: context,
          ref: ref,
          reg: widget.reg,
          title: title,
          protect: !title.protectFlag,
        );
    }
  }

  /// Enters multi-selection, with [first] already
  /// selected when it may be picked at all. A first title
  /// that is excluded (still recording) still opens the
  /// mode — the viewer picked the entry — and is told why
  /// that title is not among the selected.
  void _enterSelection(RecordedTitle first) {
    setState(() {
      _selecting = true;
      if (titleSelectionEligible(first)) _selectedIds.add(first.id);
    });
    final reason = titleSelectionExclusionReason(first);
    if (reason != null) showSnack(context, reason);
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
  }

  /// Toggles one title's membership. An excluded title
  /// (still recording) never joins; the tap answers with
  /// the reason instead of a silent no-op.
  void _toggleSelection(RecordedTitle title) {
    if (!titleSelectionEligible(title)) {
      final reason = titleSelectionExclusionReason(title);
      if (reason != null) showSnack(context, reason);
      return;
    }
    setState(() {
      if (!_selectedIds.remove(title.id)) _selectedIds.add(title.id);
    });
  }

  /// Selects every selectable title in the current view
  /// (the filter and sort in force): "all" means all of
  /// what the viewer is looking at, never the whole
  /// library behind a filter.
  void _selectAllInView(List<RecordedTitle> view) {
    setState(() {
      _selectedIds.addAll(view.where(titleSelectionEligible).map((t) => t.id));
    });
  }

  /// Runs the bulk deletion of the selected titles,
  /// resolved against the latest loaded stage: a title
  /// that left the list, or was protected after it was
  /// selected, is not deleted — it is reported with the
  /// failures instead. The flow itself lives in
  /// [deleteRecordedTitlesBulk]; this wrapper only hands
  /// it the resolved targets and leaves selection mode
  /// when it settles.
  Future<void> _deleteSelected(List<RecordedTitle> loaded) async {
    final byId = {for (final t in loaded) t.id: t};
    final targets = <RecordedTitle>[];
    final skipped = <RecordedTitle>[];
    for (final id in _selectedIds) {
      final title = byId[id];
      if (title == null) continue;
      if (titleBulkDeletable(title)) {
        targets.add(title);
      } else {
        skipped.add(title);
      }
    }
    await deleteRecordedTitlesBulk(
      context: context,
      ref: ref,
      reg: widget.reg,
      targets: targets,
      skipped: skipped,
    );
    if (mounted) _exitSelection();
  }

  /// Starts continuous playback of the selected titles
  /// (plan 190; see player_playlist_policy.dart): the queue
  /// is the selected titles in the current view's order,
  /// snapshotted here, and the player advances through it
  /// on the next-episode mechanism with the playlist's own
  /// starter — the series autoplay is not consulted, and
  /// nothing is appended after the queue's last title.
  /// Every queued title starts at its head (no resume).
  Future<void> _playSelected(List<RecordedTitle> view) async {
    if (_playlistStarting) return;
    final queue = continuousPlaylistQueue(
      view: view,
      selectedIds: _selectedIds,
    );
    if (queue.isEmpty) {
      showSnack(context, '連続再生できるタイトルがありません');
      return;
    }
    final engine = ref.read(deviceServicesProvider(widget.reg)).playback;
    if (!engine.isSupported) {
      await showPlaybackUnsupportedDialog(context, subject: '録画の再生');
      return;
    }
    final first = queue.first;
    if (first.res.isEmpty) {
      showSnack(context, '再生可能なコンテンツがありません');
      return;
    }
    final diag = ref.read(diagLogProvider);
    final notQueued = _selectedIds.length - queue.length;
    if (notQueued > 0) {
      // Selected titles the current view no longer shows,
      // or that started recording after being selected:
      // named in count, never silently dropped.
      showSnack(context, '選択中の $notQueued 件は連続再生に含まれません');
    }
    diag(
      DiagCategory.continuousPlay,
      'playlist: starting ${queue.length} titles in list order, '
      'first "${first.title}"',
    );
    final quality = ref.read(playbackQualityProvider);
    final res = first.res.resForPreferredQuality(quality) ?? first.res.first;
    setState(() => _playlistStarting = true);
    _playlistCurrent = first;
    try {
      await startPlaybackAndShowPlayer(
        context: context,
        ref: ref,
        start: () => engine.startPlayback(first, res),
        buildPlayer: (session) => PlayerScreen(
          title: first.title,
          session: session,
          currentEpisode: first,
          continuousPlaylist: true,
          nextEpisode: continuousPlaylistFollowing(queue, first),
          onPlayNextEpisode: (episode) => _startPlaylistTitle(queue, episode),
          onEpisodeCompleted: (finished) => reportResumePosition(
            ref: ref,
            reg: widget.reg,
            titleId: finished.id,
            position: Duration.zero,
          ),
          onResumePosition: (position) => reportResumePosition(
            ref: ref,
            reg: widget.reg,
            titleId: (_playlistCurrent ?? first).id,
            position: position,
          ),
        ),
        unsupportedSubject: '録画の再生',
      );
    } finally {
      if (mounted) {
        setState(() => _playlistStarting = false);
        _exitSelection();
      }
    }
  }

  /// The playlist's next-title starter: begins [episode]
  /// at its head with the saved playback quality and
  /// resolves the title after it in the snapshotted queue,
  /// so the chain advances without re-reading the list.
  /// Null when the title cannot be started — the advance
  /// then does not happen and the finished title's screen
  /// state stands, as with a failed next episode.
  Future<NextEpisodePlayback?> _startPlaylistTitle(
    List<RecordedTitle> queue,
    RecordedTitle episode,
  ) async {
    final diag = ref.read(diagLogProvider);
    if (episode.res.isEmpty) {
      diag(
        DiagCategory.continuousPlay,
        'playlist: "${episode.title}" has no playable res; advance stops',
      );
      return null;
    }
    final engine = ref.read(deviceServicesProvider(widget.reg)).playback;
    if (!engine.isSupported) return null;
    final quality = ref.read(playbackQualityProvider);
    final res = episode.res.resForPreferredQuality(quality) ?? episode.res.first;
    final session = await engine.startPlayback(episode, res);
    _playlistCurrent = episode;
    final index = queue.indexWhere((t) => t.id == episode.id);
    diag(
      DiagCategory.continuousPlay,
      'playlist: started ${index + 1}/${queue.length} "${episode.title}"',
    );
    return NextEpisodePlayback(
      session: session,
      title: episode,
      followingEpisode: continuousPlaylistFollowing(queue, episode),
    );
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _query = '';
      _channelKey = null;
      _genre = null;
      _unwatchedOnly = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reg = widget.reg;
    final progress = ref.watch(titlesProvider(reg));
    final counts = ref.watch(titleCountsProvider(reg)).value;
    // The latest stage of the progressive load (plan 100). A
    // stage is provisional until it is marked complete; during
    // a refresh the previous stage stays on screen, with the
    // loading state saying a newer one is on its way.
    final snapshot = progress.value;
    final allTitles = snapshot?.titles ?? const <RecordedTitle>[];
    final stillLoading =
        snapshot == null || !snapshot.complete || progress.isLoading;
    // A load that failed before completing has nothing sound
    // to show — the error view takes over, as it did when the
    // whole list was one future. A failed *refresh* keeps the
    // complete stage it already had.
    final loadFailed =
        progress.hasError && (snapshot == null || !snapshot.complete);
    final channelChoices = titleChannelChoices(allTitles);
    final genreChoices = titleGenreChoices(allTitles);
    // A chosen value can vanish when the list refreshes (its
    // last title was deleted, say); fall back to "all" instead
    // of filtering everything out behind the user's back.
    final channelKey =
        _channelKey != null && channelChoices.contains(_channelKey)
        ? _channelKey
        : null;
    final genre = _genre != null && genreChoices.contains(_genre)
        ? _genre
        : null;
    final filter = TitleListFilter(
      query: _query,
      channelKey: channelKey,
      genre: genre,
      unwatchedOnly: _unwatchedOnly,
    );
    // The view in force (filter + sort applied): the list
    // body renders it, and the selection bar's "select all"
    // and the bulk deletion's target resolution read the
    // same one.
    final view = snapshot == null
        ? const <RecordedTitle>[]
        : applyTitleListView(allTitles, filter: filter, sort: _sort);
    final filteredCount = filter.isActive ? view.length : null;
    return Column(
      children: [
        if (counts != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('全 ${counts.count} 件 (上限 ${counts.max} 件)'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: AppTextField(
            controller: _searchController,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'タイトルで検索',
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: '検索をクリア',
                      onPressed: () => setState(() {
                        _searchController.clear();
                        _query = '';
                      }),
                    ),
            ),
            textInputAction: TextInputAction.search,
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<TitleSortOrder>(
                  value: _sort,
                  items: [
                    for (final order in TitleSortOrder.values)
                      DropdownMenuItem(value: order, child: Text(order.label)),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _sort = value);
                  },
                ),
                DropdownButton<String?>(
                  value: channelKey,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全チャンネル')),
                    for (final choice in channelChoices)
                      DropdownMenuItem(value: choice, child: Text(choice)),
                  ],
                  onChanged: (value) => setState(() => _channelKey = value),
                ),
                DropdownButton<String?>(
                  value: genre,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('全ジャンル')),
                    for (final choice in genreChoices)
                      DropdownMenuItem(value: choice, child: Text(choice)),
                  ],
                  onChanged: (value) => setState(() => _genre = value),
                ),
                FilterChip(
                  label: const Text('未視聴のみ'),
                  selected: _unwatchedOnly,
                  onSelected: (value) => setState(() => _unwatchedOnly = value),
                ),
                FilterChip(
                  label: const Text('シリーズでまとめる'),
                  selected: ref.watch(groupTitlesProvider),
                  onSelected: (value) =>
                      ref.read(groupTitlesProvider.notifier).set(value),
                ),
                if (filter.isActive) ...[
                  TextButton(
                    onPressed: _clearFilters,
                    child: const Text('条件をクリア'),
                  ),
                  if (filteredCount != null && !stillLoading)
                    Text('条件に合うのは $filteredCount 件'),
                ],
                // While the load is incomplete (plan 100), the
                // counts beside the filters are provisional and
                // say so; the filtered count is phrased as "so
                // far" so it cannot read as the final answer.
                if (stillLoading) ...[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  Text(
                    filteredCount != null
                        ? '読み込み中… 条件に合うのは現在 $filteredCount 件'
                        : '読み込み中… ${allTitles.length} 件を表示',
                  ),
                ],
              ],
            ),
          ),
        ),
        // The multi-selection bar (title_selection_policy):
        // while selecting, it replaces nothing — it sits
        // between the filters and the list, naming the
        // count and carrying the way out and the deletion.
        if (_selecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            // A Wrap, not a Row: with the continuous-play
            // entry beside the deletion (plan 190) the bar's
            // actions no longer fit one line on a narrow
            // (phone portrait) width, and the overflow cut
            // the delete button off screen. Wrapping keeps
            // every action reachable at any width.
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${_selectedIds.length} 件を選択中'),
                TextButton(
                  onPressed: () => _selectAllInView(view),
                  child: const Text('表示中を全選択'),
                ),
                TextButton(
                  onPressed: _exitSelection,
                  child: const Text('キャンセル'),
                ),
                OutlinedButton(
                  onPressed: _selectedIds.isEmpty || _playlistStarting
                      ? null
                      : () => _playSelected(view),
                  child: const Text('連続再生'),
                ),
                FilledButton(
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () => _deleteSelected(allTitles),
                  child: const Text('削除'),
                ),
              ],
            ),
          ),
        Expanded(
          child: loadFailed
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: ErrorView(
                    message: userMessageForError(progress.error!),
                    onRetry: () => ref.invalidate(titlesProvider(reg)),
                  ),
                )
              : snapshot == null
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              : _titleListBody(
                  reg: reg,
                  list: snapshot.titles,
                  view: view,
                  stillLoading: stillLoading,
                  filter: filter,
                  grouped: ref.watch(groupTitlesProvider),
                ),
        ),
      ],
    );
  }

  /// The list itself, over one stage of the progressive load
  /// (plan 100). [stillLoading] separates "nothing (yet)" from
  /// "nothing, finally": an empty list or an empty filtered
  /// result while later pages are still coming shows as
  /// loading, not as the settled answer.
  Widget _titleListBody({
    required RegisteredNasne reg,
    required List<RecordedTitle> list,
    required List<RecordedTitle> view,
    required bool stillLoading,
    required TitleListFilter filter,
    required bool grouped,
  }) {
    if (list.isEmpty) {
      if (stillLoading) {
        return const Center(child: Text('読み込み中…'));
      }
      return const Center(child: Text('録画済みのタイトルはありません'));
    }
    if (view.isEmpty) {
      if (stillLoading) {
        return const Center(child: Text('読み込み中…'));
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('条件に合うタイトルがありません'),
            const SizedBox(height: 8),
            TextButton(onPressed: _clearFilters, child: const Text('条件をクリア')),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // The tap behaviour and the pane layout must agree
        // on what "wide" means, so both read the same
        // width: the one this list actually gets. The tap
        // once read the MediaQuery window width while the
        // layout read these constraints, which the shell's
        // navigation rail narrows; in the band between the
        // two (a 1024-wide iPad in landscape, a Split View
        // or Stage Manager window) a tap only updated the
        // selection state — no detail page was pushed and
        // no detail pane existed to show it — so selecting
        // a title appeared to do nothing at all.
        final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
        Widget titleRow(RecordedTitle t) {
          final tile = ListTile(
            // While selecting, the leading slot carries
            // the checkbox instead of the thumbnail, and
            // the row reads as selected by the checkbox
            // state, not by the detail pane's selection.
            selected: _selecting
                ? _selectedIds.contains(t.id)
                : t.id == widget.selectedId,
            leading: _selecting
                ? Checkbox(
                    value: _selectedIds.contains(t.id),
                    onChanged: titleSelectionEligible(t)
                        ? (_) => _toggleSelection(t)
                        : null,
                  )
                : _TitleLeading(reg: reg, title: t),
            title: BroadcastTitleRow(title: t.title),
            // Station identity first (logo + 3-digit
            // number, channel_badge.dart), then the
            // broadcast date/time; attribute badges ride
            // the title row above (epg_title_badges.dart).
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    ChannelIdentity(reg: reg, channel: t.channel),
                    if (t.channelName != null) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          t.channelName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  '${t.scheduledStart != null ? formatDateTimeJst(t.scheduledStart!) : ''}'
                  '${t.scheduledDurationSeconds != null ? ' (${formatDurationSeconds(t.scheduledDurationSeconds!)})' : ''}',
                ),
              ],
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (t.protectFlag) const Icon(Icons.lock, size: 16),
                if (t.newFlag)
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Icon(Icons.fiber_new, size: 18),
                  ),
                if (t.copyCountRemaining != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text('残り ${t.copyCountRemaining} 回'),
                  ),
              ],
            ),
            onTap: _selecting
                ? () => _toggleSelection(t)
                : () => widget.onSelect(t, twoPane),
            onLongPress: _selecting ? null : () => _showTitleQuickMenu(t),
          );
          // A right click opens the same quick menu as
          // the long press (desktop use); the detector
          // only listens for the secondary button, so
          // the tile's own gestures are untouched.
          if (_selecting) return tile;
          // Fire TV: select long-press / menu key opens
          // the same quick menu (tv_long_press.dart); a
          // short select activates the row on release.
          return TvLongPressMenu(
            onActivate: () => widget.onSelect(t, twoPane),
            onMenu: () => _showTitleQuickMenu(t),
            child: GestureDetector(
              onSecondaryTap: () => _showTitleQuickMenu(t),
              child: tile,
            ),
          );
        }

        final Widget listView;
        if (!grouped) {
          listView = ListView.builder(
            itemCount: view.length,
            itemBuilder: (context, i) => titleRow(view[i]),
          );
        } else {
          // Series folders (fork import): a folder renders as a
          // header row; expanded, its episodes follow inline,
          // indented. Singletons render as ordinary rows, so a
          // list without series looks exactly as before.
          final groups = groupRecordedTitles(view, sort: _sort);
          final rows = <Widget>[];
          for (final group in groups) {
            if (!group.isFolder) {
              rows.add(titleRow(group.titles.single));
              continue;
            }
            final expanded = _expandedGroups.contains(group.key);
            rows.add(
              ListTile(
                key: ValueKey('title-group-${group.key}'),
                leading: Icon(
                  expanded ? Icons.folder_open : Icons.folder_outlined,
                ),
                title: Text(group.label),
                subtitle: Text('全 ${group.titles.length} 本'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (group.allProtected) const Icon(Icons.lock, size: 16),
                    if (group.hasUnwatched)
                      const Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Icon(Icons.fiber_new, size: 18),
                      ),
                    Icon(expanded ? Icons.expand_less : Icons.expand_more),
                  ],
                ),
                onTap: () => setState(() {
                  if (expanded) {
                    _expandedGroups.remove(group.key);
                  } else {
                    _expandedGroups.add(group.key);
                  }
                }),
              ),
            );
            if (expanded) {
              for (final t in group.titles) {
                rows.add(
                  Padding(
                    padding: const EdgeInsets.only(left: 32),
                    child: titleRow(t),
                  ),
                );
              }
            }
          }
          listView = ListView(children: rows);
        }
        if (!twoPane) return listView;
        RecordedTitle? selected;
        for (final t in view) {
          if (t.id == widget.selectedId) selected = t;
        }
        return Row(
          children: [
            Expanded(flex: 5, child: listView),
            const VerticalDivider(thickness: 1, width: 1),
            Expanded(
              flex: 6,
              child: selected == null
                  ? const Center(child: Text('タイトルを選択してください'))
                  : TitleDetailView(reg: reg, title: selected),
            ),
          ],
        );
      },
    );
  }
}

/// A title's leading visual (plan 86.6): the thumbnail when the
/// unit provides one, else the movie icon. A title still being
/// recorded keeps the red recording icon — its state matters
/// more than a picture, and its thumbnail may not exist yet.
class _TitleLeading extends ConsumerWidget {
  const _TitleLeading({required this.reg, required this.title});

  final RegisteredNasne reg;
  final RecordedTitle title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = Icon(
      title.recordingFlag ? Icons.fiber_manual_record : Icons.movie_outlined,
      color: title.recordingFlag ? Theme.of(context).colorScheme.error : null,
    );
    if (title.recordingFlag) return fallback;
    final bytes = ref
        .watch(titleThumbnailProvider((reg: reg, titleId: title.id)))
        .value;
    if (bytes == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Image.memory(
        bytes,
        width: 64,
        height: 36,
        // The 360x240 frame is anamorphic 16:9: stretch
        // it back instead of cropping the sides away.
        fit: isNasneAnamorphicThumbnailBmp(bytes) ? BoxFit.fill : BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

/// The detail view's thumbnail banner (plan 86.6): a 16:9
/// picture above the title when the unit provides one, and
/// nothing at all when it does not (no empty box). On the TV
/// variant the banner's height is capped (see build): at TV
/// widths a full 16:9 banner is taller than the screen and
/// pushes everything, the play button included, below the
/// fold.
class _TitleThumbnailBanner extends ConsumerWidget {
  const _TitleThumbnailBanner({required this.reg, required this.titleId});

  final RegisteredNasne reg;
  final String titleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref
        .watch(titleThumbnailProvider((reg: reg, titleId: titleId)))
        .value;
    if (bytes == null) return const SizedBox.shrink();
    final image = Image.memory(
      bytes,
      // Anamorphic 360x240 -> 16:9 stretch (see
      // _TitleLeading); other images keep cover.
      fit: isNasneAnamorphicThumbnailBmp(bytes) ? BoxFit.fill : BoxFit.cover,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        // TV: at full width the 16:9 banner is taller than the
        // whole screen (at 1080p the list is 1888 wide, so the
        // banner alone is 1062 tall), and the title, the fields
        // and the play button all start below the fold — the
        // thumbnail is literally in the way of playback. Cap
        // the banner at 40% of the screen height (the frame is
        // centre-cropped by BoxFit.cover) so the play button
        // sits on the first screen. The standard variant keeps
        // the exact 16:9 banner it has always had.
        child: ref.watch(appVariantProvider).isTv
            ? SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.4,
                width: double.infinity,
                child: image,
              )
            : AspectRatio(aspectRatio: 16 / 9, child: image),
      ),
    );
  }
}

/// The protection row of the title detail (plan 98): the
/// state in the same label/value shape as the other rows,
/// plus the switch that flips it on the unit. [onChanged] is
/// null while an update is in flight, which disables the
/// switch.
class _ProtectionRow extends StatelessWidget {
  const _ProtectionRow({required this.protect, required this.onChanged});

  final bool protect;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 104,
            child: Text(
              '保護',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(protect ? '保護あり' : 'なし')),
          Switch(value: protect, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Detail page for narrow layouts.
class TitleDetailPage extends ConsumerWidget {
  const TitleDetailPage({super.key, required this.reg, required this.titleId});

  final RegisteredNasne reg;
  final String titleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(titlesProvider(reg));
    return Scaffold(
      appBar: AppBar(title: const Text('タイトルの詳細')),
      body: asyncSection(progress.whenData((stage) => stage.titles), (list) {
        for (final t in list) {
          if (t.id == titleId) {
            return TitleDetailView(
              reg: reg,
              title: t,
              onDeleted: () => Navigator.of(context).pop(),
            );
          }
        }
        return const Center(child: Text('タイトルが見つかりません'));
      }, onRetry: () => ref.invalidate(titlesProvider(reg))),
    );
  }
}

/// The title detail: merged XSRS + DIDL information and the playback
/// action. When the title carries a mobile resource alongside the
/// original, a playback quality choice is offered (plan 33); the
/// choice starts from the saved playback quality — the original
/// quality until one is saved — and writes changes back to it.
class TitleDetailView extends ConsumerStatefulWidget {
  const TitleDetailView({
    super.key,
    required this.reg,
    required this.title,
    this.onDeleted,
  });

  final RegisteredNasne reg;
  final RecordedTitle title;

  /// Runs after this title was deleted from the detail view
  /// (plan 86.3): the pushed detail page goes back to the list.
  /// Null in the two-pane layout, where the refreshed list
  /// simply stops resolving the selection.
  final VoidCallback? onDeleted;

  @override
  ConsumerState<TitleDetailView> createState() => _TitleDetailViewState();
}

class _TitleDetailViewState extends ConsumerState<TitleDetailView> {
  /// Playback quality choice (plan 33; explicit DR / 3倍 /
  /// モバイル since the KAI fork import). The visit starts
  /// from the saved quality (playbackQualityProvider) and a
  /// change here writes back to it, so the choice carries to
  /// the next viewing. Null until the viewer touches the
  /// choice on this visit — the saved value, including its
  /// asynchronous restore, shows through meanwhile.
  PlaybackQuality? _qualityChoice;

  /// The quality in effect on this visit: this screen's own
  /// choice once made, the saved quality otherwise.
  PlaybackQuality get _quality =>
      _qualityChoice ?? ref.read(playbackQualityProvider);

  /// A playback start is in flight (plan 35). Starting takes a
  /// second or more (credentials -> HEAD -> AKE -> proxy); the
  /// build-13 field log showed a second tap in that window
  /// starting a whole second session, whose player screen then
  /// shared — and dropped — the first one's wakelock. While a
  /// start is in flight the button is disabled and _play is
  /// re-entrancy-guarded.
  bool _starting = false;

  /// A protection update is in flight (plan 98). The switch is
  /// disabled meanwhile: a second flip would be built from the
  /// same listed document as the first, and the two updates
  /// have no order between them worth having.
  bool _protectBusy = false;

  RegisteredNasne get reg => widget.reg;
  RecordedTitle get title => widget.title;

  Future<void> _toggleProtection(bool protect) async {
    setState(() => _protectBusy = true);
    try {
      await setRecordedTitleProtection(
        context: context,
        ref: ref,
        reg: reg,
        title: title,
        protect: protect,
      );
    } finally {
      if (mounted) setState(() => _protectBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = title;
    // The quality choice in effect: this visit's own choice
    // once made, the saved quality otherwise. Watching the
    // saved quality rebuilds this view when its asynchronous
    // restore lands.
    final PlaybackQuality preferredQuality =
        _qualityChoice ?? ref.watch(playbackQualityProvider);
    // The protection state this view shows is the loaded
    // list's: a successful toggle rewrites it there (plan 103),
    // and this view is rebuilt with the updated title.
    final protectValue = t.protectFlag;
    final channels = ref.watch(channelsProvider(reg)).value;
    final credentialSummary = ref.watch(credentialSummaryProvider);
    final credentialsMissing =
        credentialSummary.hasValue && credentialSummary.value == null;
    final sizeBytes = t.res
        .map((r) => r.cleartextSize)
        .whereType<int>()
        .firstOrNull;
    final qualities = [
      for (final r in t.res)
        if (r.quality != null) r.quality!,
    ];
    // Only the qualities this title actually offers are
    // presented; the saved preference resolves onto one of
    // them (core/playback_quality.dart).
    final availableQualities = t.res.availableQualities;
    final effectiveQuality = t.res.effectiveQuality(preferredQuality);
    return ListView(
      padding: const EdgeInsets.all(16),
      // TV: D-pad traversal can only move to children the
      // sliver has laid out, and the stretch between the
      // protection switch and the play controls — the size /
      // resume / quality rows plus the description sections —
      // is far longer than the default cache extent, so focus
      // stopped dead at the switch and the play button could
      // never be reached by remote (measured on a real unit:
      // the gap is ~750 px). Lay out the whole page up front;
      // it is a page of text, so the cost is negligible. The
      // standard variant keeps the default extent.
      scrollCacheExtent: ref.watch(appVariantProvider).isTv
          ? const ScrollCacheExtent.pixels(3000)
          : null,
      children: [
        if (!t.recordingFlag) _TitleThumbnailBanner(reg: reg, titleId: t.id),
        // TV: the heading is display-only; it holds focus
        // (TvFocusAnchor) so D-pad traversal can scroll back to
        // the top of the detail (plan 123).
        TvFocusAnchor(
          child: BroadcastTitleText(
            title: t.title,
            style: Theme.of(context).textTheme.titleLarge,
            maxLines: null,
          ),
        ),
        // The title's attribute marks as badges under the
        // heading (epg_title_badges.dart); nothing renders
        // when the title carries none.
        if (parseBroadcastTitleBadges(t.title).attributeMarks.isNotEmpty) ...[
          const SizedBox(height: 6),
          BroadcastMarkBadgesRow(title: t.title),
        ],
        const SizedBox(height: 12),
        if (t.scheduledStart != null)
          FieldRow(
            label: '録画日時',
            value: formatDateTimeWithWeekdayJst(t.scheduledStart!),
          ),
        if (t.scheduledDurationSeconds != null)
          FieldRow(
            label: '長さ',
            value: formatDurationSeconds(t.scheduledDurationSeconds!),
          ),
        FieldRow(
          label: 'チャンネル',
          value: t.channelName ?? channelDisplayName(channels, t.channel),
        ),
        if (t.genre != null && t.genre!.isNotEmpty)
          FieldRow(label: 'ジャンル', value: t.genre!),
        if (t.desiredQualityMode != null)
          FieldRow(
            label: '画質モード',
            value: qualityModeLabel(t.desiredQualityMode!),
          ),
        if (t.copyCountRemaining != null)
          FieldRow(label: '残コピー回数', value: '${t.copyCountRemaining} 回'),
        // The protection row (plan 98): a switch for finished
        // titles. A title still being recorded keeps the static
        // display — the verified update shape covers finished
        // titles, and a recording's listed item is still
        // changing under the unit.
        if (t.recordingFlag)
          FieldRow(label: '保護', value: t.protectFlag ? '保護あり' : 'なし')
        else
          _ProtectionRow(
            protect: protectValue,
            onChanged: _protectBusy ? null : _toggleProtection,
          ),
        if (t.recordingFlag) const FieldRow(label: '状態', value: '録画中'),
        if (sizeBytes != null)
          FieldRow(label: 'サイズ', value: formatBytes(sizeBytes)),
        if (t.resumePointSeconds != null && t.resumePointSeconds! > 0)
          FieldRow(
            label: '再開位置',
            value: formatDurationSeconds(t.resumePointSeconds!),
          ),
        if (qualities.isNotEmpty)
          FieldRow(label: 'res 品質', value: qualities.join(', ')),
        if (t.description != null && t.description!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('概要', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(t.description!),
        ],
        if (t.longDescription != null && t.longDescription!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('詳細', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(t.longDescription!),
        ],
        const SizedBox(height: 24),
        if (availableQualities.length > 1) ...[
          Text('再生画質', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<PlaybackQuality>(
            segments: [
              for (final quality in availableQualities)
                ButtonSegment(
                  value: quality,
                  label: Text(t.res.qualityLabel(quality)),
                ),
            ],
            selected: {effectiveQuality!},
            onSelectionChanged: (selection) {
              setState(() => _qualityChoice = selection.first);
              ref.read(playbackQualityProvider.notifier).set(selection.first);
            },
          ),
          const SizedBox(height: 16),
        ],
        FilledButton.icon(
          onPressed: _starting ? null : () => _play(context, ref),
          icon: const Icon(Icons.play_arrow),
          label: Text(title.recordingFlag ? '追っかけ再生' : '再生'),
        ),
        // The credential note shows only while no pair is
        // imported (plan 86.2): as a permanent fixture it told
        // people who had already imported that they still had
        // something to do. While the state is loading nothing
        // is shown, so the text never flickers in and out.
        if (credentialsMissing) ...[
          const SizedBox(height: 8),
          const Text('録画の再生には資格情報のインポートが必要です。'),
        ],
        const SizedBox(height: 24),
        OutlinedButton.icon(
          onPressed: () => deleteRecordedTitle(
            context: context,
            ref: ref,
            reg: reg,
            title: title,
            onDeleted: widget.onDeleted,
          ),
          icon: Icon(
            Icons.delete_outline,
            color: Theme.of(context).colorScheme.error,
          ),
          label: Text(
            'このタイトルを削除',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
  }

  /// The episode after [current] in its series folder, from
  /// the loaded title list (fork import). The grouping runs
  /// over the current snapshot; a title in no folder — or a
  /// list that has not loaded — has no next episode.
  RecordedTitle? _resolveFollowing(RecordedTitle current) {
    final all = ref.read(titlesProvider(reg)).value?.titles;
    if (all == null || all.isEmpty) return null;
    for (final group in groupRecordedTitles(
      all,
      sort: TitleSortOrder.recordedOldest,
    )) {
      if (!group.isFolder) continue;
      if (group.titles.any((t) => t.id == current.id)) {
        return resolveNextEpisodeInSeries(
          current: current,
          groupTitles: group.titles,
        );
      }
    }
    return null;
  }

  /// The player's next-episode starter (fork import): begins
  /// [episode] at its head (autoplay never resumes — the
  /// episode has not been watched yet in this sitting) and
  /// resolves the episode after it, so a chain advances.
  Future<NextEpisodePlayback?> _startNextEpisode(
    WidgetRef ref,
    RecordedTitle episode,
  ) async {
    if (episode.res.isEmpty) return null;
    final engine = ref.read(deviceServicesProvider(reg)).playback;
    if (!engine.isSupported) return null;
    final res =
        episode.res.resForPreferredQuality(_quality) ?? episode.res.first;
    final session = await engine.startPlayback(episode, res);
    return NextEpisodePlayback(
      session: session,
      title: episode,
      followingEpisode: _resolveFollowing(episode),
    );
  }

  /// The player's chase follow-on starter (fork import):
  /// re-reads the title list, finds the following programme on
  /// the same channel that is itself recording, and starts
  /// chasing it. A stale snapshot would miss a recording that
  /// began after the list loaded, so the list is re-fetched
  /// here rather than read from the provider.
  Future<NextEpisodePlayback?> _startChaseFollow(
    WidgetRef ref,
    RecordedTitle finished,
  ) async {
    final services = ref.read(deviceServicesProvider(reg));
    final List<RecordedTitle> titles;
    try {
      titles = await services.titles.listTitles(withMetadata: false);
    } catch (_) {
      return null;
    }
    final next = nextChaseTitle(current: finished, titles: titles);
    if (next == null || next.res.isEmpty) return null;
    if (!services.playback.isSupported) return null;
    final res = next.res.resForPreferredQuality(_quality) ?? next.res.first;
    final session = await services.playback.startPlayback(next, res);
    return NextEpisodePlayback(session: session, title: next);
  }

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    if (_starting) return;
    final engine = ref.read(deviceServicesProvider(reg)).playback;
    if (!engine.isSupported) {
      await showPlaybackUnsupportedDialog(context, subject: '録画の再生');
      return;
    }
    if (title.res.isEmpty) {
      showSnack(context, '再生可能なコンテンツがありません');
      return;
    }
    final res = title.res.resForPreferredQuality(_quality) ?? title.res.first;
    // Resume (plan 86): a title the viewer stopped midway offers
    // its recorded position. Ask before starting — beginning a
    // session is the expensive step, and the choice belongs
    // before it, not after. A recording in progress offers no
    // resume (plan 90): a chase always starts at the head.
    var initialStart = title.recordingFlag ? null : resumeStartOf(title);
    if (initialStart != null) {
      final resume = await showResumeChoiceDialog(context, initialStart);
      if (!context.mounted) return;
      if (resume == null) return;
      // Continuing opens a little before the recorded position:
      // the context rewind of resumeRewind (plan 98 / 102).
      initialStart = resume ? resumePlaybackStartOf(title) : null;
    }
    setState(() => _starting = true);
    try {
      await startPlaybackAndShowPlayer(
        context: context,
        ref: ref,
        start: () => engine.startPlayback(title, res),
        buildPlayer: (session) => PlayerScreen(
          title: title.title,
          session: session,
          initialStart: initialStart,
          // Leaving the player reports where the viewing
          // stopped (plan 102), so the unit's resume point is
          // there for the next viewing — in this app or in
          // the official client — and the loaded list follows
          // the report at once (plan 104 follow-up).
          // A chase viewing reports no resume position (plan
          // 90): the resume write's meaning for a title still
          // being recorded is unmeasured, so the callback is
          // withheld rather than guessed at.
          onResumePosition: title.recordingFlag
              ? null
              : (position) => reportResumePosition(
                  ref: ref,
                  reg: reg,
                  titleId: title.id,
                  position: position,
                ),
          // The chapter points load as the player opens
          // (plan 112); the service validates them against
          // the listed duration, and an empty answer leaves
          // the player without chapter controls.
          loadChapters: () => ref
              .read(deviceServicesProvider(reg))
              .titles
              .fetchChapters(
                title.id,
                durationSeconds: title.scheduledDurationSeconds ?? 0,
              ),
          // Next-episode autoplay (fork import): the setting
          // gates whether a next episode is offered at all; the
          // player only ever sees an offered episode. A chase
          // takes the follow-on path below instead.
          currentEpisode: title,
          chase: title.recordingFlag,
          onChaseFollowNext: title.recordingFlag
              ? (finished) => _startChaseFollow(ref, finished)
              : null,
          nextEpisode:
              !title.recordingFlag && ref.read(autoPlayNextEpisodeProvider)
              ? _resolveFollowing(title)
              : null,
          onPlayNextEpisode: (episode) => _startNextEpisode(ref, episode),
          onEpisodeCompleted: (finished) => reportResumePosition(
            ref: ref,
            reg: reg,
            titleId: finished.id,
            position: Duration.zero,
          ),
          // The Jikkyo past-log sync (plan 176) keys on the
          // recording's broadcast window; a title without a
          // listed start or duration has no window to sync
          // against and offers no overlay.
          jikkyoRecorded: _jikkyoRecordedFor(title),
        ),
        unsupportedSubject: '録画の再生',
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// The Jikkyo past-log source for a recording
  /// (plan 176): the channel identity the XSRS listing
  /// carries (broadcasting type + service id) and the DIDL
  /// channel name, with the broadcast window the archive
  /// sync keys on. Null when the listing gives no start or
  /// no duration — the archive cannot be queried without
  /// both, so the player offers no overlay for such a
  /// title.
  JikkyoRecordedSource? _jikkyoRecordedFor(RecordedTitle title) {
    final start = title.scheduledStart;
    final duration = title.scheduledDurationSeconds;
    if (start == null || duration == null || duration <= 0) return null;
    final channel = title.channel;
    return JikkyoRecordedSource(
      channel: JikkyoChannelSource(
        broadcastingType: channel?.broadcastingType,
        serviceId: channel?.serviceId,
        channelName: title.channelName,
      ),
      scheduledStart: start,
      durationSeconds: duration,
    );
  }
}
