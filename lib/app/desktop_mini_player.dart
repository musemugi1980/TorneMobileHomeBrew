/// Windows mini-player window control (plan 185 supplement).
///
/// The native runner owns the actual HWND transition. This class
/// only carries the remembered geometry through the existing
/// key-value store and keeps every platform failure contained:
/// a broken stored value or a missing channel must never stop
/// playback or leave the Dart side believing the window moved.
library;

import 'dart:convert';

import 'package:flutter/services.dart';

import '../core/core.dart';

/// A remembered mini-player rectangle in physical screen pixels.
class MiniPlayerGeometry {
  const MiniPlayerGeometry({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.dpi,
    required this.pinned,
  });

  final int x;
  final int y;
  final int width;
  final int height;
  final int dpi;
  final bool pinned;

  bool get isValid =>
      x >= -100000 &&
      x <= 100000 &&
      y >= -100000 &&
      y <= 100000 &&
      width >= 160 &&
      width <= 16000 &&
      height >= 90 &&
      height <= 16000 &&
      dpi >= 48 &&
      dpi <= 960;

  Map<String, Object?> toMap() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'dpi': dpi,
    'pinned': pinned,
  };

  String toJsonString() => jsonEncode(toMap());

  static MiniPlayerGeometry? fromMap(Object? value) {
    if (value is! Map) return null;
    int? readInt(String key) {
      final raw = value[key];
      if (raw is int) return raw;
      if (raw is num && raw.isFinite) return raw.round();
      return null;
    }

    final x = readInt('x');
    final y = readInt('y');
    final width = readInt('width');
    final height = readInt('height');
    final dpi = readInt('dpi') ?? 96;
    if (x == null || y == null || width == null || height == null) {
      return null;
    }
    final geometry = MiniPlayerGeometry(
      x: x,
      y: y,
      width: width,
      height: height,
      dpi: dpi,
      pinned: value['pinned'] != false,
    );
    return geometry.isValid ? geometry : null;
  }

  static MiniPlayerGeometry? fromJsonString(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return fromMap(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }
}

/// Dart side of the Windows runner's mini-player channel.
class DesktopMiniPlayer {
  DesktopMiniPlayer(
    this.store, {
    this.channel = const MethodChannel('com.markun.tmhb/window_control'),
  });

  static const geometryKey = 'windows_mini_player_geometry_v1';

  final KeyValueStore store;
  final MethodChannel channel;
  String? _lastSaved;

  Future<bool> _call(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Enters mini mode at the remembered rectangle, or at the
  /// runner's default placement when nothing usable is stored.
  Future<bool> enter() async {
    MiniPlayerGeometry? geometry;
    try {
      final raw = await store.read(geometryKey);
      geometry = MiniPlayerGeometry.fromJsonString(raw);
      _lastSaved = geometry?.toJsonString();
    } catch (_) {
      // A failed settings read falls back to default placement.
      geometry = null;
      _lastSaved = null;
    }
    return _call('enterMiniPlayer', geometry?.toMap());
  }

  Future<MiniPlayerGeometry?> geometry() async {
    try {
      final raw = await channel.invokeMapMethod<String, Object?>(
        'miniPlayerGeometry',
      );
      return MiniPlayerGeometry.fromMap(raw);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Persists the current rectangle when it changed. Corrupt or
  /// partial native answers are ignored rather than overwriting
  /// the last good remembered placement.
  Future<void> save() async {
    final current = await geometry();
    if (current == null) return;
    final raw = current.toJsonString();
    if (raw == _lastSaved) return;
    try {
      await store.write(geometryKey, raw);
      _lastSaved = raw;
    } catch (_) {
      // The next periodic save retries while mini mode lasts.
    }
  }

  Future<bool> isPinned() async => (await geometry())?.pinned ?? true;

  Future<bool> exit() async {
    await save();
    return _call('exitMiniPlayer');
  }

  Future<bool> setPinned(bool pinned) =>
      _call('setMiniPlayerPinned', {'pinned': pinned});

  Future<bool> drag() => _call('dragMiniPlayer');
}
