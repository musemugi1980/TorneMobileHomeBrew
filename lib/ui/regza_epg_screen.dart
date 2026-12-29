/// The REGZA programme guide (docs/regza-reservation-
/// design.md, EPG phase): the 番組表 tab's body when a TOSHIBA
/// generic DTCP-IP device is selected. Programmes come from
/// the unit's ネットdeナビ /epg/ API in 4-hour windows.
///
/// The presentation mirrors the nasne guide's grid (the
/// owner asked for the same design): channel columns, an
/// hour ruler, genre-tinted tiles sized by duration at the
/// same base geometry (epg_zoom.dart: 2.4 px per minute,
/// 172 px columns), reserved programmes framed in red. The
/// nasne grid widget itself is built around an 8-day guide
/// with logos and nasne reservations, so this is a separate
/// implementation of the same design at window scale; pinch
/// zoom and the day tabs are not carried over (windows move
/// with the app-bar ‹ › controls instead).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/state.dart';
import '../core/core.dart';
import 'epg_continuous_policy.dart';
import 'epg_genre.dart';
import 'epg_zoom.dart';
import 'format.dart';
import 'regza_navi_credential_screen.dart';
import 'widgets.dart';

class RegzaEpgScreen extends ConsumerStatefulWidget {
  const RegzaEpgScreen({super.key, required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  ConsumerState<RegzaEpgScreen> createState() => _RegzaEpgScreenState();
}

class _RegzaEpgScreenState extends ConsumerState<RegzaEpgScreen> {
  /// The requested window start; null is the unit's current
  /// window. Shifting replaces it with the loaded guide's
  /// start ± its duration, so the windows tile exactly.
  DateTime? _windowStart;

  void _shift(RegzaEpgGuide? guide, int direction) {
    final base = guide?.startTime ?? _windowStart;
    if (base == null) return;
    final duration = guide?.durationMinutes ?? 240;
    setState(() {
      _windowStart =
          base.add(Duration(minutes: duration * direction)).toUtc();
    });
  }

  @override
  Widget build(BuildContext context) {
    final registration = widget.registration;
    final hasCredentials =
        ref.watch(regzaNaviHasCredentialsProvider(registration));
    final ready = hasCredentials.value ?? false;
    final guideAsync = ready
        ? ref.watch(regzaEpgGuideProvider((registration, _windowStart)))
        : null;
    final guide = guideAsync?.value;
    return Scaffold(
      appBar: AppBar(
        title: const Text('番組表'),
        actions: [
          if (ready) ...[
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: '前の時間帯',
              onPressed: guide == null ? null : () => _shift(guide, -1),
            ),
            TextButton(
              onPressed: () => setState(() => _windowStart = null),
              child: const Text('現在'),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: '次の時間帯',
              onPressed: guide == null ? null : () => _shift(guide, 1),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () => ref
                  .invalidate(regzaEpgGuideProvider((registration, _windowStart))),
            ),
          ],
        ],
      ),
      body: asyncSection(hasCredentials, (has) {
        if (!has) {
          return _CredentialsGuidance(registration: registration);
        }
        return asyncSection(guideAsync!, (g) => _GuideGrid(
              registration: registration,
              guide: g,
            ), onRetry: () => ref.invalidate(
                regzaEpgGuideProvider((registration, _windowStart))));
      }, onRetry: () =>
          ref.invalidate(regzaNaviHasCredentialsProvider(registration))),
    );
  }
}

/// Shown while no ネットdeナビ credentials are stored for the
/// device: the guide cannot even be listed without them.
class _CredentialsGuidance extends StatelessWidget {
  const _CredentialsGuidance({required this.registration});

  final RegisteredGenericDtcp registration;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '番組表を使うには、ネットdeナビのユーザー名とパスワードが必要です。',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      RegzaNaviCredentialScreen(registration: registration),
                ),
              ),
              icon: const Icon(Icons.key_outlined),
              label: const Text('資格情報を入力'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The guide grid: a channel header row and an hour ruler
/// framing the tile area, scrolled in sync (headers follow
/// the body's horizontal scroll; the ruler is inside the
/// vertical scroll so it follows by construction).
class _GuideGrid extends StatefulWidget {
  const _GuideGrid({required this.registration, required this.guide});

  final RegisteredGenericDtcp registration;
  final RegzaEpgGuide guide;

  @override
  State<_GuideGrid> createState() => _GuideGridState();
}

class _GuideGridState extends State<_GuideGrid> {
  static const double _rulerWidth = 44;
  static const double _headerHeight = 44;

  final ScrollController _headerH = ScrollController();
  final ScrollController _bodyH = ScrollController();
  final ScrollController _bodyV = ScrollController();
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _headerH.addListener(() => _link(_headerH, _bodyH));
    _bodyH.addListener(() => _link(_bodyH, _headerH));
    // The current window opens scrolled to just before now,
    // like the nasne guide.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final guide = widget.guide;
      final now = DateTime.now();
      if (now.isAfter(guide.startTime) && now.isBefore(guide.endTime)) {
        final target =
            (now.difference(guide.startTime).inMinutes - 30) *
                epgBasePxPerMinute;
        if (target > 0 && _bodyV.hasClients) {
          _bodyV.jumpTo(target.clamp(0, _bodyV.position.maxScrollExtent));
        }
      }
    });
  }

  void _link(ScrollController from, ScrollController to) {
    if (_syncing || !from.hasClients || !to.hasClients) return;
    _syncing = true;
    to.jumpTo(from.offset);
    _syncing = false;
  }

  @override
  void dispose() {
    _headerH.dispose();
    _bodyH.dispose();
    _bodyV.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final guide = widget.guide;
    final metrics = computeEpgZoomMetrics(1);
    final totalMinutes = guide.durationMinutes;
    final totalHeight = totalMinutes * metrics.pxPerMinute;
    final totalWidth = metrics.channelWidth * guide.channels.length;
    final theme = Theme.of(context);
    final now = DateTime.now();
    final nowOffset = (now.isAfter(guide.startTime) &&
            now.isBefore(guide.endTime))
        ? now.difference(guide.startTime).inMinutes * metrics.pxPerMinute
        : null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${formatDateTimeWithWeekdayJst(guide.startTime)} 〜 '
              '${formatTimeJst(guide.endTime)}'
              '（${guide.network}・${guide.channels.length}局）',
              style: theme.textTheme.titleSmall,
            ),
          ),
        ),
        Row(
          children: [
            const SizedBox(width: _rulerWidth, height: _headerHeight),
            Expanded(
              child: SingleChildScrollView(
                controller: _headerH,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: totalWidth,
                  height: _headerHeight,
                  child: Row(
                    children: [
                      for (final cg in guide.channels)
                        Container(
                          width: metrics.channelWidth,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 4),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                  color: theme.colorScheme.outlineVariant),
                              right: BorderSide(
                                  color: theme.colorScheme.outlineVariant),
                            ),
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${cg.channel.number} ${cg.channel.name}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: metrics.headerFontSize,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: _bodyV,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _rulerWidth,
                  height: totalHeight,
                  child: Stack(
                    children: [
                      for (var h = 0; h * 60 < totalMinutes; h++)
                        Positioned(
                          top: h * 60 * metrics.pxPerMinute + 2,
                          left: 0,
                          right: 4,
                          child: Text(
                            '${jstWallClock(guide.startTime.add(Duration(hours: h))).hour.toString().padLeft(2, '0')}:00',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: metrics.timeFontSize,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _bodyH,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: totalWidth,
                      height: totalHeight,
                      child: Stack(
                        children: [
                          for (var h = 0; h * 60 <= totalMinutes; h++)
                            Positioned(
                              top: h * 60 * metrics.pxPerMinute,
                              left: 0,
                              right: 0,
                              child: Divider(
                                height: 1,
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final cg in guide.channels)
                                SizedBox(
                                  width: metrics.channelWidth,
                                  height: totalHeight,
                                  child: Stack(
                                    children: [
                                      for (final program in cg.programs)
                                        _ProgramTile(
                                          registration: widget.registration,
                                          guide: guide,
                                          channelGuide: cg,
                                          program: program,
                                          metrics: metrics,
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          if (nowOffset != null)
                            Positioned(
                              top: nowOffset,
                              left: 0,
                              right: 0,
                              child: Container(
                                height: 2,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One programme tile in the grid, placed by the shared
/// timeline geometry (programmes that span the window edge
/// are clamped, as in the nasne guide).
class _ProgramTile extends StatelessWidget {
  const _ProgramTile({
    required this.registration,
    required this.guide,
    required this.channelGuide,
    required this.program,
    required this.metrics,
  });

  final RegisteredGenericDtcp registration;
  final RegzaEpgGuide guide;
  final RegzaEpgChannelGuide channelGuide;
  final RegzaEpgProgram program;
  final EpgZoomMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final geometry = epgTimelineTileGeometry(
      timelineStart: guide.startTime,
      eventStart: program.start,
      eventEnd: program.end,
      pxPerMinute: metrics.pxPerMinute,
      totalMinutes: guide.durationMinutes,
    );
    final maxTitleLines = ((geometry.heightPx - 18) / metrics.titleLineHeightPx)
        .floor()
        .clamp(0, 6);
    return Positioned(
      top: geometry.topPx,
      left: 0,
      right: 0,
      height: geometry.heightPx,
      child: GestureDetector(
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => _ProgramDetailDialog(
            registration: registration,
            guide: guide,
            channelGuide: channelGuide,
            program: program,
          ),
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(5, 3, 5, 3),
          decoration: BoxDecoration(
            color: epgGenreTileColor(
              genreLevel1: program.genreLevel1,
              surface: theme.colorScheme.surface,
              fallback: theme.colorScheme.surfaceContainerHighest,
            ),
            border: program.isReserved
                ? Border.all(color: theme.colorScheme.error, width: 1.5)
                : Border(
                    right: BorderSide(
                        color: theme.colorScheme.outlineVariant),
                    bottom: BorderSide(
                        color: theme.colorScheme.outlineVariant),
                  ),
          ),
          child: ClipRect(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatTimeJst(program.start),
                  style: TextStyle(
                    fontSize: metrics.timeFontSize,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (maxTitleLines > 0)
                  Text(
                    program.title,
                    maxLines: maxTitleLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: metrics.titleFontSize,
                      height: metrics.titleLineHeightPx / metrics.titleFontSize,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgramDetailDialog extends ConsumerWidget {
  const _ProgramDetailDialog({
    required this.registration,
    required this.guide,
    required this.channelGuide,
    required this.program,
  });

  final RegisteredGenericDtcp registration;
  final RegzaEpgGuide guide;
  final RegzaEpgChannelGuide channelGuide;
  final RegzaEpgProgram program;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(regzaEpgDetailProvider((
      registration,
      program.programId,
      guide.areaCode,
      channelGuide.channel.code,
    )));
    return AlertDialog(
      title: Text(program.title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              FieldRow(
                label: 'チャンネル',
                value:
                    '${channelGuide.channel.number} ${channelGuide.channel.name}',
              ),
              FieldRow(
                label: '放送時間',
                value: '${formatDateTimeWithWeekdayJst(program.start)} 〜 '
                    '${formatTimeJst(program.end)}'
                    '（${program.durationMinutes}分）',
              ),
              if (program.genre != null)
                FieldRow(label: 'ジャンル', value: program.genre!),
              if (program.isReserved)
                const FieldRow(label: '予約', value: '予約済み'),
              const SizedBox(height: 8),
              asyncSection(detailAsync, (detail) {
                final description = detail.description;
                if (description == null || description.isEmpty) {
                  return const Text('番組説明はありません。');
                }
                return Text(description);
              }),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    );
  }
}
