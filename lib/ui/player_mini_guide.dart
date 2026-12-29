/// The all-channel mini guide (adopted from nullpon19's
/// fork): while a live channel plays, an overlay strip
/// lists every channel with the programme on air now and
/// the one next, across all three bands. Tapping a
/// programme opens its detail card (the guide's own,
/// with reservation) — it never switches the channel by
/// itself; only the detail's watch action does, through
/// the player's zap machinery.
///
/// The strip is data-only here: the player screen owns
/// opening, closing and refreshing it, and the live
/// screen builds the entries from the three band guides.
library;

import 'package:material_ui/material_ui.dart';

import '../core/core.dart';
import 'epg_reserved.dart';
import 'epg_title_badges.dart';
import 'format.dart';

/// The identity key a zap target and a guide channel
/// share: the (network, transport stream, service) id
/// triple both models carry in the same space. Null when
/// either side lacks the full triple.
String? zapServiceKey(int? networkId, int? transportStreamId, int? serviceId) {
  if (networkId == null || transportStreamId == null || serviceId == null) {
    return null;
  }
  return '$networkId/$transportStreamId/$serviceId';
}

/// One channel's row of the mini guide: the channel, the
/// programme on air at the build instant and the one
/// after it, with their reservations when the index
/// knows them.
class MiniGuideEntry {
  const MiniGuideEntry({
    required this.channel,
    this.now,
    this.next,
    this.nowSchedule,
    this.nextSchedule,
  });

  final Channel channel;
  final EpgEvent? now;
  final EpgEvent? next;

  /// The reservations covering [now] / [next], when any:
  /// the detail card reads them to mark the programme
  /// reserved (deletion from the card is not offered on
  /// this path — the schedules tab owns it).
  final RecordSchedule? nowSchedule;
  final RecordSchedule? nextSchedule;

  /// This channel's zap identity (see [zapServiceKey]).
  String? get serviceKey => zapServiceKey(
    channel.networkId,
    channel.transportStreamId,
    channel.serviceId,
  );
}

/// Builds the mini guide's entries from the band guides
/// at [now]: one entry per service that has a programme
/// on air or coming up, in the guides' own order
/// (terrestrial, BS, CS as handed in). Services whose
/// guide is empty around [now] are left out — a row with
/// nothing to show is noise over a playing picture.
List<MiniGuideEntry> buildMiniGuideEntries({
  required Iterable<EpgGuide> guides,
  required DateTime now,
  EpgReservedIndex? reservedIndex,
}) {
  final entries = <MiniGuideEntry>[];
  for (final guide in guides) {
    for (final service in guide.services) {
      EpgEvent? current;
      EpgEvent? next;
      // Guide services carry start-sorted events (the parser and
      // the accumulation-cache merge both sort), so scan in place
      // and stop at the next programme instead of copying and
      // sorting eight days of events on every refresh.
      for (final event in service.events) {
        if (!event.start.isAfter(now) && event.end.isAfter(now)) {
          current = event;
        } else if (event.start.isAfter(now)) {
          next = event;
          break;
        }
      }
      if (current == null && next == null) continue;
      entries.add(
        MiniGuideEntry(
          channel: service.channel,
          now: current,
          next: next,
          nowSchedule: current == null
              ? null
              : reservedIndex?.scheduleFor(service.channel, current),
          nextSchedule: next == null
              ? null
              : reservedIndex?.scheduleFor(service.channel, next),
        ),
      );
    }
  }
  return entries;
}

/// The mini guide strip itself: a bottom panel over the
/// picture with one row per channel — the channel name,
/// then 今 (now) and 次 (next) with their times and
/// titles. A tap on a programme reports it through
/// [onEventTap]; the strip itself decides nothing.
class PlayerMiniGuideStrip extends StatelessWidget {
  const PlayerMiniGuideStrip({
    super.key,
    required this.entries,
    required this.loading,
    required this.currentServiceKey,
    required this.onEventTap,
    required this.onClose,
  });

  final List<MiniGuideEntry>? entries;
  final bool loading;
  final String? currentServiceKey;
  final void Function(MiniGuideEntry entry, EpgEvent event) onEventTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.96),
      elevation: 8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              Text('ミニ番組表', style: theme.textTheme.titleMedium),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: '閉じる',
                onPressed: onClose,
              ),
            ],
          ),
          const Divider(height: 1),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : entries == null || entries!.isEmpty
                ? const Center(child: Text('番組情報がありません'))
                : ListView.builder(
                    itemCount: entries!.length,
                    itemBuilder: (context, index) {
                      final entry = entries![index];
                      final current = entry.serviceKey == currentServiceKey;
                      return _MiniGuideRow(
                        entry: entry,
                        current: current,
                        onEventTap: onEventTap,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _MiniGuideRow extends StatelessWidget {
  const _MiniGuideRow({
    required this.entry,
    required this.current,
    required this.onEventTap,
  });

  final MiniGuideEntry entry;
  final bool current;
  final void Function(MiniGuideEntry entry, EpgEvent event) onEventTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: current
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.5)
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            entry.channel.serviceName,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: current ? FontWeight.bold : null,
            ),
          ),
          const SizedBox(height: 4),
          if (entry.now != null)
            _programmeLine(context, '今', entry.now!, entry.nowSchedule != null),
          if (entry.next != null)
            _programmeLine(
              context,
              '次',
              entry.next!,
              entry.nextSchedule != null,
            ),
        ],
      ),
    );
  }

  Widget _programmeLine(
    BuildContext context,
    String label,
    EpgEvent event,
    bool reserved,
  ) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => onEventTap(entry, event),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 28,
              child: Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Text(
              '${formatTimeJst(event.start)}–${formatTimeJst(event.end)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: BroadcastTitleText(
                title: event.title ?? '',
                style: theme.textTheme.bodyMedium,
                maxLines: 2,
              ),
            ),
            if (reserved)
              const Padding(
                padding: EdgeInsets.only(left: 6, top: 2),
                child: Icon(Icons.bookmark, size: 14),
              ),
          ],
        ),
      ),
    );
  }
}
