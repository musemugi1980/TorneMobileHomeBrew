import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/recurring_schedule.dart';
import 'package:tmhb/core/core.dart';

void main() {
  group('recurrenceConditionId (plan 200 / 201)', () {
    // Noon JST on a Thursday, the weekday measured in plan 200.
    final thursday = DateTime.parse('2026-12-10T12:00:00+09:00');

    test('once sends the empty server default', () {
      expect(recurrenceConditionId(ScheduleRecurrence.once, thursday), '');
    });

    test('daily and the weekday spans are fixed values', () {
      expect(recurrenceConditionId(ScheduleRecurrence.daily, thursday), 'd');
      expect(
        recurrenceConditionId(ScheduleRecurrence.weekdays, thursday),
        'w15',
      );
      expect(
        recurrenceConditionId(ScheduleRecurrence.mondayToSaturday, thursday),
        'w16',
      );
    });

    test('weekly follows the programme weekday, Monday w1 to Sunday w7', () {
      // 2026-12-07 is a Monday; the week runs to Sunday 2026-12-13.
      for (var i = 0; i < 7; i++) {
        final day = DateTime.parse(
          '2026-12-${(7 + i).toString().padLeft(2, '0')}T12:00:00+09:00',
        );
        expect(
          recurrenceConditionId(ScheduleRecurrence.weekly, day),
          'w${i + 1}',
          reason: 'day ${7 + i}',
        );
      }
    });

    test('the weekly weekday is the JST one, not the UTC one', () {
      // 2026-12-07T00:30+09:00 is Monday in JST but still
      // Sunday in UTC; the device lives on the JST wall clock.
      final start = DateTime.parse('2026-12-07T00:30:00+09:00');
      expect(recurrenceConditionId(ScheduleRecurrence.weekly, start), 'w1');
    });
  });

  group('recurrenceOfConditionId', () {
    test('reads back every recurrence value', () {
      expect(recurrenceOfConditionId('d'), ScheduleRecurrence.daily);
      expect(recurrenceOfConditionId('w15'), ScheduleRecurrence.weekdays);
      expect(
        recurrenceOfConditionId('w16'),
        ScheduleRecurrence.mondayToSaturday,
      );
      for (var day = 1; day <= 7; day++) {
        expect(recurrenceOfConditionId('w$day'), ScheduleRecurrence.weekly);
      }
    });

    test('one-off and unrecognised values are not recurrences', () {
      for (final value in ['', '1', 'w0', 'w8', 'w17', 'w', 'x', 'D']) {
        expect(recurrenceOfConditionId(value), isNull, reason: value);
        expect(isRecurrenceConditionId(value), isFalse, reason: value);
      }
    });
  });

  group('labels', () {
    test('choice labels follow the official app', () {
      expect(recurrenceLabel(ScheduleRecurrence.once), '一回録画');
      expect(recurrenceLabel(ScheduleRecurrence.daily), '毎日');
      expect(recurrenceLabel(ScheduleRecurrence.weekdays), '月〜金');
      expect(recurrenceLabel(ScheduleRecurrence.mondayToSaturday), '月〜土');
      expect(recurrenceLabel(ScheduleRecurrence.weekly), '毎週');
    });

    test('condition labels name the listed entry rule', () {
      expect(recurrenceConditionLabel('d'), '毎日');
      expect(recurrenceConditionLabel('w15'), '月〜金');
      expect(recurrenceConditionLabel('w16'), '月〜土');
      expect(recurrenceConditionLabel('w4'), '毎週');
      expect(recurrenceConditionLabel('1'), '');
      expect(recurrenceConditionLabel(''), '');
    });

    test('an unmeasured condition id reads as undetermined, '
        'not as a one-off (plan 203)', () {
      for (final value in ['w0', 'w8', 'w17', 'x', 'D', 'm1']) {
        expect(recurrenceConditionLabel(value), '条件不明', reason: value);
      }
    });
  });

  group('conditionIdKindOf (plan 203)', () {
    test('the server default is a known one-off', () {
      expect(conditionIdKindOf(''), ConditionIdKind.oneOff);
      expect(conditionIdKindOf('1'), ConditionIdKind.oneOff);
    });

    test('every measured recurrence value is a recurrence', () {
      for (final value in ['d', 'w15', 'w16']) {
        expect(conditionIdKindOf(value), ConditionIdKind.recurrence);
      }
      for (var day = 1; day <= 7; day++) {
        expect(conditionIdKindOf('w$day'), ConditionIdKind.recurrence);
      }
    });

    test('anything else is unknown, never silently a one-off', () {
      for (final value in ['w0', 'w8', 'w14', 'w17', 'w', 'x', 'D', '2']) {
        expect(conditionIdKindOf(value), ConditionIdKind.unknown, reason: value);
        expect(isUnknownConditionId(value), isTrue, reason: value);
      }
      expect(isUnknownConditionId('1'), isFalse);
      expect(isUnknownConditionId('w4'), isFalse);
    });
  });
}
