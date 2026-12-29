/// nasne communication speed test screen (adopted from
/// nullpon19's fork, mod.16).
///
/// Manual runs only. A run first checks that the unit is
/// not recording, not about to record, and has no DTCP-IP
/// viewers, and refuses to start otherwise — the transfer
/// itself is the EPG binary download (tuner-free, no
/// playback slot), but it still shares the LAN with
/// recording/viewing traffic. The run can be cancelled at
/// any point, and leaving the screen cancels it.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../core/core.dart';
import 'error_messages.dart';

class NasneSpeedTestScreen extends ConsumerStatefulWidget {
  const NasneSpeedTestScreen({super.key, required this.reg});

  final RegisteredNasne reg;

  @override
  ConsumerState<NasneSpeedTestScreen> createState() =>
      _NasneSpeedTestScreenState();
}

class _NasneSpeedTestScreenState extends ConsumerState<NasneSpeedTestScreen> {
  SpeedTestCancelToken? _token;
  SpeedTestPhase? _phase;
  int _bytes = 0;
  SpeedTestResult? _result;
  String? _message;
  bool _running = false;

  @override
  void dispose() {
    _token?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _result = null;
      _message = null;
      _phase = null;
      _bytes = 0;
    });
    final token = SpeedTestCancelToken();
    _token = token;
    try {
      final blocked = await _blockReason();
      if (!mounted) return;
      if (blocked != null) {
        setState(() => _message = blocked);
        return;
      }
      final tester = NasneSpeedTester(
        probe: (t) => _probe(t),
        download: (t) => _downloadEpg(t),
      );
      final result = await tester.run(
        token,
        onProgress: (phase, bytes) {
          if (!mounted) return;
          setState(() {
            _phase = phase;
            _bytes = bytes;
          });
        },
      );
      if (!mounted) return;
      setState(() => _result = result);
    } on SpeedTestCancelled {
      if (mounted) setState(() => _message = '中止しました。');
    } catch (e) {
      if (mounted) setState(() => _message = userMessageForError(e));
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _phase = null;
        });
      }
      if (identical(_token, token)) _token = null;
    }
  }

  /// The do-not-interrupt gate: recording now, recording
  /// within two minutes, or a connected DTCP-IP viewer
  /// each refuse the run. A gate check that itself fails
  /// also refuses — not knowing is not permission.
  Future<String?> _blockReason() async {
    final services = ref.read(deviceServicesProvider(widget.reg));
    final now = DateTime.now();
    final schedules = await services.schedules.listSchedules(
      requestedCount: 100,
    );
    var recordingNow = false;
    Duration? untilNext;
    for (final schedule in schedules) {
      if (!schedule.start.isAfter(now) && schedule.end.isAfter(now)) {
        recordingNow = true;
      } else if (schedule.start.isAfter(now)) {
        final until = schedule.start.difference(now);
        if (untilNext == null || until < untilNext) untilNext = until;
      }
    }
    final clients = await services.deviceInfo.countDtcpClients();
    return speedTestBlockReason(
      recordingNow: recordingNow,
      untilNextRecording: untilNext,
      dtcpClientCount: clients,
    );
  }

  Uri _uri(WebApiEndpoint endpoint, [Map<String, String>? params]) => Uri(
    scheme: 'http',
    host: widget.reg.host,
    port: endpoint.port ?? WebApiTransport.port,
    path: endpoint.path,
    queryParameters: params,
  );

  Future<double> _probe(SpeedTestCancelToken token) async {
    final client = http.Client();
    unawaited(token.whenCancelled.then((_) => client.close()));
    try {
      final stopwatch = Stopwatch()..start();
      final response = await client
          .get(_uri(WebApiEndpoints.currDateGet))
          .timeout(const Duration(seconds: 5));
      stopwatch.stop();
      token.throwIfCancelled();
      if (response.statusCode != 200) {
        throw NasneError.http(
          response.statusCode,
          'webapi:${WebApiEndpoints.currDateGet.path}',
        );
      }
      return stopwatch.elapsedMicroseconds / 1000;
    } finally {
      client.close();
    }
  }

  /// Streams the terrestrial EPG binary transfer — the
  /// same measured request the guide fetch makes — as
  /// the download payload. Cancelling closes the client,
  /// which aborts the transfer on the wire.
  Stream<List<int>> _downloadEpg(SpeedTestCancelToken token) async* {
    final client = http.Client();
    unawaited(token.whenCancelled.then((_) => client.close()));
    try {
      final versionResponse = await client
          .get(
            _uri(WebApiEndpoints.epgVersionInfoGet, {'broadcastingType': '2'}),
          )
          .timeout(const Duration(seconds: 15));
      token.throwIfCancelled();
      if (versionResponse.statusCode != 200) {
        throw NasneError.http(
          versionResponse.statusCode,
          'webapi:${WebApiEndpoints.epgVersionInfoGet.path}',
        );
      }
      final services = parseEpgVersionServices(versionResponse.bodyBytes);
      if (services.isEmpty) {
        throw NasneError.parse(
          'webapi:${WebApiEndpoints.epgVersionInfoGet.path}',
          cause: 'no service records in version table',
        );
      }
      final body = buildEpgGetBody(services);
      final request = http.Request('POST', _uri(WebApiEndpoints.epgGet))
        ..headers['Content-Type'] = 'application/binary'
        ..headers['X-DTVToken'] = widget.reg.tokenProvider.tokenForBytes(
          WebApiEndpoints.epgGet.path,
          body,
        )
        ..bodyBytes = body;
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 15));
      token.throwIfCancelled();
      if (response.statusCode != 200) {
        throw NasneError.http(
          response.statusCode,
          'webapi:${WebApiEndpoints.epgGet.path}',
        );
      }
      yield* response.stream;
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('nasne 通信速度テスト')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'nasne との応答速度と転送速度を手動で測定します。'
            '転送には番組表データを使い、チューナーや再生枠は使いません。'
            '録画中・録画開始直前・視聴中の端末がある場合は実行しません。',
          ),
          const SizedBox(height: 16),
          if (_running) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(
              _phase == SpeedTestPhase.downloading
                  ? '転送速度を測定中… (${(_bytes / 1024 / 1024).toStringAsFixed(1)} MB)'
                  : '応答速度を測定中…',
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () => _token?.cancel(),
              child: const Text('中止'),
            ),
          ] else
            FilledButton(onPressed: _run, child: const Text('テストを開始')),
          if (_message != null) ...[
            const SizedBox(height: 16),
            Text(_message!),
          ],
          if (result != null) ...[
            const SizedBox(height: 24),
            Text(
              '${result.mbps.toStringAsFixed(1)} Mbps',
              style: Theme.of(context).textTheme.displaySmall,
            ),
            const SizedBox(height: 8),
            Text(result.verdict.title),
            Text(result.verdict.detail),
            const SizedBox(height: 16),
            Text(
              '応答速度: 平均 ${result.rtt.avgMs.toStringAsFixed(1)} ms'
              ' (最小 ${result.rtt.minMs.toStringAsFixed(1)} / '
              '最大 ${result.rtt.maxMs.toStringAsFixed(1)} / '
              'ジッタ ${result.rtt.jitterMs.toStringAsFixed(1)} ms)',
            ),
            Text(
              '転送量: ${(result.bytes / 1024 / 1024).toStringAsFixed(1)} MB'
              ' / ${result.downloadSeconds.toStringAsFixed(1)} 秒',
            ),
            const SizedBox(height: 8),
            const Text(
              '番組表データの転送による目安です。実際の再生ストリームとは'
              '経路が異なるため、視聴の快適さを保証するものではありません。',
            ),
          ],
        ],
      ),
    );
  }
}
