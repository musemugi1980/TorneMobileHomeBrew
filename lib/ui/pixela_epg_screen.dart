/// The PIXELA programme guide (docs/pixela-support-design.md
/// section 9): the 番組表 tab when a PIXELA tuner is the
/// selected device. The tuner's own EPG database, shown as a
/// day grid mirroring the nasne guide's look and operation.
/// An on-air event's detail offers viewing through the live
/// channel detail; an event that has not ended offers
/// reserving (section 10).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../core/core.dart';
import 'epg_genre.dart';
import 'epg_reserved.dart';
import 'epg_reserved_style.dart';
import 'error_messages.dart';
import 'format.dart';
import 'pixela_live_screen.dart';
import 'widgets.dart';

class PixelaEpgScreen extends ConsumerWidget {
  const PixelaEpgScreen({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guide = ref.watch(pixelaEpgGuideProvider(registration));
    final bands = ref.watch(pixelaLiveChannelsProvider(registration));
    final liveChannels = [
      for (final band in bands.value ?? const <LiveBand>[])
        ...band.channels,
    ];
    // The reserved marking (design section 11): when the
    // reservation list cannot be read the guide still
    // shows, just without marks.
    final schedules =
        ref.watch(pixelaSchedulesProvider(registration)).value ??
            const <PixelaRecordSchedule>[];
    final reservedStyle = ref.watch(epgReservedStyleProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('番組表'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '更新',
            onPressed: () =>
                ref.invalidate(pixelaEpgGuideProvider(registration)),
          ),
        ],
      ),
      body: asyncSection(
        guide,
        (g) => _GuideView(
          registration: registration,
          guide: g,
          liveChannels: liveChannels,
          schedules: schedules,
          reservedStyle: reservedStyle,
        ),
        onRetry: () => ref.invalidate(pixelaEpgGuideProvider(registration)),
      ),
    );
  }
}

/// The JST calendar date (as a UTC wall date) of an instant.
DateTime _jstDateOf(DateTime instant) {
  final wall = jstWallClock(instant);
  return DateTime.utc(wall.year, wall.month, wall.day);
}

/// The instant a JST calendar date starts.
DateTime _jstDayStart(DateTime jstDate) =>
    jstDate.subtract(const Duration(hours: 9));

class _GuideView extends StatefulWidget {
  const _GuideView({
    required this.registration,
    required this.guide,
    required this.liveChannels,
    required this.schedules,
    required this.reservedStyle,
  });

  final RegisteredPixela registration;
  final EpgGuide guide;
  final List<LiveChannel> liveChannels;
  final List<PixelaRecordSchedule> schedules;
  final EpgReservedStyle reservedStyle;

  @override
  State<_GuideView> createState() => _GuideViewState();
}

class _GuideViewState extends State<_GuideView> {
  static const _pxPerMinute = 2.0;
  static const _channelWidth = 136.0;
  static const _rulerWidth = 40.0;
  static const _headerHeight = 34.0;

  late final List<DateTime> _days;
  late DateTime _day;
  final _vScroll = ScrollController();
  final _hHeader = ScrollController();
  final _hBody = ScrollController();
  bool _scrolledToNow = false;

  @override
  void initState() {
    super.initState();
    final guide = widget.guide;
    final first = _jstDateOf(guide.from ?? DateTime.now());
    final last = _jstDateOf(
        (guide.to ?? DateTime.now()).subtract(const Duration(minutes: 1)));
    _days = [
      for (var d = first;
          !d.isAfter(last);
          d = d.add(const Duration(days: 1)))
        d,
    ];
    final today = _jstDateOf(DateTime.now());
    _day = _days.contains(today) ? today : _days.first;
    _hBody.addListener(() {
      if (_hHeader.hasClients &&
          _hHeader.offset != _hBody.offset) {
        _hHeader.jumpTo(_hBody.offset);
      }
    });
  }

  @override
  void dispose() {
    _vScroll.dispose();
    _hHeader.dispose();
    _hBody.dispose();
    super.dispose();
  }

  LiveChannel? _liveChannelFor(Channel channel) {
    for (final ch in widget.liveChannels) {
      if (ch.networkId == channel.networkId &&
          ch.transportStreamId == channel.transportStreamId &&
          ch.serviceId == channel.serviceId) {
        return ch;
      }
    }
    return null;
  }

  void _openEvent(EpgServiceGuide service, EpgEvent event) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PixelaEpgEventDetailPage(
        registration: widget.registration,
        channel: service.channel,
        event: event,
        liveChannel: _liveChannelFor(service.channel),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final guide = widget.guide;
    if (guide.eventCount == 0) {
      return const Center(child: Text('番組情報がありません'));
    }
    final theme = Theme.of(context);
    final dayStart = _jstDayStart(_day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final now = DateTime.now();
    final isToday = _jstDateOf(now) == _day;
    final nowMinutes = isToday ? now.difference(dayStart).inMinutes : -1;
    if (isToday && !_scrolledToNow) {
      _scrolledToNow = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_vScroll.hasClients) {
          final target = (nowMinutes - 30) * _pxPerMinute;
          _vScroll.jumpTo(target.clamp(
              0, _vScroll.position.maxScrollExtent));
        }
      });
    }
    final dayHeight = 24 * 60 * _pxPerMinute;
    final totalWidth = _channelWidth * guide.services.length;
    return Column(
      children: [
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            children: [
              for (final d in _days)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                        '${d.month}/${d.day} ${formatWeekdayJst(_jstDayStart(d))}'),
                    selected: d == _day,
                    onSelected: (_) => setState(() {
                      _day = d;
                      _scrolledToNow = false;
                    }),
                  ),
                ),
            ],
          ),
        ),
        Row(
          children: [
            const SizedBox(width: _rulerWidth, height: _headerHeight),
            Expanded(
              child: SingleChildScrollView(
                controller: _hHeader,
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: SizedBox(
                  width: totalWidth,
                  height: _headerHeight,
                  child: Row(
                    children: [
                      for (final service in guide.services)
                        SizedBox(
                          width: _channelWidth,
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 4),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                service.channel.serviceName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium,
                              ),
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
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            controller: _vScroll,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _rulerWidth,
                  height: dayHeight,
                  child: Stack(
                    children: [
                      for (var h = 0; h < 24; h++)
                        Positioned(
                          top: h * 60 * _pxPerMinute + 2,
                          right: 6,
                          child: Text('$h',
                              style: theme.textTheme.labelSmall),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _hBody,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: totalWidth,
                      height: dayHeight,
                      child: Stack(
                        children: [
                          for (var h = 1; h < 24; h++)
                            Positioned(
                              top: h * 60 * _pxPerMinute,
                              left: 0,
                              right: 0,
                              child: Container(
                                height: 1,
                                color: theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.5),
                              ),
                            ),
                          if (isToday)
                            Positioned(
                              top: nowMinutes * _pxPerMinute,
                              left: 0,
                              right: 0,
                              child: Container(
                                height: 2,
                                color: theme.colorScheme.error,
                              ),
                            ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final service in guide.services)
                                SizedBox(
                                  width: _channelWidth,
                                  height: dayHeight,
                                  child: Stack(
                                    children: [
                                      for (final event in service.events)
                                        if (event.start.isBefore(dayEnd) &&
                                            event.end.isAfter(dayStart))
                                          _tile(service, event, dayStart,
                                              now),
                                    ],
                                  ),
                                ),
                            ],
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

  /// Whether a reservation covers [event] on [service]
  /// (design section 11): event reservations match on
  /// the full id set plus the event id; a reservation
  /// without an event id matches on the service and the
  /// start instant.
  bool _isReserved(EpgServiceGuide service, EpgEvent event) {
    final ch = service.channel;
    for (final s in widget.schedules) {
      if (s.matchesEvent(
        networkId: ch.networkId,
        transportStreamId: ch.transportStreamId,
        serviceId: ch.serviceId,
        eventId: event.eventId,
        start: event.start,
      )) {
        return true;
      }
      if (s.eventId == null &&
          s.networkId == ch.networkId &&
          s.transportStreamId == ch.transportStreamId &&
          s.serviceId == ch.serviceId &&
          s.start.isAtSameMomentAs(event.start)) {
        return true;
      }
    }
    return false;
  }

  Widget _tile(EpgServiceGuide service, EpgEvent event,
      DateTime dayStart, DateTime now) {
    final theme = Theme.of(context);
    final startMin =
        event.start.isBefore(dayStart) ? 0 : event.start.difference(dayStart).inMinutes;
    final endMin = event.end.isAfter(dayStart.add(const Duration(days: 1)))
        ? 24 * 60
        : event.end.difference(dayStart).inMinutes;
    final height = (endMin - startMin) * _pxPerMinute;
    final onAir = !now.isBefore(event.start) && now.isBefore(event.end);
    // The reserved marking shares the nasne guide's
    // decoration and the viewer's style choice (design
    // section 11): a foreground frame (or dot) over the
    // genre tint, or a full red fill whose text turns
    // white to stay readable.
    final reserved = _isReserved(service, event);
    final style = widget.reservedStyle;
    final filled = epgReservedFillsTile(style, reserved);
    return Positioned(
      top: startMin * _pxPerMinute + 1,
      height: height - 2 < 10 ? 10 : height - 2,
      left: 1,
      right: 1,
      child: InkWell(
        onTap: () => _openEvent(service, event),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            // Tiles are tinted by the event's genre, like the
            // nasne guide's; events without a genre keep the
            // neutral colour.
            color: filled
                ? epgReservedFrameColor
                : epgGenreTileColor(
                    genreLevel1: event.genreLevel1,
                    surface: theme.colorScheme.surface,
                    fallback: theme.colorScheme.surfaceContainerHighest,
                  ),
            border: Border.all(
              color: onAir
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outlineVariant,
              width: onAir ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(4),
          ),
          foregroundDecoration:
              epgReservedForegroundDecoration(style, reserved),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formatTimeJst(event.start),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: filled
                          ? Colors.white
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      event.title ?? '',
                      maxLines: ((height - 22) / 14).floor().clamp(1, 8),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: filled ? Colors.white : null,
                        fontWeight:
                            onAir ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  ),
                ],
              ),
              if (epgReservedShowsDot(style, reserved))
                const Positioned(
                  top: 0,
                  right: 0,
                  child: EpgReservedDot(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One event of the PIXELA guide: times, title and description,
/// with viewing when the event is on air and reserving while
/// the event has not ended (design section 10).
class PixelaEpgEventDetailPage extends ConsumerWidget {
  const PixelaEpgEventDetailPage({
    super.key,
    required this.registration,
    required this.channel,
    required this.event,
    required this.liveChannel,
  });

  final RegisteredPixela registration;
  final Channel channel;
  final EpgEvent event;
  final LiveChannel? liveChannel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final onAir = !now.isBefore(event.start) && now.isBefore(event.end);
    final ended = !now.isBefore(event.end);
    final schedules = ended
        ? null
        : ref.watch(pixelaSchedulesProvider(registration)).value;
    PixelaRecordSchedule? reservation;
    if (schedules != null) {
      for (final s in schedules) {
        if (s.matchesEvent(
          networkId: channel.networkId,
          transportStreamId: channel.transportStreamId,
          serviceId: channel.serviceId,
          eventId: event.eventId,
          start: event.start,
        )) {
          reservation = s;
          break;
        }
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('番組の詳細')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(channel.serviceName, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            '${formatDateJst(event.start)} ${formatWeekdayJst(event.start)} '
            '${formatTimeJst(event.start)}〜${formatTimeJst(event.end)}',
            style: theme.textTheme.bodyMedium,
          ),
          if (epgGenreLabel(event.genreLevel1) != null) ...[
            const SizedBox(height: 4),
            Text(
              epgGenreLabel(event.genreLevel1)!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(event.title ?? '', style: theme.textTheme.titleLarge),
          if (event.description != null &&
              event.description!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(event.description!, style: theme.textTheme.bodyMedium),
          ],
          if (onAir && liveChannel != null) ...[
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PixelaLiveChannelDetailPage(
                    registration: registration,
                    channelId: liveChannel!.id,
                  ),
                ),
              ),
              icon: const Icon(Icons.play_arrow),
              label: const Text('視聴'),
            ),
          ],
          // Reserving (design section 10): only while the
          // event has not ended and the reservation list has
          // loaded, so the button never shows a stale state.
          if (!ended && schedules != null) ...[
            const SizedBox(height: 24),
            if (reservation == null)
              FilledButton.icon(
                onPressed: () => _reserve(context, ref),
                icon: const Icon(Icons.schedule),
                label: const Text('予約する'),
              )
            else ...[
              Row(
                children: [
                  Icon(Icons.check_circle,
                      color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  const Text('予約済み'),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () =>
                    _cancelReservation(context, ref, reservation!),
                icon: const Icon(Icons.delete_outline),
                label: const Text('予約を取り消す'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// Creates an event-based reservation for this event
  /// (the guide's display title, fixed measured values).
  Future<void> _reserve(BuildContext context, WidgetRef ref) async {
    try {
      await ref
          .read(pixelaScheduleServiceProvider(registration))
          .createEventSchedule(
            title: event.title ?? '',
            eventId: event.eventId,
            networkId: channel.networkId,
            transportStreamId: channel.transportStreamId,
            serviceId: channel.serviceId,
            start: event.start,
            durationSeconds: event.duration.inSeconds,
          );
    } on NasneError catch (e) {
      if (context.mounted) showSnack(context, userMessageForError(e));
      return;
    }
    ref.invalidate(pixelaSchedulesProvider(registration));
    if (context.mounted) showSnack(context, '予約しました');
  }

  /// Deletes this event's reservation after confirmation;
  /// the page stays open and the button returns to 予約する.
  Future<void> _cancelReservation(
      BuildContext context, WidgetRef ref, PixelaRecordSchedule s) async {
    final ok = await confirmDialog(
      context,
      title: '予約を削除',
      message: '${formatDateTimeWithWeekdayJst(s.start)} の予約を削除しますか？',
    );
    if (!ok) return;
    try {
      await ref
          .read(pixelaScheduleServiceProvider(registration))
          .deleteSchedule(s.id);
    } on NasneError catch (e) {
      if (context.mounted) showSnack(context, userMessageForError(e));
      return;
    }
    ref.invalidate(pixelaSchedulesProvider(registration));
    if (context.mounted) showSnack(context, '予約を削除しました');
  }
}
