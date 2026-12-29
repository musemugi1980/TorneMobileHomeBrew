/// Tests for the continuous-playlist policy
/// (player_playlist_policy.dart, plan 190): protection does
/// not exclude a title from playback, a recording title
/// does, the queue follows the view's order rather than
/// the tap order, and the following-title resolution ends
/// the queue at its last title.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/player_playlist_policy.dart';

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
  group('titleContinuousPlayable', () {
    test('a plain title is playable', () {
      expect(titleContinuousPlayable(_title('1')), isTrue);
      expect(titleContinuousPlayExclusionReason(_title('1')), isNull);
    });

    test('a protected title is playable: protection guards '
        'deletion, not watching', () {
      final title = _title('2', protect: true);
      expect(titleContinuousPlayable(title), isTrue);
      expect(titleContinuousPlayExclusionReason(title), isNull);
    });

    test('a recording title is excluded, with its reason', () {
      final title = _title('3', recording: true);
      expect(titleContinuousPlayable(title), isFalse);
      expect(
        titleContinuousPlayExclusionReason(title),
        '録画中のタイトルは連続再生の対象外です',
      );
    });
  });

  group('continuousPlaylistQueue', () {
    final view = [_title('1'), _title('2', protect: true), _title('3')];

    test('follows the view order, not the selection order', () {
      // Tapped in reverse: 3 first, then 1, then 2.
      final queue = continuousPlaylistQueue(
        view: view,
        selectedIds: {'3', '1', '2'},
      );
      expect(queue.map((t) => t.id), ['1', '2', '3']);
    });

    test('takes only the selected titles', () {
      final queue = continuousPlaylistQueue(view: view, selectedIds: {'3'});
      expect(queue.map((t) => t.id), ['3']);
    });

    test('a selected title outside the view is not queued', () {
      final queue = continuousPlaylistQueue(
        view: view,
        selectedIds: {'1', '9'},
      );
      expect(queue.map((t) => t.id), ['1']);
    });

    test('a recording title never joins, even when selected', () {
      final withRecording = [_title('1'), _title('4', recording: true)];
      final queue = continuousPlaylistQueue(
        view: withRecording,
        selectedIds: {'1', '4'},
      );
      expect(queue.map((t) => t.id), ['1']);
    });

    test('an empty selection queues nothing', () {
      expect(continuousPlaylistQueue(view: view, selectedIds: {}), isEmpty);
    });
  });

  group('continuousPlaylistFollowing', () {
    final queue = [_title('1'), _title('2'), _title('3')];

    test('resolves the next title in the queue', () {
      expect(continuousPlaylistFollowing(queue, queue[0])?.id, '2');
      expect(continuousPlaylistFollowing(queue, queue[1])?.id, '3');
    });

    test('the last title has no following title: the viewing ends', () {
      expect(continuousPlaylistFollowing(queue, queue[2]), isNull);
    });

    test('a title outside the queue has no following title', () {
      expect(continuousPlaylistFollowing(queue, _title('9')), isNull);
    });
  });
}
