/// Live viewing screen (plan 39): the LiveTuner bands and their
/// channels, each with the programme currently on air, and a
/// detail view that starts viewing through the PlaybackEngine
/// boundary — the same DTCP-IP path as recorded playback, with
/// the plan-33 quality choice. The official torne name of the
/// feature, TV視聴, is the screen's title.
///
/// Plan 95: the bands sit under tabs (地デジ / BS / CS, the
/// guide's wording), one band's channels on screen at a time in
/// large rows, instead of one long list with band headings;
/// the guide's subchannel switch applies to the list as well.
///
/// The programme information is the snapshot the DIDL items
/// carried when the list was fetched; the refresh action
/// re-fetches it (a programme boundary does not update an
/// already listed item).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/cs_epg_providers.dart';
import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'epg_reserved.dart';
import 'epg_subchannel_visibility.dart';
import 'epg_title_badges.dart';
import 'format.dart';
import 'generic_live_screen.dart';
import 'live_channel_common.dart';
import 'live_diagnostics.dart';
import 'pixela_live_screen.dart';
import 'playback_launcher.dart';
import 'player_mini_guide.dart';
import 'player_screen.dart';
import 'schedules_screen.dart' show twoPaneBreakpoint;
import 'tv_focus.dart';
import 'widgets.dart';

class LiveScreen extends ConsumerStatefulWidget {
  const LiveScreen({super.key});

  @override
  ConsumerState<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends ConsumerState<LiveScreen> {
  String? _selectedId;

  /// Container id of the band whose tab is selected; null
  /// means the first band with channels.
  String? _selectedBandId;

  @override
  Widget build(BuildContext context) {
    // The tab operates on the one selected device (design
    // section 8.4): a selected PIXELA tuner gets the PIXELA
    // channel list in this same frame.
    final device = ref.watch(selectedDeviceProvider);
    if (device is SelectedPixelaDevice) {
      final pixela = device.registration;
      return Scaffold(
        appBar: AppBar(
          title: const Text('TV視聴'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () =>
                  ref.invalidate(pixelaLiveChannelsProvider(pixela)),
            ),
          ],
        ),
        body: PixelaLiveBody(registration: pixela),
      );
    }
    // A selected generic DTCP-IP device gets its channel
    // list in this same frame (docs/generic-dtcp-live-design.md
    // section 6).
    if (device is SelectedGenericDtcpDevice) {
      final generic = device.registration;
      return Scaffold(
        appBar: AppBar(
          title: const Text('TV視聴'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () =>
                  ref.invalidate(genericLiveChannelsProvider(generic)),
            ),
          ],
        ),
        body: GenericLiveBody(registration: generic),
      );
    }
    final reg = switch (device) {
      SelectedNasneDevice(:final registration) => registration,
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('TV視聴'),
        actions: [
          if (reg != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () => ref.invalidate(liveChannelsProvider(reg)),
            ),
        ],
      ),
      body: reg == null
          ? NoDeviceView(
              onRegister: () =>
                  ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
            )
          : _LiveList(
              reg: reg,
              selectedId: _selectedId,
              selectedBandId: _selectedBandId,
              onSelectBand: (bandId) =>
                  setState(() => _selectedBandId = bandId),
              onSelect: (channel, twoPane) {
                if (twoPane) {
                  setState(() => _selectedId = channel.id);
                } else {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => LiveChannelDetailPage(
                        reg: reg,
                        channelId: channel.id,
                      ),
                    ),
                  );
                }
              },
            ),
    );
  }
}

class _LiveList extends ConsumerWidget {
  const _LiveList({
    required this.reg,
    required this.selectedId,
    required this.selectedBandId,
    required this.onSelectBand,
    required this.onSelect,
  });

  final RegisteredNasne reg;
  final String? selectedId;
  final String? selectedBandId;
  final ValueChanged<String> onSelectBand;
  final void Function(LiveChannel channel, bool twoPane) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bands = ref.watch(liveChannelsProvider(reg));
    final showSubchannels = ref.watch(showSubchannelsProvider);
    return asyncSection(bands, (list) {
      // The guide's subchannel switch applies to this list
      // too (plan 95): the same setting, not a new one.
      final visibleBands = liveBandsWithSubchannelSetting(
        list,
        showSubchannels,
      );
      final channels = [for (final band in visibleBands) ...band.channels];
      if (channels.isEmpty) {
        return EmptyView(
          message: '視聴可能なチャンネルがありません',
          onReload: () => ref.invalidate(liveChannelsProvider(reg)),
        );
      }
      // One tab per band that actually offers a channel; the
      // selected band survives refreshes by container id and
      // falls back to the first tab when it is gone.
      final tabBands = [
        for (final band in visibleBands)
          if (band.channels.isNotEmpty) band,
      ];
      final selectedBand = tabBands.firstWhere(
        (band) => band.containerId == selectedBandId,
        orElse: () => tabBands.first,
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          // One width decides both the layout and the tap
          // behaviour: the width this list actually gets. Reading
          // the MediaQuery window width for the tap instead left
          // a band (window >= breakpoint, list < breakpoint, e.g.
          // a 1024-wide iPad in landscape past the shell's rail)
          // where a tap updated only the selection and opened
          // nothing. See titles_screen.dart for the full note.
          final twoPane = constraints.maxWidth >= twoPaneBreakpoint;
          final listView = ListView(
            children: [
              for (final channel in selectedBand.channels)
                ListTile(
                  selected: channel.id == selectedId,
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
                  onTap: () => onSelect(channel, twoPane),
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
                        onSelectBand(selection.first),
                  ),
                ),
              Expanded(child: listView),
            ],
          );
          if (!twoPane) return content;
          LiveChannel? selected;
          for (final channel in channels) {
            if (channel.id == selectedId) selected = channel;
          }
          return Row(
            children: [
              Expanded(flex: 5, child: content),
              const VerticalDivider(thickness: 1, width: 1),
              Expanded(
                flex: 6,
                child: selected == null
                    ? const Center(child: Text('チャンネルを選択してください'))
                    : LiveChannelDetailView(reg: reg, channel: selected),
              ),
            ],
          );
        },
      );
    }, onRetry: () => ref.invalidate(liveChannelsProvider(reg)));
  }
}

/// The live channel carrying a programme-guide service,
/// matched on the (networkId, transportStreamId, serviceId)
/// triple the DIDL ids and the guide share (plan 95); null
/// when the LiveTuner tree has no such channel.
LiveChannel? liveChannelForService(
  List<LiveBand> bands, {
  required int networkId,
  required int transportStreamId,
  required int serviceId,
}) {
  for (final band in bands) {
    for (final channel in band.channels) {
      if (channel.networkId == networkId &&
          channel.transportStreamId == transportStreamId &&
          channel.serviceId == serviceId) {
        return channel;
      }
    }
  }
  return null;
}

/// From the programme guide to live viewing (plan 95):
/// resolves the guide channel's live channel and opens its
/// detail page, where the 視聴 button starts playback. When
/// the channel cannot be resolved — a band the LiveTuner
/// tree does not carry, or a failed fetch — a snackbar says
/// so instead of navigating nowhere.
Future<void> openLiveChannelForEpg(
  BuildContext context,
  WidgetRef ref, {
  required RegisteredNasne reg,
  required Channel channel,
}) async {
  final List<LiveBand> bands;
  try {
    bands = await ref.read(liveChannelsProvider(reg).future);
  } catch (_) {
    if (context.mounted) showSnack(context, 'チャンネル情報を取得できませんでした');
    return;
  }
  final live = liveChannelForService(
    bands,
    networkId: channel.networkId,
    transportStreamId: channel.transportStreamId,
    serviceId: channel.serviceId,
  );
  if (!context.mounted) return;
  if (live == null) {
    showSnack(context, '視聴可能なチャンネルが見つかりません');
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => LiveChannelDetailPage(reg: reg, channelId: live.id),
    ),
  );
}

/// Detail page for narrow layouts.
class LiveChannelDetailPage extends ConsumerWidget {
  const LiveChannelDetailPage({
    super.key,
    required this.reg,
    required this.channelId,
  });

  final RegisteredNasne reg;
  final String channelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bands = ref.watch(liveChannelsProvider(reg));
    return Scaffold(
      appBar: AppBar(title: const Text('チャンネルの詳細')),
      body: asyncSection(bands, (list) {
        for (final band in list) {
          for (final channel in band.channels) {
            if (channel.id == channelId) {
              return LiveChannelDetailView(reg: reg, channel: channel);
            }
          }
        }
        return const Center(child: Text('チャンネルが見つかりません'));
      }, onRetry: () => ref.invalidate(liveChannelsProvider(reg))),
    );
  }
}

/// The channel detail: the current programme's information and
/// the viewing action, with the plan-33 quality choice when the
/// channel offers a mobile resource. The choice starts from the
/// saved playback quality — the original quality until one is
/// saved — and writes changes back to it.
class LiveChannelDetailView extends ConsumerStatefulWidget {
  const LiveChannelDetailView({
    super.key,
    required this.reg,
    required this.channel,
  });

  final RegisteredNasne reg;
  final LiveChannel channel;

  @override
  ConsumerState<LiveChannelDetailView> createState() =>
      _LiveChannelDetailViewState();
}

class _LiveChannelDetailViewState extends ConsumerState<LiveChannelDetailView> {
  /// Playback quality choice (plan 33, shared with recordings;
  /// explicit DR / 3倍 / モバイル since the KAI fork import).
  /// The visit starts from the saved quality
  /// (playbackQualityProvider) and a change here writes back
  /// to it, so the choice carries to the next viewing. Null
  /// until the viewer touches the choice on this visit — the
  /// saved value, including its asynchronous restore, shows
  /// through meanwhile.
  PlaybackQuality? _qualityChoice;

  /// The quality in effect on this visit: this screen's own
  /// choice once made, the saved quality otherwise.
  PlaybackQuality get _quality =>
      _qualityChoice ?? ref.read(playbackQualityProvider);

  /// A viewing start is in flight (plan 35 guard, shared with
  /// recordings): while set, the button is disabled and _watch
  /// is re-entrancy-guarded.
  bool _starting = false;

  RegisteredNasne get reg => widget.reg;
  LiveChannel get channel => widget.channel;

  @override
  Widget build(BuildContext context) {
    final ch = channel;
    // The quality choice in effect: this visit's own choice
    // once made, the saved quality otherwise. Watching the
    // saved quality rebuilds this view when its asynchronous
    // restore lands.
    final PlaybackQuality preferredQuality =
        _qualityChoice ?? ref.watch(playbackQualityProvider);
    // Only the qualities this channel actually offers are
    // presented; the saved preference resolves onto one of
    // them (core/playback_quality.dart).
    final availableQualities = ch.res.availableQualities;
    final effectiveQuality = ch.res.effectiveQuality(preferredQuality);
    final start = ch.programStart;
    final end = ch.programEnd;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // TV: the heading and the closing note are display-only;
        // both hold focus (TvFocusAnchor) so D-pad traversal can
        // scroll to both ends of the detail (plan 123).
        TvFocusAnchor(
          child: BroadcastTitleText(
            title: ch.programTitle,
            style: Theme.of(context).textTheme.titleLarge,
            maxLines: null,
          ),
        ),
        // The programme's attribute marks as badges under
        // the heading (epg_title_badges.dart); nothing
        // renders when the title carries none.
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
        if (availableQualities.length > 1) ...[
          Text('再生画質', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<PlaybackQuality>(
            segments: [
              for (final quality in availableQualities)
                ButtonSegment(
                  value: quality,
                  label: Text(ch.res.qualityLabel(quality)),
                ),
            ],
            selected: {effectiveQuality!},
            onSelectionChanged: (selection) {
              setState(() => _qualityChoice = selection.first);
              ref.read(playbackQualityProvider.notifier).set(selection.first);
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
    final engine = ref.read(deviceServicesProvider(reg)).playback;
    if (!engine.isSupported) {
      await showPlaybackUnsupportedDialog(context, subject: 'TV視聴');
      return;
    }
    if (channel.res.isEmpty) {
      showSnack(context, '視聴可能なコンテンツがありません');
      return;
    }
    final res =
        channel.res.resForPreferredQuality(_quality) ?? channel.res.first;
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
            miniGuideReg: reg,
            loadMiniGuide: (onPartial) => _loadMiniGuideEntries(ref, onPartial),
            // The freeze recovery's restart route (plan
            // 175): the same start this viewing ran.
            liveRestart: () => engine.startLivePlayback(channel, res),
            jikkyoLive: _jikkyoSourceFor(channel),
          );
        },
        unsupportedSubject: 'TV視聴',
        startFailureMessage: '視聴を開始できませんでした',
        // A failed live start is diagnosed automatically
        // (live_diagnostics.dart, adopted from nullpon19's
        // fork): reachability, B-CAS, tuner contention,
        // then the channel's antenna level.
        onStartFailed: () =>
            showLiveStartDiagnosis(context, ref, reg: reg, channel: channel),
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// Builds the mini guide's entries for the player
  /// (player_mini_guide.dart): the three band guides with
  /// the subchannel setting applied, as the guide screen
  /// shows them, and the reservation index the schedules
  /// share.
  ///
  /// Loading is parallel and progressive: each band is
  /// reported through [onPartial] as soon as it lands, a
  /// band already held by its provider is used as-is, and
  /// every band (and the schedules) is bounded by
  /// [_miniGuideTimeout]. The previous shape awaited the
  /// three full eight-day guides and then the schedules
  /// strictly in series with no bound, so one slow or
  /// empty satellite band kept the strip spinning for
  /// minutes even though the terrestrial guide was ready.
  static const _miniGuideTimeout = Duration(seconds: 10);

  Future<List<MiniGuideEntry>> _loadMiniGuideEntries(
    WidgetRef ref,
    void Function(List<MiniGuideEntry> entries) onPartial,
  ) async {
    final diag = ref.read(diagLogProvider);
    final stopwatch = Stopwatch()..start();
    diag(DiagCategory.miniGuide, 'mini guide load start');
    final showSubchannels = ref.read(showSubchannelsProvider);
    final providers = [
      ('terrestrial', epgGuideProvider),
      ('bs', bsEpgGuideProvider),
      ('cs', csEpgGuideProvider),
    ];
    final guides = List<EpgGuide?>.filled(providers.length, null);
    var schedules = const <RecordSchedule>[];

    List<MiniGuideEntry> build() => buildMiniGuideEntries(
      guides: [
        for (final guide in guides)
          if (guide != null) guideWithSubchannelSetting(guide, showSubchannels),
      ],
      now: DateTime.now(),
      reservedIndex: EpgReservedIndex.fromSchedules(schedules),
    );

    Future<void> loadBand(int index) async {
      final (name, provider) = providers[index];
      final bandWatch = Stopwatch()..start();
      try {
        final held = ref.read(provider(reg));
        final cached = held.hasValue;
        final guide = cached
            ? held.value!
            : await ref.read(provider(reg).future).timeout(_miniGuideTimeout);
        guides[index] = guide;
        final entries = build();
        diag(
          DiagCategory.miniGuide,
          'mini guide band=$name cache=$cached '
          'services=${guide.services.length} '
          'events=${guide.services.fold<int>(0, (sum, s) => sum + s.events.length)} '
          'entries=${entries.length} '
          'elapsed=${bandWatch.elapsedMilliseconds}ms',
        );
        onPartial(entries);
      } catch (e) {
        diag(
          DiagCategory.miniGuide,
          'mini guide band=$name error=$e '
          'elapsed=${bandWatch.elapsedMilliseconds}ms',
        );
      }
    }

    Future<void> loadSchedules() async {
      final scheduleWatch = Stopwatch()..start();
      try {
        schedules = await ref
            .read(schedulesProvider(reg).future)
            .timeout(_miniGuideTimeout);
        diag(
          DiagCategory.miniGuide,
          'mini guide schedules=${schedules.length} '
          'elapsed=${scheduleWatch.elapsedMilliseconds}ms',
        );
        if (guides.any((guide) => guide != null)) onPartial(build());
      } catch (e) {
        diag(
          DiagCategory.miniGuide,
          'mini guide schedules error=$e '
          'elapsed=${scheduleWatch.elapsedMilliseconds}ms',
        );
      }
    }

    await Future.wait([
      for (var i = 0; i < providers.length; i++) loadBand(i),
      loadSchedules(),
    ]);
    final entries = build();
    diag(
      DiagCategory.miniGuide,
      'mini guide load done entries=${entries.length} '
      'elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return entries;
  }

  /// The zap targets for viewing [channel] (channel
  /// movement inside the player, owner request
  /// 2026-11-23): the playable channels of the same band,
  /// in the order the live list shows them — the
  /// subchannel setting applied, as the list applies it —
  /// each with the start this view's own viewing runs, at
  /// this visit's quality, and the index of [channel]
  /// among them. Null when the channel list is not at hand
  /// (its fetch has not landed) or the band offers no
  /// second playable channel: the player then keeps its
  /// plain title and offers no movement.
  ({List<PlayerZapTarget> targets, int index})? _zapTargetsFor(
    PlaybackEngine engine,
  ) {
    final bands = ref.read(liveChannelsProvider(reg)).value;
    if (bands == null) return null;
    final visible = liveBandsWithSubchannelSetting(
      bands,
      ref.read(showSubchannelsProvider),
    );
    for (final band in visible) {
      if (!band.channels.any((c) => c.id == channel.id)) continue;
      final quality = _quality;
      // Station logos for the switching header, from the
      // band's logo map when it has already loaded; the
      // header simply omits the logo otherwise.
      final logos = switch (liveBandKind(band)) {
        LiveBandKind.bs => ref.read(bsChannelLogosProvider(reg)).value,
        LiveBandKind.cs => ref.read(csChannelLogosProvider(reg)).value,
        _ => ref.read(channelLogosProvider(reg)).value,
      };
      final targets = <PlayerZapTarget>[];
      var index = -1;
      for (final c in band.channels) {
        if (c.res.isEmpty) continue;
        if (c.id == channel.id) index = targets.length;
        final res = c.res.resForPreferredQuality(quality) ?? c.res.first;
        targets.add(
          PlayerZapTarget(
            name: c.channelName ?? c.programTitle,
            start: () => engine.startLivePlayback(c, res),
            serviceKey: zapServiceKey(
              c.networkId,
              c.transportStreamId,
              c.serviceId,
            ),
            jikkyoSource: _jikkyoSourceFor(c),
            logoBytes: c.serviceId == null ? null : logos?[c.serviceId],
          ),
        );
      }
      if (targets.length < 2 || index < 0) return null;
      return (targets: targets, index: index);
    }
    return null;
  }

  /// The Jikkyo channel source for a live channel
  /// (plan 176): what the comment overlay's channel mapping
  /// reads — the band, the (network, service) identity and
  /// the station name the DIDL listing carries, plus the
  /// programme on air for the mismatch check. The DIDL
  /// channel number is not the remote-control key number
  /// (see LiveChannel.channelNr), so it is not offered to
  /// the mapper's remote-key fallback.
  JikkyoChannelSource _jikkyoSourceFor(LiveChannel c) => JikkyoChannelSource(
    bandId: c.bandId,
    networkId: c.networkId,
    serviceId: c.serviceId,
    channelName: c.channelName,
    programTitle: c.programTitle,
  );
}
