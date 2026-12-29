/// Player volume application and the Android edge gesture
/// (plan 185 supplement, adopted from tak's KAI derivative).
///
/// A drag can produce pointer updates faster than mpv accepts
/// volume changes. [VolumeApplier] keeps at most one native
/// request in flight and replaces the queued value with the
/// newest one, so the audible result follows the finger instead
/// of replaying every intermediate step.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

double clampPlayerVolume(double value) =>
    value.isFinite ? value.clamp(0.0, 100.0).toDouble() : 100.0;

/// The volume reached by dragging [dy] logical pixels from
/// [startVolume], where [dragHeight] spans the full 0-100 range.
double playerVolumeForDrag({
  required double startVolume,
  required double dy,
  required double dragHeight,
}) {
  final height = dragHeight.isFinite && dragHeight > 0 ? dragHeight : 320.0;
  return clampPlayerVolume(startVolume - dy / height * 100.0);
}

/// Coalesces volume requests to one in flight plus the latest
/// pending value.
class VolumeApplier {
  VolumeApplier(this._apply);

  final Future<void> Function(double value) _apply;
  double? _pending;
  Future<void>? _flight;
  bool _closed = false;

  Future<void> set(double value) {
    if (_closed) return Future<void>.value();
    _pending = clampPlayerVolume(value);
    final flight = _flight;
    if (flight != null) return flight;
    final next = _drain();
    _flight = next;
    return next;
  }

  Future<void> _drain() async {
    try {
      while (!_closed && _pending != null) {
        final value = _pending!;
        _pending = null;
        await _apply(value);
      }
    } finally {
      _flight = null;
    }
  }

  void close() {
    _closed = true;
    _pending = null;
  }
}

/// Android's right-edge vertical volume gesture.
///
/// This is a translucent pointer listener, not an opaque gesture
/// detector: taps, double-tap seek, horizontal seek and the
/// stock controls keep receiving their events. Only a clearly
/// vertical movement past the threshold starts adjusting the
/// volume, and the indicator stays briefly after release.
class AndroidVolumeGestureOverlay extends StatefulWidget {
  const AndroidVolumeGestureOverlay({
    super.key,
    required this.volume,
    required this.muted,
    required this.onVolume,
    required this.onVolumeEnd,
    required this.onToggleMute,
  });

  final double volume;
  final bool muted;
  final ValueChanged<double> onVolume;
  final VoidCallback onVolumeEnd;
  final VoidCallback onToggleMute;

  @override
  State<AndroidVolumeGestureOverlay> createState() =>
      _AndroidVolumeGestureOverlayState();
}

class _AndroidVolumeGestureOverlayState
    extends State<AndroidVolumeGestureOverlay> {
  static const double _activationDistance = 12.0;

  Timer? _hideTimer;
  int? _pointer;
  Offset? _startPosition;
  double _startVolume = 100.0;
  bool _dragging = false;
  bool _visible = false;

  @override
  void dispose() {
    _hideTimer?.cancel();
    if (_dragging) widget.onVolumeEnd();
    super.dispose();
  }

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _startPosition = event.localPosition;
    _startVolume = widget.volume;
    _dragging = false;
  }

  void _pointerMove(PointerMoveEvent event, double dragHeight) {
    if (event.pointer != _pointer || _startPosition == null) return;
    final delta = event.localPosition - _startPosition!;
    if (!_dragging) {
      final vertical = delta.dy.abs();
      if (vertical < _activationDistance || vertical <= delta.dx.abs() * 1.2) {
        return;
      }
      _dragging = true;
      _hideTimer?.cancel();
      if (mounted) setState(() => _visible = true);
    }
    widget.onVolume(
      playerVolumeForDrag(
        startVolume: _startVolume,
        dy: delta.dy,
        dragHeight: dragHeight,
      ),
    );
  }

  void _pointerEnd(int pointer) {
    if (pointer != _pointer) return;
    final wasDragging = _dragging;
    _pointer = null;
    _startPosition = null;
    _dragging = false;
    if (!wasDragging) return;
    widget.onVolumeEnd();
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 320.0;
        final dragHeight = math.max(160.0, height * 0.65);
        final indicatorHeight = math.min(340.0, dragHeight);
        final volume = clampPlayerVolume(widget.volume);
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _pointerDown,
          onPointerMove: (event) => _pointerMove(event, dragHeight),
          onPointerUp: (event) => _pointerEnd(event.pointer),
          onPointerCancel: (event) => _pointerEnd(event.pointer),
          child: Stack(
            children: [
              Positioned(
                right: 10,
                top: math.max(0.0, (height - indicatorHeight) / 2),
                width: 52,
                height: indicatorHeight,
                child: IgnorePointer(
                  ignoring: !_visible,
                  child: AnimatedOpacity(
                    opacity: _visible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 120),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        children: [
                          const SizedBox(height: 8),
                          Text(
                            '${volume.round()}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: LayoutBuilder(
                                builder: (context, track) {
                                  final trackHeight = math.max(
                                    1.0,
                                    track.maxHeight,
                                  );
                                  return Stack(
                                    alignment: Alignment.bottomCenter,
                                    children: [
                                      Container(
                                        width: 5,
                                        height: trackHeight,
                                        decoration: BoxDecoration(
                                          color: Colors.white24,
                                          borderRadius: BorderRadius.circular(
                                            3,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        width: 5,
                                        height:
                                            trackHeight *
                                            (widget.muted ? 0 : volume / 100),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            3,
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: widget.muted ? 'ミュート解除' : 'ミュート',
                            onPressed: widget.onToggleMute,
                            color: Colors.white,
                            icon: Icon(
                              widget.muted || volume == 0
                                  ? Icons.volume_off
                                  : Icons.volume_up,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
