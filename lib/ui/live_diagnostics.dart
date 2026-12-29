/// Automatic diagnosis when a live viewing start fails
/// (adopted from nullpon19's fork): instead of leaving
/// the viewer with the bare failure, the app checks the
/// likely causes in order and reports the one it finds.
///
/// Stage 1 is cheap reads only: whether the unit answers
/// at all, whether the B-CAS card reads, and whether
/// another client is holding the tuner. Stage 2 runs only
/// when stage 1 finds nothing conclusive, and measures
/// the failed channel's antenna level (see
/// antenna_session.dart) to separate a weak signal from
/// a failure elsewhere. Every check is a hint, not a
/// proof: an inconclusive check never produces a verdict,
/// it only lets the next one run.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../core/core.dart';
import 'antenna_monitor_screen.dart';
import 'antenna_session.dart';

/// The causes the diagnosis can land on.
enum LiveDiagnosisCause {
  networkUnreachable,
  bcasError,
  tunerBusy,
  antennaSignalPoor,
  antennaSignalHealthy,
  unknown,
}

/// One diagnosis outcome: what to tell the viewer.
class LiveDiagnosis {
  const LiveDiagnosis({
    required this.cause,
    required this.headline,
    required this.guidance,
  });

  final LiveDiagnosisCause cause;
  final String headline;
  final String guidance;

  /// Whether opening the antenna monitor from the result
  /// makes sense: the signal was poor, or the signal was
  /// fine and the viewer may want to watch it themselves.
  bool get suggestsAntennaScreen =>
      cause == LiveDiagnosisCause.antennaSignalPoor ||
      cause == LiveDiagnosisCause.antennaSignalHealthy;
}

/// Whether a B-CAS reading speaks of an error: the card
/// id missing (no card, or a card the unit cannot read),
/// or an error marker in the status fields.
bool bcasReadingHasError(BcasInfo info) {
  if (info.cardId == null || info.cardId!.isEmpty) return true;
  for (final field in [info.status, info.returnCode]) {
    final text = field?.toLowerCase() ?? '';
    if (text.contains('err') || text.contains('エラー')) return true;
  }
  return false;
}

/// Runs the diagnosis for the failed start of [channel]
/// against [info]. [onStage] reports the stage in
/// progress, for a progress display. Never throws: a
/// diagnosis that itself fails lands on
/// [LiveDiagnosisCause.unknown].
Future<LiveDiagnosis> diagnoseLiveStartFailure({
  required DeviceInfoService info,
  required LiveChannel channel,
  AntennaMeasurementSession? session,
  DiagLog diag = const DiagLog.none(),
  void Function(String stage)? onStage,
  int sampleCount = 6,
  Duration sampleSettle = const Duration(milliseconds: 900),
  Duration sampleInterval = const Duration(seconds: 1),
}) async {
  try {
    // Stage 1: reachability, B-CAS, tuner contention.
    onStage?.call('nasne の状態を確認しています');
    try {
      await info.getLiveStatus();
    } catch (_) {
      return const LiveDiagnosis(
        cause: LiveDiagnosisCause.networkUnreachable,
        headline: 'nasne に接続できませんでした',
        guidance:
            'nasne の電源と、同じネットワークに接続されているかを'
            '確認してください。',
      );
    }
    try {
      if (bcasReadingHasError(await info.getBcasInfo())) {
        return const LiveDiagnosis(
          cause: LiveDiagnosisCause.bcasError,
          headline: 'B-CAS カードを読み取れませんでした',
          guidance:
              'B-CAS カードが正しく挿入されているか確認してください。'
              '挿し直すときは nasne の電源を切ってから行ってください。',
        );
      }
    } catch (_) {
      // The B-CAS check itself failed to read: not a
      // verdict, the next checks still run.
    }
    try {
      if (await info.countDtcpClients() > 0) {
        return const LiveDiagnosis(
          cause: LiveDiagnosisCause.tunerBusy,
          headline: '他の機器が視聴中の可能性があります',
          guidance:
              '別のテレビやアプリが nasne のチューナーを使っていると、'
              '同時に視聴できないことがあります。'
              'しばらく待ってからもう一度試してください。',
        );
      }
    } catch (_) {
      // Same: an unread client list is not a verdict.
    }

    // Stage 2: the failed channel's antenna level. The
    // live channel's identity is matched against the
    // WebAPI channel lists (the same (nid, tsid, sid)
    // space) to find the physical channel to measure.
    onStage?.call('アンテナの受信レベルを測っています');
    final target = await _findMeasurableChannel(info, channel);
    if (target == null) return _unknownDiagnosis;
    final samples =
        await (session ?? AntennaMeasurementSession(info, diag: diag)).measure(
          target,
          samples: sampleCount,
          settle: sampleSettle,
          interval: sampleInterval,
        );
    if (samples.isEmpty) return _unknownDiagnosis;
    if (antennaSamplesReadPoor(
      samples,
      antennaLevelMaxScale(target.broadcastingType),
    )) {
      return LiveDiagnosis(
        cause: LiveDiagnosisCause.antennaSignalPoor,
        headline: 'アンテナの受信レベルが低いようです',
        guidance:
            '${formatPhysicalChannelLabel(target)} の受信レベルが'
            '低く、映像が届いていない可能性があります。'
            'アンテナの向きや接続を確認してください。',
      );
    }
    return const LiveDiagnosis(
      cause: LiveDiagnosisCause.antennaSignalHealthy,
      headline: 'アンテナの受信レベルは良好でした',
      guidance:
          '受信レベルに問題は見当たらなかったため、失敗の原因は'
          'アンテナ以外にあるようです。しばらく待ってから'
          'もう一度試してください。',
    );
  } catch (_) {
    return _unknownDiagnosis;
  }
}

const _unknownDiagnosis = LiveDiagnosis(
  cause: LiveDiagnosisCause.unknown,
  headline: '原因を特定できませんでした',
  guidance: 'しばらく待ってからもう一度試してください。',
);

/// Finds the WebAPI channel carrying the live channel's
/// identity, across the three bands. Null when the live
/// channel carries no identity or no list holds it.
Future<Channel?> _findMeasurableChannel(
  DeviceInfoService info,
  LiveChannel channel,
) async {
  if (channel.networkId == null ||
      channel.transportStreamId == null ||
      channel.serviceId == null) {
    return null;
  }
  for (final type in [2, 3, 4]) {
    try {
      final channels = await info.listChannels(type);
      for (final candidate in channels) {
        if (candidate.networkId == channel.networkId &&
            candidate.transportStreamId == channel.transportStreamId &&
            candidate.serviceId == channel.serviceId) {
          return candidate;
        }
      }
    } catch (_) {
      // A band that cannot be listed is skipped, not fatal.
    }
  }
  return null;
}

/// Runs the diagnosis with a progress dialog and shows
/// the result. Wired to the live start failure in
/// live_screen.dart (through the playback launcher's
/// failure hook).
Future<void> showLiveStartDiagnosis(
  BuildContext context,
  WidgetRef ref, {
  required RegisteredNasne reg,
  required LiveChannel channel,
}) async {
  final stage = ValueNotifier<String>('原因を調べています');
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: stage,
                builder: (context, text, _) => Text(text),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  final info = ref.read(deviceServicesProvider(reg)).deviceInfo;
  final diagnosis = await diagnoseLiveStartFailure(
    info: info,
    channel: channel,
    diag: ref.read(diagLogProvider),
    onStage: (text) => stage.value = text,
  );
  if (context.mounted) Navigator.of(context).pop();
  stage.dispose();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('視聴できない原因の診断'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              diagnosis.headline,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(diagnosis.guidance),
          ],
        ),
      ),
      actions: [
        if (diagnosis.suggestsAntennaScreen)
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AntennaMonitorScreen(reg: reg),
                  ),
                ),
              );
            },
            child: const Text('アンテナ受信レベルを開く'),
          ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('閉じる'),
        ),
      ],
    ),
  );
}
