/// Home / status screen (plan 5.6 item 1): a summary of the selected
/// nasne — device information, HDD usage, live status (now/next
/// programmes and CA/EMM messages), recording failures, network and
/// B-CAS information. Each section fetches independently and offers
/// its own retry; the app bar refresh reloads everything.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/state.dart';
import '../core/core.dart';
import 'format.dart';
import 'home_assistant_overlay.dart';
import 'generic_dtcp_device_screen.dart';
import 'pixela_device_screen.dart';
import 'rec_ng_dismissal.dart';
import 'tv_focus.dart';
import 'widgets.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// Whether the status list is scrolled to its bottom; the
  /// Nasuka overlay (plan 166) lifts itself out of the way of
  /// the last sections while it is.
  final ValueNotifier<bool> _nearBottom = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _nearBottom.dispose();
    super.dispose();
  }

  void _updateNearBottom(bool nearBottom) {
    if (_nearBottom.value != nearBottom) {
      _nearBottom.value = nearBottom;
    }
  }

  @override
  Widget build(BuildContext context) {
    final registrations = ref.watch(registrationsProvider);
    final selected = ref.watch(selectedRegistrationProvider);

    // A selected PIXELA tuner gets its own home (design
    // section 8.4): the status list below is nasne WebAPI
    // state a tuner does not have.
    final device = ref.watch(selectedDeviceProvider);
    if (device is SelectedPixelaDevice) {
      return Scaffold(
        appBar: AppBar(title: const Text('torne mobile HB')),
        body: PixelaHomeBody(registration: device.registration),
      );
    }
    // A selected generic DTCP-IP device gets its own home too:
    // the status list below is nasne WebAPI state it does not
    // have (docs/generic-dtcp-live-design.md section 6).
    if (device is SelectedGenericDtcpDevice) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('torne mobile HB'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () =>
                  invalidateGenericDeviceData(ref, device.registration),
            ),
          ],
        ),
        body: GenericDtcpHomeBody(registration: device.registration),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('torne mobile HB'),
        actions: [
          if (selected != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () => invalidateDeviceData(ref, selected),
            ),
        ],
      ),
      body: Stack(
        children: [
          registrations.when(
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(
              message: '登録情報の読み込みに失敗しました。',
              onRetry: () => ref.read(registrationsProvider.notifier).reload(),
            ),
            data: (_) {
              if (selected == null) {
                return NoDeviceView(
                  onRegister: () => ref
                      .read(tabIndexProvider.notifier)
                      .select(AppTabs.settings),
                );
              }
              return _StatusList(
                reg: selected,
                onNearBottomChanged: _updateNearBottom,
              );
            },
          ),
          HomeAssistantOverlay(
            reg: selected,
            avoidBottomListenable: _nearBottom,
          ),
        ],
      ),
    );
  }
}

class _StatusList extends ConsumerStatefulWidget {
  const _StatusList({required this.reg, this.onNearBottomChanged});

  final RegisteredNasne reg;
  final ValueChanged<bool>? onNearBottomChanged;

  @override
  ConsumerState<_StatusList> createState() => _StatusListState();
}

class _StatusListState extends ConsumerState<_StatusList> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_notifyNearBottom);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _notifyNearBottom();
    });
  }

  @override
  void didUpdateWidget(covariant _StatusList oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _notifyNearBottom();
    });
  }

  @override
  void dispose() {
    _scrollController.removeListener(_notifyNearBottom);
    _scrollController.dispose();
    super.dispose();
  }

  void _notifyNearBottom() {
    final cb = widget.onNearBottomChanged;
    if (cb == null || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final nearBottom =
        pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 32.0;
    cb(nearBottom);
  }

  @override
  Widget build(BuildContext context) {
    final reg = widget.reg;
    return RefreshIndicator(
      onRefresh: () async => invalidateDeviceData(ref, reg),
      child: ListView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          // TV: the status list is display-only content; its
          // first and last sections hold focus (TvFocusAnchor)
          // so D-pad traversal can scroll through the whole
          // list (plan 123).
          TvFocusAnchor(child: _DeviceSection(reg: reg)),
          _HddSection(reg: reg),
          _LiveSection(reg: reg),
          _RecNgSection(reg: reg),
          _NetworkSection(reg: reg),
          TvFocusAnchor(child: _BcasSection(reg: reg)),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class _DeviceSection extends ConsumerWidget {
  const _DeviceSection({required this.reg});

  final RegisteredNasne reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(deviceInfoProvider(reg));
    final displayNames = ref.watch(nasneDisplayNamesProvider);
    final displayName = resolveNasneDisplayName(reg, displayNames);
    return SectionCard(
      title: '本体情報',
      icon: Icons.router_outlined,
      child: asyncSection(
        info,
        (d) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldRow(label: '名称', value: displayName),
            if (displayName != d.name) FieldRow(label: '機器名', value: d.name),
            FieldRow(
              label: 'ソフトウェア',
              value: softwareVersionLabel(d.softwareVersion),
            ),
            if (d.currDate != null) FieldRow(label: '本体時刻', value: d.currDate!),
            if (d.pref != null || d.areaIdentifierCode != null)
              FieldRow(
                label: '地域',
                value: areaLabel(d.areaIdentifierCode, d.pref),
              ),
            FieldRow(label: 'アドレス', value: reg.host),
            if (d.updateExists == true)
              const FieldRow(label: '更新', value: 'ソフトウェア更新があります'),
          ],
        ),
        onRetry: () => ref.invalidate(deviceInfoProvider(reg)),
      ),
    );
  }
}

class _HddSection extends ConsumerWidget {
  const _HddSection({required this.reg});

  final RegisteredNasne reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hdds = ref.watch(hddDetailsProvider(reg));
    return SectionCard(
      title: 'HDD',
      icon: Icons.storage_outlined,
      child: asyncSection(
        hdds,
        (list) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final detail in list) _HddTile(detail: detail),
            if (list.isEmpty) const Text('HDD が見つかりません'),
          ],
        ),
        onRetry: () => ref.invalidate(hddDetailsProvider(reg)),
      ),
    );
  }
}

class _HddTile extends StatelessWidget {
  const _HddTile({required this.detail});

  final HddDetail detail;

  @override
  Widget build(BuildContext context) {
    final entry = detail.entry;
    final info = detail.info;
    // Drives are told apart by id (id 0 is internal): the list
    // response's internalFlag is inverted from its name, so
    // HddEntry.internal must not drive this label (plan 89.8/116).
    final label = entry.id == 0 ? '内蔵 HDD' : '外付け HDD';
    // An external entry that is not mounted or not registered is
    // shown as not connected, like the official UI, instead of
    // as a detail fetch failure (plan 116).
    if (entry.id != 0 && (!entry.mounted || !entry.registered)) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 4),
        child: Text('外付け HDD (未接続)'),
      );
    }
    if (info == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text('$label (詳細を取得できませんでした)'),
      );
    }
    final ratio = info.totalBytes > 0 ? info.usedBytes / info.totalBytes : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            info.name.isEmpty ? label : '$label: ${info.name}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: ratio.clamp(0.0, 1.0)),
          const SizedBox(height: 6),
          Text(
            '空き ${formatBytes(info.freeBytes)} / 全体 ${formatBytes(info.totalBytes)}'
            ' (使用 ${formatBytes(info.usedBytes)})',
          ),
        ],
      ),
    );
  }
}

class _LiveSection extends ConsumerWidget {
  const _LiveSection({required this.reg});

  final RegisteredNasne reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(liveStatusProvider(reg));
    return SectionCard(
      title: 'ライブ状態',
      icon: Icons.live_tv_outlined,
      child: asyncSection(live, (status) {
        final eit = status.eitPf;
        final messages = [...status.caMessages, ...status.emmMessages];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (eit.populated) ...[
              if (eit.present != null)
                FieldRow(label: '現在の番組', value: _programText(eit.present!)),
              if (eit.following != null)
                FieldRow(label: '次の番組', value: _programText(eit.following!)),
            ] else
              const Text('現在・次の番組情報は取得できませんでした'),
            const SizedBox(height: 4),
            if (messages.isEmpty)
              const Text('メッセージはありません')
            else
              for (final m in messages)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.warning_amber_outlined, size: 18),
                      const SizedBox(width: 6),
                      Expanded(child: Text(m)),
                    ],
                  ),
                ),
          ],
        );
      }, onRetry: () => ref.invalidate(liveStatusProvider(reg))),
    );
  }

  String _programText(ProgramInfo p) {
    final title = p.title ?? '(番組名なし)';
    if (p.startTime == null) return title;
    return '$title (${formatTimeJst(p.startTime!)})';
  }
}

class _RecNgSection extends ConsumerWidget {
  const _RecNgSection({required this.reg});

  final RegisteredNasne reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recNg = ref.watch(recNgProvider(reg));
    final dismissedKeys = ref.watch(dismissedRecNgKeysProvider);
    return SectionCard(
      title: '録画失敗',
      icon: Icons.videocam_off_outlined,
      child: asyncSection(recNg, (items) {
        // Dismissed entries (fork import) leave this app's
        // displays only; the unit's list is read-only and
        // keeps its history.
        final visible = visibleRecNgItems(reg, items, dismissedKeys);
        final hiddenCount = items.length - visible.length;
        if (visible.isEmpty) {
          return Text(
            hiddenCount > 0
                ? '表示中の録画失敗はありません (確認済み $hiddenCount 件を非表示中)'
                : '録画失敗はありません',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in visible)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        '${item.startTime != null ? formatDateTimeJst(item.startTime!) : ''}'
                        ' ${item.title ?? '(タイトルなし)'}',
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: '確認済みとして非表示にする',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _dismissOne(context, ref, item),
                    ),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _dismissAll(context, ref, visible),
                child: const Text('すべて確認済みにする'),
              ),
            ),
            if (hiddenCount > 0)
              Text(
                '確認済み $hiddenCount 件を非表示中',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        );
      }, onRetry: () => ref.invalidate(recNgProvider(reg))),
    );
  }

  Future<void> _dismissOne(
    BuildContext context,
    WidgetRef ref,
    RecNgItem item,
  ) async {
    final key = recNgDismissKey(reg, item);
    await ref.read(dismissedRecNgKeysProvider.notifier).dismiss(key);
    if (!context.mounted) return;
    // The dismissal is display-side and reversible: the snack
    // offers the way back, so a stray tap costs nothing.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('録画失敗を確認済みにしました'),
          action: SnackBarAction(
            label: '元に戻す',
            onPressed: () =>
                ref.read(dismissedRecNgKeysProvider.notifier).restore(key),
          ),
        ),
      );
  }

  Future<void> _dismissAll(
    BuildContext context,
    WidgetRef ref,
    List<RecNgItem> visible,
  ) async {
    final ok = await confirmDialog(
      context,
      title: '録画失敗をすべて確認済みにする',
      message:
          '表示中の録画失敗 ${visible.length} 件をすべて確認済みとして、'
          'このアプリの表示から外しますか？\n'
          '(nasne 本体の履歴は消去されません。再インストールすると再表示されます)',
      confirmLabel: 'すべて確認済みにする',
    );
    if (!ok) return;
    await ref.read(dismissedRecNgKeysProvider.notifier).dismissAll([
      for (final item in visible) recNgDismissKey(reg, item),
    ]);
    if (context.mounted) showSnack(context, '録画失敗をすべて確認済みにしました');
  }
}

class _NetworkSection extends ConsumerWidget {
  const _NetworkSection({required this.reg});

  final RegisteredNasne reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final network = ref.watch(networkInfoProvider(reg));
    return SectionCard(
      title: 'ネットワーク',
      icon: Icons.lan_outlined,
      child: asyncSection(
        network,
        (n) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FieldRow(label: 'IP アドレス', value: n.ipv4Addr),
            if (n.gateway != null) FieldRow(label: 'ゲートウェイ', value: n.gateway!),
            FieldRow(label: 'DHCP', value: n.dhcpEnabled ? '有効' : '無効'),
            FieldRow(label: 'MAC アドレス', value: maskMac(n.macAddr)),
          ],
        ),
        onRetry: () => ref.invalidate(networkInfoProvider(reg)),
      ),
    );
  }
}

class _BcasSection extends ConsumerWidget {
  const _BcasSection({required this.reg});

  final RegisteredNasne reg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bcas = ref.watch(bcasInfoProvider(reg));
    return SectionCard(
      title: 'B-CAS',
      icon: Icons.badge_outlined,
      child: asyncSection(
        bcas,
        (b) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (b.cardId != null)
              FieldRow(label: 'カード ID', value: maskTail(b.cardId!)),
            if (b.status != null) FieldRow(label: '状態', value: b.status!),
            if (b.info != null) FieldRow(label: '情報', value: b.info!),
            if (b.cardId == null && b.status == null && b.info == null)
              const Text('B-CAS 情報を取得できませんでした'),
          ],
        ),
        onRetry: () => ref.invalidate(bcasInfoProvider(reg)),
      ),
    );
  }
}
