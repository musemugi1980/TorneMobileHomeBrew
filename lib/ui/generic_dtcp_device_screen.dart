/// Home body and detail screen for one registered generic
/// DTCP-IP device (docs/generic-dtcp-live-design.md sections
/// 3 / 6).
///
/// The device kind is live-only: there is no pairing, no
/// recording list and no programme guide, so the screens show
/// the device record and the shared DTCP-IP credentials state —
/// the credentials are the same pair the nasne recording
/// playback uses, imported on the existing credential screen.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'dtcp_credential_screen.dart';
import 'regza_navi_credential_screen.dart';

/// The ネットdeナビ credentials tile, shown for REGZA units
/// only (docs/regza-reservation-design.md section 3-7).
Widget _regzaNaviCredentialTile(
  BuildContext context,
  WidgetRef ref,
  RegisteredGenericDtcp reg,
) {
  return ListTile(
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

/// The device record as a list of tiles, shared by the home
/// body and the detail screen.
List<Widget> _recordTiles(RegisteredGenericDtcp reg) => [
      ListTile(title: const Text('機器名'), subtitle: Text(reg.friendlyName)),
      ListTile(title: const Text('モデル'), subtitle: Text(reg.modelName)),
      ListTile(title: const Text('メーカー'), subtitle: Text(reg.manufacturer)),
      ListTile(title: const Text('アドレス'), subtitle: Text(reg.host)),
    ];

/// The home tab's body for a selected generic DTCP-IP device:
/// the device record, the shared credentials state, and the
/// route to live viewing.
class GenericDtcpHomeBody extends ConsumerWidget {
  const GenericDtcpHomeBody({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reg = registration;
    return ListView(
      children: [
        ..._recordTiles(reg),
        ListTile(
          title: const Text('DTCP-IP 資格情報'),
          subtitle: Text(
            ref.watch(credentialSummaryProvider).when(
                  data: (summary) => summary == null
                      ? '未インポート (ライブ視聴には資格情報が必要です)'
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
        if (reg.isRegza) _regzaNaviCredentialTile(context, ref, reg),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FilledButton.icon(
                onPressed: () =>
                    ref.read(tabIndexProvider.notifier).select(AppTabs.live),
                icon: const Icon(Icons.live_tv),
                label: const Text('TV視聴'),
              ),
            ],
          ),
        ),
      ],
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
