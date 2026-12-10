/// Programme guide screen (plan 21): the channel x time grid for
/// one broadcasting band (terrestrial / BS / CS) at a time, in the
/// official torne layout style —
/// channels as columns, time flowing downwards, one day at a time.
/// Data comes from MetadataService.getProgrammeGuide (the EPGGet
/// dataset behind the MetadataService boundary, plan 12.8); the
/// screen only slices and renders it.
///
/// Plan 86 (plan 85 item 8): the app bar gains a programme
/// search entry point (epg_search_screen), which searches the
/// same held dataset by keyword and genre; its results open
/// the shared event detail dialog ([showEpgEventDetail]).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../app/state.dart';
import '../app/bs_epg_providers.dart';
import '../app/cs_epg_providers.dart';
import '../core/core.dart';
import 'epg_genre.dart';
import 'epg_reserved.dart';
import 'epg_reserved_style.dart';
import 'epg_title_badges.dart';
import 'epg_search_screen.dart';
import 'generic_dtcp_device_screen.dart';
import 'pixela_epg_screen.dart';
import 'error_messages.dart';
import 'format.dart';
import 'live_screen.dart';
import 'schedule_form.dart';
import 'epg_subchannel_visibility.dart';
import 'epg_zoom.dart';
import 'tv_focus.dart';
import 'widgets.dart';

/// The grid's fixed chrome: the time ruler's width and
/// the channel header's height. The grid's units
/// themselves (pixels per minute, the column width) live
/// in epg_zoom.dart and scale with the pinch zoom.
const double _rulerWidth = 40;
const double _headerHeight = 54;

/// Scroll physics that always settles with the grid aligned to a
/// channel-column boundary. Without it the horizontal scroll can
/// rest a few pixels into a column, leaving the leftmost visible
/// column clipped by the viewport edge (its start-time labels lose
/// their first glyph, plan 22).
class _ChannelSnapPhysics extends ScrollPhysics {
  const _ChannelSnapPhysics({super.parent, required this.channelWidth});

  /// The channel column's width at the current zoom
  /// scale (epg_zoom.dart): the boundary the scroll
  /// settles on.
  final double channelWidth;

  @override
  _ChannelSnapPhysics applyTo(ScrollPhysics? ancestor) => _ChannelSnapPhysics(
    parent: buildParent(ancestor),
    channelWidth: channelWidth,
  );

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final double nearest =
        ((position.pixels / channelWidth).round() * channelWidth).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    if (velocity.abs() < tolerance.velocity &&
        (position.pixels - nearest).abs() < tolerance.distance) {
      // Already at rest on a boundary: defer to the parent physics,
      // whose simulation is null in this state, so the position goes
      // idle. Returning another spring simulation here would loop
      // forever: BallisticScrollActivity re-enters goBallistic(0) when
      // its simulation completes, so a degenerate start == end spring
      // is recreated endlessly, the position never goes idle, and
      // pointer input to the grid stops being delivered (plan 23).
      return super.createBallisticSimulation(position, velocity);
    }
    if (velocity.abs() < tolerance.velocity) {
      // Slow or finished drag: settle to the nearest boundary.
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        nearest,
        velocity,
        tolerance: tolerance,
      );
    }
    // Fling: continue to the next boundary in the fling direction.
    final double target = velocity > 0
        ? (position.pixels / channelWidth).ceil() * channelWidth
        : (position.pixels / channelWidth).floor() * channelWidth;
    if (target == position.pixels) {
      return super.createBallisticSimulation(position, velocity);
    }
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      velocity,
      tolerance: tolerance,
    );
  }
}

/// Scroll behaviour for the programme guide: on top of the
/// default drag devices, a pressed mouse button also drags, so
/// desktop users can pull scrollable parts of this screen
/// around the way touch users swipe them (5ch request,
/// 2026-11-21). Applied only around the guide body of this
/// screen; the rest of the app keeps the standard desktop
/// behaviour. The grid itself is the exception: it overrides
/// this with [_EpgGridScrollBehavior] and takes its drags
/// through [_GuideGridScroll], so that one drag can move both
/// axes at once. Event tiles still take plain clicks: the
/// gesture arena only turns a press into a drag once it moves
/// past the slop, so a click that does not move lands on the
/// tile exactly as before.
class _EpgScrollBehavior extends MaterialScrollBehavior {
  const _EpgScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

/// Scroll behaviour for the guide grid subtree: no drag devices
/// at all. [_GuideGridScroll] drives both of the grid's scroll
/// positions from one pan recogniser; the scroll views' own
/// drag recognisers must stay out of the gesture arena
/// entirely, or they would lock each drag to a single axis
/// again.
class _EpgGridScrollBehavior extends MaterialScrollBehavior {
  const _EpgGridScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{};
}

/// The guide grid: the horizontal channel scroll view around
/// the vertical day grid, with drags driven by a single scale
/// recogniser instead of the two scroll views' own drag
/// recognisers.
///
/// A horizontal and a vertical drag recogniser in the same
/// gesture arena lock a drag to whichever axis crosses the
/// touch slop first, so a diagonal pull only ever scrolled one
/// way (reported from the Windows build, 2026-11-21: start
/// pulling vertically and only vertical moves, start
/// horizontally and only horizontal moves). Here the grid
/// subtree's [ScrollConfiguration] offers no drag devices (see
/// [_EpgGridScrollBehavior]), and one [ScaleGestureRecognizer]
/// forwards every one-pointer update to both scroll positions
/// through the same hold/drag/end hand-off [Scrollable] itself
/// uses — the arrangement the framework's two-dimensional
/// scrolling uses for DiagonalDragBehavior.free. Each position
/// keeps its own physics, so a released fling still settles
/// the channel axis on a column boundary, the time ruler stays
/// in step through the existing controller link, and plain
/// clicks still land on the event tiles: the recogniser only
/// claims a press once it moves past the slop. A second
/// pointer turns the same gesture into the pinch zoom
/// (epg_zoom.dart) instead of a pan.
class _GuideGridScroll extends StatefulWidget {
  const _GuideGridScroll({
    required this.gridController,
    required this.bodyController,
    required this.zoomScale,
    required this.channelWidth,
    required this.onZoomUpdate,
    required this.child,
  });

  /// Horizontal (channel axis) scroll of the grid.
  final ScrollController gridController;

  /// Vertical (time axis) scroll of the day grid.
  final ScrollController bodyController;

  /// The pinch zoom's current scale (epg_zoom.dart), and
  /// the channel column's width at it (the snap physics'
  /// boundary).
  final double zoomScale;
  final double channelWidth;

  /// Reports a zoom change from a pinch (two pointers, or
  /// a trackpad's scale signal): the new scale, and the
  /// focal point in this widget's coordinates, for the
  /// screen's anchored scrolling.
  final void Function(double scale, Offset focal) onZoomUpdate;

  final Widget child;

  @override
  State<_GuideGridScroll> createState() => _GuideGridScrollState();
}

class _GuideGridScrollState extends State<_GuideGridScroll> {
  Drag? _horizontalDrag;
  Drag? _verticalDrag;
  ScrollHoldController? _horizontalHold;
  ScrollHoldController? _verticalHold;

  /// The pinch zoom's state within one gesture: the scale
  /// the gesture started at (the recogniser's scale is
  /// relative to its own start), and whether the gesture
  /// has become a zoom — once two pointers are down, the
  /// pan drags are cancelled and the rest of the gesture
  /// only zooms, even if a pointer lifts again.
  double _gestureStartScale = 1.0;
  bool _zooming = false;

  ScrollPosition? get _horizontalPosition =>
      widget.gridController.hasClients ? widget.gridController.position : null;

  ScrollPosition? get _verticalPosition =>
      widget.bodyController.hasClients ? widget.bodyController.position : null;

  @override
  void dispose() {
    _horizontalHold?.cancel();
    _horizontalDrag?.cancel();
    _verticalHold?.cancel();
    _verticalDrag?.cancel();
    super.dispose();
  }

  void _disposeHorizontalHold() => _horizontalHold = null;

  void _disposeVerticalHold() => _verticalHold = null;

  void _disposeHorizontalDrag() => _horizontalDrag = null;

  void _disposeVerticalDrag() => _verticalDrag = null;

  // The handlers below mirror ScrollableState's touch handlers,
  // once per axis: hold on down, drag on start, and the drag
  // hand-off disposes the hold on its own.
  void _handleDragDown(DragDownDetails details) {
    _horizontalHold = _horizontalPosition?.hold(_disposeHorizontalHold);
    _verticalHold = _verticalPosition?.hold(_disposeVerticalHold);
  }

  void _handleDragStart(DragStartDetails details) {
    final horizontal = _horizontalPosition;
    if (horizontal != null) {
      _horizontalDrag = horizontal.drag(details, _disposeHorizontalDrag);
    }
    if (_horizontalHold != null) _disposeHorizontalHold();
    final vertical = _verticalPosition;
    if (vertical != null) {
      _verticalDrag = vertical.drag(details, _disposeVerticalDrag);
    }
    if (_verticalHold != null) _disposeVerticalHold();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    // ScrollDragController reads primaryDelta, so each axis
    // gets the pan delta projected onto it, as the framework's
    // two-dimensional scrollable does.
    _horizontalDrag?.update(
      DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: Offset(details.delta.dx, 0.0),
        primaryDelta: details.delta.dx,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ),
    );
    _verticalDrag?.update(
      DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: Offset(0.0, details.delta.dy),
        primaryDelta: details.delta.dy,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      ),
    );
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond;
    _horizontalDrag?.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(velocity.dx, 0.0)),
        primaryVelocity: velocity.dx,
      ),
    );
    _verticalDrag?.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(0.0, velocity.dy)),
        primaryVelocity: velocity.dy,
      ),
    );
  }

  void _handleDragCancel() {
    _horizontalHold?.cancel();
    _horizontalDrag?.cancel();
    _verticalHold?.cancel();
    _verticalDrag?.cancel();
  }

  // The scale recogniser's handlers: one pointer pans
  // through the drag hand-off above (its focal point delta
  // is the pan delta), two pointers zoom. The recogniser
  // replaced the pan recogniser for this (adopted from
  // nullpon19's fork): it reports both shapes through one
  // arena entry, so a second finger landing mid-drag hands
  // the gesture over to the zoom without the two
  // recognisers fighting over the same press.
  void _handleScaleStart(ScaleStartDetails details) {
    _gestureStartScale = widget.zoomScale;
    _zooming = false;
    _handleDragDown(
      DragDownDetails(
        globalPosition: details.focalPoint,
        localPosition: details.localFocalPoint,
      ),
    );
    _handleDragStart(
      DragStartDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        globalPosition: details.focalPoint,
        localPosition: details.localFocalPoint,
      ),
    );
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2 || _zooming) {
      if (!_zooming) {
        _zooming = true;
        // The pan gives the gesture to the zoom: cancel
        // the drags (and any hold) rather than ending
        // them, so no fling escapes from the pan half.
        _handleDragCancel();
      }
      final scale = (_gestureStartScale * details.scale)
          .clamp(epgMinZoomScale, epgMaxZoomScale)
          .toDouble();
      widget.onZoomUpdate(scale, details.localFocalPoint);
      return;
    }
    _handleDragUpdate(
      DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        delta: details.focalPointDelta,
        globalPosition: details.focalPoint,
        localPosition: details.localFocalPoint,
      ),
    );
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (_zooming) {
      _zooming = false;
      return;
    }
    _handleDragEnd(DragEndDetails(velocity: details.velocity));
  }

  /// A trackpad pinch arrives as a pointer signal, not a
  /// gesture: apply its scale directly, anchored at the
  /// pointer.
  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is PointerScaleEvent) {
      final scale = (widget.zoomScale * event.scale)
          .clamp(epgMinZoomScale, epgMaxZoomScale)
          .toDouble();
      widget.onZoomUpdate(scale, event.localPosition);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: RawGestureDetector(
        gestures: <Type, GestureRecognizerFactory>{
          ScaleGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<ScaleGestureRecognizer>(
                () => ScaleGestureRecognizer(
                  supportedDevices: const <PointerDeviceKind>{
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.stylus,
                    PointerDeviceKind.invertedStylus,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.unknown,
                  },
                ),
                (ScaleGestureRecognizer instance) {
                  instance
                    ..onStart = _handleScaleStart
                    ..onUpdate = _handleScaleUpdate
                    ..onEnd = _handleScaleEnd
                    ..dragStartBehavior = DragStartBehavior.start
                    ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                      context,
                    );
                },
              ),
        },
        child: ScrollConfiguration(
          behavior: const _EpgGridScrollBehavior(),
          child: SingleChildScrollView(
            controller: widget.gridController,
            scrollDirection: Axis.horizontal,
            physics: _ChannelSnapPhysics(channelWidth: widget.channelWidth),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class EpgScreen extends ConsumerStatefulWidget {
  const EpgScreen({super.key});

  @override
  ConsumerState<EpgScreen> createState() => _EpgScreenState();
}

class _EpgScreenState extends ConsumerState<EpgScreen> {
  /// Selected day as a JST calendar date (stored as a UTC-midnight
  /// DateTime of the JST date fields, like format.dart's helpers).
  DateTime? _selectedDay;
  bool _scrolledToNow = false;
  int _selectedBand = terrestrialBroadcastingType;

  final _rulerController = ScrollController();
  final _bodyController = ScrollController();
  final _gridController = ScrollController();
  bool _syncing = false;

  /// The pinch zoom's scale (epg_zoom.dart) and its
  /// transient percentage badge: the badge shows while a
  /// pinch lands and for a moment after, then fades.
  double _zoomScale = 1.0;
  bool _zoomBadgeVisible = false;
  Timer? _zoomBadgeTimer;

  @override
  void initState() {
    super.initState();
    _link(_rulerController, _bodyController);
    _link(_bodyController, _rulerController);
  }

  void _link(ScrollController from, ScrollController to) {
    from.addListener(() {
      if (_syncing || !to.hasClients) return;
      _syncing = true;
      if ((to.offset - from.offset).abs() > 0.5) to.jumpTo(from.offset);
      _syncing = false;
    });
  }

  @override
  void dispose() {
    _zoomBadgeTimer?.cancel();
    _rulerController.dispose();
    _bodyController.dispose();
    _gridController.dispose();
    super.dispose();
  }

  /// Applies a zoom change reported by the grid's pinch
  /// (epg_zoom.dart): the scale is set, the badge shows,
  /// and both scroll positions are re-anchored after the
  /// frame so the content under the focal point stays
  /// under it — horizontally by the column width,
  /// vertically by the pixels per minute, with the focal
  /// height corrected by the channel header that sits
  /// above the day grid inside the scrollable area.
  void _handleZoomUpdate(double scale, Offset focal) {
    if (scale == _zoomScale) return;
    final oldMetrics = computeEpgZoomMetrics(_zoomScale);
    final newMetrics = computeEpgZoomMetrics(scale);
    setState(() => _zoomScale = scale);
    _showZoomBadge();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_gridController.hasClients) {
        _gridController.jumpTo(
          computeZoomAnchoredOffset(
            currentOffset: _gridController.offset,
            focalCoord: focal.dx,
            oldUnit: oldMetrics.channelWidth,
            newUnit: newMetrics.channelWidth,
            maxScrollExtent: _gridController.position.maxScrollExtent,
          ),
        );
      }
      if (_bodyController.hasClients) {
        _bodyController.jumpTo(
          computeZoomAnchoredOffset(
            currentOffset: _bodyController.offset,
            focalCoord: focal.dy - _headerHeight,
            oldUnit: oldMetrics.pxPerMinute,
            newUnit: newMetrics.pxPerMinute,
            maxScrollExtent: _bodyController.position.maxScrollExtent,
          ),
        );
      }
    });
  }

  void _showZoomBadge() {
    _zoomBadgeTimer?.cancel();
    if (!_zoomBadgeVisible) setState(() => _zoomBadgeVisible = true);
    _zoomBadgeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _zoomBadgeVisible = false);
    });
  }

  /// Returns the zoom to 1.0 (the badge's reset button),
  /// anchored at the viewport's centre.
  void _resetZoom() {
    if (_zoomScale == 1.0) return;
    final size = MediaQuery.sizeOf(context);
    _handleZoomUpdate(1.0, Offset(size.width / 2, size.height / 2));
  }

  /// The JST calendar date (as UTC fields) containing [instant].
  static DateTime _jstDateOf(DateTime instant) {
    final jst = instant.toUtc().add(const Duration(hours: 9));
    return DateTime.utc(jst.year, jst.month, jst.day);
  }

  /// The instant a JST calendar date starts.
  static DateTime _jstDayStart(DateTime jstDate) =>
      jstDate.subtract(const Duration(hours: 9));

  @override
  Widget build(BuildContext context) {
    // A selected PIXELA tuner shows its own programme guide
    // (design section 9).
    final device = ref.watch(selectedDeviceProvider);
    if (device is SelectedPixelaDevice) {
      return PixelaEpgScreen(registration: device.registration);
    }
    // Generic DTCP-IP devices are live-only: no programme
    // guide (docs/generic-dtcp-live-design.md section 0).
    if (device is SelectedGenericDtcpDevice) {
      return Scaffold(
        appBar: AppBar(title: const Text('番組表')),
        body: const GenericDtcpUnsupportedView(feature: '番組表'),
      );
    }
    final reg = switch (device) {
      SelectedNasneDevice(:final registration) => registration,
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('番組表'),
        actions: [
          if (reg != null)
            IconButton(
              icon: const Icon(Icons.search),
              tooltip: '番組検索',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => EpgSearchScreen(reg: reg),
                ),
              ),
            ),
          if (reg != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '更新',
              onPressed: () {
                ref.invalidate(schedulesProvider(reg));
                _invalidateBandProviders(reg, _selectedBand);
              },
            ),
        ],
      ),
      body: reg == null
          ? NoDeviceView(
              onRegister: () =>
                  ref.read(tabIndexProvider.notifier).select(AppTabs.settings),
            )
          : ScrollConfiguration(
              behavior: const _EpgScrollBehavior(),
              child: _buildBandGuide(reg),
            ),
    );
  }

  /// Refresh-invalidation for one guide band: the band's channel,
  /// guide and logo providers. The reservation list is shared by
  /// all bands and invalidated separately by the callers.
  void _invalidateBandProviders(RegisteredNasne reg, int band) {
    switch (band) {
      case bsBroadcastingType:
        ref.invalidate(bsChannelsProvider(reg));
        ref.invalidate(bsEpgGuideProvider(reg));
        ref.invalidate(bsChannelLogosProvider(reg));
      case csBroadcastingType:
        ref.invalidate(csChannelsProvider(reg));
        ref.invalidate(csEpgGuideProvider(reg));
        ref.invalidate(csChannelLogosProvider(reg));
      default:
        ref.invalidate(epgGuideProvider(reg));
        ref.invalidate(channelLogosProvider(reg));
    }
  }

  Widget _buildBandGuide(RegisteredNasne reg) {
    final band = _selectedBand;
    final guideAsync = switch (band) {
      bsBroadcastingType => ref.watch(bsEpgGuideProvider(reg)),
      csBroadcastingType => ref.watch(csEpgGuideProvider(reg)),
      _ => ref.watch(epgGuideProvider(reg)),
    };
    final logos =
        switch (band) {
          bsBroadcastingType => ref.watch(bsChannelLogosProvider(reg)).value,
          csBroadcastingType => ref.watch(csChannelLogosProvider(reg)).value,
          _ => ref.watch(channelLogosProvider(reg)).value,
        } ??
        const <int, List<int>>{};
    // The CS segment is offered only when this unit returns CS
    // channels (plan 169); the terrestrial and BS segments are
    // always shown, as before. A band that is already selected
    // keeps its segment even while its channel list is reloading.
    final csChannels = ref.watch(csChannelsProvider(reg)).value;
    final showCs =
        (csChannels != null && csChannels.isNotEmpty) ||
        band == csBroadcastingType;
    // Reserved marking (plan 120): the same reservation list the
    // schedules tab shows, shared through schedulesProvider, so a
    // reservation created or deleted anywhere — including from
    // this guide — repaints the grid when the provider is
    // invalidated. While the list is loading or failed the guide
    // simply shows no frames; it never blocks on it.
    final reservedIndex = EpgReservedIndex.fromSchedules(
      ref.watch(schedulesProvider(reg)).value ?? const <RecordSchedule>[],
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: SegmentedButton<int>(
            segments: [
              const ButtonSegment<int>(
                value: terrestrialBroadcastingType,
                label: Text('地デジ'),
              ),
              const ButtonSegment<int>(
                value: bsBroadcastingType,
                label: Text('BS'),
              ),
              if (showCs)
                const ButtonSegment<int>(
                  value: csBroadcastingType,
                  label: Text('CS'),
                ),
            ],
            selected: {_selectedBand},
            onSelectionChanged: (selection) => setState(() {
              _selectedBand = selection.first;
              _scrolledToNow = false;
            }),
          ),
        ),
        Expanded(
          child: guideAsync.when(
            loading: () => const LoadingView(),
            error: (e, _) => ErrorView(
              message: userMessageForError(e),
              onRetry: () {
                ref.invalidate(schedulesProvider(reg));
                _invalidateBandProviders(reg, band);
              },
            ),
            data: (guide) => Stack(
              children: [
                _GuideView(
                  reg: reg,
                  reservedIndex: reservedIndex,
                  reservedStyle: ref.watch(epgReservedStyleProvider),
                  zoomScale: _zoomScale,
                  onZoomUpdate: _handleZoomUpdate,
                  guide: guideWithSubchannelSetting(
                    guide,
                    ref.watch(showSubchannelsProvider),
                  ),
                  hiddenGenres: ref.watch(hiddenEpgGenresProvider),
                  onWatchEvent: (channel) => openLiveChannelForEpg(
                    context,
                    ref,
                    reg: reg,
                    channel: channel,
                  ),
                  onDeleteReserved: (schedule) =>
                      deleteScheduleAndInvalidate(ref, reg, schedule),
                  logos: logos,
                  selectedDay: _selectedDay,
                  onSelectDay: (day) => setState(() {
                    _selectedDay = day;
                    _scrolledToNow = false;
                  }),
                  rulerController: _rulerController,
                  bodyController: _bodyController,
                  gridController: _gridController,
                  scrolledToNow: _scrolledToNow,
                  onScrolledToNow: () => _scrolledToNow = true,
                ),
                // The zoom badge (epg_zoom.dart): the
                // current scale while a pinch lands and
                // briefly after. While the zoom is off
                // 1.0 a small reset button stays, so the
                // way back is always on the grid.
                if (_zoomBadgeVisible)
                  Positioned(
                    top: 48,
                    right: 12,
                    child: Material(
                      elevation: 3,
                      borderRadius: BorderRadius.circular(16),
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Text('${(_zoomScale * 100).round()}%'),
                      ),
                    ),
                  )
                else if (_zoomScale != 1.0)
                  Positioned(
                    top: 48,
                    right: 12,
                    child: Material(
                      elevation: 3,
                      shape: const CircleBorder(),
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      child: IconButton(
                        icon: const Icon(Icons.zoom_out_map, size: 18),
                        tooltip: 'ズームをリセット',
                        onPressed: _resetZoom,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _GuideView extends StatelessWidget {
  const _GuideView({
    required this.reg,
    required this.reservedIndex,
    required this.reservedStyle,
    required this.zoomScale,
    required this.onZoomUpdate,
    required this.guide,
    required this.hiddenGenres,
    required this.onWatchEvent,
    required this.onDeleteReserved,
    required this.logos,
    required this.selectedDay,
    required this.onSelectDay,
    required this.rulerController,
    required this.bodyController,
    required this.gridController,
    required this.scrolledToNow,
    required this.onScrolledToNow,
  });

  final RegisteredNasne reg;

  /// Which events already have a reservation (plan 120).
  final EpgReservedIndex reservedIndex;

  /// How a reserved event's tile is marked (the viewer's
  /// style choice, epg_reserved_style.dart).
  final EpgReservedStyle reservedStyle;

  /// The pinch zoom's scale and its change report
  /// (epg_zoom.dart).
  final double zoomScale;
  final void Function(double scale, Offset focal) onZoomUpdate;
  final EpgGuide guide;

  /// Genres the viewer marked as not watched (plan 95):
  /// their tiles paint blank.
  final Set<int> hiddenGenres;

  /// Opens live viewing for a guide channel (plan 95);
  /// offered from the event detail while the event is on air.
  final void Function(Channel channel) onWatchEvent;

  /// Deletes the reservation covering a guide event
  /// (plan 124); wired by the screen to the device.
  final Future<void> Function(RecordSchedule schedule) onDeleteReserved;
  final Map<int, List<int>> logos;
  final DateTime? selectedDay;
  final ValueChanged<DateTime> onSelectDay;
  final ScrollController rulerController;
  final ScrollController bodyController;
  final ScrollController gridController;
  final bool scrolledToNow;
  final VoidCallback onScrolledToNow;

  @override
  Widget build(BuildContext context) {
    final metrics = computeEpgZoomMetrics(zoomScale);
    final from = guide.from;
    final to = guide.to;
    if (from == null || to == null || guide.services.isEmpty) {
      return const Center(child: Text('番組データがありません。'));
    }
    final firstDay = _EpgScreenState._jstDateOf(from);
    final lastDay = _EpgScreenState._jstDateOf(
      to.subtract(const Duration(seconds: 1)),
    );
    final days = <DateTime>[
      for (
        var d = firstDay;
        !d.isAfter(lastDay);
        d = d.add(const Duration(days: 1))
      )
        d,
    ];
    final today = _EpgScreenState._jstDateOf(DateTime.now());
    final day = selectedDay != null && days.contains(selectedDay)
        ? selectedDay!
        : (days.contains(today) ? today : days.first);
    final dayStart = _EpgScreenState._jstDayStart(day);
    final dayEnd = dayStart.add(const Duration(days: 1));

    // Initial position: one hour before "now" when today is shown.
    if (!scrolledToNow && day == today) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (bodyController.hasClients) {
          final now = DateTime.now();
          final minutes = now.difference(dayStart).inMinutes - 60;
          // Clamp to the scrollable range: late in the evening the
          // raw target exceeds the maximum extent, and an out-of-range
          // rest position leaves the grid in a corrected state that
          // does not accept drags cleanly (plan 23).
          final target = math.max(0, minutes * metrics.pxPerMinute).toDouble();
          bodyController.jumpTo(
            math.min(target, bodyController.position.maxScrollExtent),
          );
        }
        onScrolledToNow();
      });
    }

    return Column(
      children: [
        _DaySelector(days: days, selected: day, onSelect: onSelectDay),
        const Divider(height: 1),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: _rulerWidth,
                child: Column(
                  children: [
                    const SizedBox(height: _headerHeight),
                    Expanded(
                      child: _TimeRuler(
                        controller: rulerController,
                        metrics: metrics,
                      ),
                    ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: _GuideGridScroll(
                  gridController: gridController,
                  bodyController: bodyController,
                  zoomScale: zoomScale,
                  channelWidth: metrics.channelWidth,
                  onZoomUpdate: onZoomUpdate,
                  child: SizedBox(
                    width: metrics.channelWidth * guide.services.length,
                    child: Column(
                      children: [
                        _ChannelHeader(
                          services: guide.services,
                          logos: logos,
                          metrics: metrics,
                        ),
                        Expanded(
                          child: _DayGrid(
                            reg: reg,
                            reservedIndex: reservedIndex,
                            reservedStyle: reservedStyle,
                            metrics: metrics,
                            services: guide.services,
                            hiddenGenres: hiddenGenres,
                            onWatchEvent: onWatchEvent,
                            onDeleteReserved: onDeleteReserved,
                            dayStart: dayStart,
                            dayEnd: dayEnd,
                            controller: bodyController,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DaySelector extends StatelessWidget {
  const _DaySelector({
    required this.days,
    required this.selected,
    required this.onSelect,
  });

  final List<DateTime> days;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final today = _EpgScreenState._jstDateOf(DateTime.now());
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          for (final day in days)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text(
                  day == today
                      ? '今日 ${day.month}/${day.day}'
                      : '${day.month}/${day.day} (${formatWeekdayJst(day.add(const Duration(hours: 9)))})',
                ),
                selected: day == selected,
                onSelected: (_) => onSelect(day),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChannelHeader extends StatelessWidget {
  const _ChannelHeader({
    required this.services,
    required this.logos,
    required this.metrics,
  });

  final List<EpgServiceGuide> services;
  final Map<int, List<int>> logos;
  final EpgZoomMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: _headerHeight,
      child: Row(
        children: [
          for (final service in services)
            SizedBox(
              width: metrics.channelWidth,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (logos[service.channel.serviceId] != null)
                      SizedBox(
                        height: 24,
                        child: Image.memory(
                          Uint8List.fromList(logos[service.channel.serviceId]!),
                          fit: BoxFit.contain,
                        ),
                      ),
                    Text(
                      service.channel.serviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: metrics.headerFontSize,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TimeRuler extends StatelessWidget {
  const _TimeRuler({required this.controller, required this.metrics});

  final ScrollController controller;
  final EpgZoomMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      controller: controller,
      physics: const NeverScrollableScrollPhysics(),
      child: SizedBox(
        height: 24 * 60 * metrics.pxPerMinute,
        child: Stack(
          children: [
            for (var hour = 0; hour < 24; hour++)
              Positioned(
                top: hour * 60 * metrics.pxPerMinute + 2,
                left: 0,
                right: 0,
                child: Text(
                  '$hour',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: metrics.timeFontSize,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DayGrid extends StatelessWidget {
  const _DayGrid({
    required this.reg,
    required this.reservedIndex,
    required this.reservedStyle,
    required this.metrics,
    required this.services,
    required this.hiddenGenres,
    required this.onWatchEvent,
    required this.onDeleteReserved,
    required this.dayStart,
    required this.dayEnd,
    required this.controller,
  });

  final RegisteredNasne reg;
  final EpgReservedIndex reservedIndex;
  final EpgReservedStyle reservedStyle;
  final EpgZoomMetrics metrics;
  final List<EpgServiceGuide> services;
  final Set<int> hiddenGenres;
  final void Function(Channel channel) onWatchEvent;

  /// Deletes the reservation covering a guide event
  /// (plan 124); wired by the screen to the device.
  final Future<void> Function(RecordSchedule schedule) onDeleteReserved;
  final DateTime dayStart;
  final DateTime dayEnd;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final dayHeight = 24 * 60 * metrics.pxPerMinute;
    final isToday =
        _EpgScreenState._jstDateOf(DateTime.now()) ==
        _EpgScreenState._jstDateOf(dayStart);
    final nowOffset = isToday
        ? DateTime.now().difference(dayStart).inMinutes * metrics.pxPerMinute
        : null;
    return SingleChildScrollView(
      controller: controller,
      child: SizedBox(
        height: dayHeight,
        child: Stack(
          children: [
            // Hour gridlines.
            for (var hour = 0; hour <= 24; hour++)
              Positioned(
                top: hour * 60 * metrics.pxPerMinute,
                left: 0,
                right: 0,
                child: const Divider(height: 1),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < services.length; i++)
                  SizedBox(
                    width: metrics.channelWidth,
                    height: dayHeight,
                    child: Stack(
                      children: [
                        for (final event in services[i].events.where(
                          (e) =>
                              e.end.isAfter(dayStart) &&
                              e.start.isBefore(dayEnd),
                        ))
                          _EventTile(
                            key: ValueKey(
                              '${services[i].channel.serviceId}-${event.eventId}-${event.start}',
                            ),
                            event: event,
                            channel: services[i].channel,
                            channelName: services[i].channel.serviceName,
                            reg: reg,
                            dayStart: dayStart,
                            suppressed: epgGenreSuppressed(
                              event.genreLevel1,
                              hiddenGenres,
                            ),
                            reserved: reservedIndex.isReserved(
                              services[i].channel,
                              event,
                            ),
                            reservedStyle: reservedStyle,
                            metrics: metrics,
                            reservedSchedule: reservedIndex.scheduleFor(
                              services[i].channel,
                              event,
                            ),
                            onDeleteReserved: onDeleteReserved,
                            onWatch: () => onWatchEvent(services[i].channel),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
            if (nowOffset != null && nowOffset >= 0 && nowOffset <= dayHeight)
              Positioned(
                top: nowOffset,
                left: 0,
                right: 0,
                child: Container(height: 2, color: Colors.red),
              ),
          ],
        ),
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({
    super.key,
    required this.event,
    required this.channel,
    required this.channelName,
    required this.reg,
    required this.dayStart,
    required this.suppressed,
    required this.reserved,
    required this.reservedStyle,
    required this.reservedSchedule,
    required this.onDeleteReserved,
    required this.onWatch,
    required this.metrics,
  });

  final EpgEvent event;
  final Channel channel;
  final String channelName;
  final RegisteredNasne reg;
  final DateTime dayStart;

  /// The event's genre is one the viewer marked as not
  /// watched (plan 95): the tile paints as a blank of plain
  /// surface colour — no tint, no text — so it does not draw
  /// the eye. The slot and the tap (the detail dialog) stay.
  final bool suppressed;

  /// The event already has a recording reservation
  /// (plan 120): the tile is framed in red, over whatever
  /// tint (or suppression blank) it otherwise paints, so
  /// the reservation reads at a glance without hiding
  /// the genre.
  final bool reserved;

  /// How the reservation is marked (the viewer's style
  /// choice): the frame above, a full red fill, or the
  /// frame with a corner dot (epg_reserved_style.dart).
  /// Only a reserved tile is marked, under every style.
  final EpgReservedStyle reservedStyle;

  /// The reservation covering this event, when there is
  /// one (plan 124): the detail dialog offers deleting it
  /// instead of a new reservation.
  final RecordSchedule? reservedSchedule;

  /// Deletes [reservedSchedule] on the device (plan 124).
  final Future<void> Function(RecordSchedule schedule) onDeleteReserved;

  /// Opens live viewing for this tile's channel (plan 95);
  /// the detail dialog offers it only while the event is on
  /// air.
  final VoidCallback onWatch;

  /// The grid's geometry at the current zoom scale
  /// (epg_zoom.dart).
  final EpgZoomMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final startMin = math.max(0, event.start.difference(dayStart).inMinutes);
    final endMin = math.min(24 * 60, event.end.difference(dayStart).inMinutes);
    final top = startMin * metrics.pxPerMinute;
    final height = math.max(10, (endMin - startMin) * metrics.pxPerMinute - 1);
    final title = event.title;
    // The title's broadcast marks (字 / 再 / ...), shown
    // as miniature badges on the time line; the title
    // text itself renders cleaned of them
    // (epg_title_badges.dart).
    final titleMarks = title == null
        ? const ParsedBroadcastTitle(cleanTitle: '')
        : parseBroadcastTitleBadges(title);
    final timeText = formatTimeJst(event.start);
    // The fill style paints the whole tile in the reserved
    // red; its text turns white to stay readable on it.
    // Every other style keeps the text colours below.
    final filled = epgReservedFillsTile(reservedStyle, reserved);
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      color: filled ? Colors.white : theme.colorScheme.primary,
      fontWeight: FontWeight.bold,
      fontSize: metrics.timeFontSize,
    );
    final titleStyle = filled
        ? theme.textTheme.bodySmall?.copyWith(
            color: Colors.white,
            fontSize: metrics.titleFontSize,
          )
        : theme.textTheme.bodySmall?.copyWith(fontSize: metrics.titleFontSize);
    // Title lines that fit under the time line: the time
    // line runs at the zoom's time font size (about 1.45x
    // its size in line height) and a title line at the
    // zoom's title line height, with 2px of vertical
    // padding at each edge.
    final maxTitleLines =
        ((height - 4 - metrics.timeFontSize * 1.45) / metrics.titleLineHeightPx)
            .floor();
    return Positioned(
      top: top,
      left: 1,
      right: 1,
      height: height.toDouble(),
      child: Container(
        // The reserved marking (plan 120) is a foreground
        // decoration under the frame styles: it paints over
        // the tile's edge and leaves the genre tint inside
        // untouched. The fill style instead paints the tile
        // itself (the Material colour below), so it carries
        // no foreground decoration.
        foregroundDecoration: epgReservedForegroundDecoration(
          reservedStyle,
          reserved,
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: Material(
                // Tiles are tinted by the event's genre (plan 86,
                // plan 85 item 10); events without a known genre
                // keep the neutral colour they have always had.
                // A suppressed genre (plan 95) paints the plain
                // surface instead, with no text below. A reserved
                // tile under the fill style paints in the
                // reserved red instead of its tint.
                color: suppressed
                    ? theme.colorScheme.surface
                    : filled
                    ? epgReservedFrameColor
                    : epgGenreTileColor(
                        genreLevel1: event.genreLevel1,
                        surface: theme.colorScheme.surface,
                        fallback: theme.colorScheme.surfaceContainerHighest,
                      ),
                borderRadius: BorderRadius.circular(3),
                // Tiles too short for their text must not paint outside
                // their box: spilled glyphs used to bleed into the tile
                // below and get half-covered there (plan 22).
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  borderRadius: BorderRadius.circular(3),
                  onTap: () => showEpgEventDetail(
                    context,
                    reg: reg,
                    channel: channel,
                    channelName: channelName,
                    event: event,
                    onWatch: onWatch,
                    reservedSchedule: reservedSchedule,
                    onDeleteReserved: onDeleteReserved,
                  ),
                  child: suppressed
                      ? const SizedBox.expand()
                      : maxTitleLines >= 1
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(timeText, style: timeStyle),
                                  const Spacer(),
                                  for (final mark in titleMarks.attributeMarks)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 2),
                                      child: BroadcastMarkBadge(
                                        label: mark,
                                        inverted: filled,
                                      ),
                                    ),
                                ],
                              ),
                              if (title != null)
                                Expanded(
                                  child: BroadcastTitleText(
                                    title: title,
                                    style: titleStyle,
                                    maxLines: maxTitleLines.clamp(1, 4),
                                    inverted: filled,
                                  ),
                                ),
                            ],
                          ),
                        )
                      : Padding(
                          // Compact form for tiles too short for two lines:
                          // time and title share one small line.
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                timeText,
                                style: timeStyle?.copyWith(
                                  fontSize: 10,
                                  height: 1.1,
                                ),
                              ),
                              if (title != null) ...[
                                const SizedBox(width: 4),
                                Expanded(
                                  child: BroadcastTitleText(
                                    title: title,
                                    style: titleStyle?.copyWith(
                                      fontSize: 10,
                                      height: 1.1,
                                    ),
                                    inverted: filled,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
              ),
            ),
            // The frame-with-dot style's second cue: a dot
            // at the tile's top-right corner, inside the
            // frame. Pointer-transparent — the tile's tap
            // keeps the whole surface.
            if (epgReservedShowsDot(reservedStyle, reserved))
              const Positioned(
                top: 3,
                right: 3,
                child: IgnorePointer(child: EpgReservedDot()),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shows the programme detail dialog for a guide [event],
/// with the reservation action wired to the prefilled form
/// when the event has not ended yet. Shared by the guide
/// grid's tiles and the programme search results (plan 86),
/// so both paths offer exactly the same detail and the same
/// way into a reservation.
///
/// Reserve from the guide (plan 28): opens the create form
/// prefilled with this event, through the same XSRS create
/// path as a manual reservation. Events that have already
/// ended cannot be reserved.
///
/// Watch from the guide (plan 95): while the event is on air,
/// [onWatch] — wired by the caller to the channel's live
/// viewing — is offered next to the reservation. Before the
/// start and after the end there is nothing of this event to
/// watch (the live stream carries whatever is on air then),
/// so the action is not shown at all.
///
/// Delete from the guide (plan 124): when the event is
/// already reserved — [reservedSchedule] is the concrete
/// reservation the guide's marking matched (plan 120) —
/// the dialog offers deleting that reservation instead of
/// the reservation form, through [onDeleteReserved].
void showEpgEventDetail(
  BuildContext context, {
  required RegisteredNasne reg,
  required Channel channel,
  required String channelName,
  required EpgEvent event,
  VoidCallback? onWatch,
  RecordSchedule? reservedSchedule,
  Future<void> Function(RecordSchedule schedule)? onDeleteReserved,
}) {
  final now = DateTime.now();
  final watchable =
      onWatch != null && !event.start.isAfter(now) && event.end.isAfter(now);
  showDialog<void>(
    context: context,
    builder: (dialogContext) => EpgEventDetailDialog(
      event: event,
      channelName: channelName,
      onReserve: event.end.isAfter(now)
          ? () {
              Navigator.of(dialogContext).pop();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ScheduleFormPage.fromEpg(
                    reg,
                    channel: channel,
                    event: event,
                  ),
                ),
              );
            }
          : null,
      onWatch: watchable
          ? () {
              Navigator.of(dialogContext).pop();
              onWatch();
            }
          : null,
      onDeleteReservation: reservedSchedule != null && onDeleteReserved != null
          ? () => _deleteReservedFromDetail(
              context,
              dialogContext,
              reservedSchedule,
              onDeleteReserved,
            )
          : null,
    ),
  );
}

/// The delete flow behind the detail dialog's
/// delete-reservation action (plan 124): confirm, delete
/// the matched reservation on the device, then close the
/// detail and report. The reservation-list invalidation
/// rides along in [onDeleteReserved], so the guide's red
/// frame clears with the same repaint as the schedules
/// tab. A refusal from the device keeps the detail open
/// and shows the reason, the way the schedules tab's
/// delete does.
Future<void> _deleteReservedFromDetail(
  BuildContext context,
  BuildContext dialogContext,
  RecordSchedule schedule,
  Future<void> Function(RecordSchedule schedule) onDeleteReserved,
) async {
  final ok = await confirmDialog(
    context,
    title: '予約を削除',
    message: '${formatDateTimeWithWeekdayJst(schedule.start)} の予約を削除しますか？',
  );
  if (!ok) return;
  try {
    await onDeleteReserved(schedule);
  } on NasneError catch (e) {
    if (context.mounted) showSnack(context, userMessageForError(e));
    return;
  }
  if (context.mounted) {
    Navigator.of(dialogContext).pop();
    showSnack(context, '予約を削除しました');
  }
}

class EpgEventDetailDialog extends StatelessWidget {
  const EpgEventDetailDialog({
    super.key,
    required this.event,
    required this.channelName,
    this.onReserve,
    this.onWatch,
    this.onDeleteReservation,
  });

  final EpgEvent event;
  final String channelName;

  /// Opens the prefilled reservation form (plan 28); null when
  /// the event has already ended.
  final VoidCallback? onReserve;

  /// Opens the channel's live viewing (plan 95); null unless
  /// the event is on air now.
  final VoidCallback? onWatch;

  /// Deletes the reservation this event already has
  /// (plan 124); when given, it replaces the reservation
  /// action — a reserved event is un-reserved from here,
  /// not reserved twice.
  final VoidCallback? onDeleteReservation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final genreLabel = epgGenreLabel(event.genreLevel1);
    // TV: the primary action (reserve — or delete, which
    // replaces it for a reserved event (plan 124) — else
    // watch, else close) takes focus as the dialog opens
    // (plan 134). Exactly one action carries autofocus in
    // every combination; the destructive step itself is the
    // confirmation behind the delete action, which focuses
    // its cancel side (see confirmDialog).
    final tv = isTvVariant(context);
    return AlertDialog(
      title: BroadcastTitleText(title: event.title ?? '番組情報なし', maxLines: 3),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(channelName, style: theme.textTheme.bodySmall),
            // The title's attribute marks as badges under
            // the channel name (epg_title_badges.dart).
            if (event.title != null &&
                parseBroadcastTitleBadges(event.title!)
                    .attributeMarks
                    .isNotEmpty) ...[
              const SizedBox(height: 6),
              BroadcastMarkBadgesRow(title: event.title!),
            ],
            if (genreLabel != null)
              Text('ジャンル: $genreLabel', style: theme.textTheme.bodySmall),
            Text(
              '${formatDateTimeWithWeekdayJst(event.start)} 〜 '
              '${formatTimeJst(event.end)}'
              '（${event.duration.inMinutes}分）',
              style: theme.textTheme.bodyMedium,
            ),
            if (event.shortText != null && event.shortText!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(event.shortText!),
            ],
            if (event.description != null && event.description!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('番組内容', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(event.description!),
            ],
            if (event.cast != null && event.cast!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('出演者', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(event.cast!),
            ],
            for (final item in event.extendedItems) ...[
              const SizedBox(height: 12),
              Text(item.label, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(item.value),
            ],
            if (event.extendedText != null &&
                event.extendedText!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(event.extendedText!),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          autofocus:
              tv &&
              onWatch == null &&
              onReserve == null &&
              onDeleteReservation == null,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
        if (onWatch != null)
          FilledButton.icon(
            autofocus: tv && onReserve == null && onDeleteReservation == null,
            onPressed: onWatch,
            icon: const Icon(Icons.live_tv, size: 18),
            label: const Text('試聴'),
          ),
        if (onDeleteReservation != null)
          FilledButton.icon(
            autofocus: tv,
            onPressed: onDeleteReservation,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('予約を削除'),
          )
        else if (onReserve != null)
          FilledButton.icon(
            autofocus: tv,
            onPressed: onReserve,
            icon: const Icon(Icons.fiber_manual_record, size: 18),
            label: const Text('録画予約'),
          ),
      ],
    );
  }
}
