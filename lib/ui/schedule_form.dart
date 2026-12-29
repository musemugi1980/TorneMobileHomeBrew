/// Reservation create / edit forms (plan 5.6 item 2, 12.5, 12.7).
///
/// The forms encode the measured device contract (plan 11.7, 13.6,
/// 13.7):
///  * create sends the full torne template (built by the core from
///    [NewRecordSchedule]); before creating, the candidate is checked
///    with `X_GetConflictList` and conflicts are shown as a warning
///    the user can accept or cancel;
///  * edit is a sparse update: `priorityFlag` is always sent and at
///    least one change field is included (the three changeable fields
///    are always submitted with their control values);
///  * start time and duration cannot be updated, so a time change is
///    modelled as create-then-delete of the original reservation.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/cs_epg_providers.dart';
import '../app/providers.dart';
import '../app/recurring_schedule.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'error_messages.dart';
import 'format.dart';
import 'schedule_channel_selection.dart';
import 'schedule_destination.dart';
import 'schedule_target_policy.dart';
import 'tv_focus.dart';
import 'widgets.dart';

enum ScheduleFormMode { create, edit, timeChange }

/// Programme data prefilled into the create form from the EPG
/// (plan 28): the event's service, start, duration and texts. The
/// create itself goes through the same XSRS path as a manual
/// reservation; the event id is carried into the candidate's
/// desiredMatchingID, like torne's own EPG reservations.
class SchedulePrefill {
  const SchedulePrefill({
    required this.channel,
    required this.start,
    required this.durationSeconds,
    required this.eventId,
    this.title,
    this.description,
  });

  final Channel channel;
  final DateTime start;
  final int durationSeconds;
  final int eventId;
  final String? title;
  final String? description;
}

class ScheduleFormPage extends ConsumerStatefulWidget {
  const ScheduleFormPage({
    super.key,
    required this.reg,
    required this.mode,
    this.original,
    this.prefill,
  });

  factory ScheduleFormPage.create(RegisteredNasne reg) =>
      ScheduleFormPage(reg: reg, mode: ScheduleFormMode.create);

  /// Create form prefilled from a programme-guide event (plan 28).
  factory ScheduleFormPage.fromEpg(
    RegisteredNasne reg, {
    required Channel channel,
    required EpgEvent event,
  }) => ScheduleFormPage(
    reg: reg,
    mode: ScheduleFormMode.create,
    prefill: SchedulePrefill(
      channel: channel,
      start: event.start,
      durationSeconds: event.duration.inSeconds,
      eventId: event.eventId,
      title: event.title,
      description: event.description ?? event.shortText,
    ),
  );

  factory ScheduleFormPage.edit(RegisteredNasne reg, RecordSchedule original) =>
      ScheduleFormPage(
        reg: reg,
        mode: ScheduleFormMode.edit,
        original: original,
      );

  factory ScheduleFormPage.timeChange(
    RegisteredNasne reg,
    RecordSchedule original,
  ) => ScheduleFormPage(
    reg: reg,
    mode: ScheduleFormMode.timeChange,
    original: original,
  );

  final RegisteredNasne reg;
  final ScheduleFormMode mode;
  final RecordSchedule? original;

  /// EPG prefill for the create form (plan 28); null for the
  /// manual create / edit / time-change forms.
  final SchedulePrefill? prefill;

  @override
  ConsumerState<ScheduleFormPage> createState() => _ScheduleFormPageState();
}

class _ScheduleFormPageState extends ConsumerState<ScheduleFormPage> {
  // create / timeChange fields
  int _selectedBand = terrestrialBroadcastingType;
  String? _selectedChannelKey;
  late DateTime _date; // JST wall date (fields only)
  late TimeOfDay _time;
  final _durationMinutes = TextEditingController(text: '60');
  // shared fields
  late int _quality;
  late bool _priority;

  /// The recurrence chosen for a programme-linked create
  /// (plan 201). The device carries the rule in the single
  /// reservation's scheduledConditionID and rolls the entry
  /// forward itself, so the form only ever creates one
  /// reservation. Offered only with an EPG prefill: the rule
  /// is defined on a programme-linked create, and a manual
  /// (time-based) create carrying a recurrence value is
  /// unmeasured (plan 200.6).
  ScheduleRecurrence _recurrence = ScheduleRecurrence.once;
  String _destinationId = recordDestinationInternal;

  /// The device a create targets (plan 191). Starts as the
  /// device the form was opened for; the target selector
  /// (offered on a create with several devices registered,
  /// including an EPG prefill since plan 194) can move it, and
  /// every provider/service the create path reads is keyed on
  /// this, never on widget.reg directly, so the channel table,
  /// the reservation cap and the conflict check all follow
  /// the target.
  late RegisteredNasne _targetReg;

  /// Whether the viewer has picked a recording destination in
  /// this form visit. Until they do, the destination follows
  /// the per-device remembered choice (plan 191, following the
  /// playback-quality rule of plan 111); a pick here writes
  /// that memory back.
  bool _destinationTouched = false;
  // edit fields
  final _condition = TextEditingController();
  final _destination = TextEditingController();

  bool _saving = false;

  bool get _isEdit => widget.mode == ScheduleFormMode.edit;

  @override
  void initState() {
    super.initState();
    _targetReg = widget.reg;
    final original = widget.original;
    if (original != null) {
      _quality = original.desiredQualityMode;
      _priority = original.priorityFlag != 0;
      _condition.text = original.conditionId;
      _destination.text = original.recordDestinationId;
      _destinationId = original.recordDestinationId == recordDestinationExternal
          ? recordDestinationExternal
          : recordDestinationInternal;
      final wall = jstWallClock(original.start);
      _date = DateTime(wall.year, wall.month, wall.day);
      _time = TimeOfDay(hour: wall.hour, minute: wall.minute);
      _durationMinutes.text = '${original.durationSeconds ~/ 60}';
      _selectedBand = original.channel.broadcastingType;
    } else {
      _quality = 100;
      _priority = false;
      final prefill = widget.prefill;
      if (prefill != null) {
        // EPG prefill (plan 28): service, start and duration come
        // from the event; the quality stays the user's choice.
        _selectedBand = prefill.channel.broadcastingType;
        _selectedChannelKey = scheduleChannelKey(prefill.channel);
        final wall = jstWallClock(prefill.start);
        _date = DateTime(wall.year, wall.month, wall.day);
        _time = TimeOfDay(hour: wall.hour, minute: wall.minute);
        final minutes = (prefill.durationSeconds / 60).round();
        _durationMinutes.text = '${minutes < 1 ? 1 : minutes}';
      } else {
        final wall = jstWallClock(DateTime.now().add(const Duration(hours: 1)));
        _date = DateTime(wall.year, wall.month, wall.day);
        _time = TimeOfDay(hour: wall.hour, minute: 0);
      }
    }
  }

  @override
  void dispose() {
    _durationMinutes.dispose();
    _condition.dispose();
    _destination.dispose();
    super.dispose();
  }

  String get _title => switch (widget.mode) {
    ScheduleFormMode.create => widget.prefill != null ? '番組を予約' : '新規予約',
    ScheduleFormMode.edit => '予約の編集',
    ScheduleFormMode.timeChange => '予約時刻の変更',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: _isEdit ? _buildEditForm(context) : _buildCreateForm(context),
    );
  }

  // -------------------------------------------------------------------------
  // Create / time-change form
  // -------------------------------------------------------------------------

  /// The channel list of the band being edited.
  AsyncValue<List<Channel>> _bandChannels() => switch (_selectedBand) {
    bsBroadcastingType => ref.watch(bsChannelsProvider(_targetReg)),
    csBroadcastingType => ref.watch(csChannelsProvider(_targetReg)),
    _ => ref.watch(channelsProvider(_targetReg)),
  };

  void _invalidateBandChannels() {
    switch (_selectedBand) {
      case bsBroadcastingType:
        ref.invalidate(bsChannelsProvider(_targetReg));
      case csBroadcastingType:
        ref.invalidate(csChannelsProvider(_targetReg));
      default:
        ref.invalidate(channelsProvider(_targetReg));
    }
  }

  Widget _buildCreateForm(BuildContext context) {
    final channels = _bandChannels();
    // The CS band is offered only when this unit returns CS
    // channels (plan 169), like the programme guide; a form that
    // already targets CS (an EPG prefill, a time change) keeps
    // its segment regardless.
    final csChannels = ref.watch(csChannelsProvider(_targetReg)).value;
    final showCs =
        (csChannels != null && csChannels.isNotEmpty) ||
        _selectedBand == csBroadcastingType;
    final hddDetails = ref.watch(hddDetailsProvider(_targetReg)).value;
    // Target-device selector (plan 191 / 194): a create with
    // several devices registered offers it, including one
    // prefilled from the programme guide; a single device and
    // the time-change form keep the form exactly as before
    // (see schedule_target_policy.dart).
    final registrations =
        ref.watch(registrationsProvider).value ?? [widget.reg];
    final displayNames = ref.watch(nasneDisplayNamesProvider);
    final showTargetSelector = canSelectReservationTarget(
      registrationCount: registrations.length,
      isCreate: widget.mode == ScheduleFormMode.create,
      hasPrefill: widget.prefill != null,
    );
    // The destination the form shows (plan 191): the target's
    // remembered choice until the viewer picks one here; an
    // existing reservation being time-changed keeps its own
    // destination instead of the memory.
    final shownDestination = widget.original == null && !_destinationTouched
        ? initialRecordDestination(
            ref.watch(recordDestinationMemoryProvider),
            _targetReg,
          )
        : _destinationId;
    final externalAvailable =
        hddDetails != null &&
        externalDestinationAvailable([for (final d in hddDetails) d.entry]);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.prefill != null) ...[
          // The programme being reserved (plan 28): shown for
          // confirmation; the fields below start from its values
          // and stay editable.
          // TV: the programme heading is display-only; it holds
          // focus (TvFocusAnchor) so D-pad traversal can scroll
          // back to the top of the form (plan 123).
          TvFocusAnchor(
            child: Text(
              widget.prefill!.title ?? '番組情報なし',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${widget.prefill!.channel.serviceName} / '
            '${formatDateTimeWithWeekdayJst(widget.prefill!.start)} 〜 '
            '${formatTimeJst(widget.prefill!.start.add(Duration(seconds: widget.prefill!.durationSeconds)))}',
          ),
          if (widget.prefill!.description != null &&
              widget.prefill!.description!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(widget.prefill!.description!),
          ],
          const SizedBox(height: 16),
        ],
        if (widget.mode == ScheduleFormMode.timeChange)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('時刻の変更は、元の予約を削除して新しい予約を作成することで行います。'),
          ),
        if (showTargetSelector) ...[
          DropdownButtonFormField<String>(
            key: ValueKey('schedule-target-${_targetReg.host}'),
            initialValue: _targetReg.host,
            decoration: const InputDecoration(labelText: '予約する nasne'),
            items: [
              for (final r in registrations)
                DropdownMenuItem(
                  value: r.host,
                  child: Text(resolveNasneDisplayName(r, displayNames)),
                ),
            ],
            onChanged: (host) {
              final next = resolveReservationTarget(
                registrations,
                host,
                _targetReg,
              );
              if (!reservationTargetChanged(next, _targetReg)) return;
              setState(() {
                _targetReg = next;
                // The channel table belongs to the target: a
                // channel picked on the previous device has no
                // meaning on this one, so the selection restarts
                // (the band segment stays — it is a band, not a
                // channel). For an EPG prefill the restart
                // re-resolves against the target's table: the
                // same broadcast service is picked automatically
                // (and keeps the event id), anything else leaves
                // the choice to the viewer (plan 194). The
                // destination restarts from the new target's
                // remembered choice.
                _selectedChannelKey = null;
                _destinationTouched = false;
              });
              ref.read(diagLogProvider)(
                DiagCategory.reservation,
                'reservation target switched: host=${next.host}',
              );
            },
          ),
          const SizedBox(height: 16),
        ],
        SegmentedButton<int>(
          segments: [
            const ButtonSegment<int>(
              value: terrestrialBroadcastingType,
              label: Text('地デジ'),
            ),
            const ButtonSegment<int>(
              value: bsBroadcastingType,
              label: Text('BS'),
            ),
            if (showCs)
              const ButtonSegment<int>(
                value: csBroadcastingType,
                label: Text('CS'),
              ),
          ],
          selected: {_selectedBand},
          onSelectionChanged: (values) => setState(() {
            final nextBand = values.first;
            if (nextBand != _selectedBand) {
              _selectedBand = nextBand;
              _selectedChannelKey = null;
            }
          }),
        ),
        const SizedBox(height: 12),
        asyncSection(channels, (list) {
          final choices = [
            for (final c in list)
              if (c.broadcastingType == _selectedBand && c.serviceType == 1) c,
          ];
          if (choices.isEmpty) {
            return const Text('選択できるテレビ局がありません');
          }
          final value = initialScheduleChannelKey(
            choices,
            _selectedBand,
            _selectedChannelKey,
            prefill: widget.prefill?.channel,
            original: widget.original?.channel,
            defaultToFirst: widget.prefill == null && widget.original == null,
          );
          return DropdownButtonFormField<String>(
            key: ValueKey('schedule-channel-$_selectedBand-$value'),
            initialValue: value,
            hint: const Text('チャンネルを選択'),
            decoration: const InputDecoration(labelText: 'チャンネル'),
            items: [
              for (final c in choices)
                DropdownMenuItem(
                  value: scheduleChannelKey(c),
                  child: Text(c.serviceName),
                ),
            ],
            onChanged: (v) => setState(() => _selectedChannelKey = v),
          );
        }, onRetry: _invalidateBandChannels),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                '日付: ${formatDateJst(instantFromJstWall(_date))} '
                '(${formatWeekdayJst(instantFromJstWall(_date))})',
              ),
            ),
            TextButton(onPressed: _pickDate, child: const Text('日付を選択')),
          ],
        ),
        Row(
          children: [
            Expanded(child: Text('開始時刻: ${_time.format(context)}')),
            TextButton(onPressed: _pickTime, child: const Text('時刻を選択')),
          ],
        ),
        const SizedBox(height: 8),
        AppTextField(
          controller: _durationMinutes,
          decoration: const InputDecoration(
            labelText: '長さ (分)',
            suffixText: '分',
          ),
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        const SizedBox(height: 16),
        _qualityField(),
        if (externalAvailable) ...[
          const SizedBox(height: 16),
          _destinationField(shownDestination),
        ],
        SwitchListTile(
          title: const Text('優先フラグ'),
          value: _priority,
          onChanged: (v) => setState(() => _priority = v),
        ),
        if (widget.mode == ScheduleFormMode.create &&
            widget.prefill != null) ...[
          // Recurrence (plan 201): the official app's choices,
          // offered on a programme-linked create only. The
          // reservation tab's manual create has no programme
          // to link, and a recurrence value on that form is
          // unmeasured, so it is not offered there.
          const SizedBox(height: 8),
          DropdownButtonFormField<ScheduleRecurrence>(
            initialValue: _recurrence,
            decoration: const InputDecoration(labelText: '繰り返し'),
            items: [
              for (final r in ScheduleRecurrence.values)
                DropdownMenuItem(value: r, child: Text(recurrenceLabel(r))),
            ],
            onChanged: (v) => setState(() => _recurrence = v ?? _recurrence),
          ),
          if (_recurrence != ScheduleRecurrence.once) ...[
            const SizedBox(height: 8),
            const Text(
              '繰り返しは nasne 本体が管理し、放送が終わると次の回の予約へ'
              '自動で繰り越されます。繰り返しを指定する場合は、番組の'
              'チャンネル・開始時刻・長さを変更しないでください。',
            ),
          ],
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _saving ? null : _saveCreate,
          child: Text(_saving ? '送信中…' : '予約を作成'),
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
      setState(() => _date = DateTime(picked.year, picked.month, picked.day));
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null) setState(() => _time = picked);
  }

  Widget _qualityField() {
    // The measured torne values in the XSRS space (plan 28):
    // 100 = DR, 230 = 3倍. An existing reservation's own value is
    // always offered as well, so editing never silently rewrites
    // an unlisted value.
    final options = <int>{
      100,
      230,
      if (widget.original != null) widget.original!.desiredQualityMode,
    }.toList()..sort();
    return DropdownButtonFormField<int>(
      initialValue: _quality,
      decoration: const InputDecoration(labelText: '画質モード'),
      items: [
        for (final q in options)
          DropdownMenuItem(value: q, child: Text(qualityModeLabel(q))),
      ],
      onChanged: (v) => setState(() => _quality = v ?? _quality),
    );
  }

  Widget _destinationField(String shownDestination) {
    // Offered only while an external HDD is registered and
    // mounted; without one the form stays internal-only, as
    // before (see externalDestinationAvailable).
    return DropdownButtonFormField<String>(
      // The key carries the target and the shown value: when
      // either changes (a target switch, the remembered value
      // landing), the field is rebuilt around the new initial
      // value instead of keeping the previous device's pick.
      key: ValueKey(
        'schedule-destination-${_targetReg.host}-$shownDestination',
      ),
      initialValue: shownDestination,
      decoration: const InputDecoration(labelText: '録画先'),
      items: [
        for (final id in const [
          recordDestinationInternal,
          recordDestinationExternal,
        ])
          DropdownMenuItem(value: id, child: Text(recordDestinationLabel(id))),
      ],
      onChanged: (v) {
        if (v == null) return;
        setState(() {
          _destinationId = v;
          _destinationTouched = true;
        });
        // A pick here is the target device's new remembered
        // choice (plan 191 / plan 111 rule: a change updates
        // the saved value).
        unawaited(
          ref
              .read(recordDestinationMemoryProvider.notifier)
              .remember(_targetReg, v),
        );
        ref.read(diagLogProvider)(
          DiagCategory.reservation,
          'record destination remembered: host=${_targetReg.host} '
          'destination=$v',
        );
      },
    );
  }

  /// The destination selection a create carries before the
  /// availability clamp: the viewer's pick in this visit, else
  /// the target's remembered choice, else — for a time change —
  /// the original reservation's own destination.
  String get _selectedDestination {
    if (widget.original == null && !_destinationTouched) {
      return initialRecordDestination(
        ref.read(recordDestinationMemoryProvider),
        _targetReg,
      );
    }
    return _destinationId;
  }

  /// The target suffix for reports when several devices are
  /// registered, else empty: with one device the target is
  /// obvious and reports stay as before (plan 191).
  String get _targetReportSuffix {
    final registrations = ref.read(registrationsProvider).value;
    if (registrations == null || registrations.length < 2) return '';
    final name = resolveNasneDisplayName(
      _targetReg,
      ref.read(nasneDisplayNamesProvider),
    );
    return '（宛先: $name）';
  }

  /// Whether an external HDD is currently known to be registered
  /// and mounted; false while the HDD list is loading or failed.
  bool get _externalAvailableNow {
    final details = ref.read(hddDetailsProvider(_targetReg)).value;
    if (details == null) return false;
    return externalDestinationAvailable([for (final d in details) d.entry]);
  }

  List<Channel> _channelsForBand(int band) {
    final value = switch (band) {
      bsBroadcastingType => ref.read(bsChannelsProvider(_targetReg)).value,
      csBroadcastingType => ref.read(csChannelsProvider(_targetReg)).value,
      _ => ref.read(channelsProvider(_targetReg)).value,
    };
    return value ?? const <Channel>[];
  }

  List<Channel> _knownChannels() {
    final byKey = <String, Channel>{};
    for (final band in const [
      terrestrialBroadcastingType,
      bsBroadcastingType,
      csBroadcastingType,
    ]) {
      for (final channel in _channelsForBand(band)) {
        byKey[scheduleChannelKey(channel)] = channel;
      }
    }
    return byKey.values.toList();
  }

  Future<void> _saveCreate() async {
    FocusScope.of(context).unfocus();
    final channels = _channelsForBand(_selectedBand);
    final choices = <Channel>[
      for (final c in channels)
        if (c.broadcastingType == _selectedBand && c.serviceType == 1) c,
    ];
    final selectedKey = initialScheduleChannelKey(
      choices,
      _selectedBand,
      _selectedChannelKey,
      prefill: widget.prefill?.channel,
      original: widget.original?.channel,
      defaultToFirst: widget.prefill == null && widget.original == null,
    );
    final channel = resolveScheduleChannel(choices, _selectedBand, selectedKey);
    if (channel == null) {
      showSnack(context, 'チャンネルを選択してください');
      return;
    }
    final minutes = int.tryParse(_durationMinutes.text.trim());
    if (minutes == null || minutes < 1 || minutes > 1440) {
      showSnack(context, '長さは 1〜1440 分で入力してください');
      return;
    }
    final start = instantFromJstWall(
      DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute),
    );
    // A recurrence can only ride on the prefill's own
    // programme link (plan 201): the selector is offered only
    // on that form, the programme must not have started yet
    // (the device keys the first occurrence to the linked
    // event), and the channel / start / duration must stay
    // the programme's own — the weekly value names the
    // programme's weekday, and the device normalises a linked
    // create to the programme's slot, so a shifted slot has
    // no measured meaning under a recurrence rule.
    final recurring =
        widget.mode == ScheduleFormMode.create &&
        widget.prefill != null &&
        _recurrence != ScheduleRecurrence.once;
    if (recurring && !start.isAfter(DateTime.now())) {
      showSnack(context, '繰り返し予約は、放送が始まる前の番組で作成してください');
      return;
    }
    final prefill = widget.prefill;
    // The event id is kept only while the created reservation
    // is for the prefill's own broadcast service — on the
    // source device or, after a target switch (plan 194), on a
    // target whose channel table carries the same service. A
    // channel picked differently drops it, so an event is
    // never associated with another service.
    final samePrefillChannel =
        prefill != null && sameBroadcastService(prefill.channel, channel);
    // The one-off flow keeps its existing association rule.
    final keepEventId = samePrefillChannel;
    if (recurring &&
        !(keepEventId &&
            prefill.start == start &&
            prefill.durationSeconds == minutes * 60)) {
      showSnack(
        context,
        '繰り返し予約は、番組のチャンネル・開始時刻・長さを'
        '変更せずに作成してください',
      );
      return;
    }
    final candidate = NewRecordSchedule(
      start: start,
      durationSeconds: minutes * 60,
      channel: ScheduleChannel(
        broadcastingType: channel.broadcastingType,
        channelType: channel.broadcastingType,
        serviceId: channel.serviceId,
      ),
      networkId: channel.networkId,
      // Never associate an EPG event with a different selected channel.
      eventId: keepEventId ? prefill.eventId : 0,
      desiredQualityMode: _quality,
      // The recurrence rule rides in the condition id of the
      // single created reservation (plan 201); a one-off sends
      // the empty server default, as before.
      conditionId: recurring ? recurrenceConditionId(_recurrence, start) : '',
      priorityFlag: _priority ? 1 : 0,
      // The landing drive follows this value (plan 89.12), so
      // it carries the form's destination choice, clamped to
      // the internal HDD when the external one is not (or is
      // no longer) available. The choice itself is the pick
      // made here or the target's remembered one (plan 191);
      // the clamp never writes the memory back, so a drive
      // that is only temporarily absent does not erase it.
      recordDestinationId: effectiveRecordDestination(
        _selectedDestination,
        externalAvailable: _externalAvailableNow,
      ),
    );
    if (_selectedDestination == recordDestinationExternal &&
        candidate.recordDestinationId == recordDestinationInternal) {
      ref.read(diagLogProvider)(
        DiagCategory.reservation,
        'remembered external destination unavailable on target; '
        'creating on internal: host=${_targetReg.host}',
      );
    }

    setState(() => _saving = true);
    final services = ref.read(deviceServicesProvider(_targetReg));
    try {
      var conflicts = await services.schedules.checkConflicts(candidate);
      final original = widget.original;
      if (widget.mode == ScheduleFormMode.timeChange && original != null) {
        // The reservation being replaced always overlaps itself; it is
        // not a conflict for this flow (plan 12.7 time-change model).
        conflicts = [
          for (final c in conflicts)
            if (c.id != original.id) c,
        ];
      }
      var toCreate = candidate;
      if (conflicts.isNotEmpty) {
        if (!mounted) return;
        final proceed = await _showConflictWarning(conflicts, _knownChannels());
        if (proceed != true) {
          setState(() => _saving = false);
          return;
        }
        // Creating anyway over the existing reservations:
        // the create goes out with priorityFlag 1, without
        // which the device refuses an overlapping create
        // with Fault 830 (plan 196 / 197). A create that met
        // no conflict keeps the form's own flag.
        toCreate = candidate.copyWith(priorityFlag: 1);
      }
      await services.schedules.createSchedule(toCreate);
      if (widget.mode == ScheduleFormMode.timeChange && original != null) {
        await services.schedules.deleteSchedule(original.id);
      }
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, userMessageForError(e));
      return;
    }
    ref.invalidate(schedulesProvider(_targetReg));
    ref.read(diagLogProvider)(
      DiagCategory.reservation,
      'reservation created: host=${_targetReg.host} '
      'destination=${candidate.recordDestinationId} '
      'condition=${candidate.conditionId}',
    );
    if (!mounted) return;
    Navigator.of(context).pop();
    showSnack(context, '予約を作成しました$_targetReportSuffix');
  }

  Future<bool?> _showConflictWarning(
    List<RecordSchedule> conflicts,
    List<Channel>? channels,
  ) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('競合する予約があります'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('次の既存予約と時間が重なります:'),
            const SizedBox(height: 8),
            for (final c in conflicts)
              Text(
                '・${formatDateTimeJst(c.start)} '
                '${channelDisplayName(channels, c.channel)} '
                '(${formatDurationSeconds(c.durationSeconds)})',
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          // TV: focus the primary action as the dialog opens
          // (plan 134).
          FilledButton(
            autofocus: isTvVariant(context),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('このまま作成'),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Edit (sparse update) form
  // -------------------------------------------------------------------------

  Widget _buildEditForm(BuildContext context) {
    final original = widget.original!;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // TV: the head rows are display-only; the first row
        // holds focus (TvFocusAnchor) so D-pad traversal can
        // scroll back to the top of the form (plan 123).
        TvFocusAnchor(
          child: FieldRow(
            label: '開始',
            value: formatDateTimeWithWeekdayJst(original.start),
          ),
        ),
        FieldRow(
          label: '長さ',
          value: formatDurationSeconds(original.durationSeconds),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('開始時刻と長さは編集では変更できません。「時刻を変更」から行ってください。'),
        ),
        const SizedBox(height: 8),
        _qualityField(),
        SwitchListTile(
          title: const Text('優先フラグ'),
          value: _priority,
          onChanged: (v) => setState(() => _priority = v),
        ),
        AppTextField(
          controller: _condition,
          decoration: const InputDecoration(labelText: '条件 ID'),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        const SizedBox(height: 16),
        AppTextField(
          controller: _destination,
          decoration: const InputDecoration(labelText: '録画先'),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _saving ? null : _saveEdit,
          child: Text(_saving ? '送信中…' : '更新する'),
        ),
      ],
    );
  }

  Future<void> _saveEdit() async {
    FocusScope.of(context).unfocus();
    final original = widget.original!;
    final condition = _condition.text.trim();
    final destination = _destination.text.trim();
    final priority = _priority ? 1 : 0;
    final changed =
        _quality != original.desiredQualityMode ||
        priority != original.priorityFlag ||
        condition != original.conditionId ||
        destination != original.recordDestinationId;
    if (!changed) {
      showSnack(context, '変更がありません');
      return;
    }
    if (destination.isEmpty) {
      showSnack(context, '録画先を入力してください');
      return;
    }
    // Measured contract (plan 13.7): priorityFlag is mandatory and at
    // least one change field must accompany it. All three changeable
    // fields are always submitted, so the contract holds by shape.
    final update = ScheduleUpdate(
      id: original.id,
      priorityFlag: priority,
      conditionId: condition,
      desiredQualityMode: _quality,
      recordDestinationId: destination,
    );
    setState(() => _saving = true);
    try {
      await ref
          .read(deviceServicesProvider(widget.reg))
          .schedules
          .updateSchedule(update);
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, userMessageForError(e));
      return;
    }
    // After an update the re-read value is the truth (plan 12.5).
    ref.invalidate(schedulesProvider(widget.reg));
    if (!mounted) return;
    Navigator.of(context).pop();
    showSnack(context, '更新しました');
  }
}
