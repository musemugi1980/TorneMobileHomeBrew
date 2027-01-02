/// Home body and detail screen for one registered generic
/// DTCP-IP device (docs/generic-dtcp-live-design.md sections
/// 3 / 6 / 10).
///
/// The home shows what these devices can actually answer, in
/// the nasne home's card form: the device record, the live
/// channels, the recordings, a REGZA's reservations, and the
/// credentials state. The DTCP-IP credentials are the same pair
/// the nasne recording playback uses, imported on the existing
/// credential screen.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'dtcp_credential_screen.dart';
import 'format.dart';
import 'live_channel_common.dart';
import 'regza_navi_credential_screen.dart';
import 'tv_focus.dart';
import 'widgets.dart';

/// The ネットdeナビ credentials tile, shown for REGZA units
/// only (docs/regza-reservation-design.md section 3-7).
Widget _regzaNaviCredentialTile(
  BuildContext context,
  WidgetRef ref,
  RegisteredGenericDtcp reg, {
  EdgeInsetsGeometry? contentPadding,
}) {
  return ListTile(
    contentPadding: contentPadding,
    title: const Text('ネットdeナビ資格情報'),
    subtitle: Text(
      ref.watch(regzaNaviHasCredentialsProvider(reg)).when(
            data: (has) => has ? '保存済み' : '未入力 (予約には資格情報が必要です)',
            loading: () => '確認中…',
            error: (_, _) => '読み込みエラー',
          ),
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => RegzaNaviCredentialScreen(registration: reg),
      ),
    ),
  );
}

/// The device record as a list of tiles, for the detail screen.
List<Widget> _recordTiles(RegisteredGenericDtcp reg) => [
      ListTile(title: const Text('機器名'), subtitle: Text(reg.friendlyName)),
      ListTile(title: const Text('モデル'), subtitle: Text(reg.modelName)),
      ListTile(title: const Text('メーカー'), subtitle: Text(reg.manufacturer)),
      ListTile(title: const Text('アドレス'), subtitle: Text(reg.host)),
    ];

/// The home tab's body for a selected generic DTCP-IP device.
/// Each card fetches independently and offers its own retry,
/// like the nasne home; the routes to the other tabs sit outside
/// the fetched part, so they work while a fetch runs or fails.
class GenericDtcpHomeBody extends ConsumerStatefulWidget {
  const GenericDtcpHomeBody({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  ConsumerState<GenericDtcpHomeBody> createState() =>
      _GenericDtcpHomeBodyState();
}

class _GenericDtcpHomeBodyState extends ConsumerState<GenericDtcpHomeBody> {
  late final DiagLog _log = ref.read(diagLogProvider);

  @override
  void initState() {
    super.initState();
    _log(
      DiagCategory.genericHome,
      'open: model=${widget.registration.modelName}',
    );
  }

  @override
  void dispose() {
    _log(DiagCategory.genericHome, 'close');
    super.dispose();
  }

  /// Logs how one card's fetch went: start, count or error.
  void _logFetch<T>(String what, AsyncValue<List<T>> next) {
    final String outcome;
    if (next.isLoading) {
      outcome = 'fetching';
    } else if (next.hasError) {
      final e = next.error;
      outcome =
          'failed: '
          '${e is NasneError ? '${e.category.name} ${e.code ?? ''}' : e.runtimeType}';
    } else {
      outcome = 'count=${next.value?.length ?? 0}';
    }
    _log(DiagCategory.genericHome, '$what: $outcome');
  }

  @override
  Widget build(BuildContext context) {
    final reg = widget.registration;
    ref.listen(
      genericLiveChannelsProvider(reg),
      (_, next) => _logFetch('live bands', next),
    );
    ref.listen(
      genericRecordingsProvider(reg),
      (_, next) => _logFetch('recordings', next),
    );
    return RefreshIndicator(
      onRefresh: () async => invalidateGenericDeviceData(ref, reg),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          TvFocusAnchor(child: _DeviceCard(reg: reg)),
          _LiveCard(reg: reg),
          _RecordingsCard(reg: reg),
          if (reg.isRegza)
            _RegzaSchedulesCard(
              reg: reg,
              onFetch: (next) => _logFetch('reservations', next),
            ),
          _CredentialsCard(reg: reg),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.reg});

  final RegisteredGenericDtcp reg;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '本体情報',
      icon: Icons.router_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FieldRow(label: '機器名', value: reg.friendlyName),
          FieldRow(label: 'モデル', value: reg.modelName),
          FieldRow(label: 'メーカー', value: reg.manufacturer),
          FieldRow(label: 'アドレス', value: reg.host),
        ],
      ),
    );
  }
}

/// The button a card offers to the tab it summarises.
class _TabButton extends ConsumerWidget {
  const _TabButton({
    required this.tab,
    required this.icon,
    required this.label,
  });

  final int tab;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: FilledButton.icon(
        onPressed: () => ref.read(tabIndexProvider.notifier).select(tab),
        icon: Icon(icon),
        label: Text(label),
      ),
    );
  }
}

/// The channel count per live band.
class _LiveCard extends ConsumerWidget {
  const _LiveCard({required this.reg});

  final RegisteredGenericDtcp reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = genericLiveChannelsProvider(reg);
    return SectionCard(
      title: 'TV視聴',
      icon: Icons.live_tv_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          asyncSection(ref.watch(provider), (list) {
            final bands = [
              for (final band in list)
                if (band.channels.isNotEmpty) band,
            ];
            if (bands.isEmpty) return const Text('視聴可能なチャンネルがありません');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final band in bands)
                  FieldRow(
                    label: liveBandTabLabel(band),
                    value: '${band.channels.length} チャンネル',
                  ),
              ],
            );
          }, onRetry: () => ref.invalidate(provider)),
          const _TabButton(
            tab: AppTabs.live,
            icon: Icons.live_tv,
            label: 'TV視聴',
          ),
        ],
      ),
    );
  }
}

/// The recording count and the newest recording by date.
class _RecordingsCard extends ConsumerWidget {
  const _RecordingsCard({required this.reg});

  final RegisteredGenericDtcp reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = genericRecordingsProvider(reg);
    return SectionCard(
      title: '録画済み',
      icon: Icons.video_library_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          asyncSection(ref.watch(provider), (items) {
            if (items.isEmpty) return const Text('録画がありません');
            (DidlItem, DateTime)? newest;
            for (final item in items) {
              final date = DateTime.tryParse(item.date ?? '');
              if (date == null) continue;
              if (newest == null || date.isAfter(newest.$2)) {
                newest = (item, date);
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FieldRow(label: '件数', value: '${items.length} 件'),
                if (newest != null)
                  FieldRow(
                    label: '最新の録画',
                    value:
                        '${newest.$1.title}\n'
                        '${formatDateTimeWithWeekdayJst(newest.$2)}',
                  ),
              ],
            );
          }, onRetry: () => ref.invalidate(provider)),
          const _TabButton(
            tab: AppTabs.titles,
            icon: Icons.video_library,
            label: '録画済み',
          ),
        ],
      ),
    );
  }
}

/// A REGZA's reservations. Without ネットdeナビ credentials the
/// unit cannot be asked, so nothing is fetched then.
class _RegzaSchedulesCard extends ConsumerWidget {
  const _RegzaSchedulesCard({required this.reg, required this.onFetch});

  final RegisteredGenericDtcp reg;
  final void Function(AsyncValue<List<RegzaSchedule>> next) onFetch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasCredentials = regzaNaviHasCredentialsProvider(reg);
    final ready = ref.watch(hasCredentials).value ?? false;
    final provider = regzaSchedulesProvider(reg);
    if (ready) ref.listen(provider, (_, next) => onFetch(next));
    return SectionCard(
      title: '予約',
      icon: Icons.event_note_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          asyncSection(ref.watch(hasCredentials), (has) {
            if (!has) return const Text('予約にはネットdeナビ資格情報が必要です');
            return asyncSection(
              ref.watch(provider),
              _summary,
              onRetry: () => ref.invalidate(provider),
            );
          }, onRetry: () => ref.invalidate(hasCredentials)),
          const _TabButton(
            tab: AppTabs.schedules,
            icon: Icons.event_note,
            label: '予約',
          ),
        ],
      ),
    );
  }

  Widget _summary(List<RegzaSchedule> list) {
    if (list.isEmpty) return const Text('予約はありません');
    final now = DateTime.now();
    String text(RegzaSchedule s) =>
        '${s.title.isEmpty ? '（タイトルなし）' : s.title}\n'
        '${formatDateTimeWithWeekdayJst(s.start)}';
    // The list is in start order.
    final next = list
        .where((s) => s.enabled && !s.recording && s.start.isAfter(now))
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldRow(label: '件数', value: '${list.length} 件'),
        for (final s in list)
          if (s.recording) FieldRow(label: '録画中', value: text(s)),
        if (next != null) FieldRow(label: '次の予約', value: text(next)),
      ],
    );
  }
}

class _CredentialsCard extends ConsumerWidget {
  const _CredentialsCard({required this.reg});

  final RegisteredGenericDtcp reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SectionCard(
      title: '資格情報',
      icon: Icons.key_outlined,
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('DTCP-IP 資格情報'),
            subtitle: Text(
              ref
                  .watch(credentialSummaryProvider)
                  .when(
                    data: (summary) => summary == null
                        ? '未インポート (ライブ視聴と録画の再生には資格情報が必要です)'
                        : 'インポート済み',
                    loading: () => '確認中…',
                    error: (_, _) => '読み込みエラー',
                  ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const DtcpCredentialScreen(),
              ),
            ),
          ),
          if (reg.isRegza)
            _regzaNaviCredentialTile(
              context,
              ref,
              reg,
              contentPadding: EdgeInsets.zero,
            ),
        ],
      ),
    );
  }
}

/// Detail screen for one registered generic DTCP-IP device,
/// reached from the settings registration list.
class GenericDtcpDeviceScreen extends ConsumerWidget {
  const GenericDtcpDeviceScreen({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: Text(registration.friendlyName)),
      body: ListView(children: [
        ..._recordTiles(registration),
        if (registration.isRegza)
          _regzaNaviCredentialTile(context, ref, registration),
      ]),
    );
  }
}

/// Shown in the tabs a generic DTCP-IP device does not have
/// (programme guide, recordings, reservations): the kind is
/// live-only by design (docs/generic-dtcp-live-design.md
/// section 0).
class GenericDtcpUnsupportedView extends StatelessWidget {
  const GenericDtcpUnsupportedView({super.key, required this.feature});

  /// The tab's name, e.g. 番組表.
  final String feature;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'DTCP-IP 機器では$featureは利用できません',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
