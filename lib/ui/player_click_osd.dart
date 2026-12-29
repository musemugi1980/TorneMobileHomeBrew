/// Windows click-to-toggle player OSD (plan 185 supplement,
/// adopted from tak's KAI derivative).
///
/// The stock desktop controls appear on mouse hover. When this
/// mode is enabled, hover does nothing: clicking the picture
/// toggles a compact operation menu, and clicking the picture
/// again (or leaving the window) hides it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

String formatPlayerOsdTime(Duration value) {
  final total = math.max(0, value.inSeconds);
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

class PlayerClickOsd extends StatefulWidget {
  const PlayerClickOsd({
    super.key,
    required this.playingStream,
    required this.positionStream,
    required this.durationStream,
    required this.initialPlaying,
    required this.initialPosition,
    required this.initialDuration,
    required this.onTogglePlay,
    required this.live,
    required this.chapters,
    required this.seekable,
    required this.volume,
    required this.muted,
    required this.jikkyoAvailable,
    required this.jikkyoOn,
    required this.isFullscreen,
    required this.onSkip,
    required this.onChapter,
    required this.onSeek,
    required this.onPrevious,
    required this.onNext,
    required this.onVolume,
    required this.onVolumeEnd,
    required this.onToggleMute,
    required this.onToggleJikkyo,
    required this.onMiniPlayer,
    required this.onToggleFullscreen,
  });

  final Stream<bool> playingStream;
  final Stream<Duration> positionStream;
  final Stream<Duration> durationStream;
  final bool initialPlaying;
  final Duration initialPosition;
  final Duration initialDuration;
  final VoidCallback onTogglePlay;
  final bool live;
  final List<Duration> chapters;
  final ValueListenable<bool> seekable;
  final double volume;
  final bool muted;
  final bool jikkyoAvailable;
  final bool jikkyoOn;
  final bool isFullscreen;
  final ValueChanged<Duration> onSkip;
  final ValueChanged<bool> onChapter;
  final ValueChanged<Duration> onSeek;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<double> onVolume;
  final VoidCallback onVolumeEnd;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleJikkyo;
  final VoidCallback? onMiniPlayer;
  final VoidCallback onToggleFullscreen;

  @override
  State<PlayerClickOsd> createState() => _PlayerClickOsdState();
}

class _PlayerClickOsdState extends State<PlayerClickOsd> {
  Timer? _hideTimer;
  bool _visible = false;
  double? _dragSeconds;

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _poke() {
    _hideTimer?.cancel();
    if (!_visible) return;
    _hideTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  void _toggle() {
    setState(() => _visible = !_visible);
    _poke();
  }

  void _hide() {
    _hideTimer?.cancel();
    if (_visible && mounted) setState(() => _visible = false);
  }

  Widget _button({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    bool active = false,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed == null
          ? null
          : () {
              onPressed();
              _poke();
            },
      constraints: const BoxConstraints.tightFor(width: 38, height: 38),
      padding: EdgeInsets.zero,
      iconSize: 23,
      color: active ? Colors.cyanAccent : Colors.white,
      disabledColor: Colors.white38,
      icon: Icon(icon),
    );
  }

  Widget _seekBar(Duration position, Duration duration) {
    final maxSeconds = math.max(1.0, duration.inMilliseconds / 1000.0);
    final currentSeconds = (_dragSeconds ?? position.inMilliseconds / 1000.0)
        .clamp(0.0, maxSeconds)
        .toDouble();
    return ValueListenableBuilder<bool>(
      valueListenable: widget.seekable,
      builder: (context, seekable, _) {
        final enabled = seekable && duration > Duration.zero;
        return Stack(
          alignment: Alignment.center,
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                activeTrackColor: Colors.redAccent,
                inactiveTrackColor: Colors.white30,
                thumbColor: Colors.redAccent,
                disabledActiveTrackColor: Colors.white38,
                disabledInactiveTrackColor: Colors.white24,
                disabledThumbColor: Colors.white54,
              ),
              child: Slider(
                key: const ValueKey('click-osd-seek-slider'),
                value: currentSeconds,
                max: maxSeconds,
                onChanged: enabled
                    ? (value) {
                        setState(() => _dragSeconds = value);
                        _poke();
                      }
                    : null,
                onChangeEnd: enabled
                    ? (value) {
                        setState(() => _dragSeconds = null);
                        widget.onSeek(
                          Duration(milliseconds: (value * 1000).round()),
                        );
                        _poke();
                      }
                    : null,
              ),
            ),
            if (duration > Duration.zero)
              Positioned.fill(
                child: IgnorePointer(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      const horizontalPadding = 24.0;
                      final width = math.max(
                        0.0,
                        constraints.maxWidth - horizontalPadding * 2,
                      );
                      return Stack(
                        children: [
                          for (final chapter in widget.chapters)
                            if (chapter > Duration.zero && chapter < duration)
                              Positioned(
                                left:
                                    horizontalPadding +
                                    width *
                                        chapter.inMilliseconds /
                                        duration.inMilliseconds -
                                    1,
                                top: constraints.maxHeight / 2 - 5,
                                child: Container(
                                  width: 2,
                                  height: 10,
                                  color: Colors.white,
                                ),
                              ),
                        ],
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _menu() {
    final displayVolume = widget.volume.clamp(0.0, 100.0).toDouble();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _poke,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Color(0xCC000000)],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 28, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.live)
                StreamBuilder<Duration>(
                  stream: widget.positionStream,
                  initialData: widget.initialPosition,
                  builder: (context, positionSnapshot) {
                    return StreamBuilder<Duration>(
                      stream: widget.durationStream,
                      initialData: widget.initialDuration,
                      builder: (context, durationSnapshot) {
                        final position = positionSnapshot.data ?? Duration.zero;
                        final duration = durationSnapshot.data ?? Duration.zero;
                        return Row(
                          children: [
                            Text(
                              formatPlayerOsdTime(position),
                              style: const TextStyle(color: Colors.white),
                            ),
                            Expanded(child: _seekBar(position, duration)),
                            Text(
                              formatPlayerOsdTime(duration),
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StreamBuilder<bool>(
                    stream: widget.playingStream,
                    initialData: widget.initialPlaying,
                    builder: (context, snapshot) {
                      final playing = snapshot.data ?? false;
                      return _button(
                        tooltip: playing ? '一時停止' : '再生',
                        icon: playing ? Icons.pause : Icons.play_arrow,
                        onPressed: widget.onTogglePlay,
                      );
                    },
                  ),
                  if (widget.live) ...[
                    _button(
                      tooltip: '前のチャンネル',
                      icon: Icons.skip_previous,
                      onPressed: widget.onPrevious,
                    ),
                    _button(
                      tooltip: '次のチャンネル',
                      icon: Icons.skip_next,
                      onPressed: widget.onNext,
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'LIVE',
                        style: TextStyle(
                          color: Colors.redAccent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ] else ...[
                    if (widget.chapters.isNotEmpty)
                      _button(
                        tooltip: '前のチャプター',
                        icon: Icons.skip_previous,
                        onPressed: () => widget.onChapter(false),
                      ),
                    _button(
                      tooltip: '10秒戻る',
                      icon: Icons.replay_10,
                      onPressed: () =>
                          widget.onSkip(const Duration(seconds: -10)),
                    ),
                    _button(
                      tooltip: '10秒進む',
                      icon: Icons.forward_10,
                      onPressed: () =>
                          widget.onSkip(const Duration(seconds: 10)),
                    ),
                    if (widget.chapters.isNotEmpty)
                      _button(
                        tooltip: '次のチャプター',
                        icon: Icons.skip_next,
                        onPressed: () => widget.onChapter(true),
                      ),
                  ],
                  _button(
                    tooltip: widget.muted ? 'ミュート解除' : 'ミュート',
                    icon: widget.muted || displayVolume == 0
                        ? Icons.volume_off
                        : Icons.volume_up,
                    onPressed: widget.onToggleMute,
                  ),
                  SizedBox(
                    width: 110,
                    height: 38,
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
                        key: const ValueKey('click-osd-volume-slider'),
                        value: displayVolume,
                        max: 100,
                        onChanged: (value) {
                          widget.onVolume(value);
                          _poke();
                        },
                        onChangeEnd: (_) {
                          widget.onVolumeEnd();
                          _poke();
                        },
                        semanticFormatterCallback: (value) =>
                            '音量 ${value.round()}％',
                      ),
                    ),
                  ),
                  if (widget.jikkyoAvailable)
                    _button(
                      tooltip: widget.jikkyoOn ? 'ニコニコ実況をオフ' : 'ニコニコ実況をオン',
                      icon: widget.jikkyoOn
                          ? Icons.forum
                          : Icons.forum_outlined,
                      onPressed: widget.onToggleJikkyo,
                      active: widget.jikkyoOn,
                    ),
                  if (widget.onMiniPlayer != null)
                    _button(
                      tooltip: 'ミニプレイヤー',
                      icon: Icons.picture_in_picture_alt_outlined,
                      onPressed: widget.onMiniPlayer,
                    ),
                  _button(
                    tooltip: widget.isFullscreen ? '全画面を終了' : '全画面',
                    icon: widget.isFullscreen
                        ? Icons.fullscreen_exit
                        : Icons.fullscreen,
                    onPressed: widget.onToggleFullscreen,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onExit: (_) => _hide(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: Stack(
          children: [
            const Positioned.fill(child: SizedBox.expand()),
            if (_visible)
              Positioned(left: 0, right: 0, bottom: 0, child: _menu()),
          ],
        ),
      ),
    );
  }
}
