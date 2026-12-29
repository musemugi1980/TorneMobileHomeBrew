/// Multi-selection and bulk deletion of recorded titles
/// (adopted from nullpon19's fork): which titles a bulk
/// deletion may take, and how the confirmation names its
/// targets.
///
/// The exclusion rule is the unit's own protection
/// applied ahead of time, the same rule the single-title
/// deletion has always enforced up front (plan 86.3): a
/// protected title is the unit's guard against accidental
/// deletion, and a title still being recorded is not a
/// finished recording. Neither can be selected for a
/// bulk deletion at all — the refusal is not deferred to
/// a per-title failure at delete time. A title can still
/// become protected between the selection and the
/// deletion (another client can set it); the delete flow
/// treats that refusal per title and reports it, like the
/// single deletion does (plan 98).
library;

import '../core/core.dart';

/// Whether [title] may be selected for a bulk deletion:
/// neither protected nor still recording (see the
/// library comment).
bool titleBulkDeletable(RecordedTitle title) =>
    !title.protectFlag && !title.recordingFlag;

/// Why [title] cannot be selected for a bulk deletion,
/// in viewer terms, or null when it can. Recording wins
/// over protection: a title being recorded is the more
/// immediate fact.
String? titleBulkDeleteExclusionReason(RecordedTitle title) {
  if (title.recordingFlag) return '録画中のタイトルは一括削除の対象外です';
  if (title.protectFlag) return '保護されているタイトルは一括削除の対象外です';
  return null;
}

/// Whether [title] may be picked in multi-selection at
/// all. Selection is shared between the bulk deletion and
/// continuous playback (plan 190), and the one exclusion
/// both actions agree on is a title still being recorded:
/// it is not a finished recording, so it can neither be
/// deleted in bulk nor queued for back-to-back playback.
/// Protection is NOT a selection exclusion — it guards
/// deletion only, so a protected title can be selected and
/// then takes part in playback, while the deletion flow
/// keeps excluding it at its own execution (reported as
/// skipped, never silently dropped).
bool titleSelectionEligible(RecordedTitle title) => !title.recordingFlag;

/// Why [title] cannot be picked in multi-selection, in
/// viewer terms, or null when it can.
String? titleSelectionExclusionReason(RecordedTitle title) {
  if (title.recordingFlag) return '録画中のタイトルは選択できません';
  return null;
}

/// How many titles the bulk-deletion confirmation names
/// individually before it counts the rest: every target
/// is named up to this many, so the viewer confirms
/// exactly what will be deleted, and a long list stays
/// readable.
const int bulkDeleteMaxNamedTargets = 10;

/// The target list of a bulk-deletion confirmation: one
/// named line per target, up to
/// [bulkDeleteMaxNamedTargets], then a counted remainder
/// line. Every target is either named or counted — the
/// confirmation never hides a target entirely.
String bulkDeleteTargetSummary(
  List<RecordedTitle> targets, {
  int maxNames = bulkDeleteMaxNamedTargets,
}) {
  final lines = <String>[
    for (final title in targets.take(maxNames)) '・${title.title}',
  ];
  if (targets.length > maxNames) {
    lines.add('ほか ${targets.length - maxNames} 件');
  }
  return lines.join('\n');
}

/// The bulk-deletion confirmation's message: the count,
/// the named targets (see [bulkDeleteTargetSummary]),
/// and the irreversibility note the single-title
/// confirmation has always carried.
String bulkDeleteConfirmMessage(List<RecordedTitle> targets) =>
    '次の ${targets.length} 件を削除しますか？\n'
    '${bulkDeleteTargetSummary(targets)}\n'
    '削除した録画は元に戻せません。';
