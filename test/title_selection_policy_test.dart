/// Tests for the bulk-deletion selection policy
/// (title_selection_policy.dart): protected and recording
/// titles are excluded up front, and the confirmation
/// names its targets — every target named or counted,
/// never hidden.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/title_selection_policy.dart';

RecordedTitle _title(
  String id, {
  bool protect = false,
  bool recording = false,
}) => RecordedTitle(
  id: id,
  title: '番組$id',
  protectFlag: protect,
  recordingFlag: recording,
);

void main() {
  group('titleBulkDeletable', () {
    test('a plain title is deletable', () {
      expect(titleBulkDeletable(_title('1')), isTrue);
      expect(titleBulkDeleteExclusionReason(_title('1')), isNull);
    });

    test('a protected title is excluded, with its reason', () {
      final title = _title('2', protect: true);
      expect(titleBulkDeletable(title), isFalse);
      expect(titleBulkDeleteExclusionReason(title), '保護されているタイトルは一括削除の対象外です');
    });

    test('a recording title is excluded, with its reason', () {
      final title = _title('3', recording: true);
      expect(titleBulkDeletable(title), isFalse);
      expect(titleBulkDeleteExclusionReason(title), '録画中のタイトルは一括削除の対象外です');
    });

    test('recording wins over protection when both are set', () {
      final title = _title('4', protect: true, recording: true);
      expect(titleBulkDeleteExclusionReason(title), '録画中のタイトルは一括削除の対象外です');
    });
  });

  group('titleSelectionEligible', () {
    test('plain and protected titles can be selected', () {
      // Selection is shared with continuous playback
      // (plan 190): protection guards deletion only, so a
      // protected title joins the selection and the
      // deletion flow excludes it at its own execution.
      expect(titleSelectionEligible(_title('1')), isTrue);
      expect(titleSelectionEligible(_title('2', protect: true)), isTrue);
      expect(titleSelectionExclusionReason(_title('2', protect: true)), isNull);
    });

    test('a recording title cannot be selected, with its reason', () {
      final title = _title('3', recording: true);
      expect(titleSelectionEligible(title), isFalse);
      expect(titleSelectionExclusionReason(title), '録画中のタイトルは選択できません');
    });
  });

  group('bulkDeleteTargetSummary', () {
    test('names every target when the list is short', () {
      final summary = bulkDeleteTargetSummary([_title('1'), _title('2')]);
      expect(summary, '・番組1\n・番組2');
    });

    test('names up to the cap and counts the rest', () {
      final targets = [for (var i = 1; i <= 13; i++) _title('$i')];
      final summary = bulkDeleteTargetSummary(targets);
      final lines = summary.split('\n');
      expect(lines, hasLength(11));
      expect(lines.first, '・番組1');
      expect(lines[9], '・番組10');
      expect(lines.last, 'ほか 3 件');
      // No target is hidden entirely: 10 named + 3 counted.
      expect(10 + 3, targets.length);
    });
  });

  group('bulkDeleteConfirmMessage', () {
    test('carries the count, the names and the warning', () {
      final message = bulkDeleteConfirmMessage([_title('1'), _title('2')]);
      expect(message, contains('次の 2 件を削除しますか？'));
      expect(message, contains('・番組1'));
      expect(message, contains('・番組2'));
      expect(message, contains('削除した録画は元に戻せません。'));
    });
  });
}
