/// おまかせ録画 (auto record) screen (plan 192): the rule list
/// in priority order, the rule editor, and the checker runner.
///
/// Run timing, as designed in plan 192: a check runs when this
/// screen is opened (once per visit) and whenever the viewer
/// presses 今すぐチェック. There is no background / periodic
/// execution — the app has no background scheduler, and what
/// the OS would allow differs per platform, so launch-time and
/// periodic runs are held for a real-device decision (plan
/// 192.2). Results are shown on this screen (per device:
/// created / duplicate skips / cap / failures) and the last
/// run's summary stays visible until the next run.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/auto_record_checker.dart';
import '../app/bs_epg_providers.dart';
import '../app/cs_epg_providers.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'auto_record_policy.dart';
import 'epg_genre.dart';
import 'error_messages.dart';
import 'format.dart';
import 'schedule_channel_selection.dart';
import 'widgets.dart';

class AutoRecordScreen extends ConsumerStatefulWidget {
  const AutoRecordScreen({super.key});

  @override
  ConsumerState<AutoRecordScreen> createState() => _AutoRecordScreenState();
}

class _AutoRecordScreenState extends ConsumerState<AutoRecordScreen> {
  bool _running = false;
  bool _ranOnOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _ranOnOpen) return;
      _ranOnOpen = true;
      final rules = ref.read(autoRecordRulesProvider).rules;
      if (rules.any((r) => r.enabled)) unawaited(_runCheck());
    });
  }

  Future<void> _runCheck() async {
    if (_running) return;
    final registrations = ref.read(registrationsProvider).value ?? const [];
    if (registrations.isEmpty) return;
    setState(() => _running = true);
    final diag = ref.read(diagLogProvider);
    try {
      final targets = <AutoRecordTarget>[];
      for (final reg in registrations) {
        final services = ref.read(deviceServicesProvider(reg));
        final guides = <EpgGuide>[];
        for (final band in [
          terrestrialBroadcastingType,
          bsBroadcastingType,
          csBroadcastingType,
        ]) {
          try {
            final channels = await services.deviceInfo.listChannels(band);
            if (channels.isEmpty) continue;
            guides.add(
              await services.metadata.getProgrammeGuide(band, channels),
            );
          } on NasneError catch (e) {
            diag(
              DiagCategory.autoRecord,
              'guide fetch failed: host=${reg.host} band=$band error=$e',
            );
          }
        }
        targets.add(
          AutoRecordTarget(
            reg: reg,
            guides: guides,
            schedules: services.schedules,
          ),
        );
      }
      final result = await runAutoRecordCheck(
        rules: ref.read(autoRecordRulesProvider).rules,
        consumedOnce: ref.read(autoRecordConsumedProvider),
        targets: targets,
        now: DateTime.now(),
        diag: diag,
      );
      await ref
          .read(autoRecordConsumedProvider.notifier)
          .replaceAll(result.consumedOnce);
      ref.read(autoRecordLastResultProvider.notifier).set(result);
      for (final reg in registrations) {
        ref.invalidate(schedulesProvider(reg));
      }
      if (!mounted) return;
      showSnack(context, 'おまかせ録画: ${result.summary}');
    } on NasneError catch (e) {
      if (!mounted) return;
      showSnack(context, userMessageForError(e));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _editRule(AutoRecordRule? rule) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => AutoRecordRuleEditPage(rule: rule)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rulesState = ref.watch(autoRecordRulesProvider);
    final rules = rulesState.rules;
    final consumed = ref.watch(autoRecordConsumedProvider);
    final last = ref.watch(autoRecordLastResultProvider);
    final hasDevice =
        (ref.watch(registrationsProvider).value ?? const []).isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('おまかせ録画'),
        actions: [
          IconButton(
            icon: _running
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow),
            tooltip: '今すぐチェック',
            onPressed: (_running || !hasDevice) ? null : _runCheck,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editRule(null),
        icon: const Icon(Icons.add),
        label: const Text('ルールを追加'),
      ),
      body: !hasDevice
          ? NoDeviceView(
              onRegister: () =>
                  ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                if (rulesState.corrupt)
                  const ListTile(
                    leading: Icon(Icons.warning_amber),
                    title: Text('保存されたルールを読み取れませんでした'),
                    subtitle: Text(
                      '壊れた保存値は上書きされません。ルールを編集して保存すると、'
                      'その時点で新しい内容に置き換わります。',
                    ),
                  ),
                if (last != null) _LastResultTile(result: last),
                if (rules.isEmpty)
                  const ListTile(
                    title: Text('ルールはまだありません'),
                    subtitle: Text('「ルールを追加」から、キーワードやジャンルで自動予約する条件を作れます。'),
                  ),
                for (var i = 0; i < rules.length; i++)
                  _RuleTile(
                    rule: rules[i],
                    index: i,
                    count: rules.length,
                    consumed: consumed.containsKey(rules[i].id),
                    onEdit: () => _editRule(rules[i]),
                    onMove: (delta) {
                      final next = [...rules];
                      final moved = next.removeAt(i);
                      next.insert(i + delta, moved);
                      unawaited(
                        ref.read(autoRecordRulesProvider.notifier).save(next),
                      );
                    },
                    onToggle: (enabled) {
                      final next = [
                        for (final r in rules)
                          if (r.id == rules[i].id)
                            r.copyWith(enabled: enabled)
                          else
                            r,
                      ];
                      unawaited(
                        ref.read(autoRecordRulesProvider.notifier).save(next),
                      );
                    },
                    onDelete: () {
                      final next = [
                        for (final r in rules)
                          if (r.id != rules[i].id) r,
                      ];
                      unawaited(
                        ref.read(autoRecordRulesProvider.notifier).save(next),
                      );
                    },
                  ),
              ],
            ),
    );
  }
}

class _LastResultTile extends StatelessWidget {
  const _LastResultTile({required this.result});

  final AutoRecordRunResult result;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      leading: const Icon(Icons.fact_check_outlined),
      title: Text('前回のチェック: ${result.summary}'),
      subtitle: Text(formatDateTimeJst(result.startedAt)),
      children: [
        for (final created in result.created)
          ListTile(
            dense: true,
            title: Text(created.title ?? '(タイトルなし)'),
            subtitle: Text(
              '${created.host} / ${created.channelName} / '
              '${formatDateTimeJst(created.start)}',
            ),
          ),
        for (final failure in result.failures)
          ListTile(
            dense: true,
            leading: const Icon(Icons.error_outline),
            title: Text(failure.title ?? failure.ruleName ?? '予約に失敗'),
            subtitle: Text('${failure.host}: ${failure.message}'),
          ),
        for (final device in result.devices)
          if (device.error != null)
            ListTile(
              dense: true,
              leading: const Icon(Icons.error_outline),
              title: Text('${device.host} の取得に失敗'),
              subtitle: Text(device.error!),
            ),
      ],
    );
  }
}

class _RuleTile extends StatelessWidget {
  const _RuleTile({
    required this.rule,
    required this.index,
    required this.count,
    required this.consumed,
    required this.onEdit,
    required this.onMove,
    required this.onToggle,
    required this.onDelete,
  });

  final AutoRecordRule rule;
  final int index;
  final int count;
  final bool consumed;
  final VoidCallback onEdit;
  final void Function(int delta) onMove;
  final void Function(bool enabled) onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final details = <String>[
      if (rule.keyword.trim().isNotEmpty) 'キーワード: ${rule.keyword.trim()}',
      if (rule.genreLevel1 != null)
        'ジャンル: ${epgGenreLabel(rule.genreLevel1) ?? rule.genreLevel1}',
      if (rule.channelLabel != null) 'チャンネル: ${rule.channelLabel}',
      if (rule.onceOnly) consumed ? '1回だけ (消費済み)' : '1回だけ',
    ];
    return ListTile(
      title: Text(
        rule.displayName.isEmpty ? '(条件なし)' : rule.displayName,
        style: rule.enabled
            ? null
            : TextStyle(color: Theme.of(context).disabledColor),
      ),
      subtitle: Text(details.join(' / ')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_upward),
            tooltip: '優先順を上げる',
            onPressed: index > 0 ? () => onMove(-1) : null,
          ),
          IconButton(
            icon: const Icon(Icons.arrow_downward),
            tooltip: '優先順を下げる',
            onPressed: index < count - 1 ? () => onMove(1) : null,
          ),
          Switch(value: rule.enabled, onChanged: onToggle),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: '削除',
            onPressed: onDelete,
          ),
        ],
      ),
      onTap: onEdit,
    );
  }
}

/// The rule editor: every rule field from plan 192.1. The
/// channel choices come from the currently selected nasne (all
/// bands); the stored key is device-independent, so a channel
/// picked here applies to the same service on every unit.
class AutoRecordRuleEditPage extends ConsumerStatefulWidget {
  const AutoRecordRuleEditPage({super.key, this.rule});

  final AutoRecordRule? rule;

  @override
  ConsumerState<AutoRecordRuleEditPage> createState() =>
      _AutoRecordRuleEditPageState();
}

class _AutoRecordRuleEditPageState
    extends ConsumerState<AutoRecordRuleEditPage> {
  late final TextEditingController _name;
  late final TextEditingController _keyword;
  late final TextEditingController _exclude;
  int? _genre;
  String? _channelKey;
  String? _channelLabel;
  Set<int> _weekdays = {};
  TimeOfDay? _startTime;
  TimeOfDay? _endTime;
  bool _onceOnly = false;
  int _quality = 100;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    _name = TextEditingController(text: rule?.name ?? '');
    _keyword = TextEditingController(text: rule?.keyword ?? '');
    _exclude = TextEditingController(
      text: (rule?.excludeKeywords ?? const []).join('\n'),
    );
    _genre = rule?.genreLevel1;
    _channelKey = rule?.channelKey;
    _channelLabel = rule?.channelLabel;
    _weekdays = {...?rule?.weekdays};
    _startTime = rule?.startMinutes == null
        ? null
        : TimeOfDay(
            hour: rule!.startMinutes! ~/ 60,
            minute: rule.startMinutes! % 60,
          );
    _endTime = rule?.endMinutes == null
        ? null
        : TimeOfDay(
            hour: rule!.endMinutes! ~/ 60,
            minute: rule.endMinutes! % 60,
          );
    _onceOnly = rule?.onceOnly ?? false;
    _quality = rule?.qualityMode ?? 100;
  }

  @override
  void dispose() {
    _name.dispose();
    _keyword.dispose();
    _exclude.dispose();
    super.dispose();
  }

  Future<TimeOfDay?> _pickTime(TimeOfDay? current) async {
    return showTimePicker(
      context: context,
      initialTime: current ?? const TimeOfDay(hour: 0, minute: 0),
    );
  }

  void _save() {
    final existing = ref.read(autoRecordRulesProvider).rules;
    final id =
        widget.rule?.id ??
        'rule-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final rule = AutoRecordRule(
      id: id,
      name: _name.text.trim(),
      enabled: widget.rule?.enabled ?? true,
      keyword: _keyword.text.trim(),
      excludeKeywords: [
        for (final line in _exclude.text.split(RegExp(r'[\n,]')))
          if (line.trim().isNotEmpty) line.trim(),
      ],
      genreLevel1: _genre,
      channelKey: _channelKey,
      channelLabel: _channelLabel,
      weekdays: _weekdays,
      startMinutes: _startTime == null
          ? null
          : _startTime!.hour * 60 + _startTime!.minute,
      endMinutes: _endTime == null
          ? null
          : _endTime!.hour * 60 + _endTime!.minute,
      onceOnly: _onceOnly,
      qualityMode: _quality,
    );
    final next = widget.rule == null
        ? [...existing, rule]
        : [
            for (final r in existing)
              if (r.id == rule.id) rule else r,
          ];
    unawaited(ref.read(autoRecordRulesProvider.notifier).save(next));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final reg = ref.watch(selectedRegistrationProvider);
    final channels = <Channel>[
      if (reg != null) ...[
        ...ref.watch(channelsProvider(reg)).value ?? const <Channel>[],
        ...ref.watch(bsChannelsProvider(reg)).value ?? const <Channel>[],
        ...ref.watch(csChannelsProvider(reg)).value ?? const <Channel>[],
      ],
    ];
    const weekdayLabels = ['月', '火', '水', '木', '金', '土', '日'];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.rule == null ? 'ルールを追加' : 'ルールを編集'),
        actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: '名前 (任意)'),
          ),
          TextField(
            controller: _keyword,
            decoration: const InputDecoration(
              labelText: 'キーワード (空欄は全番組)',
              helperText: 'タイトル・番組内容・出演者・チャンネル名から探します',
            ),
          ),
          TextField(
            controller: _exclude,
            decoration: const InputDecoration(labelText: '除外キーワード (1行に1つ)'),
            maxLines: 3,
          ),
          DropdownButtonFormField<int?>(
            initialValue: _genre,
            decoration: const InputDecoration(labelText: 'ジャンル'),
            items: [
              const DropdownMenuItem(value: null, child: Text('指定なし')),
              for (final value in epgGenreLevel1Values)
                DropdownMenuItem(
                  value: value,
                  child: Text(epgGenreLabel(value) ?? '$value'),
                ),
            ],
            onChanged: (v) => setState(() => _genre = v),
          ),
          DropdownButtonFormField<String?>(
            initialValue: _channelKey,
            decoration: const InputDecoration(labelText: 'チャンネル'),
            items: [
              const DropdownMenuItem(value: null, child: Text('指定なし')),
              for (final channel in channels)
                if (channel.serviceType == 1)
                  DropdownMenuItem(
                    value: scheduleChannelKey(channel),
                    child: Text(channel.serviceName),
                  ),
            ],
            onChanged: (v) => setState(() {
              _channelKey = v;
              _channelLabel = v == null
                  ? null
                  : channels
                        .where((c) => scheduleChannelKey(c) == v)
                        .firstOrNull
                        ?.serviceName;
            }),
          ),
          const SizedBox(height: 12),
          const Text('曜日 (未選択は全曜日)'),
          Wrap(
            spacing: 4,
            children: [
              for (var day = 1; day <= 7; day++)
                FilterChip(
                  label: Text(weekdayLabels[day - 1]),
                  selected: _weekdays.contains(day),
                  onSelected: (selected) => setState(() {
                    if (selected) {
                      _weekdays.add(day);
                    } else {
                      _weekdays.remove(day);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('開始時刻'),
                  subtitle: Text(_startTime?.format(context) ?? '指定なし'),
                  onTap: () async {
                    final picked = await _pickTime(_startTime);
                    if (picked != null) setState(() => _startTime = picked);
                  },
                  trailing: _startTime == null
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(() => _startTime = null),
                        ),
                ),
              ),
              Expanded(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('終了時刻'),
                  subtitle: Text(_endTime?.format(context) ?? '指定なし'),
                  onTap: () async {
                    final picked = await _pickTime(_endTime);
                    if (picked != null) setState(() => _endTime = picked);
                  },
                  trailing: _endTime == null
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(() => _endTime = null),
                        ),
                ),
              ),
            ],
          ),
          const Text(
            '時間帯は両方を指定したときだけ効きます。終了が開始より前なら深夜をまたぐ時間帯として扱います。',
            style: TextStyle(fontSize: 12),
          ),
          DropdownButtonFormField<int>(
            initialValue: _quality,
            decoration: const InputDecoration(labelText: '画質モード'),
            items: [
              for (final q in const [100, 230])
                DropdownMenuItem(value: q, child: Text(qualityModeLabel(q))),
            ],
            onChanged: (v) => setState(() => _quality = v ?? _quality),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('1回だけ'),
            subtitle: const Text('最初に一致した番組を1件予約したら、このルールは終わります'),
            value: _onceOnly,
            onChanged: (v) => setState(() => _onceOnly = v),
          ),
        ],
      ),
    );
  }
}
