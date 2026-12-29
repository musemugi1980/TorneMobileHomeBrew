/// Tailscale integration (plan 175): knowing whether the
/// Tailscale app is present and its VPN is up, asking it to
/// connect, and opening it — the pieces the startup guard
/// (ui/tailscale_guard.dart) builds on.
///
/// The motivating environment is a TV or phone that reaches
/// its nasne over a tailnet (a Tailscale address, a MagicDNS
/// name, or a subnet route): cold-booted before the VPN is
/// up, the app's first discovery and HTTP requests run into a
/// network that is not there yet and can stall for tens of
/// seconds. The guard holds the shell until the unit answers
/// or the viewer decides to proceed anyway.
///
/// Android uses a small method channel to MainActivity (no
/// package dependency, the line the wakelock and
/// external-browser channels already follow). iOS can open the
/// Tailscale app through its deep link; the startup guard
/// itself remains Android-only. Every call answers a safe
/// default on other platforms, on a native build predating the
/// channel, and on platform errors, so callers never branch on
/// availability.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Whether [host] names a route that only exists while
/// Tailscale is connected: an address in the Tailscale IPv4
/// range (100.64.0.0/10, the CGNAT block Tailscale assigns
/// from) or a MagicDNS name (which resolves only inside a
/// tailnet). A LAN address is NOT such a host — it may still
/// be reached over a subnet route, which this cannot tell
/// from the address alone; the TV edition's guard does not
/// rely on the address (see tailscale_guard.dart).
bool isTailscaleHost(String host) {
  final trimmed = host.trim().toLowerCase();
  if (trimmed.isEmpty) return false;
  if (trimmed.endsWith('.ts.net')) return true;
  final parts = trimmed.split('.');
  if (parts.length != 4) return false;
  final first = int.tryParse(parts[0]);
  final second = int.tryParse(parts[1]);
  if (first == null || second == null) return false;
  return first == 100 && second >= 64 && second <= 127;
}

/// Whether the settings entry is shown. Android keeps the
/// installed check: without the app there is nothing to open.
/// iOS always shows it: `canOpenURL` depends on the host app's
/// `LSApplicationQueriesSchemes`, which a sideload host such as
/// LiveContainer may not carry for this app, so a false answer
/// there does not prove the Tailscale app is absent. The tap
/// still attempts the deep link and reports failure normally.
bool tailscaleLaunchTileVisible({
  required bool isAndroid,
  required bool isIOS,
  required bool tailscaleInstalled,
}) {
  if (isIOS) return true;
  if (isAndroid) return tailscaleInstalled;
  return false;
}

/// Whether the startup guard engages at all: Android, the
/// Tailscale app present, and either the TV edition (whose
/// cold boot races the VPN regardless of how the unit is
/// addressed — a subnet route hides behind a LAN address) or
/// at least one registered unit addressed over the tailnet.
/// Everywhere else the guard is a pass-through, so a unit on
/// the home LAN with no Tailscale involved never sees it.
bool tailscaleGuardApplies({
  required bool isAndroid,
  required bool isTvVariant,
  required bool tailscaleInstalled,
  required Iterable<String> registeredHosts,
}) {
  if (!isAndroid || !tailscaleInstalled) return false;
  if (isTvVariant) return true;
  return registeredHosts.any(isTailscaleHost);
}

/// The Tailscale platform calls. Unsupported platforms and
/// platform failures answer false (see the library comment);
/// [isNasneReachable] and [isAnyNasneReachable] are plain Dart
/// socket probes and work on every platform.
class TailscaleHelper {
  TailscaleHelper({
    Future<Object?> Function(String method)? channelCall,
    Future<bool> Function(String method, String url)? urlChannelCall,
    bool? isAndroidOverride,
    bool? isIOSOverride,
  }) : _channelCall = channelCall ?? _defaultChannelCall,
       _urlChannelCall = urlChannelCall ?? _defaultUrlChannelCall,
       _isAndroidOverride = // ignore: prefer_initializing_formals
           isAndroidOverride,
       _isIOSOverride = // ignore: prefer_initializing_formals
           isIOSOverride;

  /// The undocumented Tailscale deep link reported to open the
  /// app on iOS/iPadOS/macOS. The bare scheme and the connect
  /// path are deliberately not used: they surface an
  /// authentication error instead of simply opening the app.
  static const iosLaunchUrl = 'tailscale://navigate/main/devices';

  static const MethodChannel _channel = MethodChannel(
    'com.markun.tmhb/tailscale',
  );

  static const MethodChannel _urlChannel = MethodChannel(
    'com.markun.tmhb/external_browser',
  );

  static Future<Object?> _defaultChannelCall(String method) =>
      _channel.invokeMethod<Object?>(method);

  static Future<bool> _defaultUrlChannelCall(String method, String url) async =>
      await _urlChannel.invokeMethod<bool>(method, url) ?? false;

  final Future<Object?> Function(String method) _channelCall;
  final Future<bool> Function(String method, String url) _urlChannelCall;
  final bool? _isAndroidOverride;
  final bool? _isIOSOverride;

  bool get isAndroid => _isAndroidOverride ?? Platform.isAndroid;

  bool get isIOS => _isIOSOverride ?? Platform.isIOS;

  Future<bool> _callUrlBool(String method, String url) async {
    try {
      return await _urlChannelCall(method, url);
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> _callBool(String method) async {
    if (!isAndroid) return false;
    try {
      return await _channelCall(method) == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Whether any VPN is active on the device (the platform
  /// cannot say whose; paired with [isTailscaleInstalled] it
  /// is the signal the guard polls).
  Future<bool> isVpnActive() => _callBool('isVpnActive');

  /// Whether the Tailscale app is installed. On iOS this is
  /// `canOpenURL` for the launch deep link, which requires the
  /// `tailscale` scheme in `LSApplicationQueriesSchemes`.
  Future<bool> isTailscaleInstalled() async {
    if (isAndroid) return _callBool('isTailscaleInstalled');
    if (isIOS) return _callUrlBool('canOpenUrl', iosLaunchUrl);
    return false;
  }

  /// Asks the Tailscale app to connect its VPN in the
  /// background (its documented connect broadcast). True when
  /// the request was handed over, not when the VPN is up —
  /// callers poll reachability for that.
  Future<bool> tryConnectTailscale() => _callBool('tryConnectTailscale');

  /// Opens the Tailscale app. True when it was launched.
  Future<bool> launchTailscale() async {
    if (isAndroid) return _callBool('launchTailscale');
    if (isIOS) return _callUrlBool('openUrl', iosLaunchUrl);
    return false;
  }

  /// Whether a TCP connection to the unit's WebAPI port
  /// (64210) or media port (64220) succeeds within [timeout]:
  /// the two race, and either answering counts — the unit is
  /// there. The probe is deliberately at the TCP level: it
  /// must work before any HTTP client state exists, and it
  /// must not consume a pooled socket the app will reuse.
  Future<bool> isNasneReachable(
    String host, {
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    final completer = Completer<bool>();
    var remaining = 2;

    void onAttemptDone(bool ok) {
      if (completer.isCompleted) return;
      if (ok) {
        completer.complete(true);
        return;
      }
      remaining--;
      if (remaining == 0) completer.complete(false);
    }

    for (final port in const [64210, 64220]) {
      unawaited(() async {
        try {
          final socket = await Socket.connect(host, port, timeout: timeout);
          socket.destroy();
          onAttemptDone(true);
        } catch (_) {
          onAttemptDone(false);
        }
      }());
    }
    return completer.future;
  }

  /// Whether any of [hosts] answers (see [isNasneReachable]):
  /// the guard waits for the first registered unit, whichever
  /// route it sits on.
  Future<bool> isAnyNasneReachable(
    Iterable<String> hosts, {
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    final uniqueHosts = <String>{
      for (final host in hosts)
        if (host.trim().isNotEmpty) host.trim(),
    }.toList();
    if (uniqueHosts.isEmpty) return false;
    final completer = Completer<bool>();
    var remaining = uniqueHosts.length;
    for (final host in uniqueHosts) {
      unawaited(() async {
        var ok = false;
        try {
          ok = await isNasneReachable(host, timeout: timeout);
        } catch (_) {
          ok = false;
        }
        if (completer.isCompleted) return;
        if (ok) {
          completer.complete(true);
          return;
        }
        remaining--;
        if (remaining == 0) completer.complete(false);
      }());
    }
    return completer.future;
  }
}
