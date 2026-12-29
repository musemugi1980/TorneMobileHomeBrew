/// Generic DTCP-IP live viewing
/// (docs/generic-dtcp-live-design.md section 6): the channel
/// list of one registered device in the same frame as the
/// other kinds — band tabs, list → channel detail → viewing.
/// Playback is the shared DTCP engine (the same AKE path as
/// the nasne's), so the detail carries the quality choice;
/// the zap, mini guide and jikkyo extras ride on per-kind
/// catalogues and are not offered here.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'epg_title_badges.dart';
import 'format.dart';
import 'live_channel_common.dart';
import 'playback_launcher.dart';
import 'player_screen.dart';
import 'schedules_screen.dart' show twoPaneBreakpoint;
import 'tv_focus.dart';
import 'widgets.dart';

/// The channel list body the TV tab embeds for a generic
/// DTCP-IP device: band tabs, the two-pane split on wide
/// layouts, and the detail navigation, mirroring the other
/// kinds' live lists.
class GenericLiveBody extends ConsumerStatefulWidget {
  const GenericLiveBody({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  ConsumerState<GenericLiveBody> createState() => _GenericLiveBodyState();
}

class _GenericLiveBodyState extends ConsumerState<GenericLiveBody> {
  String? _selectedId;
  String? _selectedBandId;

  RegisteredGenericDtcp get reg => widget.registration;

  @override
  Widget build(BuildContext context) {
    final bands = ref.watch(genericLiveChannelsProvider(reg));
    return asyncSection(bands, (list) {
      final channels = [for (final band in list) ...band.channels];
      if (channels.isEmpty) {
        return EmptyView(
          message: '視聴可能なチャンネルがありません',
          onReload: () => ref.invalidate(genericLiveChannelsProvider(reg)),
        );
      }
      final tabBands = [
        for (final band in list)
          if (band.channels.isNotEmpty) band,
      ];
      final selectedBand = tabBands.firstWhere(
        (band) => band.containerId == _selectedBandId,
        orElse: () => tabBands.first,
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
          final listView = ListView(
            children: [
              for (final channel in selectedBand.channels)
                ListTile(
                  selected: channel.id == _selectedId,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  leading: const Icon(Icons.live_tv_outlined),
                  title: Text(channel.channelName ?? channel.programTitle),
                  subtitle: Text(
                    liveChannelSubtitle(channel),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    if (twoPane) {
                      setState(() => _selectedId = channel.id);
                    } else {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => GenericLiveChannelDetailPage(
                            registration: reg,
                            channelId: channel.id,
                          ),
                        ),
                      );
                    }
                  },
                ),
            ],
          );
          final content = Column(
            children: [
              if (tabBands.length > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: SegmentedButton<String>(
                    segments: [
                      for (final band in tabBands)
                        ButtonSegment<String>(
                          value: band.containerId,
                          label: Text(liveBandTabLabel(band)),
                        ),
                    ],
                    selected: {selectedBand.containerId},
                    onSelectionChanged: (selection) =>
                        setState(() => _selectedBandId = selection.first),
                  ),
                ),
              Expanded(child: listView),
            ],
          );
          if (!twoPane) return content;
          LiveChannel? selected;
          for (final channel in channels) {
            if (channel.id == _selectedId) selected = channel;
          }
          return Row(
            children: [
              Expanded(flex: 5, child: content),
              const VerticalDivider(thickness: 1, width: 1),
              Expanded(
                flex: 6,
                child: selected == null
                    ? const Center(child: Text('チャンネルを選択してください'))
                    : GenericLiveChannelDetailView(
                        registration: reg,
                        channel: selected,
                      ),
              ),
            ],
          );
        },
      );
    }, onRetry: () => ref.invalidate(genericLiveChannelsProvider(reg)));
  }
}

/// Detail page for narrow layouts.
class GenericLiveChannelDetailPage extends ConsumerWidget {
  const GenericLiveChannelDetailPage({
    super.key,
    required this.registration,
    required this.channelId,
  });

  final RegisteredGenericDtcp registration;
  final String channelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bands = ref.watch(genericLiveChannelsProvider(registration));
    return Scaffold(
      appBar: AppBar(title: const Text('チャンネルの詳細')),
      body: asyncSection(bands, (list) {
        for (final band in list) {
          for (final channel in band.channels) {
            if (channel.id == channelId) {
              return GenericLiveChannelDetailView(
                registration: registration,
                channel: channel,
              );
            }
          }
        }
        return const Center(child: Text('チャンネルが見つかりません'));
      }, onRetry: () => ref.invalidate(genericLiveChannelsProvider(registration))),
    );
  }
}

/// The channel detail: the current programme's information,
/// the quality choice and the viewing action, mirroring the
/// nasne detail (the playback engine is the same). Devices
/// that advertise no programme times (the XA401) simply omit
/// the time row.
class GenericLiveChannelDetailView extends ConsumerStatefulWidget {
  const GenericLiveChannelDetailView({
    super.key,
    required this.registration,
    required this.channel,
  });

  final RegisteredGenericDtcp registration;
  final LiveChannel channel;

  @override
  ConsumerState<GenericLiveChannelDetailView> createState() =>
      _GenericLiveChannelDetailViewState();
}

class _GenericLiveChannelDetailViewState
    extends ConsumerState<GenericLiveChannelDetailView> {
  /// Playback quality choice, shared with the nasne live
  /// detail: the visit starts from the saved quality and a
  /// change writes back to it. Null until the viewer touches
  /// the choice on this visit.
  bool? _useMobileChoice;

  /// The shared quality choice is explicit (DR / 3倍 /
  /// モバイル) since the upstream import; this screen offers
  /// only the original and the mobile stream, so anything
  /// other than モバイル counts as the original here.
  bool get _useMobile =>
      _useMobileChoice ??
      (ref.read(playbackQualityProvider) == PlaybackQuality.mobile);

  /// A viewing start is in flight: while set, the button is
  /// disabled and _watch is re-entrancy-guarded.
  bool _starting = false;

  LiveChannel get channel => widget.channel;

  @override
  Widget build(BuildContext context) {
    final ch = channel;
    final bool useMobile =
        _useMobileChoice ??
        (ref.watch(playbackQualityProvider) == PlaybackQuality.mobile);
    final originalRes = ch.originalRes;
    final mobileRes = ch.mobileRes;
    final originalLabel = originalRes?.quality == null
        ? '元画質'
        : '元画質 (${resQualityLabel(originalRes!.quality)})';
    final start = ch.programStart;
    final end = ch.programEnd;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TvFocusAnchor(
          child: BroadcastTitleText(
            title: ch.programTitle,
            style: Theme.of(context).textTheme.titleLarge,
            maxLines: null,
          ),
        ),
        if (parseBroadcastTitleBadges(ch.programTitle)
            .attributeMarks
            .isNotEmpty) ...[
          const SizedBox(height: 6),
          BroadcastMarkBadgesRow(title: ch.programTitle),
        ],
        const SizedBox(height: 12),
        if (ch.channelName != null)
          FieldRow(label: 'チャンネル', value: ch.channelName!),
        if (start != null && end != null)
          FieldRow(
            label: '放送時間',
            value:
                '${formatDateTimeWithWeekdayJst(start)}–${formatTimeJst(end)}',
          ),
        if (ch.genre != null) FieldRow(label: 'ジャンル', value: ch.genre!),
        if (ch.description != null && ch.description!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('概要', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(ch.description!),
        ],
        const SizedBox(height: 24),
        if (mobileRes != null) ...[
          Text('再生画質', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(originalLabel)),
              const ButtonSegment(value: true, label: Text('モバイル')),
            ],
            selected: {useMobile},
            onSelectionChanged: (selection) {
              setState(() => _useMobileChoice = selection.first);
              ref
                  .read(playbackQualityProvider.notifier)
                  .set(
                    selection.first
                        ? PlaybackQuality.mobile
                        : PlaybackQuality.dr,
                  );
            },
          ),
          const SizedBox(height: 16),
        ],
        FilledButton.icon(
          onPressed: _starting ? null : () => _watch(context, ref),
          icon: const Icon(Icons.play_arrow),
          label: const Text('視聴'),
        ),
        const SizedBox(height: 8),
        const TvFocusAnchor(
          child: Text('視聴には DTCP-IP の資格情報が必要です (設定画面からインポートできます)。'),
        ),
      ],
    );
  }

  Future<void> _watch(BuildContext context, WidgetRef ref) async {
    if (_starting) return;
    final engine = ref.read(playbackEngineProvider);
    if (!engine.isSupported) {
      await showPlaybackUnsupportedDialog(context, subject: 'TV視聴');
      return;
    }
    if (channel.res.isEmpty) {
      showSnack(context, '視聴可能なコンテンツがありません');
      return;
    }
    final res =
        (_useMobile ? channel.mobileRes : channel.originalRes) ??
        channel.res.first;
    setState(() => _starting = true);
    try {
      await startPlaybackAndShowPlayer(
        context: context,
        ref: ref,
        unsupportedSubject: 'TV視聴',
        start: () => engine.startLivePlayback(channel, res),
        buildPlayer: (session) => PlayerScreen(
          title: channel.channelName ?? channel.programTitle,
          session: session,
          live: true,
          // The freeze recovery's restart route: the same
          // start this viewing ran.
          liveRestart: () => engine.startLivePlayback(channel, res),
        ),
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }
}
