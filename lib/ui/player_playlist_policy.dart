/// Continuous playback of a viewer-chosen set of recorded
/// titles (owner request, 2026-12-06; plan 190): the viewer
/// multi-selects titles in the recorded list and plays them
/// back to back, in list order, at the playback rate in
/// force.
///
/// How this differs from the neighbours it sits between:
///
/// - Next-episode autoplay (plan 179.3) advances within one
///   series, resolved from the grouping. A playlist is the
///   viewer's explicit choice instead: any titles, in the
///   order the list shows them, with no series judgement.
///   While a playlist is playing it takes precedence — the
///   queue is what advances, and the series' next episode
///   is not appended after the queue's last title. When the
///   last queued title ends, the viewing simply ends (no
///   loop, no fall-through to autoplay).
/// - Multi-selection began as the bulk deletion's picking
///   UI (plan 178.3). The selection itself is now shared
///   (see title_selection_policy): the two actions disagree
///   only about what a selected title may undergo, and each
///   validates its own rule at its own start. Deletion keeps
///   excluding protected titles (at execution, reported as
///   skipped); a playlist includes them — protection guards
///   against deletion, not against watching. A title still
///   being recorded is the one exclusion both share, and it
///   is enforced at selection time: a recording has no fixed
///   length and no speed control, and its playback is the
///   separate chase path from the detail view, so it cannot
///   take part in a queue whose promise is back-to-back
///   finished recordings at a steady rate.
///
/// Order: the queue is the selected titles in the order of
/// the view in force when playback starts (the filter and
/// sort the viewer is looking at), snapshotted at the start
/// so a list refresh mid-viewing cannot reorder a queue
/// already playing. Selection (tap) order is deliberately
/// not used: the selection carries no visible numbering, so
/// the viewer could not check or predict a tap-ordered
/// queue, while the list order is on screen. Selected
/// titles the current view no longer shows are not queued.
///
/// Each queued title starts at its head: a playlist is a
/// fresh viewing of each title, like next-episode autoplay,
/// and never resumes. A title that cannot be started when
/// its turn comes (no playable res, the engine refusing)
/// stops the advance, exactly as a failed next episode
/// does; the finished titles before it stand as watched.
///
/// What carries across a title switch is what the player
/// screen itself holds or re-applies at every open: the
/// playback rate (re-applied explicitly after each open —
/// see player_screen), the volume and mute (persisted, and
/// re-applied at open), the subtitle on/off choice, and the
/// deinterlace mode. What does not carry: a specific audio
/// track choice (mpv re-selects, as on a next-episode
/// switch) and chapters (loaded per viewing, as before).
library;

import '../core/models/title.dart';

/// Whether [title] may take part in a continuous playlist:
/// a finished recording only. Protection does not exclude
/// a title (see the library comment); a title still being
/// recorded does.
bool titleContinuousPlayable(RecordedTitle title) => !title.recordingFlag;

/// Why [title] cannot take part in a continuous playlist,
/// in viewer terms, or null when it can.
String? titleContinuousPlayExclusionReason(RecordedTitle title) {
  if (title.recordingFlag) {
    return '録画中のタイトルは連続再生の対象外です';
  }
  return null;
}

/// The playlist queue: the titles of [view] (the list in
/// the order the viewer sees it) that are both selected
/// and playable, in view order. Selected titles absent
/// from [view] are not queued (see the library comment).
List<RecordedTitle> continuousPlaylistQueue({
  required List<RecordedTitle> view,
  required Set<String> selectedIds,
}) => [
  for (final title in view)
    if (selectedIds.contains(title.id) && titleContinuousPlayable(title))
      title,
];

/// The title that follows [current] in [queue], or null
/// when [current] is the queue's last title (or not in it
/// at all): the viewing then ends with [current].
RecordedTitle? continuousPlaylistFollowing(
  List<RecordedTitle> queue,
  RecordedTitle current,
) {
  final index = queue.indexWhere((title) => title.id == current.id);
  if (index < 0 || index + 1 >= queue.length) return null;
  return queue[index + 1];
}
