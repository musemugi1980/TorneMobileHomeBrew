/// PIXELA live viewing (docs/pixela-support-design.md
/// sections 5 / 8.4): the channel list of one registered
/// tuner in the same frame as the nasne TV tab — band tabs,
/// list → channel detail → viewing, and zapping inside the
/// player. The mini guide and the jikkyo overlay ride on the
/// nasne programme guide, so they are not offered here.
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

/// The standalone live screen (the device detail's ライブ視聴
/// entry); the TV tab embeds [PixelaLiveBody] directly.
class PixelaLiveScreen extends ConsumerWidget {
  const PixelaLiveScreen({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ライブ視聴'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '更新',
            onPressed: () =>
                ref.invalidate(pixelaLiveChannelsProvider(registration)),
          ),
        ],
      ),
      body: PixelaLiveBody(registration: registration),
    );
  }
}

/// The channel list body, shared by the TV tab (design
/// section 8.4) and the standalone screen: band tabs, the
/// two-pane split on wide layouts, and the detail navigation,
/// mirroring the nasne live list.
class PixelaLiveBody extends ConsumerStatefulWidget {
  const PixelaLiveBody({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  ConsumerState<PixelaLiveBody> createState() => _PixelaLiveBodyState();
}

class _PixelaLiveBodyState extends ConsumerState<PixelaLiveBody> {
  String? _selectedId;
  String? _selectedBandId;

  RegisteredPixela get reg => widget.registration;

  @override
  Widget build(BuildContext context) {
    final bands = ref.watch(pixelaLiveChannelsProvider(reg));
    return asyncSection(bands, (list) {
      final channels = [for (final band in list) ...band.channels];
      if (channels.isEmpty) {
        return EmptyView(
          message: '視聴可能なチャンネルがありません',
          onReload: () => ref.invalidate(pixelaLiveChannelsProvider(reg)),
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
                          builder: (_) => PixelaLiveChannelDetailPage(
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
                    : PixelaLiveChannelDetailView(
                        registration: reg,
                        channel: selected,
                      ),
              ),
            ],
          );
        },
      );
    }, onRetry: () => ref.invalidate(pixelaLiveChannelsProvider(reg)));
  }
}

/// Detail page for narrow layouts.
class PixelaLiveChannelDetailPage extends ConsumerWidget {
  const PixelaLiveChannelDetailPage({
    super.key,
    required this.registration,
    required this.channelId,
  });

  final RegisteredPixela registration;
  final String channelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bands = ref.watch(pixelaLiveChannelsProvider(registration));
    return Scaffold(
      appBar: AppBar(title: const Text('チャンネルの詳細')),
      body: asyncSection(bands, (list) {
        for (final band in list) {
          for (final channel in band.channels) {
            if (channel.id == channelId) {
              return PixelaLiveChannelDetailView(
                registration: registration,
                channel: channel,
              );
            }
          }
        }
        return const Center(child: Text('チャンネルが見つかりません'));
      }, onRetry: () => ref.invalidate(pixelaLiveChannelsProvider(registration))),
    );
  }
}

/// The channel detail: the current programme's information
/// and the viewing action, mirroring the nasne detail minus
/// the quality choice (the tuner's transcode setting governs
/// the PIXELA stream, design section 4).
class PixelaLiveChannelDetailView extends ConsumerStatefulWidget {
  const PixelaLiveChannelDetailView({
    super.key,
    required this.registration,
    required this.channel,
  });

  final RegisteredPixela registration;
  final LiveChannel channel;

  @override
  ConsumerState<PixelaLiveChannelDetailView> createState() =>
      _PixelaLiveChannelDetailViewState();
}

class _PixelaLiveChannelDetailViewState
    extends ConsumerState<PixelaLiveChannelDetailView> {
  bool _starting = false;

  RegisteredPixela get reg => widget.registration;
  LiveChannel get channel => widget.channel;

  @override
  Widget build(BuildContext context) {
    final ch = channel;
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
        if (ch.longDescription != null && ch.longDescription!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('詳細', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(ch.longDescription!),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _starting ? null : () => _watch(context, ref),
          icon: const Icon(Icons.play_arrow),
          label: const Text('視聴'),
        ),
        const SizedBox(height: 8),
        const TvFocusAnchor(
          child: Text('視聴には PIXELA 資格情報が必要です (設定画面からインポートできます)。'),
        ),
      ],
    );
  }

  Future<void> _watch(BuildContext context, WidgetRef ref) async {
    if (_starting) return;
    final engine = ref.read(pixelaPlaybackEngineProvider(reg));
    if (channel.res.isEmpty) {
      showSnack(context, '視聴可能なコンテンツがありません');
      return;
    }
    final res = channel.res.first;
    setState(() => _starting = true);
    try {
      await startPlaybackAndShowPlayer(
        context: context,
        ref: ref,
        start: () => engine.startLivePlayback(channel, res),
        buildPlayer: (session) {
          final zap = _zapTargetsFor(engine);
          return PlayerScreen(
            title: channel.channelName ?? channel.programTitle,
            session: session,
            live: true,
            zapTargets: zap?.targets,
            zapIndex: zap?.index ?? 0,
            // The freeze recovery's restart route: the same
            // start this viewing ran.
            liveRestart: () => engine.startLivePlayback(channel, res),
          );
        },
        unsupportedSubject: 'TV視聴',
        startFailureMessage: '視聴を開始できませんでした',
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// The zap targets for viewing [channel]: the playable
  /// channels of the same band, in the order the live list
  /// shows them, each with the start this view's own viewing
  /// runs. Null when the channel list is not at hand or the
  /// band offers no second playable channel.
  ({List<PlayerZapTarget> targets, int index})? _zapTargetsFor(
    PixelaPlaybackEngine engine,
  ) {
    final bands = ref.read(pixelaLiveChannelsProvider(reg)).value;
    if (bands == null) return null;
    for (final band in bands) {
      if (!band.channels.any((c) => c.id == channel.id)) continue;
      final targets = <PlayerZapTarget>[];
      var index = -1;
      for (final c in band.channels) {
        if (c.res.isEmpty) continue;
        if (c.id == channel.id) index = targets.length;
        final res = c.res.first;
        targets.add(
          PlayerZapTarget(
            name: c.channelName ?? c.programTitle,
            start: () => engine.startLivePlayback(c, res),
          ),
        );
      }
      if (targets.length < 2 || index < 0) return null;
      return (targets: targets, index: index);
    }
    return null;
  }
}
