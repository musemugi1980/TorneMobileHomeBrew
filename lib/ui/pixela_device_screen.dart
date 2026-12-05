/// Detail screen for one registered PIXELA tuner
/// (docs/pixela-support-design.md sections 2.2 / 3.3).
///
/// Shows the device record and its pairing state, read live from
/// the device with X_VerifyClientID. Pairing runs the recovery
/// ladder (token resume, then a full pairing); removing the
/// session is local-only, the device side is never touched.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'error_messages.dart';
import 'pixela_credential_screen.dart';
import 'pixela_live_screen.dart';
import 'widgets.dart';

/// The home tab's body for a selected PIXELA tuner (design
/// section 8.4): the device record, the credentials state,
/// and the routes to live viewing and the device detail —
/// pairing management lives on the detail screen.
class PixelaHomeBody extends ConsumerWidget {
  const PixelaHomeBody({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reg = registration;
    return ListView(
      children: [
        ListTile(title: const Text('機器名'), subtitle: Text(reg.friendlyName)),
        ListTile(title: const Text('モデル'), subtitle: Text(reg.modelName)),
        ListTile(title: const Text('アドレス'), subtitle: Text(reg.host)),
        ListTile(
          title: const Text('PIXELA 資格情報'),
          subtitle: Text(
            ref.watch(atdrmKeysPresentProvider).when(
                  data: (present) => present
                      ? 'インポート済み'
                      : '未インポート (ライブ視聴には資格情報が必要です)',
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
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PixelaDeviceScreen(registration: reg),
                  ),
                ),
                icon: const Icon(Icons.info_outline),
                label: const Text('機器の詳細'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PixelaDeviceScreen extends ConsumerStatefulWidget {
  const PixelaDeviceScreen({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  ConsumerState<PixelaDeviceScreen> createState() =>
      _PixelaDeviceScreenState();
}

class _PixelaDeviceScreenState extends ConsumerState<PixelaDeviceScreen> {
  bool _busy = false;
  bool _hasKeys = false;
  PixelaPairingState? _state;
  String? _stateError;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<Uri?> _controlUrl() async {
    final device = await ref
        .read(pixelaDiscoveryServiceProvider)
        .describe(SoapPixelaRegistrationService.descriptionUrl(
            widget.registration.host));
    return device.controlUrl(pixelaAirTunerControlServiceType);
  }

  Future<void> _refresh() async {
    setState(() {
      _busy = true;
      _stateError = null;
    });
    try {
      final keys = await ref.read(atdrmKeyStoreProvider).load();
      _hasKeys = keys != null;
      if (keys == null) {
        setState(() => _state = null);
        return;
      }
      final session = await ref
          .read(pairingSessionStoreProvider)
          .load(widget.registration.udn, keys);
      final controlUrl = await _controlUrl();
      if (controlUrl == null) {
        setState(() => _stateError = 'X_AirTunerControl が見つかりません');
        return;
      }
      final state = await ref
          .read(pixelaPairingServiceProvider)
          .state(controlUrl: controlUrl, session: session);
      if (!mounted) return;
      setState(() => _state = state);
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() => _stateError = errorDetailText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pair() async {
    setState(() {
      _busy = true;
      _stateError = null;
    });
    try {
      final keys = await ref.read(atdrmKeyStoreProvider).load();
      if (keys == null) {
        if (!mounted) return;
        showSnack(context, '先に PIXELA 資格情報をインポートしてください');
        return;
      }
      final controlUrl = await _controlUrl();
      if (controlUrl == null) {
        if (!mounted) return;
        showSnack(context, 'X_AirTunerControl が見つかりません');
        return;
      }
      await ref.read(pixelaPairingServiceProvider).ensurePaired(
            controlUrl: controlUrl,
            keys: keys,
            store: ref.read(pairingSessionStoreProvider),
            udn: widget.registration.udn,
          );
      if (!mounted) return;
      showSnack(context, 'ペアリングしました');
      await _refresh();
    } on NasneError catch (e) {
      if (!mounted) return;
      setState(() => _stateError = errorDetailText(e));
      showSnack(context, userMessageForError(e));
    } on AtdrmException catch (e) {
      if (!mounted) return;
      setState(() => _stateError = '$e');
      showSnack(context, 'ペアリングに失敗しました (atDRM code ${e.code})');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSession() async {
    final ok = await confirmDialog(
      context,
      title: 'セッションを削除',
      message: 'この端末に保存したペアリングセッションを削除します。'
          '機器側の登録は変更しません。次回の視聴時に再ペアリングします。',
      confirmLabel: '削除',
    );
    if (!ok) return;
    await ref
        .read(pairingSessionStoreProvider)
        .delete(widget.registration.udn);
    if (!mounted) return;
    showSnack(context, 'セッションを削除しました');
    await _refresh();
  }

  String get _stateLabel {
    if (_stateError != null) return '確認できませんでした';
    return switch (_state) {
      PixelaPairingState.paired => 'ペアリング済み',
      PixelaPairingState.needsRepairing => '要再ペアリング',
      PixelaPairingState.noSession => '未ペアリング',
      null => _hasKeys ? '確認中…' : '資格情報が未インポート',
    };
  }

  @override
  Widget build(BuildContext context) {
    final reg = widget.registration;
    return Scaffold(
      appBar: AppBar(title: Text(reg.friendlyName)),
      body: ListView(
        children: [
          ListTile(title: const Text('モデル'), subtitle: Text(reg.modelName)),
          ListTile(title: const Text('アドレス'), subtitle: Text(reg.host)),
          if (reg.registeredAt != null)
            ListTile(
              title: const Text('登録日時'),
              subtitle: Text(reg.registeredAt!.toLocal().toString()),
            ),
          const Divider(),
          ListTile(
            title: const Text('ペアリング状態'),
            subtitle: Text(_stateError ?? _stateLabel),
            trailing: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: _refresh,
                  ),
          ),
          if (!_hasKeys)
            ListTile(
              title: const Text('PIXELA 資格情報'),
              subtitle: const Text('ペアリングには資格情報のインポートが必要です'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const PixelaCredentialScreen(),
                ),
              ).then((_) => _refresh()),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => PixelaLiveScreen(
                                  registration: widget.registration),
                            ),
                          ),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('ライブ視聴'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy || !_hasKeys ? null : _pair,
                  icon: const Icon(Icons.link),
                  label: const Text('ペアリングする'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _deleteSession,
                  icon: const Icon(Icons.link_off),
                  label: const Text('セッションを削除'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
