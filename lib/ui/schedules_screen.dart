/// Schedules screen (plan 5.6 item 2): the reservation list in
/// chronological order, with create / edit / delete and conflict
/// warnings (via the form). On wide layouts the detail opens in a
/// second pane; on narrow layouts it is a pushed page (plan 12.7).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/cs_epg_providers.dart';
import '../app/providers.dart';
import '../app/recurring_schedule.dart';
import '../app/state.dart';
import '../app/weekly_schedule.dart';
import '../core/core.dart';
import 'channel_badge.dart';
import 'error_messages.dart';
import 'format.dart';
import 'auto_record_screen.dart';
import 'generic_dtcp_device_screen.dart';
import 'pixela_schedules_screen.dart';
import 'regza_schedules_screen.dart';
import 'schedule_form.dart';
import 'tv_focus.dart';
import 'widgets.dart';

/// Width at or above which list and detail sit side by side.
const double twoPaneBreakpoint = 1000;

class SchedulesScreen extends ConsumerStatefulWidget {
  const SchedulesScreen({super.key});

  @override
  ConsumerState<SchedulesScreen> createState() => _SchedulesScreenState();
}

class _SchedulesScreenState extends ConsumerState<SchedulesScreen> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    // A selected PIXELA tuner shows its own reservation
    // list (design section 10).
    final device = ref.watch(selectedDeviceProvider);
    if (device is SelectedPixelaDevice) {
      return PixelaSchedulesScreen(registration: device.registration);
    }
    // Generic DTCP-IP devices are live-only, except REGZA
    // (TOSHIBA) units, whose reservations come from the
    // ネットdeナビ API (docs/regza-reservation-design.md).
    if (device is SelectedGenericDtcpDevice) {
      final registration = device.registration;
      if (registration.isRegza) {
        return RegzaSchedulesScreen(registration: registration);
      }
      return Scaffold(
        appBar: AppBar(title: const Text('予約')),
        body: const GenericDtcpUnsupportedView(feature: '予約'),
      );
    }
    final reg = switch (device) {
      SelectedNasneDevice(:final registration) => registration,
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('予約'),
        actions: [
          IconButton(
            icon: const Icon(Icons.auto_awesome_outlined),
            tooltip: 'おまかせ録画',
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const AutoRecordScreen())),
          ),
          if (reg != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () => ref.invalidate(schedulesProvider(reg)),
            ),
        ],
      ),
      floatingActionButton: reg == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => ScheduleFormPage.create(reg)),
              ),
              icon: const Icon(Icons.add),
              label: const Text('新規予約'),
            ),
      body: reg == null
          ? NoDeviceView(
              onRegister: () =>
                  ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
            )
          : _ScheduleList(
              reg: reg,
              selectedId: _selectedId,
              onSelect: (schedule, twoPane) {
                if (twoPane) {
                  setState(() => _selectedId = schedule.id);
                } else {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          ScheduleDetailPage(reg: reg, scheduleId: schedule.id),
                    ),
                  );
                }
              },
              onDeleted: () => setState(() => _selectedId = null),
            ),
    );
  }
}

class _ScheduleList extends ConsumerWidget {
  const _ScheduleList({
    required this.reg,
    required this.selectedId,
    required this.onSelect,
    required this.onDeleted,
  });

  final RegisteredNasne reg;
  final String? selectedId;
  final void Function(RecordSchedule schedule, bool twoPane) onSelect;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedules = ref.watch(schedulesProvider(reg));
    final terrestrial =
        ref.watch(channelsProvider(reg)).value ?? const <Channel>[];
    final needsBs =
        schedules.value?.any(
          (s) => s.channel.broadcastingType == bsBroadcastingType,
        ) ??
        false;
    final bs = needsBs
        ? (ref.watch(bsChannelsProvider(reg)).value ?? const <Channel>[])
        : const <Channel>[];
    final needsCs =
        schedules.value?.any(
          (s) => s.channel.broadcastingType == csBroadcastingType,
        ) ??
        false;
    final cs = needsCs
        ? (ref.watch(csChannelsProvider(reg)).value ?? const <Channel>[])
        : const <Channel>[];
    final channels = [...terrestrial, ...bs, ...cs];
    return asyncSection(schedules, (list) {
      final weeklyGroups = weeklyScheduleGroups(list);
      if (list.isEmpty) {
        return const Center(child: Text('予約はありません'));
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          // One width decides both the layout and the tap
          // behaviour: the width this list actually gets. Reading
          // the MediaQuery window width for the tap instead left
          // a band (window >= breakpoint, list < breakpoint, e.g.
          // a 1024-wide iPad in landscape past the shell's rail)
          // where a tap updated only the selection and opened
          // nothing. See titles_screen.dart for the full note.
          final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
          final listView = ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, i) {
              final s = list[i];
              final weeklyGroup = weeklyGroups[s.id];
              // A device-native recurring reservation (plan
              // 201) is labelled by its own rule, and an entry
              // whose condition id this app has not measured
              // is labelled undetermined rather than passed
              // off as a one-off (plan 203); the inferred
              // chain label below is only for the batch-created
              // reservations of plan 184.
              final conditionLabel = recurrenceConditionLabel(s.conditionId);
              return ListTile(
                selected: s.id == selectedId,
                // Station logo + 3-digit number lead the
                // row (channel_badge.dart); the programme
                // title (or station name) and the date /
                // time / recording mode follow in reading
                // order.
                leading: ChannelIdentity(reg: reg, channel: s.channel),
                title: Text(
                  s.title ?? channelDisplayName(channels, s.channel),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${formatDateTimeWithWeekdayJst(s.start)} '
                  '${formatTimeJst(s.start)}〜${formatTimeJst(s.end)}'
                  ' (${formatDurationSeconds(s.durationSeconds)})'
                  ' 画質 ${qualityModeLabel(s.desiredQualityMode)}'
                  '${conditionLabel.isNotEmpty
                      ? ' $conditionLabel'
                      : weeklyGroup == null
                      ? ''
                      : ' 毎週 ${weeklyGroup.occurrenceOf(s.id)}/${weeklyGroup.total}'}'
                  '${s.title != null ? ' ${channelDisplayName(channels, s.channel)}' : ''}',
                ),
                trailing: s.priorityFlag != 0
                    ? const Icon(Icons.priority_high, size: 18)
                    : null,
                onTap: () => onSelect(s, twoPane),
              );
            },
          );
          if (!twoPane) return listView;
          RecordSchedule? selected;
          for (final s in list) {
            if (s.id == selectedId) selected = s;
          }
          return Row(
            children: [
              Expanded(flex: 5, child: listView),
              const VerticalDivider(thickness: 1, width: 1),
              Expanded(
                flex: 6,
                child: selected == null
                    ? const Center(child: Text('予約を選択してください'))
                    : ScheduleDetailView(
                        reg: reg,
                        schedule: selected,
                        weeklyGroup: weeklyGroups[selected.id],
                        onDeleted: onDeleted,
                      ),
              ),
            ],
          );
        },
      );
    }, onRetry: () => ref.invalidate(schedulesProvider(reg)));
  }
}

/// Detail page for narrow layouts; resolves the reservation from the
/// list provider so edits are reflected when the form returns.
class ScheduleDetailPage extends ConsumerWidget {
  const ScheduleDetailPage({
    super.key,
    required this.reg,
    required this.scheduleId,
  });

  final RegisteredNasne reg;
  final String scheduleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedules = ref.watch(schedulesProvider(reg));
    return Scaffold(
      appBar: AppBar(title: const Text('予約の詳細')),
      body: asyncSection(schedules, (list) {
        final weeklyGroups = weeklyScheduleGroups(list);
        for (final s in list) {
          if (s.id == scheduleId) {
            return ScheduleDetailView(
              reg: reg,
              schedule: s,
              weeklyGroup: weeklyGroups[s.id],
            );
          }
        }
        return const Center(child: Text('予約が見つかりません'));
      }, onRetry: () => ref.invalidate(schedulesProvider(reg))),
    );
  }
}

/// The reservation detail: fields plus edit / time-change / delete
/// actions implementing the plan 12.5 operation semantics.
class ScheduleDetailView extends ConsumerWidget {
  const ScheduleDetailView({
    super.key,
    required this.reg,
    required this.schedule,
    this.weeklyGroup,
    this.onDeleted,
  });

  final RegisteredNasne reg;
  final RecordSchedule schedule;

  /// The visible weekly chain this reservation belongs to, if any.
  /// This is inferred from concrete list items, for reservations
  /// materialised by the pre-201 batch flow (plan 184). A
  /// device-native recurring reservation (plan 201) is recognised
  /// by its own condition id instead and never joins a chain.
  final WeeklyScheduleGroup? weeklyGroup;

  /// Called after a successful delete (wide layouts clear the pane).
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = schedule;
    // A device-native recurring reservation (plan 201): the
    // device owns its start time (it rolls forward after every
    // broadcast), and the time-change flow — delete + create —
    // would rebuild it as a one-off without the rule, so that
    // action is disabled for these entries. The sparse edit
    // stays available: it submits the condition id with its
    // current value, so the rule is preserved by construction.
    // An entry whose condition id this app has not measured
    // gets the same protection (plan 203): it may be a series
    // in disguise, and a delete-and-recreate would silently
    // drop whatever rule it carries.
    final isRecurring = isRecurrenceConditionId(s.conditionId);
    final isUnknownCondition = isUnknownConditionId(s.conditionId);
    final channels = switch (s.channel.broadcastingType) {
      bsBroadcastingType => ref.watch(bsChannelsProvider(reg)).value,
      csBroadcastingType => ref.watch(csChannelsProvider(reg)).value,
      _ => ref.watch(channelsProvider(reg)).value,
    };
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // TV: the head rows are display-only; the heading block
        // holds focus (TvFocusAnchor) so D-pad traversal can
        // scroll back to the top of the detail (plan 123). The
        // action buttons at the bottom already take focus.
        TvFocusAnchor(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (s.title != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    s.title!,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              FieldRow(
                label: 'チャンネル',
                value: channelDisplayName(channels, s.channel),
              ),
            ],
          ),
        ),
        FieldRow(label: '開始', value: formatDateTimeWithWeekdayJst(s.start)),
        FieldRow(label: '終了', value: formatDateTimeWithWeekdayJst(s.end)),
        FieldRow(label: '長さ', value: formatDurationSeconds(s.durationSeconds)),
        FieldRow(label: '画質モード', value: qualityModeLabel(s.desiredQualityMode)),
        FieldRow(label: '優先フラグ', value: '${s.priorityFlag}'),
        if (isRecurring) ...[
          FieldRow(
            label: '繰り返し',
            value: recurrenceConditionLabel(s.conditionId),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '繰り返しは nasne 本体が管理し、放送が終わると次の回へ'
              '自動で繰り越されます。開始時刻は次の回のものを表示しています。'
              '削除すると繰り返し全体が取り消されます。'
              '時刻の変更はできないため、変更する場合は削除して作り直してください。',
            ),
          ),
        ],
        if (isUnknownCondition) ...[
          const FieldRow(label: '繰り返し', value: '不明'),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'この予約の条件 ID は本アプリで未確認の値のため、'
              '繰り返し予約かどうか判定できません。'
              '時刻の変更は無効化しています。'
              '削除する場合は、繰り返し全体が取り消される可能性に'
              '注意してください。',
            ),
          ),
        ],
        if (weeklyGroup != null) ...[
          FieldRow(
            label: '繰り返し',
            value:
                '毎週（表示中 ${weeklyGroup!.total} 回中 '
                '${weeklyGroup!.occurrenceOf(s.id)} 回目）',
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '編集・時刻変更・「この回を削除」はこの回だけに適用されます。'
              '表示中の毎週予約をまとめて取り消す場合は、'
              '「毎週予約をすべて削除」を使ってください。',
            ),
          ),
        ],
        FieldRow(label: '条件 ID', value: s.conditionId),
        // recordDestinationId is deliberately not shown (plan 28):
        // on a reservation it is the creator's desired/template
        // value, not the physical destination — torne's 3倍
        // template carries 'USBHDD' while the recording lands on
        // the internal HDD (the resulting title reports 'HDD').
        // Presenting it as 録画先 would state something the device
        // itself contradicts. It stays editable in the edit form,
        // which is a raw-field editor.
        const SizedBox(height: 24),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ScheduleFormPage.edit(reg, s),
                ),
              ),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('編集'),
            ),
            OutlinedButton.icon(
              // Disabled for a device-native recurring
              // reservation and for an unknown condition id:
              // see the note at the top of build.
              onPressed: isRecurring || isUnknownCondition
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ScheduleFormPage.timeChange(reg, s),
                      ),
                    ),
              icon: const Icon(Icons.schedule),
              label: const Text('時刻を変更'),
            ),
            OutlinedButton.icon(
              onPressed: () => _delete(context, ref),
              icon: const Icon(Icons.delete_outline),
              label: Text(weeklyGroup == null ? '削除' : 'この回を削除'),
            ),
            if (weeklyGroup != null)
              OutlinedButton.icon(
                onPressed: () => _deleteWeeklyGroup(context, ref),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('毎週予約をすべて削除'),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final s = schedule;
    final ok = await confirmDialog(
      context,
      title: '予約を削除',
      message: '${formatDateTimeWithWeekdayJst(s.start)} の予約を削除しますか？',
    );
    if (!ok) return;
    try {
      await ref
          .read(deviceServicesProvider(reg))
          .schedules
          .deleteSchedule(s.id);
    } on NasneError catch (e) {
      if (context.mounted) showSnack(context, userMessageForError(e));
      return;
    }
    ref.invalidate(schedulesProvider(reg));
    onDeleted?.call();
    if (context.mounted) {
      showSnack(context, '予約を削除しました');
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }

  Future<void> _deleteWeeklyGroup(BuildContext context, WidgetRef ref) async {
    final group = weeklyGroup;
    if (group == null) return;
    final first = group.schedules.first;
    final last = group.schedules.last;
    final ok = await confirmDialog(
      context,
      title: '毎週予約をすべて削除',
      message:
          '${formatDateTimeWithWeekdayJst(first.start)} から '
          '${formatDateTimeWithWeekdayJst(last.start)} までの'
          '毎週予約 ${group.total} 件をすべて削除しますか？',
    );
    if (!ok || !context.mounted) return;

    final result = await deleteWeeklyScheduleGroup(
      ref.read(deviceServicesProvider(reg)).schedules,
      group,
    );
    ref.invalidate(schedulesProvider(reg));
    if (!context.mounted) return;

    if (!result.isComplete) {
      final selectedDeleted = result.deleted.any((s) => s.id == schedule.id);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('毎週予約を一部削除できませんでした'),
          content: Text(
            '削除 ${result.deleted.length} 件です。\n'
            '${formatDateTimeWithWeekdayJst(result.failed!.start)} の回で'
            '失敗しました（${userMessageForError(result.error!)}）。'
            '残り ${result.notAttempted.length + 1} 件は削除されていません。',
          ),
          actions: [
            FilledButton(
              autofocus: isTvVariant(context),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('閉じる'),
            ),
          ],
        ),
      );
      if (selectedDeleted) {
        onDeleted?.call();
        if (context.mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
      return;
    }

    onDeleted?.call();
    showSnack(context, '毎週予約を ${result.deleted.length} 件削除しました');
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }
}
