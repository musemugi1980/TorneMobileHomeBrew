/// The REGZA programme guide (docs/regza-reservation-
/// design.md, EPG phase): the 番組表 tab's body when a TOSHIBA
/// generic DTCP-IP device is selected. Programmes come from
/// the unit's ネットdeナビ /epg/ API in 4-hour windows; the
/// channel column layout of the nasne guide does not apply to
/// a windowed per-channel list, so v1 shows one section per
/// channel with its programmes in time order. A programme tap
/// fetches its long description (GetEpgDetail.php).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/state.dart';
import '../core/core.dart';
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
        return asyncSection(guideAsync!, (g) => _GuideList(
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

class _GuideList extends StatelessWidget {
  const _GuideList({required this.registration, required this.guide});

  final RegisteredGenericDtcp registration;
  final RegzaEpgGuide guide;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${formatDateTimeWithWeekdayJst(guide.startTime)} 〜 '
              '${formatTimeJst(guide.endTime)}'
              '（${guide.network}・${guide.channels.length}局）',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: guide.channels.length,
            itemBuilder: (context, i) {
              final channelGuide = guide.channels[i];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      '${channelGuide.channel.number} '
                      '${channelGuide.channel.name}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  for (final program in channelGuide.programs)
                    _ProgramRow(
                      registration: registration,
                      guide: guide,
                      channelGuide: channelGuide,
                      program: program,
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ProgramRow extends StatelessWidget {
  const _ProgramRow({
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      title: Text(program.title),
      subtitle: Text(
        [
          if (program.genre != null) program.genre!,
          '${program.durationMinutes}分',
        ].join('・'),
      ),
      leading: SizedBox(
        width: 92,
        child: Text(
          '${formatTimeJst(program.start)}\n${formatTimeJst(program.end)}',
          style: theme.textTheme.bodySmall,
        ),
      ),
      trailing: program.isReserved
          ? Icon(Icons.fiber_manual_record,
              size: 14, color: theme.colorScheme.error)
          : null,
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => _ProgramDetailDialog(
          registration: registration,
          guide: guide,
          channelGuide: channelGuide,
          program: program,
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
