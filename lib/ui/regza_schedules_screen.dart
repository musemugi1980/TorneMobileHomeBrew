/// The REGZA reservation list (docs/regza-reservation-
/// design.md): the 予約 tab's body when a TOSHIBA generic
/// DTCP-IP device is selected. Reservations come from the
/// unit's ネットdeナビ API; creating is manual (time-based)
/// only in v1, and the list is re-read after a create so what
/// shows is what the unit actually stored (design section
/// 3-6 — the unit may adjust the requested times).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'error_messages.dart';
import 'format.dart';
import 'regza_navi_credential_screen.dart';
import 'widgets.dart';

/// The human label for a reservation's weekday repeat mask
/// (Sun 1, Mon 2, Tue 4, Wed 8, Thu 16, Fri 32, Sat 64).
/// The device's own combined presets get their usual names;
/// anything else is spelled out per weekday.
String regzaRepeatLabel(int mask) {
  switch (mask) {
    case 0:
      return '繰り返しなし';
    case 127:
      return '毎日';
    case 62:
      return '毎週 月～金';
    case 126:
      return '毎週 月～土';
    case 124:
      return '毎週 火～土';
  }
  const weekdays = ['日', '月', '火', '水', '木', '金', '土'];
  final days = [
    for (var i = 0; i < 7; i++)
      if (mask & (1 << i) != 0) weekdays[i],
  ];
  return '毎週 ${days.join('・')}';
}

/// The channel's display name for a reservation, matched on
/// (network, channel number); the number itself when the
/// channel list does not carry it (BS / CS names are empty on
/// the unit and fall back through [RegzaChannel.displayName]).
String _channelName(List<RegzaChannel> channels, RegzaSchedule s) {
  for (final ch in channels) {
    if (ch.network == s.network && ch.channelNumber == s.channelNumber) {
      return ch.displayName;
    }
  }
  return s.channelNumber;
}

class RegzaSchedulesScreen extends ConsumerWidget {
  const RegzaSchedulesScreen({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasCredentials =
        ref.watch(regzaNaviHasCredentialsProvider(registration));
    final ready = hasCredentials.value ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('予約'),
        actions: [
          if (ready)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () {
                ref.invalidate(regzaSchedulesProvider(registration));
                ref.invalidate(regzaChannelsProvider(registration));
              },
            ),
        ],
      ),
      floatingActionButton: ready
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      RegzaScheduleFormPage(registration: registration),
                ),
              ),
              icon: const Icon(Icons.add),
              label: const Text('新規予約'),
            )
          : null,
      body: asyncSection(hasCredentials, (has) {
        if (!has) {
          return _CredentialsGuidance(registration: registration);
        }
        return _ScheduleList(registration: registration);
      }, onRetry: () =>
          ref.invalidate(regzaNaviHasCredentialsProvider(registration))),
    );
  }
}

/// Shown while no ネットdeナビ credentials are stored for the
/// device: reservations cannot even be listed without them.
class _CredentialsGuidance extends StatelessWidget {
  const _CredentialsGuidance({required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '予約を使うには、ネットdeナビのユーザー名とパスワードが必要です。',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      RegzaNaviCredentialScreen(registration: registration),
                ),
              ),
              icon: const Icon(Icons.key_outlined),
              label: const Text('資格情報を入力'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleList extends ConsumerWidget {
  const _ScheduleList({required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final schedules = ref.watch(regzaSchedulesProvider(registration));
    final channels =
        ref.watch(regzaChannelsProvider(registration)).value ??
            const <RegzaChannel>[];
    return asyncSection(schedules, (list) {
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
              '${formatDateTimeWithWeekdayJst(s.start)} $name\n'
              '${formatTimeJst(s.start)}〜${formatTimeJst(s.end)}'
              ' (${formatDurationSeconds(s.durationSeconds)})'
              '${s.isRepeating ? ' ${regzaRepeatLabel(s.repeatMask)}' : ''}'
              '${s.enabled ? '' : ' スキップ'}'
              '${s.recording ? ' 録画中' : ''}',
            ),
            isThreeLine: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => RegzaScheduleDetailPage(
                  registration: registration,
                  schedule: s,
                  channelName: name,
                ),
              ),
            ),
          );
        },
      );
    }, onRetry: () => ref.invalidate(regzaSchedulesProvider(registration)));
  }
}

/// One REGZA reservation: its fields and the delete action
/// (v1 has no edit — design section 3-2).
class RegzaScheduleDetailPage extends ConsumerWidget {
  const RegzaScheduleDetailPage({
    super.key,
    required this.registration,
    required this.schedule,
    required this.channelName,
  });

  final RegisteredGenericDtcp registration;
  final RegzaSchedule schedule;
  final String channelName;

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
          FieldRow(label: 'チャンネル', value: channelName),
          FieldRow(label: '開始', value: formatDateTimeWithWeekdayJst(s.start)),
          FieldRow(label: '終了', value: formatDateTimeWithWeekdayJst(s.end)),
          FieldRow(
              label: '長さ', value: formatDurationSeconds(s.durationSeconds)),
          if (s.isRepeating)
            FieldRow(label: '繰り返し', value: regzaRepeatLabel(s.repeatMask)),
          if (!s.enabled) const FieldRow(label: '状態', value: 'スキップ'),
          if (s.recording) const FieldRow(label: '状態', value: '録画中'),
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
          .read(regzaNaviScheduleServiceProvider(registration))
          .deleteSchedule(s);
    } on NasneError catch (e) {
      if (context.mounted) showSnack(context, userMessageForError(e));
      return;
    }
    ref.invalidate(regzaSchedulesProvider(registration));
    if (context.mounted) {
      showSnack(context, '予約を削除しました');
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }
}

/// The manual-reservation form. Opening it runs the unit's
/// dialog-initialisation call (design section 3-5), whose
/// response carries the repeat presets and the folder choices
/// the form offers.
class RegzaScheduleFormPage extends ConsumerStatefulWidget {
  const RegzaScheduleFormPage({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  ConsumerState<RegzaScheduleFormPage> createState() =>
      _RegzaScheduleFormPageState();
}

class _RegzaScheduleFormPageState
    extends ConsumerState<RegzaScheduleFormPage> {
  late final Future<RegzaEditorOptions> _options;
  RegzaChannel? _channel;
  late DateTime _date; // JST wall date (fields only)
  late TimeOfDay _time;
  final _minutes = TextEditingController(text: '30');
  final _title = TextEditingController();
  int _repeatMask = 0;
  int _folderId = 0;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _options = ref
        .read(regzaNaviScheduleServiceProvider(widget.registration))
        .openEditor('0');
    final wall = jstWallClock(DateTime.now().add(const Duration(hours: 1)));
    _date = DateTime(wall.year, wall.month, wall.day);
    _time = TimeOfDay(hour: wall.hour, minute: 0);
  }

  @override
  void dispose() {
    _minutes.dispose();
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final channelsAsync = ref.watch(regzaChannelsProvider(widget.registration));
    final terrestrial = [
      for (final ch in channelsAsync.value ?? const <RegzaChannel>[])
        if (ch.network == 0) ch,
    ];
    if (_channel == null && terrestrial.isNotEmpty) {
      _channel = terrestrial.first;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('新規予約')),
      body: FutureBuilder<RegzaEditorOptions>(
        future: _options,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  snapshot.error is NasneError
                      ? userMessageForError(snapshot.error!)
                      : 'エラーが発生しました。',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final options = snapshot.data!;
          return _form(context, terrestrial, options);
        },
      ),
    );
  }

  Widget _form(
    BuildContext context,
    List<RegzaChannel> terrestrial,
    RegzaEditorOptions options,
  ) {
    final folders = [
      for (final drive in options.drives) ...drive.folders,
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<RegzaChannel>(
          initialValue: _channel,
          decoration: const InputDecoration(labelText: 'チャンネル'),
          items: [
            for (final ch in terrestrial)
              DropdownMenuItem(
                value: ch,
                child: Text('${ch.channelNumber} ${ch.displayName}'),
              ),
          ],
          onChanged: (value) => setState(() => _channel = value),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text(
                  '${_date.year}/${_date.month}/${_date.day}',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickTime,
                icon: const Icon(Icons.schedule),
                label: Text(
                  '${_time.hour.toString().padLeft(2, '0')}:'
                  '${_time.minute.toString().padLeft(2, '0')}',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _minutes,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: '長さ (分)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          initialValue: _repeatMask,
          decoration: const InputDecoration(labelText: '繰り返し'),
          items: [
            for (final preset in options.repeatPresets)
              DropdownMenuItem(
                value: preset.mask,
                child: Text(
                  preset.mask == 0 ? 'しない' : regzaRepeatLabel(preset.mask),
                ),
              ),
          ],
          onChanged: (value) =>
              setState(() => _repeatMask = value ?? 0),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          initialValue: _folderId,
          decoration: const InputDecoration(labelText: 'フォルダ'),
          items: [
            const DropdownMenuItem(value: 0, child: Text('指定なし')),
            for (final folder in folders)
              if (folder.id != 0)
                DropdownMenuItem(
                  value: folder.id,
                  child: Text(folder.name),
                ),
          ],
          onChanged: (value) => setState(() => _folderId = value ?? 0),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _title,
          decoration: const InputDecoration(
            labelText: '予約名 (任意)',
            hintText: '空欄のときは機器が番組名を付けます',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? '作成中…' : '予約を作成'),
        ),
      ],
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(_date.year - 1),
      lastDate: DateTime(_date.year + 2),
    );
    if (picked != null) {
      setState(
          () => _date = DateTime(picked.year, picked.month, picked.day));
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null) setState(() => _time = picked);
  }

  Future<void> _submit() async {
    final channel = _channel;
    if (channel == null) {
      showSnack(context, 'チャンネルを選択してください');
      return;
    }
    final minutes = int.tryParse(_minutes.text.trim());
    if (minutes == null || minutes < 1 || minutes > 1440) {
      showSnack(context, '長さは 1〜1440 分で入力してください');
      return;
    }
    final start = instantFromJstWall(
      DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute),
    );
    final service =
        ref.read(regzaNaviScheduleServiceProvider(widget.registration));
    setState(() => _submitting = true);
    final RegzaWriteResult result;
    try {
      result = await service.createSchedule(NewRegzaSchedule(
        channel: channel,
        start: start,
        durationSeconds: minutes * 60,
        title: _title.text.trim(),
        repeatMask: _repeatMask,
        folderId: _folderId,
      ));
    } on NasneError catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        showSnack(context, userMessageForError(e));
      }
      return;
    }
    // Re-read and show what the unit actually stored: it may
    // have adjusted the requested times (design section 3-6).
    String message = '予約を作成しました';
    try {
      final stored = await service.listSchedules();
      for (final s in stored) {
        if (s.id == result.schid) {
          if (s.start != start || s.durationSeconds != minutes * 60) {
            message = '機器側で調整されました: '
                '${formatDateTimeWithWeekdayJst(s.start)}〜'
                '${formatTimeJst(s.end)}';
          }
          break;
        }
      }
    } catch (_) {
      // The create itself succeeded; the confirmation read is
      // best-effort and the list screen re-reads anyway.
    }
    if (result.isWarning) {
      message = '警告つきで登録されました。$message';
    }
    ref.invalidate(regzaSchedulesProvider(widget.registration));
    if (mounted) {
      showSnack(context, message);
      Navigator.of(context).pop();
    }
  }
}
