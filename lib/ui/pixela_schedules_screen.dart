/// The PIXELA reservation list (design section 10): the
/// 予約 tab's body when a PIXELA tuner is selected. Lists
/// the tuner's reservations in start order with a detail
/// page that can delete; creating happens from the
/// programme guide's event detail (the firmware offers no
/// enable / disable or conflict actions to surface here).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'error_messages.dart';
import 'format.dart';
import 'widgets.dart';

class PixelaSchedulesScreen extends ConsumerWidget {
  const PixelaSchedulesScreen({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedules = ref.watch(pixelaSchedulesProvider(registration));
    final bands = ref.watch(pixelaLiveChannelsProvider(registration)).value;
    final channels = [
      for (final band in bands ?? const <LiveBand>[]) ...band.channels,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('予約'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '更新',
            onPressed: () =>
                ref.invalidate(pixelaSchedulesProvider(registration)),
          ),
        ],
      ),
      body: asyncSection(schedules, (list) {
        if (list.isEmpty) {
          return const Center(child: Text('予約はありません'));
        }
        return ListView.builder(
          itemCount: list.length,
          itemBuilder: (context, i) {
            final s = list[i];
            final name = _channelName(channels, s);
            return ListTile(
              leading: const Icon(Icons.event_note_outlined),
              title: Text(
                s.title.isEmpty ? '（タイトルなし）' : s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${formatDateTimeWithWeekdayJst(s.start)}'
                '${name == null ? '' : ' $name'}\n'
                '${formatTimeJst(s.start)}〜${formatTimeJst(s.end)}'
                ' (${formatDurationSeconds(s.durationSeconds)})',
              ),
              isThreeLine: true,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PixelaScheduleDetailPage(
                    registration: registration,
                    schedule: s,
                    channelName: name,
                  ),
                ),
              ),
            );
          },
        );
      }, onRetry: () => ref.invalidate(pixelaSchedulesProvider(registration))),
    );
  }
}

/// The channel's display name for a reservation, matched
/// on the (network, transport stream, service) id set;
/// null when the catalog does not carry the channel.
String? _channelName(List<LiveChannel> channels, PixelaRecordSchedule s) {
  for (final ch in channels) {
    if (ch.networkId == s.networkId &&
        ch.transportStreamId == s.transportStreamId &&
        ch.serviceId == s.serviceId) {
      return ch.channelName;
    }
  }
  return null;
}

/// One PIXELA reservation: its fields and the delete
/// action.
class PixelaScheduleDetailPage extends ConsumerWidget {
  const PixelaScheduleDetailPage({
    super.key,
    required this.registration,
    required this.schedule,
    this.channelName,
  });

  final RegisteredPixela registration;
  final PixelaRecordSchedule schedule;
  final String? channelName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = schedule;
    return Scaffold(
      appBar: AppBar(title: const Text('予約の詳細')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (s.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                s.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          if (channelName != null)
            FieldRow(label: 'チャンネル', value: channelName!),
          FieldRow(label: '開始', value: formatDateTimeWithWeekdayJst(s.start)),
          FieldRow(label: '終了', value: formatDateTimeWithWeekdayJst(s.end)),
          FieldRow(label: '長さ', value: formatDurationSeconds(s.durationSeconds)),
          FieldRow(label: '画質', value: s.desiredRecordQuality),
          FieldRow(label: '状態', value: s.scheduleState),
          if (s.timeMigration != 0)
            const FieldRow(label: '時刻追随', value: 'あり'),
          const SizedBox(height: 24),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _delete(context, ref),
                icon: const Icon(Icons.delete_outline),
                label: const Text('削除'),
              ),
            ],
          ),
        ],
      ),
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
          .read(pixelaScheduleServiceProvider(registration))
          .deleteSchedule(s.id);
    } on NasneError catch (e) {
      if (context.mounted) showSnack(context, userMessageForError(e));
      return;
    }
    ref.invalidate(pixelaSchedulesProvider(registration));
    if (context.mounted) {
      showSnack(context, '予約を削除しました');
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }
}
