/// Settings screen (plan 5.6 item 4): registration management only —
/// SSDP discovery, manual address registration (both verified by
/// PINVerify through the RegistrationService), re-verification, and
/// unregistration. Device settings themselves are out of the v1
/// scope (plan 1.2).
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/background_session_notifier.dart';
import '../app/debug_log.dart';
import '../app/health_monitor.dart';
import '../app/log_export.dart';
import '../app/log_folder.dart';
import '../app/log_share.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../app/store_directory.dart';
import '../app/tailscale.dart';
import '../core/core.dart';
import 'antenna_monitor_screen.dart';
import 'app_icon_screen.dart';
import 'dtcp_credential_screen.dart';
import 'generic_dtcp_device_screen.dart';
import 'pixela_credential_screen.dart';
import 'pixela_device_screen.dart';
import 'epg_hidden_genres_screen.dart';
import 'epg_reserved_style.dart';
import 'error_messages.dart';
import 'feature_credits.dart';
import 'format.dart';
import 'jikkyo_settings_screen.dart';
import 'nasne_speed_test_screen.dart';
import 'nasuka_speech_policy.dart';
import 'player_deinterlace_policy.dart';
import 'player_hwdec_policy.dart';
import 'tv_focus.dart';
import 'widgets.dart';

/// Choice between sharing only the latest debug log and
/// sharing every retained log. The options are full-width
/// 64dp buttons: the previous SimpleDialogOption rows were
/// small tap targets and hard to hit on a phone.
class DebugLogShareChoiceDialog extends StatelessWidget {
  const DebugLogShareChoiceDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('デバッグログを共有'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 64,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('最新のログだけ共有', style: TextStyle(fontSize: 16)),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 64,
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('すべてのログを共有', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _searching = false;
  List<NasneDevice>? _found;
  String? _searchError;
  bool _registering = false;
  bool _searchingPixela = false;
  List<NasneDevice>? _foundPixela;
  String? _pixelaSearchError;
  bool _registeringPixela = false;
  final _manualPixelaHost = TextEditingController();
  bool _searchingGeneric = false;
  List<NasneDevice>? _foundGeneric;
  String? _genericSearchError;
  bool _registeringGeneric = false;
  final _manualGenericUrl = TextEditingController();
  bool _sharingLogs = false;
  bool _openingLogFolder = false;
  bool _exportingLogs = false;
  final _manualHost = TextEditingController();
  final _deviceFilter = TextEditingController();
  String _deviceFilterQuery = '';

  @override
  void dispose() {
    _manualHost.dispose();
    _manualPixelaHost.dispose();
    _manualGenericUrl.dispose();
    _deviceFilter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final registrations = ref.watch(registrationsProvider);
    final selected = ref.watch(selectedRegistrationProvider);
    final pixelaRegistrations = ref.watch(pixelaRegistrationsProvider);
    final genericRegistrations = ref.watch(genericDtcpRegistrationsProvider);
    // The one device every tab operates on (design section
    // 8.3): the registration rows of both kinds share this
    // single radio selection.
    final selectedDevice = ref.watch(selectedDeviceProvider);
    bool isSelectedNasne(RegisteredNasne reg) =>
        selectedDevice is SelectedNasneDevice &&
        selectedDevice.registration.host == reg.host;
    bool isSelectedPixela(RegisteredPixela reg) =>
        selectedDevice is SelectedPixelaDevice &&
        selectedDevice.registration.host == reg.host;
    bool isSelectedGeneric(RegisteredGenericDtcp reg) =>
        selectedDevice is SelectedGenericDtcpDevice &&
        selectedDevice.registration.host == reg.host;
    final displayNames = ref.watch(nasneDisplayNamesProvider);
    final debugSettings = ref.watch(debugSettingsProvider);
    final storeDir = ref.watch(storeDirectoryProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          // TV: the first and last items of the list hold focus
          // (TvFocusAnchor) so D-pad traversal can scroll to both
          // ends of the list (plan 123; the footer below was
          // unreachable by remote before this, plan 121).
          TvFocusAnchor(child: _sectionTitle(context, '登録済みデバイス')),
          registrations.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(userMessageForError(e)),
            ),
            data: (list) {
              final visible = filterRegistrations(
                list,
                displayNames,
                _deviceFilterQuery,
              );
              return Column(
                children: [
                  if (list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('登録済みの nasne はありません。下の「探す」か手動登録で追加してください。'),
                    ),
                  if (list.length > 1)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: AppTextField(
                        controller: _deviceFilter,
                        decoration: const InputDecoration(
                          labelText: '登録済み nasne を絞り込む',
                          hintText: '表示名・機器名・アドレス',
                          prefixIcon: Icon(Icons.filter_alt_outlined),
                        ),
                        onChanged: (value) =>
                            setState(() => _deviceFilterQuery = value),
                      ),
                    ),
                  if (list.isNotEmpty && visible.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('絞り込みに合う nasne はありません。'),
                    ),
                  for (final reg in visible)
                    ListTile(
                      // Tapping the row selects the device, as the
                      // radio icon promises; the popup menu keeps
                      // the same action for discoverability.
                      onTap: isSelectedNasne(reg)
                          ? null
                          : () => _onRegistrationAction('select', reg),
                      leading: Icon(
                        isSelectedNasne(reg)
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(resolveNasneDisplayName(reg, displayNames)),
                      subtitle: Text(
                        resolveNasneDisplayName(reg, displayNames) ==
                                reg.friendlyName
                            ? '${reg.host}\nMAC ${maskMac(reg.macAddr)}'
                            : '${reg.friendlyName}・${reg.host}\nMAC ${maskMac(reg.macAddr)}',
                      ),
                      isThreeLine: true,
                      trailing: PopupMenuButton<String>(
                        onSelected: (action) =>
                            _onRegistrationAction(action, reg),
                        itemBuilder: (context) => [
                          if (!isSelectedNasne(reg))
                            const PopupMenuItem(
                              value: 'select',
                              child: Text('この nasne を使う'),
                            ),

                          const PopupMenuItem(
                            value: 'rename',
                            child: Text('アプリ内の表示名'),
                          ),
                          const PopupMenuItem(
                            value: 'verify',
                            child: Text('登録を検証'),
                          ),
                          const PopupMenuItem(
                            value: 'home',
                            child: Text('nasneHOME を開く'),
                          ),
                          const PopupMenuItem(
                            value: 'remove',
                            child: Text('登録を解除'),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
          // The PIXELA rows continue the same list (design
          // section 8.3): one radio selection across both
          // kinds. Discovery and manual registration stay in
          // the PIXELA section below.
          pixelaRegistrations.when(
            loading: () => const SizedBox.shrink(),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(userMessageForError(e)),
            ),
            data: (list) => Column(
              children: [
                for (final reg in list)
                  ListTile(
                    onTap: isSelectedPixela(reg)
                        ? null
                        : () => _onPixelaRegistrationAction('select', reg),
                    leading: Icon(
                      isSelectedPixela(reg)
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(reg.friendlyName),
                    subtitle: Text('${reg.host}\n${reg.modelName}'),
                    isThreeLine: true,
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) =>
                          _onPixelaRegistrationAction(action, reg),
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'detail',
                          child: Text('詳細'),
                        ),
                        if (!isSelectedPixela(reg))
                          const PopupMenuItem(
                            value: 'select',
                            child: Text('このチューナーを使う'),
                          ),
                        const PopupMenuItem(
                          value: 'verify',
                          child: Text('登録を検証'),
                        ),
                        const PopupMenuItem(
                          value: 'remove',
                          child: Text('登録を解除'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          // The generic DTCP-IP rows continue the same list:
          // one radio selection across all three kinds.
          // Discovery and manual registration stay in the
          // DTCP-IP section below.
          genericRegistrations.when(
            loading: () => const SizedBox.shrink(),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(userMessageForError(e)),
            ),
            data: (list) => Column(
              children: [
                for (final reg in list)
                  ListTile(
                    onTap: isSelectedGeneric(reg)
                        ? null
                        : () => _onGenericRegistrationAction('select', reg),
                    leading: Icon(
                      isSelectedGeneric(reg)
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(reg.friendlyName),
                    subtitle: Text('${reg.host}\n${reg.modelName}'),
                    isThreeLine: true,
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) =>
                          _onGenericRegistrationAction(action, reg),
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'detail',
                          child: Text('詳細'),
                        ),
                        if (!isSelectedGeneric(reg))
                          const PopupMenuItem(
                            value: 'select',
                            child: Text('この機器を使う'),
                          ),
                        const PopupMenuItem(
                          value: 'verify',
                          child: Text('登録を検証'),
                        ),
                        const PopupMenuItem(
                          value: 'remove',
                          child: Text('登録を解除'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if ((registrations.value?.isEmpty ?? false) &&
              (pixelaRegistrations.value?.isEmpty ?? false) &&
              (genericRegistrations.value?.isEmpty ?? false))
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('登録済みのデバイスはありません。下の「探す」か手動登録で追加してください。'),
            ),
          const Divider(),
          _sectionTitle(context, 'nasne を探す'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilledButton.icon(
                  onPressed: _searching ? null : _discover,
                  icon: const Icon(Icons.search),
                  label: Text(_searching ? '検索中…' : 'LAN 内の nasne を探す'),
                ),
                if (_searchError != null) ...[
                  const SizedBox(height: 8),
                  Text(_searchError!),
                  const SizedBox(height: 12),
                  const DiscoveryChecklist(),
                ],
                if (_found != null) ...[
                  const SizedBox(height: 8),
                  if (_found!.isEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('見つかりませんでした。'),
                        const SizedBox(height: 12),
                        const DiscoveryChecklist(),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          onPressed: _searching ? null : _discover,
                          child: const Text('もう一度探す'),
                        ),
                        const SizedBox(height: 8),
                        const Text('それでも見つからない場合は、下の手動登録も使えます。'),
                      ],
                    )
                  else
                    for (final device in _found!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tv_outlined),
                        title: Text(device.friendlyName),
                        subtitle: Text(device.host),
                        trailing: FilledButton.tonal(
                          onPressed: _registering
                              ? null
                              : () => _registerDevice(device),
                          child: const Text('登録'),
                        ),
                      ),
                ],
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(context, '手動登録'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppTextField(
                  controller: _manualHost,
                  decoration: const InputDecoration(
                    labelText: 'IP アドレス / ホスト名',
                    hintText: '192.168.11.129',
                  ),
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _registering ? null : _registerManual,
                  icon: const Icon(Icons.add),
                  label: const Text('登録'),
                ),
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(context, '番組表'),
          SwitchListTile(
            title: const Text('サブチャンネルを表示'),
            subtitle: const Text('番組表にサブチャンネル (2 / 3 チャンネル) を含めます'),
            value: ref.watch(showSubchannelsProvider),
            onChanged: (value) =>
                ref.read(showSubchannelsProvider.notifier).set(value),
          ),
          const EpgReservedStyleSetting(),
          ListTile(
            title: const Text('見ないジャンル'),
            subtitle: const Text('選んだジャンルの番組は番組表で空白表示になります'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const EpgHiddenGenresScreen(),
              ),
            ),
          ),
          const Divider(),
          _sectionTitle(context, '再生'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('再生画質', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<PlaybackQuality>(
                  segments: const [
                    ButtonSegment(value: PlaybackQuality.dr, label: Text('DR')),
                    ButtonSegment(value: PlaybackQuality.x3, label: Text('3倍')),
                    ButtonSegment(
                      value: PlaybackQuality.mobile,
                      label: Text('モバイル'),
                    ),
                  ],
                  selected: {ref.watch(playbackQualityProvider)},
                  onSelectionChanged: (selection) => ref
                      .read(playbackQualityProvider.notifier)
                      .set(selection.first),
                ),
                const SizedBox(height: 8),
                Text(
                  'TV 視聴と録画再生を開始するときの画質です。'
                  '選んだ画質がない番組・録画では、取得できる画質で再生します。'
                  '各視聴画面で画質を変更すると、この値も更新されます。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (Platform.isWindows)
            SwitchListTile(
              secondary: const Icon(Icons.mouse_outlined),
              title: const Text('Windowsでクリック式操作表示'),
              subtitle: const Text('マウスを動かしても操作表示を出さず、映像のクリックで出し入れします'),
              value: ref.watch(playerClickOsdProvider),
              onChanged: (value) =>
                  ref.read(playerClickOsdProvider.notifier).setEnabled(value),
            ),
          // The playback buffer setting is mobile / TV only
          // this round (plan 126); the desktop builds do not
          // show it.
          if (!isDesktopStorePlatform) const PlaybackBufferSetting(),
          // The background-pause auto-release (fork import,
          // mod.15) is a mobile flow; desktop and TV do not
          // pause playback into the background this way.
          if ((Platform.isIOS || Platform.isAndroid) && !isTvVariant(context))
            const BackgroundIdleReleaseSetting(),
          // The video decode mode is Android only this round
          // (plan 139): the failure it answers is Android
          // hardware's, and the desktop builds are out of
          // scope (see player_hwdec_policy.dart).
          if (Platform.isAndroid) const VideoHwdecSetting(),
          // The deinterlace mode (plan 187): interlaced
          // original-quality video is played on every
          // platform, so — unlike the decode mode above —
          // this one is not Android-gated.
          const DeinterlaceSetting(),
          // The antenna level screen (adopted from
          // nullpon19's fork): measures the selected
          // nasne's reception per physical channel.
          if (selected != null)
            ListTile(
              title: const Text('アンテナ受信レベル'),
              subtitle: const Text('物理チャンネルごとの受信レベルと BER を測定します'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => AntennaMonitorScreen(reg: selected),
                ),
              ),
            ),
          if (selected != null)
            ListTile(
              title: const Text('nasne 通信速度テスト'),
              subtitle: const Text('応答速度と転送速度を手動で測定します (録画・視聴中は実行しません)'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => NasneSpeedTestScreen(reg: selected),
                ),
              ),
            ),
          const NasneHealthSetting(),
          SwitchListTile(
            title: const Text('次の話を自動再生'),
            subtitle: const Text('シリーズの録画を再生し終えたら、続けて次の話を再生します'),
            value: ref.watch(autoPlayNextEpisodeProvider),
            onChanged: (value) =>
                ref.read(autoPlayNextEpisodeProvider.notifier).set(value),
          ),
          // The Tailscale entry (plan 175): Android and iOS.
          // Android hides it while the app is absent; iOS
          // always shows it (see tailscaleLaunchTileVisible).
          if (Platform.isAndroid || Platform.isIOS) const TailscaleLaunchTile(),
          // The Niconico Jikkyo overlay (plan 176): off by
          // default, switched here or from the player; the
          // detail screen carries the look, timing and
          // mapping settings.
          SwitchListTile(
            title: const Text('ニコニコ実況'),
            subtitle: const Text('視聴・再生中の画面にニコニコ実況のコメントを表示します'),
            value: ref.watch(jikkyoEnabledProvider),
            onChanged: (value) =>
                ref.read(jikkyoEnabledProvider.notifier).set(value),
          ),
          ListTile(
            title: const Text('ニコニコ実況の表示設定'),
            subtitle: Text(ref.watch(jikkyoSettingsProvider).summaryLabel),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const JikkyoSettingsScreen(),
              ),
            ),
          ),
          const Divider(),
          _sectionTitle(context, '録画再生 (DTCP-IP)'),
          ListTile(
            title: const Text('DTCP-IP 資格情報'),
            subtitle: Text(
              ref
                  .watch(credentialSummaryProvider)
                  .when(
                    data: (summary) =>
                        summary == null ? '未インポート (再生には資格情報が必要です)' : 'インポート済み',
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
          const Divider(),
          _sectionTitle(context, 'PIXELA チューナー'),
          // The registration list itself moved into the
          // unified 登録済みデバイス section at the top
          // (design section 8.3); discovery, manual
          // registration and the credentials tile stay here.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilledButton.icon(
                  onPressed: _searchingPixela ? null : _discoverPixela,
                  icon: const Icon(Icons.search),
                  label: Text(
                      _searchingPixela ? '検索中…' : 'LAN 内の PIXELA チューナーを探す'),
                ),
                if (_pixelaSearchError != null) ...[
                  const SizedBox(height: 8),
                  Text(_pixelaSearchError!),
                ],
                if (_foundPixela != null) ...[
                  const SizedBox(height: 8),
                  if (_foundPixela!.isEmpty)
                    const Text('見つかりませんでした。')
                  else
                    for (final device in _foundPixela!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tv_outlined),
                        title: Text(device.friendlyName),
                        subtitle: Text('${device.host}\n${device.modelName}'),
                        isThreeLine: true,
                        trailing: FilledButton.tonal(
                          onPressed: _registeringPixela
                              ? null
                              : () => _registerPixelaDevice(device),
                          child: const Text('登録'),
                        ),
                      ),
                ],
                const SizedBox(height: 16),
                AppTextField(
                  controller: _manualPixelaHost,
                  decoration: const InputDecoration(
                    labelText: '手動登録 (IP アドレス / ホスト名)',
                    hintText: '192.168.11.130',
                  ),
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _registeringPixela ? null : _registerPixelaManual,
                  icon: const Icon(Icons.add),
                  label: const Text('登録'),
                ),
              ],
            ),
          ),
          ListTile(
            title: const Text('PIXELA 資格情報'),
            subtitle: Text(
              ref
                  .watch(atdrmKeysPresentProvider)
                  .when(
                    data: (present) =>
                        present ? 'インポート済み' : '未インポート (ライブ視聴には資格情報が必要です)',
                    loading: () => '確認中…',
                    error: (_, _) => '読み込みエラー',
                  ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const PixelaCredentialScreen(),
              ),
            ),
          ),
          const Divider(),
          _sectionTitle(context, 'DTCP-IP 機器'),
          // Generic DTCP-IP media servers (docs/
          // generic-dtcp-live-design.md section 6): live
          // viewing only. The registration list itself is in
          // the unified 登録済みデバイス section at the top;
          // discovery and manual registration live here. The
          // DTCP-IP credentials are the shared pair from the
          // 録画再生 (DTCP-IP) section above.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilledButton.icon(
                  onPressed: _searchingGeneric ? null : _discoverGeneric,
                  icon: const Icon(Icons.search),
                  label: Text(
                      _searchingGeneric ? '検索中…' : 'LAN 内の DTCP-IP 機器を探す'),
                ),
                if (_genericSearchError != null) ...[
                  const SizedBox(height: 8),
                  Text(_genericSearchError!),
                ],
                if (_foundGeneric != null) ...[
                  const SizedBox(height: 8),
                  if (_foundGeneric!.isEmpty)
                    const Text('見つかりませんでした。')
                  else
                    for (final device in _foundGeneric!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.tv_outlined),
                        title: Text(device.friendlyName),
                        subtitle: Text('${device.host}\n${device.modelName}'),
                        isThreeLine: true,
                        trailing: FilledButton.tonal(
                          onPressed: _registeringGeneric
                              ? null
                              : () => _registerGenericDevice(device),
                          child: const Text('登録'),
                        ),
                      ),
                ],
                const SizedBox(height: 16),
                AppTextField(
                  controller: _manualGenericUrl,
                  decoration: const InputDecoration(
                    labelText: '手動登録 (IP アドレスまたは機器の説明 URL)',
                    hintText: '192.168.11.20',
                  ),
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _registeringGeneric ? null : _registerGenericManual,
                  icon: const Icon(Icons.add),
                  label: const Text('登録'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'ライブ視聴には「録画再生 (DTCP-IP)」の DTCP-IP 資格情報を使います。',
                ),
              ],
            ),
          ),
          const Divider(),
          _sectionTitle(context, 'デバッグ'),
          SwitchListTile(
            title: const Text('デバッグモード'),
            subtitle: const Text(
              '診断ログを端末内のファイルに保存します (ステージ遷移・応答コード・所要時間のみ。'
              '資格情報やセッション鍵は記録されません)',
            ),
            value: debugSettings.master,
            onChanged: (value) =>
                ref.read(debugSettingsProvider.notifier).setMaster(value),
          ),
          if (storeDir != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                '再生の開始・終了・中断などの節目は、デバッグモードがオフでも'
                '再生イベントログ (debug_logs/playback_events.log) に常時記録されます。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (debugSettings.master) ...[
            for (final category in DiagCategory.values)
              SwitchListTile(
                title: Text(diagCategoryLabel(category)),
                value: debugSettings.categories.contains(category),
                onChanged: (value) => ref
                    .read(debugSettingsProvider.notifier)
                    .setCategory(category, value),
              ),
            if (storeDir != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '保存先: ${storeDir.path}/debug_logs/',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
          // Sharing stays available with the master switch off:
          // the logs that matter are usually already recorded by
          // the time the user comes here to send them (plan 46).
          // Desktop has no share sheet to send them through;
          // there the same slot opens the log folder in the file
          // manager instead (plan 71).
          if (storeDir != null)
            if (isDesktopStorePlatform)
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('ログフォルダを開く'),
                subtitle: const Text('保存済みの診断ログのフォルダをファイルマネージャで開きます'),
                enabled: !_openingLogFolder,
                onTap: _openingLogFolder ? null : _openLogFolder,
              )
            else
              Builder(
                builder: (tileContext) => ListTile(
                  leading: const Icon(Icons.share),
                  title: const Text('デバッグログを共有'),
                  subtitle: const Text(
                    '保存済みの診断ログファイルを共有シートで送ります'
                    ' (最新のログだけ、または全件を選べます)',
                  ),
                  enabled: !_sharingLogs,
                  onTap: _sharingLogs
                      ? null
                      : () => _chooseShareDebugLogs(tileContext),
                ),
              ),
          // The TV edition also writes the logs into
          // Downloads/tmhb-log (plan 142): the TV share sheet
          // offers too few destinations to get a log off the
          // device (plan 140), while Downloads is reachable by
          // adb and file tools without any account or network
          // state.
          if (storeDir != null && isTvVariant(context))
            ListTile(
              leading: const Icon(Icons.save_alt),
              title: const Text('デバッグログを Downloads に書き出す'),
              subtitle: const Text(
                '保存済みの診断ログを Downloads の tmhb-log フォルダに書き出します',
              ),
              enabled: !_exportingLogs,
              onTap: _exportingLogs ? null : _exportDebugLogs,
            ),
          const Divider(),
          _sectionTitle(context, '起動'),
          const StartTabSetting(),
          const Divider(),
          const AppInfoSection(),
          TvFocusAnchor(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                '発見にはローカルネットワークへのアクセス許可が必要です (iOS では許可ダイアログが'
                '表示される場合があります)。発見できない環境では手動登録を使ってください。\n\n'
                'torne mobile HB $appVersionLabel',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }

  /// Asks whether to share only the latest debug log or every
  /// retained one, then shares. Verification rounds send one
  /// log at a time; attaching all ten retained logs each time
  /// is noise, so the latest-only choice comes first.
  Future<void> _chooseShareDebugLogs(BuildContext tileContext) async {
    // Anchor rect first: the tile context must not be used
    // across the dialog's async gap.
    Rect? origin;
    final renderObject = tileContext.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      origin = renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    final latestOnly = await showDialog<bool>(
      context: context,
      builder: (context) => const DebugLogShareChoiceDialog(),
    );
    if (latestOnly == null || !mounted) return;
    await _shareDebugLogs(origin, latestOnly: latestOnly);
  }

  /// Shares the recorded debug logs via the OS share sheet
  /// (plan 46). The tile's global rect anchors the iPad popover
  /// presentation; Android ignores it.
  Future<void> _shareDebugLogs(Rect? origin, {bool latestOnly = false}) async {
    final sharer = ref.read(debugLogSharerProvider);
    if (sharer == null || _sharingLogs) return;
    setState(() => _sharingLogs = true);
    try {
      final outcome = await sharer.share(
        origin: origin,
        latestOnly: latestOnly,
      );
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log share: outcome=${outcome.name} '
        'latestOnly=$latestOnly',
      );
      if (!mounted) return;
      final message = switch (outcome) {
        DebugLogShareOutcome.noLogs => '共有できるログがありません',
        DebugLogShareOutcome.unsupported => 'このプラットフォームではログを共有できません',
        DebugLogShareOutcome.shared => null,
      };
      if (message != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ログの共有に失敗しました')));
    } finally {
      if (mounted) setState(() => _sharingLogs = false);
    }
  }

  /// Writes the recorded debug logs into `Downloads/tmhb-log/`
  /// (plan 142), the TV edition's counterpart of the share
  /// action: nothing visibly leaves the device, so the outcome
  /// is always answered with a message — a tap that quietly
  /// does nothing is the failure shape plan 69 taught.
  Future<void> _exportDebugLogs() async {
    final exporter = ref.read(debugLogDownloadsExporterProvider);
    if (exporter == null || _exportingLogs) return;
    setState(() => _exportingLogs = true);
    try {
      final result = await exporter.export();
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log export: outcome=${result.outcome.name} '
        'count=${result.fileCount} dir=${result.directoryPath}',
      );
      if (!mounted) return;
      final message = switch (result.outcome) {
        DebugLogExportOutcome.exported =>
          'Downloads の tmhb-log フォルダに ${result.fileCount} 件のログを書き出しました',
        DebugLogExportOutcome.noLogs => '書き出せるログがありません',
        DebugLogExportOutcome.unsupported => 'このプラットフォームではログを書き出せません',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      ref.read(diagLogProvider)(DiagCategory.ui, 'debug log export failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ログの書き出しに失敗しました')));
    } finally {
      if (mounted) setState(() => _exportingLogs = false);
    }
  }

  /// Opens the debug log folder in the desktop file manager
  /// (plan 71), the desktop counterpart of the share action.
  /// Failures are shown, not swallowed: a tap that silently does
  /// nothing is exactly how the picker failure in plan 69
  /// presented itself.
  Future<void> _openLogFolder() async {
    final opener = ref.read(debugLogFolderOpenerProvider);
    if (opener == null || _openingLogFolder) return;
    setState(() => _openingLogFolder = true);
    try {
      final outcome = await opener.open();
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log folder open: outcome=${outcome.name}',
      );
      if (!mounted) return;
      if (outcome == DebugLogFolderOpenOutcome.unsupported) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('このプラットフォームではログフォルダを開けません')),
        );
      }
    } catch (e) {
      ref.read(diagLogProvider)(
        DiagCategory.ui,
        'debug log folder open failed: $e',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ログフォルダを開けませんでした')));
    } finally {
      if (mounted) setState(() => _openingLogFolder = false);
    }
  }

  Future<void> _discover() async {
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final found = await ref.read(discoveryServiceProvider).discover();
      if (!mounted) return;
      setState(() {
        _searching = false;
        _found = found;
      });
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchError = userMessageForError(e);
      });
    }
  }

  Future<void> _registerDevice(NasneDevice device) async {
    setState(() => _registering = true);
    try {
      final registration = await ref
          .read(registrationServiceProvider)
          .register(device);
      await ref.read(registrationsProvider.notifier).add(registration);
      await ref.read(selectedHostProvider.notifier).select(registration.host);
      await ref
          .read(selectedDeviceKindProvider.notifier)
          .select(SelectedDeviceKind.nasne);
      if (!mounted) return;
      showSnack(context, '登録しました: ${registration.host}');
    } on NasneError catch (e) {
      if (!mounted) return;
      showSnack(context, userMessageForError(e));
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  Future<void> _registerManual() async {
    FocusScope.of(context).unfocus();
    final host = _manualHost.text.trim();
    if (host.isEmpty) {
      showSnack(context, 'アドレスを入力してください');
      return;
    }
    setState(() => _registering = true);
    NasneDevice device;
    try {
      device = await ref
          .read(discoveryServiceProvider)
          .describe(Uri(scheme: 'http', host: host, port: 58888, path: '/'));
    } catch (_) {
      // The description may be unreachable while the device itself is
      // fine; registration re-verifies against the device directly.
      device = NasneDevice.direct(host);
    }
    if (!mounted) return;
    await _registerDevice(device);
  }

  /// Edits the viewer-chosen display name for [reg]. An empty
  /// name clears it, falling back to the device's own name.
  /// The name is stored apart from the registration record.
  Future<void> _editDisplayName(RegisteredNasne reg) async {
    final current =
        ref.read(nasneDisplayNamesProvider)[nasneDisplayNameKey(reg)] ?? '';
    final controller = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('アプリ内の表示名'),
        content: AppTextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: '表示名',
            hintText: reg.friendlyName,
            helperText: '空にすると機器名 (${reg.friendlyName}) に戻ります',
          ),
          autofocus: true,
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    await ref.read(nasneDisplayNamesProvider.notifier).setName(reg, result);
  }

  Future<void> _onRegistrationAction(String action, RegisteredNasne reg) async {
    switch (action) {
      case 'select':
        await ref.read(selectedHostProvider.notifier).select(reg.host);
        await ref
            .read(selectedDeviceKindProvider.notifier)
            .select(SelectedDeviceKind.nasne);
      case 'rename':
        await _editDisplayName(reg);
      case 'verify':
        try {
          final ok = await ref.read(registrationServiceProvider).verify(reg);
          if (!mounted) return;
          showSnack(
            context,
            ok ? '検証 OK: ${reg.host}' : '検証に失敗しました: ${reg.host}',
          );
        } on NasneError catch (e) {
          if (!mounted) return;
          showSnack(context, userMessageForError(e));
        }
      case 'home':
        // nasneHOME is the unit's own web UI: hand its URL to
        // the system browser (plan 154). A platform that cannot
        // open it answers false, and a desktop opener failure
        // throws — both land on the same visible failure, never
        // a dead tap.
        var opened = false;
        try {
          opened = await ref
              .read(externalBrowserOpenerProvider)
              .open(nasneHomeUrl(reg.host));
        } catch (_) {
          opened = false;
        }
        if (!mounted) return;
        if (!opened) {
          showSnack(context, 'ブラウザを開けませんでした');
        }
      case 'remove':
        final ok = await confirmDialog(
          context,
          title: '登録を解除',
          message:
              '${resolveNasneDisplayName(reg, ref.read(nasneDisplayNamesProvider))} (${reg.host}) の登録を解除しますか？',
          confirmLabel: '解除',
        );
        if (!ok) return;
        await ref.read(registrationsProvider.notifier).remove(reg.host);
        await ref.read(nasneDisplayNamesProvider.notifier).setName(reg, '');
        if (ref.read(selectedHostProvider) == reg.host) {
          await ref.read(selectedHostProvider.notifier).select(null);
        }
        if (!mounted) return;
        showSnack(context, '登録を解除しました');
    }
  }

  Future<void> _discoverPixela() async {
    setState(() {
      _searchingPixela = true;
      _pixelaSearchError = null;
    });
    try {
      final found =
          await ref.read(pixelaDiscoveryServiceProvider).discoverPixela();
      if (!mounted) return;
      setState(() {
        _searchingPixela = false;
        _foundPixela = found;
      });
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() {
        _searchingPixela = false;
        _pixelaSearchError = userMessageForError(e);
      });
    }
  }

  Future<void> _registerPixelaDevice(NasneDevice device) async {
    setState(() => _registeringPixela = true);
    try {
      final registration =
          await ref.read(pixelaRegistrationServiceProvider).register(device);
      await ref.read(pixelaRegistrationsProvider.notifier).add(registration);
      await ref
          .read(selectedPixelaHostProvider.notifier)
          .select(registration.host);
      await ref
          .read(selectedDeviceKindProvider.notifier)
          .select(SelectedDeviceKind.pixela);
      if (!mounted) return;
      showSnack(context, '登録しました: ${registration.host}');
    } on NasneError catch (e) {
      if (!mounted) return;
      showSnack(context, userMessageForError(e));
    } finally {
      if (mounted) setState(() => _registeringPixela = false);
    }
  }

  Future<void> _registerPixelaManual() async {
    FocusScope.of(context).unfocus();
    final host = _manualPixelaHost.text.trim();
    if (host.isEmpty) {
      showSnack(context, 'アドレスを入力してください');
      return;
    }
    setState(() => _registeringPixela = true);
    try {
      // Measured path only (design section 2.2): when the
      // description does not answer there is no fallback form.
      final device = await ref
          .read(pixelaDiscoveryServiceProvider)
          .describe(SoapPixelaRegistrationService.descriptionUrl(host));
      if (!mounted) return;
      setState(() => _registeringPixela = false);
      await _registerPixelaDevice(device);
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() => _registeringPixela = false);
      showSnack(context, userMessageForError(e));
    }
  }

  Future<void> _onPixelaRegistrationAction(
      String action, RegisteredPixela reg) async {
    switch (action) {
      case 'detail':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => PixelaDeviceScreen(registration: reg),
          ),
        );
      case 'select':
        await ref.read(selectedPixelaHostProvider.notifier).select(reg.host);
        await ref
            .read(selectedDeviceKindProvider.notifier)
            .select(SelectedDeviceKind.pixela);
      case 'verify':
        try {
          final ok =
              await ref.read(pixelaRegistrationServiceProvider).verify(reg);
          if (!mounted) return;
          showSnack(
            context,
            ok ? '検証 OK: ${reg.host}' : '検証に失敗しました: ${reg.host}',
          );
        } on NasneError catch (e) {
          if (!mounted) return;
          showSnack(context, userMessageForError(e));
        }
      case 'remove':
        final ok = await confirmDialog(
          context,
          title: '登録を解除',
          message: '${reg.friendlyName} (${reg.host}) の登録を解除しますか？',
          confirmLabel: '解除',
        );
        if (!ok) return;
        await ref
            .read(pixelaRegistrationsProvider.notifier)
            .remove(reg.udn.isNotEmpty ? reg.udn : reg.host);
        if (ref.read(selectedPixelaHostProvider) == reg.host) {
          await ref.read(selectedPixelaHostProvider.notifier).select(null);
        }
        if (!mounted) return;
        showSnack(context, '登録を解除しました');
    }
  }

  Future<void> _discoverGeneric() async {
    setState(() {
      _searchingGeneric = true;
      _genericSearchError = null;
    });
    try {
      final found =
          await ref.read(genericDtcpDiscoveryServiceProvider).discoverGeneric();
      if (!mounted) return;
      setState(() {
        _searchingGeneric = false;
        _foundGeneric = found;
      });
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() {
        _searchingGeneric = false;
        _genericSearchError = userMessageForError(e);
      });
    }
  }

  Future<void> _registerGenericDevice(NasneDevice device) async {
    setState(() => _registeringGeneric = true);
    try {
      final registration = await ref
          .read(genericDtcpRegistrationServiceProvider)
          .register(device);
      await ref.read(genericDtcpRegistrationsProvider.notifier).add(registration);
      await ref
          .read(selectedGenericDtcpHostProvider.notifier)
          .select(registration.host);
      await ref
          .read(selectedDeviceKindProvider.notifier)
          .select(SelectedDeviceKind.genericDtcp);
      if (!mounted) return;
      showSnack(context, '登録しました: ${registration.host}');
    } on NasneError catch (e) {
      if (!mounted) return;
      showSnack(context, userMessageForError(e));
    } finally {
      if (mounted) setState(() => _registeringGeneric = false);
    }
  }

  Future<void> _registerGenericManual() async {
    FocusScope.of(context).unfocus();
    final input = _manualGenericUrl.text.trim();
    if (input.isEmpty) {
      showSnack(context, 'IP アドレスまたは機器の説明 URL を入力してください');
      return;
    }
    // A bare host (an IP address, with or without a scheme or
    // a port) carries no description path: the discovery
    // service probes the measured candidate locations for it.
    // Anything with a path is a description URL and is fetched
    // exactly as entered.
    final url = input.contains('://') ? input : 'http://$input';
    final location = Uri.tryParse(url);
    if (location == null || location.host.isEmpty) {
      showSnack(context, '入力の形式が正しくありません');
      return;
    }
    final isBareHost = location.path.isEmpty || location.path == '/';
    setState(() => _registeringGeneric = true);
    try {
      final discovery = ref.read(genericDtcpDiscoveryServiceProvider);
      final device = await (isBareHost
          ? discovery.describeHost(location.host)
          : discovery.describe(location));
      if (!mounted) return;
      setState(() => _registeringGeneric = false);
      await _registerGenericDevice(device);
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() => _registeringGeneric = false);
      showSnack(context, userMessageForError(e));
    }
  }

  Future<void> _onGenericRegistrationAction(
      String action, RegisteredGenericDtcp reg) async {
    switch (action) {
      case 'detail':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => GenericDtcpDeviceScreen(registration: reg),
          ),
        );
      case 'select':
        await ref
            .read(selectedGenericDtcpHostProvider.notifier)
            .select(reg.host);
        await ref
            .read(selectedDeviceKindProvider.notifier)
            .select(SelectedDeviceKind.genericDtcp);
      case 'verify':
        try {
          final ok =
              await ref.read(genericDtcpRegistrationServiceProvider).verify(reg);
          if (!mounted) return;
          showSnack(
            context,
            ok ? '検証 OK: ${reg.host}' : '検証に失敗しました: ${reg.host}',
          );
        } on NasneError catch (e) {
          if (!mounted) return;
          showSnack(context, userMessageForError(e));
        }
      case 'remove':
        final ok = await confirmDialog(
          context,
          title: '登録を解除',
          message: '${reg.friendlyName} (${reg.host}) の登録を解除しますか？',
          confirmLabel: '解除',
        );
        if (!ok) return;
        await ref
            .read(genericDtcpRegistrationsProvider.notifier)
            .remove(reg.udn.isNotEmpty ? reg.udn : reg.host);
        if (ref.read(selectedGenericDtcpHostProvider) == reg.host) {
          await ref.read(selectedGenericDtcpHostProvider.notifier).select(null);
        }
        if (!mounted) return;
        showSnack(context, '登録を解除しました');
    }
  }
}

/// The playback buffer choice (plan 126): how much content
/// the playback path banks ahead of the play position, as a
/// segmented choice mirroring the quality choice above.
/// Seconds are the unit a viewer can reason about; the
/// conversion to per-layer byte caps lives in
/// core/playback_buffer.dart. The standard segment keeps the
/// long-standing caps (see the policy file).
class PlaybackBufferSetting extends ConsumerWidget {
  const PlaybackBufferSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('再生バッファ', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: [
              for (final seconds in playbackBufferChoicesSeconds)
                ButtonSegment(
                  value: seconds,
                  label: Text(
                    seconds == playbackBufferStandardSeconds
                        ? '標準'
                        : '$seconds 秒',
                  ),
                ),
            ],
            selected: {ref.watch(playbackBufferProvider)},
            onSelectionChanged: (selection) =>
                ref.read(playbackBufferProvider.notifier).set(selection.first),
          ),
          const SizedBox(height: 8),
          Text(
            '再生位置より先の内容をためておく量です。回線が不安定な環境では、'
            '大きくすると途切れにくくなります。大きくするほどメモリの使用量が増えます。'
            'TV 視聴では、この量が一時停止でためられる長さ'
            '(タイムシフト) の上限にもなります。'
            '次の再生から反映されます。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// The background-pause auto-release choice (fork import,
/// mod.15): how long a viewing paused in the background
/// holds the unit before releasing it, with the countdown
/// notification counting the minutes down. Segmented like
/// the buffer choice above; shown on mobile only.
class BackgroundIdleReleaseSetting extends ConsumerWidget {
  const BackgroundIdleReleaseSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'バックグラウンド一時停止の自動解放',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: [
              for (final minutes in backgroundIdleReleaseMinuteChoices)
                ButtonSegment(
                  value: minutes,
                  label: Text(formatBackgroundIdleReleaseLabel(minutes)),
                ),
            ],
            selected: {ref.watch(backgroundIdleReleaseMinutesProvider)},
            onSelectionChanged: (selection) => ref
                .read(backgroundIdleReleaseMinutesProvider.notifier)
                .set(selection.first),
          ),
          const SizedBox(height: 8),
          Text(
            '再生中にアプリをバックグラウンドへ移すと一時停止し、'
            'この時間が過ぎると nasne との接続を自動で解放します。'
            '残り時間は通知で1分ごとに案内します'
            '(通知が使えない環境では案内なしで解放します)。'
            '戻ってきたら「再開」で続きから再生できます。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// The video decode mode choice (plan 139): how much of the
/// video decoding mpv may hand to the device's hardware
/// decoder (see player_hwdec_policy.dart for the modes and
/// the failure they answer). Shown on Android only — the
/// settings screen gates it — where the hardware paths this
/// steers live. The tile shows the mode in force; tapping
/// opens the picker dialog.
class VideoHwdecSetting extends ConsumerWidget {
  const VideoHwdecSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(videoHwdecModeProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('映像デコード方式', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(mode.shortLabel),
            subtitle: Text(mode.description),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pickMode(context, ref, mode),
          ),
          const SizedBox(height: 8),
          Text(
            '元画質 (DR) で映像が出ない端末では、「MPEG-2 のみソフトウェア」で'
            '改善することがあります。次の再生から反映されます。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Future<void> _pickMode(
    BuildContext context,
    WidgetRef ref,
    VideoHwdecMode current,
  ) async {
    final picked = await showDialog<VideoHwdecMode>(
      context: context,
      builder: (context) {
        // TV: the mode in force takes focus as the dialog
        // opens — the picker's primary position — so the
        // D-pad starts inside the dialog instead of staying
        // on the screen behind it (plan 134).
        final tv = isTvVariant(context);
        return AlertDialog(
          title: const Text('映像デコード方式'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: VideoHwdecMode.values.length,
              itemBuilder: (context, index) {
                final mode = VideoHwdecMode.values[index];
                return ListTile(
                  autofocus: tv && mode == current,
                  leading: Icon(
                    mode == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(mode.shortLabel),
                  subtitle: Text(mode.description),
                  onTap: () => Navigator.pop(context, mode),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('キャンセル'),
            ),
          ],
        );
      },
    );
    if (picked != null && picked != current) {
      await ref.read(videoHwdecModeProvider.notifier).set(picked);
    }
  }
}

/// The deinterlace mode choice (plan 187): whether mpv
/// removes the comb artifacts of interlaced video (see
/// player_deinterlace_policy.dart for the modes and why the
/// mpv `deinterlace` property drives them). Shown on every
/// platform — unlike the decode mode above, the interlaced
/// content this answers (original-quality terrestrial / BS)
/// is played everywhere. The tile shows the mode in force;
/// tapping opens the picker dialog.
class DeinterlaceSetting extends ConsumerWidget {
  const DeinterlaceSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(deinterlaceModeProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('インターレース解除', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(mode.shortLabel),
            subtitle: Text(mode.description),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pickMode(context, ref, mode),
          ),
          const SizedBox(height: 8),
          Text(
            '地デジ / BS の元画質 (DR) などインターレース映像で動きの速い場面に'
            '出る横縞を抑えます。次の再生から反映されます。'
            '「自動」で効かない映像では「常時オン」を試してください。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Future<void> _pickMode(
    BuildContext context,
    WidgetRef ref,
    DeinterlaceMode current,
  ) async {
    final picked = await showDialog<DeinterlaceMode>(
      context: context,
      builder: (context) {
        // TV: the mode in force takes focus as the dialog
        // opens (plan 134), as in the decode-mode picker.
        final tv = isTvVariant(context);
        return AlertDialog(
          title: const Text('インターレース解除'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: DeinterlaceMode.values.length,
              itemBuilder: (context, index) {
                final mode = DeinterlaceMode.values[index];
                return ListTile(
                  autofocus: tv && mode == current,
                  leading: Icon(
                    mode == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(mode.shortLabel),
                  subtitle: Text(mode.description),
                  onTap: () => Navigator.pop(context, mode),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('キャンセル'),
            ),
          ],
        );
      },
    );
    if (picked != null && picked != current) {
      await ref.read(deinterlaceModeProvider.notifier).set(picked);
    }
  }
}

/// The reserved-programme display style choice for the
/// programme guide (see epg_reserved_style.dart for the
/// styles). The tile shows the style in force; tapping
/// opens the picker dialog. The guide reads the value as
/// it builds, so a change applies at once — no "from the
/// next start" caveat like the playback settings carry.
/// The start tab setting (state.dart's StartTabNotifier,
/// adopted from nullpon19's fork): which tab the app
/// opens on at the next launch. The picker is the same
/// radio dialog as the reserved style's; on TV the
/// current choice takes the dialog's initial focus.
class StartTabSetting extends ConsumerWidget {
  const StartTabSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(startTabProvider).tab;
    return ListTile(
      leading: const Icon(Icons.tab),
      title: const Text('起動時に開く画面'),
      subtitle: Text(appTabLabels[current]),
      onTap: () => _pick(context, ref, current),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref, int current) async {
    final tv = isTvVariant(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('起動時に開く画面'),
          content: SizedBox(
            width: 320,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: appTabLabels.length,
              itemBuilder: (context, index) {
                return ListTile(
                  autofocus: tv && index == current,
                  leading: Icon(
                    index == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(appTabLabels[index]),
                  onTap: () => Navigator.pop(context, index),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('キャンセル'),
            ),
          ],
        );
      },
    );
    if (picked != null && picked != current) {
      await ref.read(startTabProvider.notifier).set(picked);
    }
  }
}

class EpgReservedStyleSetting extends ConsumerWidget {
  const EpgReservedStyleSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(epgReservedStyleProvider);
    return ListTile(
      title: const Text('予約済み番組の表示'),
      subtitle: Text('番組表で予約済みの番組につける印です (現在: ${style.shortLabel})'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _pickStyle(context, ref, style),
    );
  }

  Future<void> _pickStyle(
    BuildContext context,
    WidgetRef ref,
    EpgReservedStyle current,
  ) async {
    final picked = await showDialog<EpgReservedStyle>(
      context: context,
      builder: (context) {
        // TV: the style in force takes focus as the dialog
        // opens, so the D-pad starts inside the dialog
        // (plan 134, as the decode-mode picker does).
        final tv = isTvVariant(context);
        return AlertDialog(
          title: const Text('予約済み番組の表示'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: EpgReservedStyle.values.length,
              itemBuilder: (context, index) {
                final style = EpgReservedStyle.values[index];
                return ListTile(
                  autofocus: tv && style == current,
                  leading: Icon(
                    style == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(style.shortLabel),
                  subtitle: Text(style.description),
                  onTap: () => Navigator.pop(context, style),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('キャンセル'),
            ),
          ],
        );
      },
    );
    if (picked != null && picked != current) {
      await ref.read(epgReservedStyleProvider.notifier).set(picked);
    }
  }
}

/// The Tailscale entry (plan 175): opens the Tailscale app
/// so the viewer can bring the VPN up before using a unit
/// that sits on the tailnet, and tells the startup guard a
/// launch happened, so returning to the app re-checks the
/// unit and refreshes it. Android renders nothing while the
/// Tailscale app is not installed (or while that is still
/// being determined). iOS always renders it: the installed
/// check there is `canOpenURL`, whose answer depends on the
/// host app's query-scheme declarations and can read false in
/// a sideload host even when Tailscale is present; the tap
/// attempts the deep link and reports failure if it cannot
/// open.
class TailscaleLaunchTile extends ConsumerWidget {
  const TailscaleLaunchTile({
    super.key,
    this.isAndroidOverride,
    this.isIOSOverride,
  });

  final bool? isAndroidOverride;
  final bool? isIOSOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref.watch(tailscaleInstalledProvider).value ?? false;
    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    final isIOS = isIOSOverride ?? Platform.isIOS;
    if (!tailscaleLaunchTileVisible(
      isAndroid: isAndroid,
      isIOS: isIOS,
      tailscaleInstalled: installed,
    )) {
      return const SizedBox.shrink();
    }
    return ListTile(
      leading: const Icon(Icons.vpn_lock),
      title: const Text('Tailscale を開く'),
      subtitle: const Text('外出先から nasne につなぐときは、Tailscale の VPN をオンにします'),
      onTap: () async {
        final diag = ref.read(diagLogProvider);
        final platform = isIOS ? 'ios' : 'android';
        diag(
          DiagCategory.tailscale,
          'tailscale launch start platform=$platform '
          'installed=$installed',
        );
        final launched = await ref
            .read(tailscaleHelperProvider)
            .launchTailscale();
        diag(
          DiagCategory.tailscale,
          'tailscale launch ${launched ? 'success' : 'failed'} '
          'platform=$platform',
        );
        if (!context.mounted) return;
        if (launched) {
          ref.read(tailscaleLaunchSignalProvider.notifier).notifyLaunched();
        } else {
          showSnack(context, 'Tailscale アプリを開けませんでした');
        }
      },
    );
  }
}

/// The app-information section at the foot of the settings
/// screen, next to the version label (plan 166): the list of
/// features adopted from outside implementations, the app
/// icon picker (plan 173, always shown), and — while the
/// Nasuka Easter egg is summoned — the speech suffix setting.
/// The suffix tile is part of the egg: it is hidden before the
/// first summon and again after dismissal. The stored suffix
/// itself is kept.
class AppInfoSection extends ConsumerWidget {
  const AppInfoSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assistant = ref.watch(homeAssistantProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text('アプリ情報', style: Theme.of(context).textTheme.titleMedium),
        ),
        ListTile(
          title: const Text('取り込み元の機能'),
          subtitle: const Text('外部の実装から取り込んだ機能の一覧です'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const FeatureCreditsScreen(),
            ),
          ),
        ),
        const AppIconSetting(),
        if (assistant.enabled) const NasukaSuffixSetting(),
      ],
    );
  }
}

/// Nasuka's speech suffix setting (plan 166): the ending
/// substituted into every line the Home assistant speaks.
/// Shown only while the assistant is summoned (see
/// AppInfoSection). The tile shows the ending in
/// force; tapping opens the editor.
class NasukaSuffixSetting extends ConsumerWidget {
  const NasukaSuffixSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final suffix = ref.watch(nasukaSpeechSuffixProvider);
    return ListTile(
      title: const Text('ナスカの語尾'),
      subtitle: Text('ホームのアシスタント「ナスカ」のセリフの語尾です (現在: 「$suffix」)'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _editSuffix(context, ref, suffix),
    );
  }

  Future<void> _editSuffix(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final controller = TextEditingController(text: current);
    try {
      final picked = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('ナスカの語尾'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '語尾',
              helperText: '空にすると既定の「$nasukaDefaultSpeechSuffix」に戻ります',
            ),
            onSubmitted: (value) => Navigator.pop(dialogContext, value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (picked != null) {
        await ref.read(nasukaSpeechSuffixProvider.notifier).set(picked);
      }
    } finally {
      controller.dispose();
    }
  }
}

/// Periodic nasne health monitoring (adopted from
/// nullpon19's fork, mod.16): off by default, one small
/// check per interval, abnormal/recovery notifications
/// on transitions only. Android checks in the
/// background; iOS notifies from the foreground checker;
/// other platforms show the status here only.
class NasneHealthSetting extends ConsumerStatefulWidget {
  const NasneHealthSetting({super.key});

  @override
  ConsumerState<NasneHealthSetting> createState() => _NasneHealthSettingState();
}

class _NasneHealthSettingState extends ConsumerState<NasneHealthSetting> {
  bool? _notificationPermission;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final platform = ref.read(diagnosticsPlatformProvider);
      await ref.read(nasneHealthProvider.notifier).refreshBackgroundState();
      if (platform.notificationsSupported) {
        final granted = await platform.hasNotificationPermission();
        if (mounted) setState(() => _notificationPermission = granted);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(nasneHealthProvider);
    final platform = ref.watch(diagnosticsPlatformProvider);
    final config = view.config;
    final notifier = ref.read(nasneHealthProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          title: const Text('nasne 定期ヘルス監視'),
          subtitle: Text(
            nasneHealthStatusLabel(
              config: config,
              state: view.state,
              lastCheckedAt: view.lastCheckedAt,
            ),
          ),
          value: config.enabled,
          onChanged: (value) async {
            await notifier.setConfig(config.copyWith(enabled: value));
            if (value && platform.notificationsSupported) {
              final granted = await platform.requestNotificationPermission();
              if (mounted) {
                setState(() => _notificationPermission = granted);
              }
            }
          },
        ),
        if (config.enabled) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('確認間隔', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: [
                    for (final minutes in nasneHealthIntervalChoices)
                      ButtonSegment(value: minutes, label: Text('$minutes分')),
                  ],
                  selected: {config.intervalMinutes},
                  onSelectionChanged: (selection) => notifier.setConfig(
                    config.copyWith(intervalMinutes: selection.first),
                  ),
                ),
                const SizedBox(height: 12),
                Text('通知音', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<NasneHealthSound>(
                  segments: [
                    for (final sound in NasneHealthSound.values)
                      ButtonSegment(value: sound, label: Text(sound.label)),
                  ],
                  selected: {config.sound},
                  onSelectionChanged: (selection) => notifier.setConfig(
                    config.copyWith(sound: selection.first),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  platform.backgroundHealthSupported
                      ? 'アプリを閉じている間も、間隔ごとに1回だけ応答を確認します。'
                            '異常と復旧のときだけ通知します。'
                      : platform.notificationsSupported
                      ? 'アプリを開いている間だけ確認し、異常と復旧のときだけ通知します。'
                      : 'この環境では通知に対応していないため、状態はこの画面にだけ表示します。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (platform.notificationsSupported &&
              _notificationPermission == false)
            ListTile(
              title: const Text('通知が許可されていません'),
              subtitle: const Text('異常・復旧の通知を受け取るには、通知の許可が必要です'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await platform.openNotificationSettings();
              },
            ),
          if (platform.notificationsSupported &&
              _notificationPermission == true)
            ListTile(
              title: const Text('通知設定を開く'),
              subtitle: const Text('OS の通知設定で、通知の出し方を変更できます'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => platform.openNotificationSettings(),
            ),
        ],
      ],
    );
  }
}
