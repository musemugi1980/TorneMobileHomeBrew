/// Session-release tests (fork import, mod.15): suspending
/// the upstream drops the content stream for live, chase
/// and seekable recorded playback alike, refuses stray
/// player requests while released, and resumes cleanly;
/// the AKE key source closes its session and refuses to
/// silently re-authenticate until an explicit resume.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/core/dtcp/chase_resume.dart';

import 'dtcp_kat.dart';

Uint8List buildPcpPacket({
  required Uint8List exchangeKey,
  required int label,
  required int encryptionMode,
  required Uint8List nonce,
  required Uint8List plaintext,
}) {
  final derived = deriveContentKey(exchangeKey, encryptionMode, nonce);
  final paddedLength = (plaintext.length + 15) & ~15;
  final padded = Uint8List(paddedLength)
    ..setRange(0, plaintext.length, plaintext);
  final cipher = aesCbcEncrypt(derived.key, derived.iv, padded);
  final header = Uint8List(PcpHeader.size);
  header[0] = encryptionMode & 0x0F;
  header[1] = label;
  header.setRange(2, 10, nonce);
  final length = plaintext.length;
  header[10] = (length >> 24) & 0xFF;
  header[11] = (length >> 16) & 0xFF;
  header[12] = (length >> 8) & 0xFF;
  header[13] = length & 0xFF;
  return Uint8List.fromList([...header, ...cipher]);
}

Uint8List pattern(int length, int seed) =>
    Uint8List.fromList(List.generate(length, (i) => (i * 31 + seed) & 0xFF));

class _FakeKeySession implements ExchangeKeySession {
  _FakeKeySession(this.keys);

  final Map<int, Uint8List> keys;
  bool closed = false;

  @override
  Uint8List? keyOrNull(int label) => keys[label];

  @override
  Future<Uint8List> waitExchangeKey(int label, {Duration? timeout}) async {
    final key = keys[label];
    if (key == null) throw const AkeConnectionClosed();
    return key;
  }

  @override
  Future<int> waitFirstExchangeKey({
    Duration timeout = const Duration(seconds: 20),
  }) async => keys.keys.first;

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  final exchangeKey = hexToBytes(katPcpExchangeKey);
  const label = 0x2A;
  const encryptionMode = 0x04;
  final nonce = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

  Uint8List wireFor(Uint8List plain) => buildPcpPacket(
    exchangeKey: exchangeKey,
    label: label,
    encryptionMode: encryptionMode,
    nonce: nonce,
    plaintext: plain,
  );

  /// Reads at least [count] bytes from [response].
  Future<Uint8List> readAtLeast(HttpClientResponse response, int count) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length >= count) break;
    }
    return builder.takeBytes();
  }

  group('PlaybackKeySource suspension (fork import, mod.15)', () {
    test(
      'suspend closes the AKE session and refuses keys until resume',
      () async {
        final key = Uint8List.fromList(List.filled(12, 0x11));
        final first = _FakeKeySession({label: key});
        final second = _FakeKeySession({label: key});
        var reauths = 0;
        final source = PlaybackKeySource(
          session: first,
          reauthenticate: () async {
            reauths++;
            return second;
          },
        );
        expect(await source.keyForLabel(label), key);

        await source.suspendSession();
        await source.suspendSession(); // idempotent
        expect(first.closed, isTrue);
        expect(source.isSuspended, isTrue);
        // No silent re-acquisition while released, even for
        // the label whose key is still cached.
        await expectLater(
          source.keyForLabel(label),
          throwsA(isA<AkeConnectionClosed>()),
        );
        expect(reauths, 0);

        await source.forceReauthenticate();
        expect(reauths, 1);
        expect(source.isSuspended, isFalse);
        expect(await source.keyForLabel(label), key);
      },
    );

    test('a failed resume re-authentication stays suspended', () async {
      final key = Uint8List.fromList(List.filled(12, 0x11));
      final source = PlaybackKeySource(
        session: _FakeKeySession({label: key}),
        reauthenticate: () async => throw const AkeConnectionClosed(),
      );
      await source.suspendSession();
      await expectLater(
        source.forceReauthenticate(),
        throwsA(isA<AkeConnectionClosed>()),
      );
      expect(source.isSuspended, isTrue);
    });
  });

  group('proxy suspend/resume (fork import, mod.15)', () {
    test(
      'live: suspend cuts the upstream, refuses retries, resume restarts',
      () async {
        final plain = pattern(64 * 1024, 5);
        var getCount = 0;
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((request) async {
          getCount++;
          request.response.statusCode = HttpStatus.ok;
          request.response.add(wireFor(plain));
          await request.response.flush();
          // Hold the stream open like a live broadcast: only
          // the client's cut ends it.
        });
        final fetcher = DtcpMediaFetcher();
        final proxy = await DtcpProxy.start(
          contentUrl: Uri.parse(
            'http://127.0.0.1:${upstream.port}/web/video/pvr?id=live',
          ),
          keyForLabel: (_) async => exchangeKey,
          fetcher: fetcher,
          isLive: true,
        );
        final client = HttpClient();
        try {
          final first = await (await client.getUrl(proxy.uri)).close();
          expect(first.statusCode, HttpStatus.ok);
          final head = await readAtLeast(first, 1024);
          expect(head.sublist(0, 1024), plain.sublist(0, 1024));
          expect(getCount, 1);

          await proxy.suspendUpstream();
          await proxy.suspendUpstream(); // idempotent
          expect(proxy.upstreamSuspended, isTrue);

          // A stray player retry is refused and must not
          // re-acquire the upstream.
          final refused = await (await client.getUrl(proxy.uri)).close();
          expect(refused.statusCode, HttpStatus.serviceUnavailable);
          await refused.drain<void>();
          expect(getCount, 1);

          await proxy.resumeUpstream();
          await proxy.resumeUpstream(); // idempotent
          expect(proxy.upstreamSuspended, isFalse);
          final second = await (await client.getUrl(proxy.uri)).close();
          expect(second.statusCode, HttpStatus.ok);
          final headAgain = await readAtLeast(second, 1024);
          expect(headAgain.sublist(0, 1024), plain.sublist(0, 1024));
          expect(getCount, 2);

          // Stop after a suspend, then resume/suspend are
          // no-ops that never re-acquire.
          await proxy.suspendUpstream();
          await proxy.stop();
          await proxy.resumeUpstream();
          await proxy.suspendUpstream();
          expect(getCount, 2);
        } finally {
          client.close(force: true);
          await proxy.stop();
          fetcher.close();
          await upstream.close(force: true);
        }
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'seekable recorded: suspend drops the producer, resume serves ranges',
      () async {
        final plain = pattern(256 * 1024, 9);
        const durationSeconds = 64.0;
        var getCount = 0;
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((request) async {
          getCount++;
          final seekHeader = request.headers.value('timeseekrange.dlna.org');
          var startByte = 0;
          if (seekHeader != null) {
            final t = double.parse(
              RegExp(r'npt=([0-9.]+)-').firstMatch(seekHeader)!.group(1)!,
            );
            startByte = ((plain.length * t / durationSeconds) ~/ 192) * 192;
            request.response.headers.set(
              'TimeSeekRange.dlna.org',
              'npt=${t.toStringAsFixed(3)}-'
                  '${durationSeconds.toStringAsFixed(3)}/'
                  '${durationSeconds.toStringAsFixed(3)} '
                  'bytes=$startByte-${plain.length - 1}/${plain.length}',
            );
          }
          request.response.statusCode = HttpStatus.ok;
          // Chunked writes, so the producer's window pause
          // is reachable: one whole-packet write would land
          // in the window in a single append past its cap.
          final wire = wireFor(Uint8List.sublistView(plain, startByte));
          const slice = 16 * 1024;
          for (var offset = 0; offset < wire.length; offset += slice) {
            final end = offset + slice > wire.length
                ? wire.length
                : offset + slice;
            request.response.add(wire.sublist(offset, end));
            await request.response.flush();
          }
          await request.response.close();
        });
        final fetcher = DtcpMediaFetcher();
        final proxy = await DtcpProxy.start(
          contentUrl: Uri.parse(
            'http://127.0.0.1:${upstream.port}/web/video/pvr?id=rec',
          ),
          keyForLabel: (_) async => exchangeKey,
          fetcher: fetcher,
          totalBytes: plain.length,
          totalDuration: const Duration(seconds: 64),
          // A small window, so the resumed range below is
          // outside it and must re-establish a producer
          // rather than answer from retained plaintext.
          windowCapBytesOverride: 64 * 1024,
        );
        final client = HttpClient();
        Future<HttpClientResponse> range(int start, int end) async {
          final request = await client.getUrl(proxy.uri);
          request.headers.set('range', 'bytes=$start-$end');
          return request.close();
        }

        try {
          final first = await range(0, 4095);
          expect(first.statusCode, HttpStatus.partialContent);
          final firstBytes = await readAtLeast(first, 4096);
          expect(firstBytes.sublist(0, 4096), plain.sublist(0, 4096));
          final getsBeforeSuspend = getCount;

          await proxy.suspendUpstream();
          await proxy.suspendUpstream(); // idempotent
          final refused = await range(100000, 103999);
          expect(refused.statusCode, HttpStatus.serviceUnavailable);
          await refused.drain<void>();
          expect(getCount, getsBeforeSuspend);

          await proxy.resumeUpstream();
          final resumed = await range(100000, 103999);
          expect(resumed.statusCode, HttpStatus.partialContent);
          final resumedBytes = await readAtLeast(resumed, 4000);
          expect(resumedBytes.sublist(0, 4000), plain.sublist(100000, 104000));
          expect(getCount, greaterThan(getsBeforeSuspend));
        } finally {
          client.close(force: true);
          await proxy.stop();
          fetcher.close();
          await upstream.close(force: true);
        }
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'chase: resume re-asks with a time seek at the left position',
      () async {
        final plain = pattern(256 * 1024, 13);
        final requestedTimes = <double>[];
        var getCount = 0;
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((request) async {
          getCount++;
          final seekHeader = request.headers.value('timeseekrange.dlna.org');
          var startByte = 0;
          if (seekHeader != null) {
            final t = double.parse(
              RegExp(r'npt=([0-9.]+)-').firstMatch(seekHeader)!.group(1)!,
            );
            requestedTimes.add(t);
            startByte = ((plain.length * t / 64) ~/ 192) * 192;
            request.response.headers.set(
              'TimeSeekRange.dlna.org',
              'npt=${t.toStringAsFixed(3)}-64.000/64.000 '
                  'bytes=$startByte-${plain.length - 1}/${plain.length}',
            );
          }
          request.response.statusCode = HttpStatus.ok;
          request.response.add(
            wireFor(Uint8List.sublistView(plain, startByte)),
          );
          await request.response.flush();
          // Hold open: the recording is still being written.
        });
        final fetcher = DtcpMediaFetcher();
        final proxy = await DtcpProxy.start(
          contentUrl: Uri.parse(
            'http://127.0.0.1:${upstream.port}/web/video/pvr?id=chase',
          ),
          keyForLabel: (_) async => exchangeKey,
          fetcher: fetcher,
          isChaseRecording: true,
          chaseStatusSource: () async =>
              const ChaseRecordingStatus(stillRecording: true),
        );
        final client = HttpClient();
        try {
          final first = await (await client.getUrl(proxy.uri)).close();
          expect(first.statusCode, HttpStatus.ok);
          await readAtLeast(first, 4096);
          expect(getCount, 1);
          expect(requestedTimes, isEmpty);

          await proxy.suspendUpstream();
          await proxy.resumeUpstream(position: const Duration(seconds: 32));

          final second = await (await client.getUrl(proxy.uri)).close();
          expect(second.statusCode, HttpStatus.ok);
          final resumed = await readAtLeast(second, 1024);
          expect(resumed.length, greaterThanOrEqualTo(1024));
          expect(getCount, 2);
          expect(requestedTimes, [32.0]);
        } finally {
          client.close(force: true);
          await proxy.stop();
          fetcher.close();
          await upstream.close(force: true);
        }
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });
}
