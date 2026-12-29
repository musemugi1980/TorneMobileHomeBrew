/// Windows mini-player presentation (plan 185 supplement,
/// adopted from tak's KAI derivative).
///
/// The playback session and player stay exactly where they are;
/// only the top-level window shrinks. This file carries the
/// picture geometry used to scale the Jikkyo overlay and the
/// compact control bar shown in place of the stock controls.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The normal-window picture size captured before entering mini
/// mode, used as the Jikkyo text scaling reference.
class MiniPlayerReference {
  const MiniPlayerReference({
    required this.normalPictureHeight,
    required this.normalOverlayHeight,
  });

  final double normalPictureHeight;
  final double normalOverlayHeight;

  double scaleFor(double pictureHeight) =>
      pictureHeight.isFinite &&
          pictureHeight > 0 &&
          normalPictureHeight.isFinite &&
          normalPictureHeight > 0
      ? pictureHeight / normalPictureHeight
      : 1.0;
}

/// The contain-fitted video rectangle inside [viewport], matching
/// media_kit's default BoxFit.contain presentation.
Rect miniPlayerVideoRect(Size viewport, double mediaAspect) {
  if (!viewport.isFinite || viewport.width <= 0 || viewport.height <= 0) {
    return Offset.zero & viewport;
  }
  final aspect = mediaAspect.isFinite && mediaAspect > 0
      ? mediaAspect
      : 16.0 / 9.0;
  final width = math.min(viewport.width, viewport.height * aspect);
  final height = width / aspect;
  return Alignment.center.inscribe(Size(width, height), Offset.zero & viewport);
}

/// Compact controls for the mini window: drag handle, transport,
/// volume, Jikkyo, pin and return-to-normal actions.
class MiniPlayerControls extends StatelessWidget {
  const MiniPlayerControls({
    super.key,
    required this.playing,
    required this.volume,
    required this.muted,
    required this.jikkyoAvailable,
    required this.jikkyoOn,
    required this.pinned,
    required this.live,
    required this.onTogglePlay,
    required this.onVolume,
    required this.onVolumeEnd,
    required this.onToggleMute,
    required this.onToggleJikkyo,
    required this.onPrevious,
    required this.onNext,
    required this.onTogglePinned,
    required this.onExit,
    required this.onDrag,
  });

  final bool playing;
  final double volume;
  final bool muted;
  final bool jikkyoAvailable;
  final bool jikkyoOn;
  final bool pinned;
  final bool live;
  final VoidCallback onTogglePlay;
  final ValueChanged<double> onVolume;
  final VoidCallback onVolumeEnd;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleJikkyo;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onTogglePinned;
  final VoidCallback onExit;
  final VoidCallback onDrag;

  @override
  Widget build(BuildContext context) {
    final displayVolume = volume.clamp(0.0, 100.0).toDouble();

    Widget button({
      required String tooltip,
      required IconData icon,
      required VoidCallback? onPressed,
      bool active = false,
    }) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        constraints: const BoxConstraints.tightFor(width: 30, height: 32),
        padding: EdgeInsets.zero,
        iconSize: 19,
        color: active ? Colors.cyanAccent : Colors.white,
        disabledColor: Colors.white38,
        icon: Icon(icon),
      );
    }

    return Stack(
      children: [
        Positioned(
          top: 2,
          left: 36,
          right: 36,
          height: 24,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => onDrag(),
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: Tooltip(
                message: 'ドラッグで移動',
                child: Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white70,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 4,
          right: 4,
          bottom: 4,
          child: Center(
            child: Material(
              color: const Color(0xD9111826),
              borderRadius: BorderRadius.circular(9),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    button(
                      tooltip: playing ? '一時停止' : '再生',
                      icon: playing ? Icons.pause : Icons.play_arrow,
                      onPressed: onTogglePlay,
                    ),
                    button(
                      tooltip: muted ? 'ミュート解除' : 'ミュート',
                      icon: muted || displayVolume == 0
                          ? Icons.volume_off
                          : Icons.volume_up,
                      onPressed: onToggleMute,
                    ),
                    SizedBox(
                      width: 96,
                      height: 32,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 10,
                          ),
                          activeTrackColor: Colors.lightBlueAccent,
                          inactiveTrackColor: Colors.white24,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          key: const ValueKey('mini-player-volume-slider'),
                          value: displayVolume,
                          max: 100,
                          onChanged: onVolume,
                          onChangeEnd: (_) => onVolumeEnd(),
                          semanticFormatterCallback: (value) =>
                              '音量 ${value.round()}％',
                        ),
                      ),
                    ),
                    if (jikkyoAvailable)
                      button(
                        tooltip: jikkyoOn ? 'ニコニコ実況をオフ' : 'ニコニコ実況をオン',
                        icon: jikkyoOn ? Icons.forum : Icons.forum_outlined,
                        onPressed: onToggleJikkyo,
                        active: jikkyoOn,
                      ),
                    button(
                      tooltip: live ? '前のチャンネル' : '前のチャプター',
                      icon: Icons.skip_previous,
                      onPressed: onPrevious,
                    ),
                    button(
                      tooltip: live ? '次のチャンネル' : '次のチャプター',
                      icon: Icons.skip_next,
                      onPressed: onNext,
                    ),
                    button(
                      tooltip: pinned ? '最前面の固定を解除' : '最前面に固定',
                      icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      onPressed: onTogglePinned,
                      active: pinned,
                    ),
                    button(
                      tooltip: '通常プレイヤーに戻る',
                      icon: Icons.open_in_full,
                      onPressed: onExit,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
