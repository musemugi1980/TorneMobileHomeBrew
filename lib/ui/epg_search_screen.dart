/// Programme search screen (plan 86, plan 85 item 8):
/// keyword and genre search over the EPG dataset the guide
/// providers already hold. Each hit leads to the same event
/// detail dialog — and from there the same reservation
/// form — as a tap on the guide grid (see
/// [showEpgEventDetail]).
///
/// All bands are searched together: the viewer thinks in
/// programmes, not in broadcasting types, and the
/// terrestrial / BS / CS split is a guide-grid concern. A band
/// whose guide is still loading or failed to load simply
/// contributes nothing yet; the other band's hits are
/// shown. The search runs over the full dataset, including
/// subchannels the guide grid may be set to hide — finding
/// a programme is the point of searching for it. Programmes
/// that have already ended are excluded, while programmes
/// currently on air remain in the results.
///
/// Plan 98: the search runs over an [EpgSearchIndex] built
/// once per dataset (see epg_search.dart), and keystrokes
/// are debounced — a burst of typing applies one search
/// when it settles, not a full rescan per character.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/cs_epg_providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'epg_reserved.dart';
import 'epg_screen.dart';
import 'epg_title_badges.dart';
import 'epg_search.dart';
import 'format.dart';
import 'live_screen.dart';
import 'tv_focus.dart';
import 'widgets.dart';

class EpgSearchScreen extends ConsumerStatefulWidget {
  const EpgSearchScreen({super.key, required this.reg});

  final RegisteredNasne reg;

  @override
  ConsumerState<EpgSearchScreen> createState() => _EpgSearchScreenState();
}

class _EpgSearchScreenState extends ConsumerState<EpgSearchScreen> {
  final _queryController = TextEditingController();
  String _query = '';

  /// The query the results actually reflect (plan 98):
  /// keystrokes land here only once typing settles for
  /// [queryDebounce], so a burst of input runs one search.
  String _appliedQuery = '';
  Timer? _debounce;
  int? _genreLevel1;

  /// The search index over the current dataset, rebuilt
  /// only when a band's guide object is replaced (a reload),
  /// never per keystroke or per rebuild.
  EpgSearchIndex? _index;
  EpgGuide? _indexedTerrestrial;
  EpgGuide? _indexedBs;
  EpgGuide? _indexedCs;

  /// How long typing may pause before its search runs.
  static const Duration queryDebounce = Duration(milliseconds: 200);

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    setState(() => _query = value);
    _debounce?.cancel();
    _debounce = Timer(queryDebounce, () {
      if (mounted) setState(() => _appliedQuery = value);
    });
  }

  void _clearQuery() {
    _debounce?.cancel();
    _queryController.clear();
    setState(() {
      _query = '';
      _appliedQuery = '';
    });
  }

  EpgSearchIndex _indexFor(EpgGuide? terrestrial, EpgGuide? bs, EpgGuide? cs) {
    if (_index == null ||
        !identical(terrestrial, _indexedTerrestrial) ||
        !identical(bs, _indexedBs) ||
        !identical(cs, _indexedCs)) {
      _index = EpgSearchIndex.fromGuides([?terrestrial, ?bs, ?cs]);
      _indexedTerrestrial = terrestrial;
      _indexedBs = bs;
      _indexedCs = cs;
    }
    return _index!;
  }

  @override
  Widget build(BuildContext context) {
    final terrestrial = ref.watch(epgGuideProvider(widget.reg)).value;
    final bs = ref.watch(bsEpgGuideProvider(widget.reg)).value;
    final cs = ref.watch(csEpgGuideProvider(widget.reg)).value;
    final guides = <EpgGuide>[?terrestrial, ?bs, ?cs];
    final index = _indexFor(terrestrial, bs, cs);
    final genreValues = index.genreValues;
    // A genre picked before the data (re)loaded may not
    // exist in the current dataset; fall back to "all"
    // rather than filtering everything away behind the
    // viewer's back.
    final genre = genreValues.contains(_genreLevel1) ? _genreLevel1 : null;
    final searched = _appliedQuery.trim().isNotEmpty || genre != null;
    final hits = searched
        ? index.search(
            now: DateTime.now(),
            query: _appliedQuery,
            genreLevel1: genre,
          )
        : const <EpgSearchHit>[];

    return Scaffold(
      appBar: AppBar(title: const Text('番組検索')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: AppTextField(
              controller: _queryController,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'キーワード',
                hintText: '番組名・内容・出演者など',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        tooltip: 'クリア',
                        onPressed: _clearQuery,
                      ),
                border: const OutlineInputBorder(),
              ),
              onChanged: _onQueryChanged,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                const Text('ジャンル'),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<int?>(
                    value: genre,
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('すべて'),
                      ),
                      for (final value in genreValues)
                        DropdownMenuItem<int?>(
                          value: value,
                          child: Text(epgSearchGenreLabel(value)),
                        ),
                    ],
                    onChanged: (value) => setState(() => _genreLevel1 = value),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _buildResults(guides, searched, hits)),
        ],
      ),
    );
  }

  Widget _buildResults(
    List<EpgGuide> guides,
    bool searched,
    List<EpgSearchHit> hits,
  ) {
    // Reserved marking (plans 120/124): the same
    // reservation list the guide grid frames in red, so a
    // hit that is already reserved offers deleting the
    // reservation from its detail, exactly like the grid.
    final reservedIndex = EpgReservedIndex.fromSchedules(
      ref.watch(schedulesProvider(widget.reg)).value ??
          const <RecordSchedule>[],
    );
    if (guides.isEmpty) return const LoadingView();
    if (!searched) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'キーワードを入力するか、ジャンルを選ぶと、'
            '番組表から番組を探せます。',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (hits.isEmpty) {
      return const Center(child: Text('見つかりませんでした。'));
    }
    return ListView.builder(
      itemCount: hits.length,
      itemBuilder: (context, index) {
        final hit = hits[index];
        final event = hit.event;
        return ListTile(
          title: BroadcastTitleRow(title: event.title ?? '番組情報なし'),
          subtitle: Text(
            '${hit.channelName}\n'
            '${formatDateTimeWithWeekdayJst(event.start)} 〜 '
            '${formatTimeJst(event.end)}',
          ),
          isThreeLine: true,
          onTap: () => showEpgEventDetail(
            context,
            reg: widget.reg,
            channel: hit.channel,
            channelName: hit.channelName,
            event: event,
            reservedSchedule: reservedIndex.scheduleFor(hit.channel, event),
            onDeleteReserved: (schedule) =>
                deleteScheduleAndInvalidate(ref, widget.reg, schedule),
            onWatch: () => openLiveChannelForEpg(
              context,
              ref,
              reg: widget.reg,
              channel: hit.channel,
            ),
          ),
        );
      },
    );
  }
}
