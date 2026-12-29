/// The Niconico Jikkyo danmaku overlay (plan 176): comments
/// flow across the picture on a single canvas — a Ticker, a
/// CustomPainter, and a bounded LRU cache of pre-rendered
/// comment sprites — so even a busy channel costs no
/// per-comment widgets and low-power TV hardware keeps its
/// frame times.
///
/// Adopted from nullpon19's fork. One change on the way in:
/// the fork renders in its bundled LINESeedJP font; this app
/// bundles no font, so comments render in the platform
/// default like the rest of the UI.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../core/jikkyo/jikkyo_models.dart';

/// Computes the base Niconico Jikkyo comment font size in logical pixels for
/// [viewportHeight], aligned with Fire TV 10-foot viewing & subtitle sizing.
double resolveJikkyoBaseFontSize(
  JikkyoTextSizePreset preset,
  double viewportHeight, {
  double? referencePictureHeight,
  double? pictureHeight,
}) {
  // Mini player: scale from the size the text had in the normal
  // window, so shrinking the picture shrinks the comments with
  // it instead of stopping at the normal minimum size.
  if (referencePictureHeight != null &&
      pictureHeight != null &&
      referencePictureHeight.isFinite &&
      referencePictureHeight > 0 &&
      pictureHeight.isFinite &&
      pictureHeight > 0) {
    final atReference = (referencePictureHeight * preset.viewportHeightFactor)
        .clamp(14.0, 84.0)
        .toDouble();
    return (atReference * pictureHeight / referencePictureHeight)
        .clamp(8.0, 84.0)
        .toDouble();
  }
  final safeHeight = viewportHeight.isFinite && viewportHeight > 0
      ? viewportHeight
      : 540.0;
  return (safeHeight * preset.viewportHeightFactor)
      .clamp(14.0, 84.0)
      .toDouble();
}

class JikkyoDanmakuController {
  final List<void Function(List<JikkyoComment>)> _commentListeners = [];
  final List<VoidCallback> _clearListeners = [];

  void enqueue(List<JikkyoComment> comments) {
    if (comments.isEmpty) return;
    for (final listener in List<void Function(List<JikkyoComment>)>.of(
      _commentListeners,
    )) {
      listener(comments);
    }
  }

  void clear() {
    for (final listener in List<VoidCallback>.of(_clearListeners)) {
      listener();
    }
  }

  void _addListeners(
    void Function(List<JikkyoComment>) onComments,
    VoidCallback onClear,
  ) {
    _commentListeners.add(onComments);
    _clearListeners.add(onClear);
  }

  void _removeListeners(
    void Function(List<JikkyoComment>) onComments,
    VoidCallback onClear,
  ) {
    _commentListeners.remove(onComments);
    _clearListeners.remove(onClear);
  }

  void dispose() {
    _commentListeners.clear();
    _clearListeners.clear();
  }
}

class _ActiveDanmakuItem {
  _ActiveDanmakuItem({
    required this.comment,
    required this.laneIndex,
    required this.elapsedSeconds,
    required this.durationSeconds,
    required this.textWidth,
    required this.position,
  });

  final JikkyoComment comment;

  /// The position resolved under the settings at admission
  /// time (the poster's, unless that attribute is off).
  final JikkyoCommentPosition position;
  final int laneIndex;
  double elapsedSeconds;
  final double durationSeconds;
  final double textWidth;

  double get progress =>
      durationSeconds <= 0 ? 1.0 : (elapsedSeconds / durationSeconds);
}

class _CachedCommentSprite {
  const _CachedCommentSprite({
    required this.image,
    required this.textWidth,
    required this.textHeight,
    required this.padding,
    required this.logicalWidth,
    required this.logicalHeight,
  });

  final ui.Image image;
  final double textWidth;
  final double textHeight;
  final double padding;
  final double logicalWidth;
  final double logicalHeight;
}

class JikkyoDanmakuOverlay extends StatefulWidget {
  const JikkyoDanmakuOverlay({
    super.key,
    required this.settings,
    this.controller,
    this.isPlaying = true,
    this.playbackRate = 1.0,
    this.avoidBottomSubtitles = false,
    this.previewLoopComments,
    this.referencePictureHeight,
    this.pictureHeight,
  });

  final JikkyoSettings settings;
  final JikkyoDanmakuController? controller;
  final bool isPlaying;
  final double playbackRate;
  final bool avoidBottomSubtitles;
  final List<JikkyoComment>? previewLoopComments;

  /// Mini player scaling reference: the picture height before
  /// shrinking, and the current picture height. Both null in the
  /// normal window, keeping the usual viewport-based size.
  final double? referencePictureHeight;
  final double? pictureHeight;

  @override
  State<JikkyoDanmakuOverlay> createState() => _JikkyoDanmakuOverlayState();
}

class _JikkyoDanmakuOverlayState extends State<JikkyoDanmakuOverlay>
    with SingleTickerProviderStateMixin {
  static const int _maxSpriteCacheEntries = 96;

  late final Ticker _ticker;
  final ValueNotifier<int> _repaintTick = ValueNotifier<int>(0);
  final List<_ActiveDanmakuItem> _active = [];
  final LinkedHashMap<String, _CachedCommentSprite> _spriteCache =
      LinkedHashMap<String, _CachedCommentSprite>();

  Duration? _lastTickElapsed;
  Size _viewportSize = const Size(1280, 720);
  double _devicePixelRatio = 1.0;
  Timer? _previewTimer;
  int _previewCursor = 0;
  final JikkyoPerSecondLimiter _perSecondLimiter = JikkyoPerSecondLimiter();

  @override
  void initState() {
    super.initState();
    widget.controller?._addListeners(_handleIncomingComments, _handleClear);
    _ticker = createTicker(_onTick);
    _syncPreviewTimer();
    _syncTicker();
  }

  void _clearSpriteCache() {
    for (final entry in _spriteCache.values) {
      entry.image.dispose();
    }
    _spriteCache.clear();
  }

  void _syncTicker() {
    final shouldRun = widget.isPlaying && _active.isNotEmpty;
    if (shouldRun && !_ticker.isActive) {
      _lastTickElapsed = null;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
      _lastTickElapsed = null;
    }
  }

  @override
  void didUpdateWidget(covariant JikkyoDanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._removeListeners(
        _handleIncomingComments,
        _handleClear,
      );
      widget.controller?._addListeners(_handleIncomingComments, _handleClear);
    }
    if (oldWidget.settings.textSize != widget.settings.textSize ||
        oldWidget.settings.fontSizePercent != widget.settings.fontSizePercent ||
        oldWidget.settings.forceWhiteText != widget.settings.forceWhiteText ||
        oldWidget.settings.baseColorValue != widget.settings.baseColorValue ||
        oldWidget.settings.outlineColorValue !=
            widget.settings.outlineColorValue ||
        oldWidget.settings.outlineWidthTenths !=
            widget.settings.outlineWidthTenths ||
        oldWidget.settings.usePosterSize != widget.settings.usePosterSize) {
      _clearSpriteCache();
      _repaintTick.value++;
    } else if (oldWidget.settings.opacityPercent !=
        widget.settings.opacityPercent) {
      _repaintTick.value++;
    }
    if (oldWidget.settings.hideFixedComments !=
            widget.settings.hideFixedComments ||
        oldWidget.settings.ngWords != widget.settings.ngWords) {
      _active.removeWhere(
        (item) => !widget.settings.matchesFilter(item.comment),
      );
      _repaintTick.value++;
    }
    if (oldWidget.previewLoopComments != widget.previewLoopComments ||
        oldWidget.isPlaying != widget.isPlaying) {
      _syncPreviewTimer();
    }
    _syncTicker();
  }

  void _syncPreviewTimer() {
    _previewTimer?.cancel();
    _previewTimer = null;
    final samples = widget.previewLoopComments;
    if (samples == null || samples.isEmpty || !widget.isPlaying) return;
    _handleIncomingComments([samples[_previewCursor % samples.length]]);
    _previewCursor++;
    _previewTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
      if (!mounted || !widget.isPlaying) return;
      final list = widget.previewLoopComments;
      if (list == null || list.isEmpty) return;
      _handleIncomingComments([list[_previewCursor % list.length]]);
      _previewCursor++;
    });
  }

  void _handleClear() {
    _active.clear();
    _perSecondLimiter.clear();
    _syncTicker();
    _repaintTick.value++;
  }

  double _resolvedBaseFontSize(double viewHeight) =>
      (resolveJikkyoBaseFontSize(
                widget.settings.textSize,
                viewHeight,
                referencePictureHeight: widget.referencePictureHeight,
                pictureHeight: widget.pictureHeight,
              ) *
              widget.settings.fontSizePercent /
              100)
          // Mini mode shrinks with the picture below the normal
          // floor (the resolver's own minimum is 8 there).
          .clamp(widget.referencePictureHeight == null ? 10.0 : 8.0, 168.0)
          .toDouble();

  double get _minLaneHeight => widget.referencePictureHeight == null ? 18 : 10;

  double _commentFontSize(JikkyoComment comment, double baseFontSize) {
    switch (widget.settings.effectiveSize(comment)) {
      case JikkyoCommentSize.small:
        return baseFontSize * 0.80;
      case JikkyoCommentSize.big:
        return baseFontSize * 1.24;
      case JikkyoCommentSize.medium:
        return baseFontSize;
    }
  }

  _CachedCommentSprite _spriteFor(JikkyoComment comment, double baseFontSize) {
    final fontSize = _commentFontSize(comment, baseFontSize);
    final effectiveColorValue = widget.settings.effectiveColorValue(comment);
    final baseDpr = _devicePixelRatio.clamp(1.0, 3.0);
    final key =
        '${comment.text}|$effectiveColorValue|'
        '${widget.settings.outlineColorValue}|'
        '${widget.settings.outlineWidthTenths}|'
        '${fontSize.toStringAsFixed(1)}|${baseDpr.toStringAsFixed(2)}';
    final cached = _spriteCache.remove(key);
    if (cached != null) {
      _spriteCache[key] = cached;
      return cached;
    }

    final strokeWidth = widget.settings.outlineStrokeWidth(fontSize);
    final strokePainter = TextPainter(
      text: TextSpan(
        text: comment.text,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: fontSize,
          height: 1.15,
          locale: const Locale('ja', 'JP'),
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeJoin = StrokeJoin.round
            ..color = Color(widget.settings.outlineColorValue),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    final fillPainter = TextPainter(
      text: TextSpan(
        text: comment.text,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: fontSize,
          height: 1.15,
          locale: const Locale('ja', 'JP'),
          color: Color(effectiveColorValue).withValues(alpha: 1.0),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );

    final double textWidth;
    final double textHeight;
    final double padding;
    final double logicalWidth;
    final double logicalHeight;
    final ui.Image image;
    try {
      strokePainter.layout();
      fillPainter.layout();
      textWidth = math.max(1.0, fillPainter.width);
      textHeight = math.max(1.0, fillPainter.height);
      padding = (strokeWidth / 2.0).ceilToDouble() + 2.0;
      logicalWidth = textWidth + padding * 2.0;
      logicalHeight = textHeight + padding * 2.0;
      final maxDim = math.max(logicalWidth, logicalHeight);
      final effectiveDpr = maxDim * baseDpr > 4096.0
          ? (4096.0 / maxDim).clamp(0.5, baseDpr)
          : baseDpr;
      final pixelWidth = math.max(1, (logicalWidth * effectiveDpr).ceil());
      final pixelHeight = math.max(1, (logicalHeight * effectiveDpr).ceil());

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(effectiveDpr, effectiveDpr);
      final offset = Offset(padding, padding);
      strokePainter.paint(canvas, offset);
      fillPainter.paint(canvas, offset);
      final picture = recorder.endRecording();
      try {
        image = picture.toImageSync(pixelWidth, pixelHeight);
      } finally {
        picture.dispose();
      }
    } finally {
      strokePainter.dispose();
      fillPainter.dispose();
    }

    final entry = _CachedCommentSprite(
      image: image,
      textWidth: textWidth,
      textHeight: textHeight,
      padding: padding,
      logicalWidth: logicalWidth,
      logicalHeight: logicalHeight,
    );
    _spriteCache[key] = entry;
    while (_spriteCache.length > _maxSpriteCacheEntries) {
      final evicted = _spriteCache.remove(_spriteCache.keys.first);
      evicted?.image.dispose();
    }
    return entry;
  }

  int _usableLaneCount(double viewHeight, double baseFontSize) {
    final laneHeight = math.max(_minLaneHeight, baseFontSize * 1.22);
    final usableRatio =
        (widget.avoidBottomSubtitles && widget.settings.avoidSubtitleArea)
        ? 0.72
        : 0.94;
    final usableHeight = math.max(
      laneHeight,
      (viewHeight - 16.0) * usableRatio,
    );
    return math.max(2, (usableHeight / laneHeight).floor());
  }

  int _pickLane({
    required JikkyoCommentPosition position,
    required int laneCount,
    required double textWidth,
    required double viewWidth,
    required double durationSeconds,
  }) {
    if (position == JikkyoCommentPosition.ue ||
        position == JikkyoCommentPosition.shita) {
      final used = <int>{
        for (final item in _active)
          if (item.position == position) item.laneIndex,
      };
      for (var lane = 0; lane < laneCount; lane++) {
        if (!used.contains(lane)) return lane;
      }
      return _active.length % laneCount;
    }

    // Naka (scrolling): find first lane with zero right-edge overlap and
    // sufficient lead time so faster comments don't overtake slower ones.
    for (var lane = 0; lane < laneCount; lane++) {
      var laneClear = true;
      for (final item in _active) {
        if (item.position != JikkyoCommentPosition.naka ||
            item.laneIndex != lane) {
          continue;
        }
        final itemTotalTravel = viewWidth + item.textWidth;
        final itemX = viewWidth - itemTotalTravel * item.progress;
        final itemRightEdge = itemX + item.textWidth;
        if (itemRightEdge > viewWidth - 18.0) {
          laneClear = false;
          break;
        }
        // Check left-edge catchup before exiting screen.
        final remainingTime = math.max(
          0.0,
          item.durationSeconds - item.elapsedSeconds,
        );
        final newSpeed = (viewWidth + textWidth) / durationSeconds;
        final reachLeftEdgeSec = viewWidth / newSpeed;
        if (reachLeftEdgeSec < remainingTime - 0.15) {
          laneClear = false;
          break;
        }
      }
      if (laneClear) return lane;
    }

    // Fallback: pick lane whose rightmost active comment is furthest left.
    var bestLane = 0;
    var smallestRightEdge = double.infinity;
    for (var lane = 0; lane < laneCount; lane++) {
      var maxRight = -double.infinity;
      for (final item in _active) {
        if (item.position == JikkyoCommentPosition.naka &&
            item.laneIndex == lane) {
          final x = viewWidth - (viewWidth + item.textWidth) * item.progress;
          final r = x + item.textWidth;
          if (r > maxRight) maxRight = r;
        }
      }
      if (maxRight < smallestRightEdge) {
        smallestRightEdge = maxRight;
        bestLane = lane;
      }
    }
    return bestLane;
  }

  void _handleIncomingComments(List<JikkyoComment> comments) {
    if (!mounted) return;
    final viewW = _viewportSize.width > 0 ? _viewportSize.width : 1280.0;
    final viewH = _viewportSize.height > 0 ? _viewportSize.height : 720.0;
    final baseFont = _resolvedBaseFontSize(viewH);
    final laneCount = _usableLaneCount(viewH, baseFont);
    final maxCap = widget.settings.maxConcurrentComments;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final comment in comments) {
      if (!widget.settings.matchesFilter(comment)) continue;
      if (!_perSecondLimiter.admit(widget.settings, nowMs)) continue;
      while (_active.length >= maxCap && _active.isNotEmpty) {
        _active.removeAt(0);
      }
      final sprite = _spriteFor(comment, baseFont);
      final position = widget.settings.effectivePosition(comment);
      final duration = position == JikkyoCommentPosition.naka
          ? widget.settings.scrollDurationSeconds
          : 3.5;
      final lane = _pickLane(
        position: position,
        laneCount: laneCount,
        textWidth: sprite.textWidth,
        viewWidth: viewW,
        durationSeconds: duration,
      );
      _active.add(
        _ActiveDanmakuItem(
          comment: comment,
          laneIndex: lane,
          elapsedSeconds: 0.0,
          durationSeconds: duration,
          textWidth: sprite.textWidth,
          position: position,
        ),
      );
    }
    _syncTicker();
    _repaintTick.value++;
  }

  void _onTick(Duration elapsed) {
    final prev = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    if (prev == null || _active.isEmpty) {
      _syncTicker();
      return;
    }
    final rawDt = (elapsed - prev).inMicroseconds / 1000000.0;
    if (rawDt <= 0 || rawDt > 0.5) return;
    final rate = widget.playbackRate.clamp(0.5, 2.5);
    final dt = rawDt * rate;

    var removed = false;
    for (var i = _active.length - 1; i >= 0; i--) {
      final item = _active[i];
      item.elapsedSeconds += dt;
      if (item.elapsedSeconds >= item.durationSeconds) {
        _active.removeAt(i);
        removed = true;
      }
    }
    if (_active.isEmpty) {
      _syncTicker();
    }
    if (_active.isNotEmpty || removed) {
      _repaintTick.value++;
    }
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    widget.controller?._removeListeners(_handleIncomingComments, _handleClear);
    _ticker.dispose();
    _repaintTick.dispose();
    _clearSpriteCache();
    _active.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    if ((dpr - _devicePixelRatio).abs() > 0.01) {
      _devicePixelRatio = dpr;
      _clearSpriteCache();
    }
    final opacity = (widget.settings.opacityPercent / 100.0).clamp(0.0, 1.0);
    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth.isFinite && constraints.maxWidth > 0
                ? constraints.maxWidth
                : 1280.0;
            final h =
                constraints.maxHeight.isFinite && constraints.maxHeight > 0
                ? constraints.maxHeight
                : 720.0;
            _viewportSize = Size(w, h);
            final baseFont = _resolvedBaseFontSize(h);
            return CustomPaint(
              size: Size(w, h),
              painter: _JikkyoDanmakuPainter(
                repaint: _repaintTick,
                activeItems: _active,
                spriteLookup: (comment) => _spriteFor(comment, baseFont),
                baseFontSize: baseFont,
                minLaneHeight: _minLaneHeight,
                opacity: opacity,
                avoidSubtitleArea:
                    widget.avoidBottomSubtitles &&
                    widget.settings.avoidSubtitleArea,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _JikkyoDanmakuPainter extends CustomPainter {
  _JikkyoDanmakuPainter({
    required Listenable repaint,
    required this.activeItems,
    required this.spriteLookup,
    required this.baseFontSize,
    required this.minLaneHeight,
    required this.opacity,
    required this.avoidSubtitleArea,
  }) : super(repaint: repaint);

  final List<_ActiveDanmakuItem> activeItems;
  final _CachedCommentSprite Function(JikkyoComment comment) spriteLookup;
  final double baseFontSize;
  final double minLaneHeight;
  final double opacity;
  final bool avoidSubtitleArea;

  @override
  void paint(Canvas canvas, Size size) {
    if (activeItems.isEmpty || size.width <= 0 || size.height <= 0) return;

    final laneHeight = math.max(minLaneHeight, baseFontSize * 1.22);
    final usableRatio = avoidSubtitleArea ? 0.72 : 0.94;
    final usableHeight = math.max(
      laneHeight,
      (size.height - 16.0) * usableRatio,
    );
    final laneCount = math.max(2, (usableHeight / laneHeight).floor());
    final imagePaint = Paint()
      ..color = Colors.white.withValues(alpha: opacity)
      ..filterQuality = FilterQuality.low
      ..isAntiAlias = true;

    for (final item in activeItems) {
      final sprite = spriteLookup(item.comment);
      final lane = item.laneIndex % laneCount;
      final double x;
      final double y;
      switch (item.position) {
        case JikkyoCommentPosition.ue:
          x = (size.width - sprite.textWidth) / 2.0;
          y = 8.0 + lane * laneHeight;
        case JikkyoCommentPosition.shita:
          x = (size.width - sprite.textWidth) / 2.0;
          y = math.max(8.0, usableHeight - (lane + 1) * laneHeight + 8.0);
        case JikkyoCommentPosition.naka:
          x = size.width - (size.width + sprite.textWidth) * item.progress;
          y = 8.0 + lane * laneHeight;
      }
      final src = Rect.fromLTWH(
        0,
        0,
        sprite.image.width.toDouble(),
        sprite.image.height.toDouble(),
      );
      final dst = Rect.fromLTWH(
        x - sprite.padding,
        y - sprite.padding,
        sprite.logicalWidth,
        sprite.logicalHeight,
      );
      canvas.drawImageRect(sprite.image, src, dst, imagePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _JikkyoDanmakuPainter oldDelegate) {
    return oldDelegate.baseFontSize != baseFontSize ||
        oldDelegate.minLaneHeight != minLaneHeight ||
        oldDelegate.opacity != opacity ||
        oldDelegate.avoidSubtitleArea != avoidSubtitleArea;
  }
}
