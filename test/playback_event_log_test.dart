import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/playback_event_log.dart';
import 'package:tmhb/app/log_share.dart';

void main() {
  group('trimPlaybackEventLines', () {
    test('keeps every line while both bounds hold', () {
      final lines = ['a', 'bb', 'ccc'];
      expect(
        trimPlaybackEventLines(lines, maxLines: 400, maxBytes: 64 * 1024),
        lines,
      );
    });

    test('drops the oldest lines past the line bound', () {
      final lines = [for (var i = 0; i < 10; i++) 'line$i'];
      expect(trimPlaybackEventLines(lines, maxLines: 4, maxBytes: 64 * 1024), [
        'line6',
        'line7',
        'line8',
        'line9',
      ]);
    });

    test('drops the oldest lines past the byte bound', () {
      final lines = [for (var i = 0; i < 10; i++) 'x' * 100];
      final trimmed = trimPlaybackEventLines(
        lines,
        maxLines: 400,
        maxBytes: 350,
      );
      expect(trimmed.length, 3);
      expect(
        trimmed.join('\n').length + trimmed.length,
        lessThanOrEqualTo(350),
      );
    });

    test('keeps a single oversized line whole', () {
      final line = 'x' * 5000;
      expect(trimPlaybackEventLines([line], maxLines: 400, maxBytes: 100), [
        line,
      ]);
    });
  });

  group('PlaybackEventRingLog', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('tmhb_ring_log_test');
    });

    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test('writes timestamped event lines under debug_logs', () async {
      final log = PlaybackEventRingLog(
        dir,
        now: () => DateTime.utc(2026, 12, 3, 12, 0, 0),
      );
      log.record('open', {'kind': 'recorded', 'seekable': true});
      log.record('completed');
      await log.flush();
      final file = File('${dir.path}/debug_logs/playback_events.log');
      expect(await file.exists(), isTrue);
      final lines = (await file.readAsString()).trim().split('\n');
      expect(lines, [
        '2026-12-03T12:00:00.000Z [open] kind=recorded seekable=true',
        '2026-12-03T12:00:00.000Z [completed]',
      ]);
    });

    test('flattens newlines in field values and skips nulls', () async {
      final log = PlaybackEventRingLog(dir, now: () => DateTime.utc(2026));
      log.record('error', {'stage': 'a\nb\r\nc', 'code': null, 'n': 3});
      await log.flush();
      final content = await log.logFile.readAsString();
      expect(content.trim().split('\n'), hasLength(1));
      expect(content, contains('stage=a b c'));
      expect(content, contains('n=3'));
      expect(content, isNot(contains('code=')));
    });

    test('the ring survives across instances and stays bounded', () async {
      final first = PlaybackEventRingLog(dir, maxLines: 5, maxBytes: 1 << 20);
      for (var i = 0; i < 5; i++) {
        first.record('event$i');
      }
      await first.flush();
      final second = PlaybackEventRingLog(dir, maxLines: 5, maxBytes: 1 << 20);
      second.record('event5');
      await second.flush();
      final lines = (await second.logFile.readAsString()).trim().split('\n');
      expect(lines, hasLength(5));
      expect(lines.first, contains('[event1]'));
      expect(lines.last, contains('[event5]'));
    });

    test('a leftover temp file does not corrupt the ring', () async {
      final log = PlaybackEventRingLog(dir);
      log.record('open');
      await log.flush();
      // A crash between the temp write and the rename leaves
      // the temp behind; the ring itself stays whole and the
      // next record replaces the temp.
      await File('${log.logFile.path}.tmp').writeAsString('torn');
      log.record('completed');
      await log.flush();
      final content = await log.logFile.readAsString();
      expect(content, contains('[open]'));
      expect(content, contains('[completed]'));
      expect(content, isNot(contains('torn')));
    });

    test('the share collection picks the ring file up', () async {
      final log = PlaybackEventRingLog(dir);
      log.record('open');
      await log.flush();
      final files = await collectDebugLogFiles(dir);
      expect(
        files.map(debugLogFileName),
        contains('playback_events.log'),
      );
    });
  });
}
