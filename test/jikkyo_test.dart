/// Plan 176: the Niconico Jikkyo overlay's pieces — the
/// mail / chat / NX message parsers, the channel mapping,
/// the settings' persistence shape, the comment session's
/// polling (against a fake client), the providers, and
/// the live-delay policy.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/jikkyo_overlay.dart';
import 'package:tmhb/ui/jikkyo_policy.dart';

/// A connection the fake client hands out; the test drives
/// its state callbacks directly.
class _FakeConnection implements JikkyoLiveConnection {
  bool connected = false;
  bool disposed = false;

  @override
  bool get isConnected => connected;

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

/// A [JikkyoClient] that answers from fixtures and records
/// what it was asked for, so the session's polling can be
/// driven without a network.
class _FakeJikkyoClient implements JikkyoClient {
  Map<String, JikkyoChannelLiveInfo> channelsInfo = {};
  final Map<int, List<JikkyoComment>> kakologByStartMs = {};
  final List<(DateTime, DateTime)> kakologRequests = [];

  void Function(JikkyoComment)? onComment;
  void Function(bool)? onConnectionChanged;
  _FakeConnection? connection;

  @override
  Future<Map<String, JikkyoChannelLiveInfo>> fetchChannelsInfo({
    bool forceRefresh = false,
  }) async => channelsInfo;

  @override
  Future<List<JikkyoComment>> fetchKakolog({
    required String jkId,
    required DateTime startTime,
    required DateTime endTime,
  }) async {
    kakologRequests.add((startTime, endTime));
    return kakologByStartMs[startTime.millisecondsSinceEpoch] ?? const [];
  }

  @override
  JikkyoLiveConnection connectLive({
    required String jkId,
    required void Function(JikkyoComment comment) onComment,
    void Function(bool connected)? onConnectionChanged,
  }) {
    this.onComment = onComment;
    this.onConnectionChanged = onConnectionChanged;
    return connection = _FakeConnection();
  }

  @override
  void dispose() {}
}

Map<String, dynamic> _chat({
  int date = 1700000000,
  int dateUsec = 500000,
  String mail = '',
  String content = 'テスト',
  int no = 1,
}) => {
  'date': date,
  'date_usec': dateUsec,
  'mail': mail,
  'content': content,
  'no': no,
};

JikkyoComment _commentAt(DateTime base, int offsetSeconds, String text) =>
    JikkyoComment(
      timestampMs: base.millisecondsSinceEpoch + offsetSeconds * 1000,
      text: text,
    );

void main() {
  group('mail command parsing', () {
    test('positions: ue / shita / default naka', () {
      expect(
        parseJikkyoMailCommand('ue red').position,
        JikkyoCommentPosition.ue,
      );
      expect(
        parseJikkyoMailCommand('shita').position,
        JikkyoCommentPosition.shita,
      );
      expect(
        parseJikkyoMailCommand('red').position,
        JikkyoCommentPosition.naka,
      );
      expect(parseJikkyoMailCommand(null).position, JikkyoCommentPosition.naka);
    });

    test('sizes: big / small / default medium', () {
      expect(parseJikkyoMailCommand('big').size, JikkyoCommentSize.big);
      expect(parseJikkyoMailCommand('small').size, JikkyoCommentSize.small);
      expect(parseJikkyoMailCommand('').size, JikkyoCommentSize.medium);
    });

    test('named and hex colors; unknown tokens keep white', () {
      expect(parseJikkyoMailCommand('red').colorValue, 0xFFFF0000);
      expect(parseJikkyoMailCommand('#00FF7F').colorValue, 0xFF00FF7F);
      expect(parseJikkyoMailCommand('184 ue').colorValue, 0xFFFFFFFF);
      expect(parseJikkyoMailCommand('ue big #123456').colorValue, 0xFF123456);
    });
  });

  group('chat parsing', () {
    test('a chat becomes a comment with its moment', () {
      final comment = JikkyoComment.fromChatJson(_chat(content: '草'));
      expect(comment, isNotNull);
      expect(comment!.text, '草');
      expect(comment.timestampMs, 1700000000 * 1000 + 500);
      expect(comment.position, JikkyoCommentPosition.naka);
    });

    test('system commands and unusable entries are dropped', () {
      expect(
        JikkyoComment.fromChatJson(_chat(content: '/hb ifseetno 123')),
        isNull,
      );
      expect(JikkyoComment.fromChatJson(_chat(content: '  ')), isNull);
      expect(JikkyoComment.fromChatJson(_chat(date: 0)), isNull);
    });

    test('ue and shita comments are fixed-position', () {
      expect(
        JikkyoComment.fromChatJson(_chat(mail: 'ue'))!.position,
        JikkyoCommentPosition.ue,
      );
      expect(
        JikkyoComment.fromChatJson(_chat(mail: 'shita'))!.position,
        JikkyoCommentPosition.shita,
      );
    });
  });

  group('NX message parsing', () {
    test('ping asks for a pong; a room yields server and thread', () {
      final ping = parseNxWatchMessage(jsonEncode({'type': 'ping'}));
      expect(ping?.replyPong, isTrue);
      final room = parseNxWatchMessage(
        jsonEncode({
          'type': 'room',
          'data': {
            'messageServer': {'uri': 'wss://msg.example/ws'},
            'threadId': 'thread-9',
          },
        }),
      );
      expect(room?.messageServerUri, 'wss://msg.example/ws');
      expect(room?.threadId, 'thread-9');
      expect(parseNxWatchMessage('not json'), isNull);
      expect(parseNxWatchMessage(jsonEncode({'type': 'unknown'})), isNull);
    });

    test('a comment frame parses its chat; other frames do not', () {
      final comment = parseNxCommentMessage(
        jsonEncode({'chat': _chat(content: 'きた')}),
      );
      expect(comment?.text, 'きた');
      expect(parseNxCommentMessage(jsonEncode({'type': 'ping'})), isNull);
    });

    test('the channel info reads programme and active force', () {
      final info = JikkyoChannelLiveInfo.fromJson({
        'id': 'jk6',
        'name': 'TBSテレビ',
        'program_present': {
          'title': 'ニュース',
          'start_at': '2026-12-03T20:00:00+09:00',
          'end_at': '2026-12-03T21:00:00+09:00',
        },
        'threads': [
          {'status': 'ENDED', 'jikkyo_force': 99},
          {'status': 'ACTIVE', 'jikkyo_force': 12},
        ],
      });
      expect(info, isNotNull);
      expect(info!.programPresent?.title, 'ニュース');
      expect(info.jikkyoForce, 12);
    });
  });

  group('channel mapping', () {
    const settings = JikkyoSettings.defaults;

    JikkyoChannelMatch mapSource({
      int? broadcastingType,
      String? bandId,
      int? serviceId,
      String? channelName,
      String? channelNumber,
      JikkyoSettings withSettings = settings,
    }) {
      return JikkyoChannelSource(
        broadcastingType: broadcastingType,
        bandId: bandId,
        serviceId: serviceId,
        channelName: channelName,
        channelNumber: channelNumber,
      ).resolve(withSettings);
    }

    test('BS by service id', () {
      expect(
        mapSource(bandId: '0/video/LiveTuner/BS', serviceId: 101).jkId,
        'jk101',
      );
      expect(
        mapSource(bandId: '0/video/LiveTuner/BS', serviceId: 191).jkId,
        'jk191',
      );
      expect(mapSource(broadcastingType: 3, serviceId: 141).jkId, 'jk141');
    });

    test('CS by service id (AT-X)', () {
      expect(
        mapSource(bandId: '0/video/LiveTuner/CS', serviceId: 333).jkId,
        'jk333',
      );
    });

    test('an unlisted CS service falls through to no match', () {
      final match = mapSource(bandId: '0/video/LiveTuner/CS', serviceId: 999);
      expect(match.jkId, isNull);
      expect(match.source, JikkyoMatchSource.unmatched);
    });

    test('terrestrial by station name, affiliates to the key station', () {
      expect(mapSource(channelName: 'NHK総合').jkId, 'jk1');
      expect(mapSource(channelName: '読売テレビ').jkId, 'jk4');
      expect(mapSource(channelName: 'TVQ九州放送').jkId, 'jk7');
      expect(mapSource(channelName: '札幌テレビ').jkId, 'jk4');
      expect(mapSource(channelName: '中京テレビ').jkId, 'jk4');
    });

    test('the remote-key fallback reads the channel number', () {
      expect(mapSource(channelNumber: '061').jkId, 'jk6');
      expect(mapSource(channelNumber: '081').jkId, 'jk8');
      expect(extractRemoteControlKeyFromNumber('011'), 11);
      expect(extractRemoteControlKeyFromNumber('061'), 6);
      expect(extractRemoteControlKeyFromNumber(null), isNull);
    });

    test('a manual override wins, and off disables', () {
      final custom = settings.copyWith(
        channelOverrides: const {'name:nhk総合': 'jk9'},
      );
      final overridden = mapSource(channelName: 'NHK総合', withSettings: custom);
      expect(overridden.jkId, 'jk9');
      expect(overridden.source, JikkyoMatchSource.manual);

      final off = settings.copyWith(
        channelOverrides: const {'name:nhk総合': kJikkyoDisabledId},
      );
      final disabled = mapSource(channelName: 'NHK総合', withSettings: off);
      expect(disabled.isDisabled, isTrue);
      expect(disabled.hasChannel, isFalse);
    });

    test('the recorded source resolves through its channel', () {
      final recorded = JikkyoRecordedSource(
        channel: const JikkyoChannelSource(
          bandId: '0/video/LiveTuner/BS',
          serviceId: 141,
          channelName: 'BS日テレ',
        ),
        scheduledStart: DateTime(2026, 12, 1, 19),
        durationSeconds: 3600,
      );
      expect(recorded.channel.resolve(settings).jkId, 'jk141');
    });

    test('the title mismatch check needs two substantial titles', () {
      expect(
        isJikkyoProgramLikelyDifferent(
          nasneTitle: 'ニュースウォッチ9',
          jikkyoTitle: 'ニュースウォッチ9',
        ),
        isFalse,
      );
      expect(
        isJikkyoProgramLikelyDifferent(
          nasneTitle: 'プロ野球中継 巨人対阪神',
          jikkyoTitle: '大河ドラマ 光る君へ 第12回',
        ),
        isTrue,
      );
      expect(
        isJikkyoProgramLikelyDifferent(nasneTitle: '天気', jikkyoTitle: '天気予報'),
        isFalse,
      );
    });
  });

  group('settings', () {
    test('JSON round-trips', () {
      const original = JikkyoSettings(
        opacityPercent: 70,
        textSize: JikkyoTextSizePreset.large,
        speed: JikkyoSpeedPreset.fast,
        maxConcurrentComments: 60,
        avoidSubtitleArea: true,
        liveDelaySeconds: 8,
        manualOffsetSeconds: -15,
        forceWhiteText: true,
        hideFixedComments: true,
        ngWords: ['宣伝', 'spam'],
        channelOverrides: {'sid:123': 'jk6'},
        channelOverrideLabels: {'sid:123': 'テスト局'},
      );
      final restored = JikkyoSettings.fromJsonString(original.toJsonString());
      expect(restored, original);
    });

    test('a field the payload lacks falls back on its own', () {
      final restored = JikkyoSettings.fromJsonString(
        '{"opacityPercent": 50, "ngWords": "not-a-list"}',
      );
      expect(restored.opacityPercent, 50);
      expect(restored.textSize, JikkyoTextSizePreset.normal);
      expect(restored.ngWords, isEmpty);
      expect(restored.liveDelaySeconds, 5);
      expect(JikkyoSettings.fromJsonString('garbage'), JikkyoSettings.defaults);
    });

    test('an out-of-range value falls back; the offset clamps', () {
      final restored = JikkyoSettings.fromJsonString(
        '{"opacityPercent": 101, "manualOffsetSeconds": 999}',
      );
      expect(restored.opacityPercent, JikkyoSettings.defaults.opacityPercent);
      // The detailed opacity slider admits any percentage.
      expect(
        JikkyoSettings.fromJsonString('{"opacityPercent": 33}').opacityPercent,
        33,
      );
      expect(restored.manualOffsetSeconds, 120);
      expect(clampJikkyoManualOffset(-500), -120);
      expect(clampJikkyoManualOffset(30), 30);
    });

    test('detailed display settings round-trip and validate', () {
      const original = JikkyoSettings(
        fontSizePercent: 135,
        speedPercent: 80,
        baseColorValue: 0xFF00FFFF,
        outlineColorValue: 0xFFFF0000,
        outlineWidthTenths: 35,
        maxPerSecond: 3,
        usePosterSize: false,
        usePosterPosition: false,
        maxConcurrentComments: 75,
      );
      expect(JikkyoSettings.fromJsonString(original.toJsonString()), original);
      final restored = JikkyoSettings.fromJsonString(
        '{"fontSizePercent": 999, "speedPercent": 1,'
        ' "outlineWidthTenths": 999, "maxPerSecond": 99,'
        ' "maxConcurrentComments": 3}',
      );
      expect(restored.fontSizePercent, 100);
      expect(restored.speedPercent, 100);
      expect(restored.outlineWidthTenths, jikkyoOutlineWidthAuto);
      expect(restored.maxPerSecond, 0);
      expect(restored.maxConcurrentComments, 40);
      // A payload from before the detailed settings restores
      // to the historical rendering.
      final legacy = JikkyoSettings.fromJsonString('{"opacityPercent": 80}');
      expect(legacy.fontSizePercent, 100);
      expect(legacy.baseColorValue, 0xFFFFFFFF);
      expect(legacy.outlineColorValue, 0xFF000000);
      expect(legacy.maxPerSecond, 0);
      expect(legacy.usePosterSize, isTrue);
      expect(legacy.usePosterPosition, isTrue);
    });

    test('resetDisplay keeps timing, NG words and mappings', () {
      const changed = JikkyoSettings(
        opacityPercent: 30,
        fontSizePercent: 150,
        baseColorValue: 0xFFFF0000,
        maxPerSecond: 2,
        liveDelaySeconds: 10,
        manualOffsetSeconds: 7,
        hideFixedComments: true,
        ngWords: ['宣伝'],
        channelOverrides: {'sid:1': 'jk1'},
      );
      final reset = changed.resetDisplay();
      expect(reset.opacityPercent, JikkyoSettings.defaults.opacityPercent);
      expect(reset.fontSizePercent, 100);
      expect(reset.baseColorValue, 0xFFFFFFFF);
      expect(reset.maxPerSecond, 0);
      expect(reset.liveDelaySeconds, 10);
      expect(reset.manualOffsetSeconds, 7);
      expect(reset.hideFixedComments, isTrue);
      expect(reset.ngWords, ['宣伝']);
      expect(reset.channelOverrides, {'sid:1': 'jk1'});
    });

    test('poster attributes resolve under the detailed settings', () {
      const plain = JikkyoComment(timestampMs: 0, text: 'plain');
      const poster = JikkyoComment(
        timestampMs: 0,
        text: 'poster',
        colorValue: 0xFFFF0000,
        position: JikkyoCommentPosition.ue,
        size: JikkyoCommentSize.big,
      );
      const settings = JikkyoSettings(baseColorValue: 0xFF00FFFF);
      expect(settings.effectiveColorValue(plain), 0xFF00FFFF);
      expect(settings.effectiveColorValue(poster), 0xFFFF0000);
      expect(
        settings.copyWith(forceWhiteText: true).effectiveColorValue(poster),
        0xFF00FFFF,
      );
      final noPoster = settings.copyWith(
        usePosterSize: false,
        usePosterPosition: false,
      );
      expect(noPoster.effectiveSize(poster), JikkyoCommentSize.medium);
      expect(noPoster.effectivePosition(poster), JikkyoCommentPosition.naka);
      expect(settings.effectiveSize(poster), JikkyoCommentSize.big);
      // An explicit white poster colour is still a poster colour.
      final white = JikkyoComment.fromChatJson(
        _chat(content: 'white', mail: 'white'),
      )!;
      expect(white.hasPosterColor, isTrue);
      expect(settings.effectiveColorValue(white), 0xFFFFFFFF);
    });

    test('per-second limiter drops bursts and admits after a second', () {
      final limiter = JikkyoPerSecondLimiter();
      const limited = JikkyoSettings(maxPerSecond: 2);
      expect(limiter.admit(limited, 1000), isTrue);
      expect(limiter.admit(limited, 1100), isTrue);
      expect(limiter.admit(limited, 1200), isFalse);
      expect(limiter.admit(limited, 2001), isTrue);
      expect(limiter.admit(JikkyoSettings.defaults, 2002), isTrue);
      expect(limiter.admit(JikkyoSettings.defaults, 2002), isTrue);
    });

    test('scroll duration and outline width compose', () {
      expect(JikkyoSettings.defaults.scrollDurationSeconds, 5.0);
      expect(
        const JikkyoSettings(speedPercent: 200).scrollDurationSeconds,
        2.5,
      );
      expect(
        JikkyoSettings.defaults.outlineStrokeWidth(40),
        closeTo(5.6, 0.001),
      );
      expect(
        const JikkyoSettings(outlineWidthTenths: 25).outlineStrokeWidth(40),
        2.5,
      );
      expect(
        const JikkyoSettings(outlineWidthTenths: 0).outlineStrokeWidth(40),
        0,
      );
    });

    test('matchesFilter applies NG words and the fixed-comment switch', () {
      final withNg = JikkyoSettings.defaults.copyWith(ngWords: const ['宣伝']);
      JikkyoComment c(String text, {String mail = ''}) =>
          JikkyoComment.fromChatJson(_chat(content: text, mail: mail))!;
      expect(withNg.matchesFilter(c('これは宣伝です')), isFalse);
      expect(withNg.matchesFilter(c('普通のコメント')), isTrue);
      expect(JikkyoSettings.defaults.matchesFilter(c('宣伝')), isTrue);
      final hideFixed = JikkyoSettings.defaults.copyWith(
        hideFixedComments: true,
      );
      expect(hideFixed.matchesFilter(c('上固定', mail: 'ue')), isFalse);
      expect(hideFixed.matchesFilter(c('流れる')), isTrue);
    });
  });

  group('playback controller', () {
    Future<void> flush() async {
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }

    test('live: the delay holds comments back until their moment', () async {
      final base = DateTime(2026, 12, 3, 20);
      final client = _FakeJikkyoClient();
      client.channelsInfo = {
        'jk1': const JikkyoChannelLiveInfo(
          id: 'jk1',
          name: 'NHK総合',
          programPresent: JikkyoProgramInfo(title: 'ニュース'),
          jikkyoForce: 10,
        ),
      };
      final controller = JikkyoPlaybackController(client: client);
      addTearDown(controller.dispose);
      controller.startLive(jkId: 'jk1', initialNasneTitle: 'ニュース');
      await flush();
      expect(controller.jikkyoProgramTitle, 'ニュース');
      client.onConnectionChanged!(true);
      expect(controller.liveConnected, isTrue);

      client.onComment!(_commentAt(base, -6, '少し前'));
      client.onComment!(_commentAt(base, -4, 'そろそろ'));
      client.onComment!(_commentAt(base, -1, '直前'));

      // Clock at base, delay 5s: the moment shown is base-5s;
      // the first poll surfaces only the trailing 1.5s of it.
      final first = controller.pollLiveComments(
        effectivePlaybackClock: base,
        delaySeconds: 5,
      );
      expect(first.map((c) => c.text), ['少し前']);
      // One second on: the next comment's moment arrives.
      final second = controller.pollLiveComments(
        effectivePlaybackClock: base.add(const Duration(seconds: 2)),
        delaySeconds: 5,
      );
      expect(second.map((c) => c.text), ['そろそろ']);
      // The same moment again yields nothing new.
      expect(
        controller.pollLiveComments(
          effectivePlaybackClock: base.add(const Duration(seconds: 2)),
          delaySeconds: 5,
        ),
        isEmpty,
      );
      // A positive manual offset moves comments earlier.
      final shifted = controller.pollLiveComments(
        effectivePlaybackClock: base.add(const Duration(seconds: 2)),
        delaySeconds: 5,
        manualOffsetSeconds: 3,
      );
      expect(shifted.map((c) => c.text), ['直前']);
    });

    test('live: a clock jump surfaces only the trailing moments', () async {
      final base = DateTime(2026, 12, 3, 20);
      final client = _FakeJikkyoClient();
      final controller = JikkyoPlaybackController(client: client);
      addTearDown(controller.dispose);
      controller.startLive(jkId: 'jk1');
      await flush();
      client.onComment!(_commentAt(base, -100, '昔'));
      client.onComment!(_commentAt(base, -41, 'ジャンプ直前'));
      client.onComment!(_commentAt(base, -50, 'ジャンプ圏外'));
      final jumped = controller.pollLiveComments(
        effectivePlaybackClock: base,
        delaySeconds: 40,
      );
      // Target moment is base-40s; only comments within the
      // trailing 1.5s of it surface, the rest is not dumped.
      expect(jumped.map((c) => c.text), ['ジャンプ直前']);
    });

    test(
      'recorded: chunks load, poll in position order, momentum counts',
      () async {
        final start = DateTime(2026, 12, 1, 19);
        final client = _FakeJikkyoClient();
        client.kakologByStartMs[start.millisecondsSinceEpoch] = [
          _commentAt(start, 10, '開始'),
          _commentAt(start, 10, '同時'),
          _commentAt(start, 900, '後半'),
          _commentAt(start, 1500, 'チャンク範囲外'),
        ];
        final controller = JikkyoPlaybackController(client: client);
        addTearDown(controller.dispose);
        controller.startRecorded(
          jkId: 'jk141',
          scheduledStart: start,
          duration: const Duration(minutes: 30),
        );
        await flush();
        // Let the momentum prefetch of the remaining chunk settle.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(client.kakologRequests.first.$1, start);
        expect(
          client.kakologRequests.first.$2,
          start.add(const Duration(seconds: 1200)),
        );
        expect(controller.recordedLoadedAny, isTrue);
        // The out-of-chunk comment is dropped by the range filter.
        expect(controller.totalCommentCount, 3);
        expect(controller.momentumBuckets[0], 2);
        expect(controller.momentumBuckets[30], 1);

        final seen = <String>[];
        for (var t = 0; t <= 902; t += 3) {
          seen.addAll(
            controller
                .pollRecordedComments(position: Duration(seconds: t))
                .map((c) => c.text),
          );
        }
        expect(seen, ['開始', '同時', '後半']);
      },
    );

    test('recorded: a backwards seek replays from the new position', () async {
      final start = DateTime(2026, 12, 1, 19);
      final client = _FakeJikkyoClient();
      client.kakologByStartMs[start.millisecondsSinceEpoch] = [
        _commentAt(start, 10, 'もう一度'),
      ];
      final controller = JikkyoPlaybackController(client: client);
      addTearDown(controller.dispose);
      controller.startRecorded(
        jkId: 'jk1',
        scheduledStart: start,
        duration: const Duration(minutes: 20),
      );
      await flush();
      final first = <String>[];
      for (var t = 0; t <= 12; t += 3) {
        first.addAll(
          controller
              .pollRecordedComments(position: Duration(seconds: t))
              .map((c) => c.text),
        );
      }
      expect(first, ['もう一度']);
      expect(
        controller.pollRecordedComments(position: const Duration(seconds: 5)),
        isEmpty,
      );
      expect(
        controller.pollRecordedComments(position: const Duration(seconds: 8)),
        isEmpty,
      );
      expect(
        controller
            .pollRecordedComments(position: const Duration(seconds: 11))
            .map((c) => c.text),
        ['もう一度'],
      );
    });
  });

  group('policy', () {
    test('the live delay adds the playback buffer', () {
      expect(
        jikkyoLiveDelaySeconds(baseDelaySeconds: 5, playbackBufferSeconds: 0),
        5,
      );
      expect(
        jikkyoLiveDelaySeconds(baseDelaySeconds: 5, playbackBufferSeconds: 30),
        35,
      );
      expect(
        jikkyoLiveDelaySeconds(baseDelaySeconds: 0, playbackBufferSeconds: 60),
        60,
      );
    });

    test('status texts name the channel and the state', () {
      const source = JikkyoChannelSource(channelName: 'NHK総合');
      final match = source.resolve(JikkyoSettings.defaults);
      expect(
        jikkyoLiveStatusText(
          match: match,
          connected: true,
          jikkyoProgramTitle: 'ニュース',
          offsetSeconds: 0,
        ),
        '実況: jk1 NHK総合「ニュース」',
      );
      expect(
        jikkyoLiveStatusText(
          match: match,
          connected: true,
          jikkyoProgramTitle: null,
          offsetSeconds: 0,
        ),
        contains('(接続中)'),
      );
      expect(
        jikkyoLiveStatusText(
          match: match,
          connected: false,
          jikkyoProgramTitle: null,
          offsetSeconds: 0,
        ),
        contains('接続待ち'),
      );
      final unmatched = const JikkyoChannelSource(channelName: '謎の局')
          .resolve(JikkyoSettings.defaults);
      expect(
        jikkyoLiveStatusText(
          match: unmatched,
          connected: false,
          jikkyoProgramTitle: null,
          offsetSeconds: 0,
        ),
        contains('未割当'),
      );
      expect(
        jikkyoRecordedStatusText(
          match: match,
          loadedAny: true,
          totalCommentCount: 42,
          offsetSeconds: 3,
        ),
        '実況: jk1 NHK総合 (過去ログ 42件) / 補正 +3秒',
      );
    });
  });

  group('providers', () {
    Future<void> flush() async {
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }

    test('the switch defaults off and persists', () async {
      final store = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      await flush();
      expect(container.read(jikkyoEnabledProvider), isFalse);
      await container.read(jikkyoEnabledProvider.notifier).set(true);
      expect(container.read(jikkyoEnabledProvider), isTrue);

      final restored = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(restored.dispose);
      restored.read(jikkyoEnabledProvider);
      await flush();
      expect(restored.read(jikkyoEnabledProvider), isTrue);
    });

    test('settings persist and the offset setter clamps', () async {
      final store = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      await flush();
      final notifier = container.read(jikkyoSettingsProvider.notifier);
      await notifier.setManualOffsetSeconds(999);
      expect(container.read(jikkyoSettingsProvider).manualOffsetSeconds, 120);
      await notifier.setChannelOverride('sid:1', 'jk6', label: 'テスト');
      await notifier.addNgWord('宣伝');

      final restored = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(restored.dispose);
      restored.read(jikkyoSettingsProvider);
      await flush();
      final settings = restored.read(jikkyoSettingsProvider);
      expect(settings.manualOffsetSeconds, 120);
      expect(settings.channelOverrides['sid:1'], 'jk6');
      expect(settings.channelOverrideLabels['sid:1'], 'テスト');
      expect(settings.ngWords, ['宣伝']);
    });
  });

  group('overlay', () {
    testWidgets('the overlay paints enqueued comments without error', (
      tester,
    ) async {
      final controller = JikkyoDanmakuController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 640,
              height: 360,
              child: JikkyoDanmakuOverlay(
                settings: JikkyoSettings.defaults,
                controller: controller,
                isPlaying: true,
              ),
            ),
          ),
        ),
      );
      controller.enqueue([
        JikkyoComment(
          timestampMs: DateTime(2026, 12, 3).millisecondsSinceEpoch,
          text: '流れるコメント',
        ),
        JikkyoComment.fromChatJson(_chat(mail: 'ue red', content: '上の固定'))!,
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.byType(JikkyoDanmakuOverlay), findsOneWidget);
    });
  });
}
