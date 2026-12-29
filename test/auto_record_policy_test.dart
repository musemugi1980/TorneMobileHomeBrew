import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/auto_record_policy.dart';

const _channel = Channel(
  broadcastingType: 2,
  networkId: 32736,
  transportStreamId: 32736,
  serviceId: 1024,
  serviceType: 1,
  channelNumber: 1,
  serviceName: 'テスト放送',
);

const _otherChannel = Channel(
  broadcastingType: 2,
  networkId: 32736,
  transportStreamId: 32736,
  serviceId: 1025,
  serviceType: 1,
  channelNumber: 2,
  serviceName: '別放送',
);

/// 2026-12-07 is a Monday. 12:00 UTC is 21:00 JST.
EpgEvent _event({
  String title = '夜の映画スペシャル',
  int genre = 6,
  DateTime? start,
  int eventId = 42,
}) => EpgEvent(
  eventId: eventId,
  start: start ?? DateTime.utc(2026, 12, 7, 12),
  duration: const Duration(hours: 2),
  title: title,
  genreLevel1: genre,
);

AutoRecordRule _rule({
  String keyword = '映画',
  List<String> exclude = const [],
  int? genre,
  String? channelKey,
  Set<int> weekdays = const {},
  int? startMinutes,
  int? endMinutes,
  bool onceOnly = false,
}) => AutoRecordRule(
  id: 'r1',
  keyword: keyword,
  excludeKeywords: exclude,
  genreLevel1: genre,
  channelKey: channelKey,
  weekdays: weekdays,
  startMinutes: startMinutes,
  endMinutes: endMinutes,
  onceOnly: onceOnly,
);

void main() {
  group('matching', () {
    test('keyword hits title case-insensitively', () {
      expect(
        autoRecordRuleMatches(
          _rule(keyword: 'MOVIE'),
          _channel,
          _event(title: 'Movie Night'),
        ),
        isTrue,
      );
      expect(
        autoRecordRuleMatches(_rule(), _channel, _event(title: 'ドラマ')),
        isFalse,
      );
    });

    test('empty keyword matches everything', () {
      expect(
        autoRecordRuleMatches(
          _rule(keyword: ''),
          _channel,
          _event(title: '何でも'),
        ),
        isTrue,
      );
    });

    test('exclusion keyword rejects even when keyword hits', () {
      final rule = _rule(exclude: ['再放送']);
      expect(
        autoRecordRuleMatches(rule, _channel, _event(title: '映画スペシャル (再放送)')),
        isFalse,
      );
      expect(autoRecordRuleMatches(rule, _channel, _event()), isTrue);
    });

    test('genre narrows the match', () {
      final rule = _rule(genre: 1);
      expect(autoRecordRuleMatches(rule, _channel, _event(genre: 6)), isFalse);
      expect(autoRecordRuleMatches(rule, _channel, _event(genre: 1)), isTrue);
    });

    test('channel narrows the match by schedule channel key', () {
      const key = '2:32736:32736:1024';
      final rule = _rule(channelKey: key);
      expect(autoRecordRuleMatches(rule, _channel, _event()), isTrue);
      expect(autoRecordRuleMatches(rule, _otherChannel, _event()), isFalse);
    });

    test('weekday uses the JST start day (Monday)', () {
      expect(
        autoRecordRuleMatches(_rule(weekdays: {1}), _channel, _event()),
        isTrue,
      );
      expect(
        autoRecordRuleMatches(_rule(weekdays: {2}), _channel, _event()),
        isFalse,
      );
    });

    test('time window uses the JST start time, end exclusive', () {
      // Event starts 21:00 JST.
      expect(
        autoRecordRuleMatches(
          _rule(startMinutes: 20 * 60, endMinutes: 22 * 60),
          _channel,
          _event(),
        ),
        isTrue,
      );
      expect(
        autoRecordRuleMatches(
          _rule(startMinutes: 21 * 60, endMinutes: 21 * 60 + 1),
          _channel,
          _event(),
        ),
        isTrue,
      );
      expect(
        autoRecordRuleMatches(
          _rule(startMinutes: 19 * 60, endMinutes: 21 * 60),
          _channel,
          _event(),
        ),
        isFalse,
      );
    });

    test('a window wrapping midnight matches late night', () {
      final late = _event(
        start: DateTime.utc(2026, 12, 7, 14, 30),
      ); // 23:30 JST
      final rule = _rule(startMinutes: 23 * 60, endMinutes: 1 * 60);
      expect(autoRecordRuleMatches(rule, _channel, late), isTrue);
      expect(autoRecordRuleMatches(rule, _channel, _event()), isFalse);
    });
  });

  group('candidate', () {
    test('carries event id, network id and rule quality', () {
      final candidate = autoRecordCandidate(
        _rule().copyWith(qualityMode: 230),
        _channel,
        _event(),
      );
      expect(candidate.eventId, 42);
      expect(candidate.networkId, 32736);
      expect(candidate.desiredQualityMode, 230);
      expect(candidate.channel.serviceId, 1024);
      expect(candidate.channel.channelType, 2);
      expect(candidate.durationSeconds, 7200);
    });
  });

  group('persistence', () {
    test('round-trips through JSON', () {
      final rules = [
        _rule(
          exclude: ['再放送'],
          genre: 6,
          weekdays: {1, 3},
          startMinutes: 1200,
          endMinutes: 60,
          onceOnly: true,
        ),
      ];
      final parsed = tryParseAutoRecordRules(encodeAutoRecordRules(rules));
      expect(parsed, hasLength(1));
      final rule = parsed!.single;
      expect(rule.keyword, '映画');
      expect(rule.excludeKeywords, ['再放送']);
      expect(rule.genreLevel1, 6);
      expect(rule.weekdays, {1, 3});
      expect(rule.startMinutes, 1200);
      expect(rule.endMinutes, 60);
      expect(rule.onceOnly, isTrue);
    });

    test('empty storage parses to an empty list, corrupt to null', () {
      expect(tryParseAutoRecordRules(null), isEmpty);
      expect(tryParseAutoRecordRules(''), isEmpty);
      expect(tryParseAutoRecordRules('not json'), isNull);
      expect(tryParseAutoRecordRules('{"a":1}'), isNull);
    });

    test('entries without an id are dropped, others survive', () {
      final parsed = tryParseAutoRecordRules(
        '[{"name":"no id"},{"id":"x","keyword":"a","weekdays":[1,9,"3"]}]',
      );
      expect(parsed, hasLength(1));
      expect(parsed!.single.id, 'x');
      expect(parsed.single.weekdays, {1, 3});
    });

    test('consumed record round-trips and degrades to empty', () {
      const consumed = {'r1': '2:1:1:1:42:2026-12-07'};
      expect(
        parseAutoRecordConsumed(encodeAutoRecordConsumed(consumed)),
        consumed,
      );
      expect(parseAutoRecordConsumed('broken'), isEmpty);
      expect(parseAutoRecordConsumed(null), isEmpty);
    });
  });
}
