/// Fire TV remote long-press / menu key (adopted from
/// nullpon19's fork mod.16): holding the remote's select
/// button for about 450 ms, or pressing the menu button,
/// opens the focused row's operation menu — the remote
/// equivalent of the touch long-press / right click the
/// lists already offer. A short select still activates
/// the row, on release.
///
/// The guard that matters is the release after a long
/// press: the menu opens while the button is still down,
/// and the following key-up must not also activate the
/// row (or the menu item that happens to take focus).
/// The press is therefore consumed from key-down, the
/// activation is deferred to key-up, and a release that
/// follows a fired long press is swallowed. If the menu
/// takes focus so the release never reaches this widget,
/// the swallow flag clears itself on a short timer so
/// the next genuine press is not eaten.
///
/// Only the TV variant installs the handler; everywhere
/// else the child is returned untouched. Real-device
/// confirmation on a Fire TV remote is still outstanding
/// (the key mapping is the platform's standard
/// select / context-menu pair).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/variant.dart';

/// How long select must be held to open the menu.
const Duration tvSelectLongPressDuration = Duration(milliseconds: 450);

/// Wraps [child] with the TV long-press / menu handling
/// described in the library comment. [onActivate] is the
/// row's ordinary select action, [onMenu] opens its
/// operation menu. With [enabled] false (selection mode,
/// say) the child is returned untouched on every
/// variant.
class TvLongPressMenu extends ConsumerStatefulWidget {
  const TvLongPressMenu({
    super.key,
    required this.child,
    required this.onActivate,
    required this.onMenu,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback onActivate;
  final VoidCallback onMenu;
  final bool enabled;

  @override
  ConsumerState<TvLongPressMenu> createState() => _TvLongPressMenuState();
}

class _TvLongPressMenuState extends ConsumerState<TvLongPressMenu> {
  static final _activateKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  Timer? _longPressTimer;
  Timer? _swallowTimer;

  /// The activate key currently held down, if any.
  LogicalKeyboardKey? _downKey;

  /// The long press fired for the current hold: swallow
  /// its release.
  bool _menuFired = false;

  @override
  void dispose() {
    _longPressTimer?.cancel();
    _swallowTimer?.cancel();
    super.dispose();
  }

  void _reset() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _downKey = null;
    _menuFired = false;
  }

  void _fireMenu() {
    _menuFired = true;
    // If the menu takes focus, the release may never
    // reach this handler; do not let the swallow flag
    // outlive the press it belongs to.
    _swallowTimer?.cancel();
    _swallowTimer = Timer(const Duration(milliseconds: 800), _reset);
    widget.onMenu();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu) {
      if (event is KeyDownEvent) _fireMenu();
      return KeyEventResult.handled;
    }
    if (!_activateKeys.contains(key)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      if (_downKey != null) return KeyEventResult.handled;
      _downKey = key;
      _menuFired = false;
      _longPressTimer?.cancel();
      _longPressTimer = Timer(tvSelectLongPressDuration, () {
        if (mounted && _downKey == key) _fireMenu();
      });
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (event is KeyUpEvent) {
      if (_downKey != key) {
        // A release with no matching press here (the menu
        // held focus, say): swallow it while the guard
        // window is open, ignore it otherwise.
        return _menuFired ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      final fired = _menuFired;
      _reset();
      _swallowTimer?.cancel();
      if (!fired) widget.onActivate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || !ref.watch(appVariantProvider).isTv) {
      return widget.child;
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKeyEvent,
      onFocusChange: (focused) {
        if (!focused) _reset();
      },
      child: widget.child,
    );
  }
}
