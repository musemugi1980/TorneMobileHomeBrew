/// Composition root (plan 12.2 / 12.7): Riverpod providers that wire
/// the domain interfaces to their transport implementations. UI and
/// tests depend on the interfaces only; swapping an implementation
/// (e.g. a mock in tests, or a future transport for a newly
/// discovered path) is an override here, never a UI change.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../core/core.dart';
import '../core/dtcp/chase_resume.dart';
import '../ui/epg_reserved_style.dart';
import '../ui/nasuka_speech_policy.dart';
import '../ui/player_hwdec_policy.dart';
import 'ake_socket.dart';
import 'app_icon.dart';
import 'credential_downloads.dart';
import 'debug_log.dart';
import 'external_browser.dart';
import 'file_pick.dart';
import 'log_export.dart';
import 'log_folder.dart';
import 'log_share.dart';
import 'playback_event_log.dart';
import 'multicast_lock.dart';
import 'tailscale.dart';
import 'variant.dart';
import 'wakelock.dart';

final httpClientProvider = Provider<http.Client>((ref) => http.Client());

/// The device's Android SDK int (plan 139), read from the
/// platform side once at startup (app/android_sdk.dart) and
/// handed in as an override by the bootstrap; null — not
/// Android, or the platform did not answer — in tests and
/// headless contexts. The player screen branches the mpv
/// initialization on it (app/mpv_compat.dart).
final androidSdkIntProvider = Provider<int?>((ref) => null);

/// The Tailscale platform helper (plan 175; see
/// app/tailscale.dart). Inert on non-Android platforms: every
/// call answers its safe default there.
final tailscaleHelperProvider = Provider<TailscaleHelper>(
  (ref) => TailscaleHelper(),
);

/// Whether the Tailscale app is installed (plan 175). Always
/// false off Android. The settings screen shows its Tailscale
/// entry on this, and the startup guard reads it to decide
/// whether it can apply at all.
final tailscaleInstalledProvider = FutureProvider<bool>((ref) async {
  final helper = ref.watch(tailscaleHelperProvider);
  if (!helper.isAndroid) return false;
  return helper.isTailscaleInstalled();
});

/// Signal counter bumped when the viewer launches Tailscale
/// from inside the app (the settings entry), so the startup
/// guard knows the app was left on purpose and, on return,
/// waits for the unit and refreshes it (plan 175).
class TailscaleLaunchSignalNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void notifyLaunched() => state++;
}

final tailscaleLaunchSignalProvider =
    NotifierProvider<TailscaleLaunchSignalNotifier, int>(
      TailscaleLaunchSignalNotifier.new,
    );

/// Sleep suppression for the player screen (plan 32, reworked in
/// plan 35): a hand-rolled platform channel flips the OS switch
/// and reads it back, so the debug log shows whether the setting
/// actually stuck.
final wakelockGuardProvider = Provider<WakelockGuard>(
  (ref) => NativeWakelockGuard(),
);

/// The single app-wide wakelock coordinator (plan 35): player
/// screens open sessions on it, and the OS lock is held while
/// any session is playing — one screen ending can no longer drop
/// the lock from under another that is still playing (the
/// build-13 field log showed exactly that).
final playbackWakelockProvider = Provider<PlaybackWakelock>(
  (ref) => PlaybackWakelock(
    guard: ref.watch(wakelockGuardProvider),
    diag: ref.watch(diagLogProvider),
  ),
);

/// Discovery chain (plan 16.3): SSDP and the unicast subnet
/// scan both run and their results are merged — a device that
/// stays silent on SSDP (measured: Buffalo NS-N100) is missed
/// if the scan only runs when SSDP finds nothing. Manual
/// registration stays available in the settings screen
/// regardless. On Android the SSDP step holds a
/// WifiManager.MulticastLock while searching (plan 17).
final discoveryServiceProvider = Provider<DiscoveryService>(
  (ref) => CompositeDiscoveryService([
    SsdpDiscoveryService(
      client: ref.watch(httpClientProvider),
      lockGuard: MethodChannelMulticastLockGuard(),
    ),
    SubnetScanDiscoveryService(client: ref.watch(httpClientProvider)),
  ]),
);

final registrationServiceProvider = Provider<RegistrationService>(
  (ref) => WebApiRegistrationService(client: ref.watch(httpClientProvider)),
);

/// PIXELA discovery chain (design section 18): SSDP and the
/// PIXELA unicast subnet scan both run and their results are
/// merged, mirroring the nasne chain — the scan covers
/// multi-NIC machines whose multicast egress never reaches the
/// LAN the tuner sits on. Manual registration stays available
/// in the settings screen regardless. On Android the SSDP step
/// holds a WifiManager.MulticastLock while searching (plan 17).
final pixelaDiscoveryServiceProvider = Provider<PixelaDiscoveryService>(
  (ref) => CompositePixelaDiscoveryService([
    SsdpDiscoveryService(
      client: ref.watch(httpClientProvider),
      lockGuard: MethodChannelMulticastLockGuard(),
    ),
    PixelaSubnetScanDiscoveryService(
      client: ref.watch(httpClientProvider),
    ),
  ]),
);

final pixelaRegistrationServiceProvider =
    Provider<PixelaRegistrationService>(
  (ref) =>
      SoapPixelaRegistrationService(client: ref.watch(httpClientProvider)),
);

/// Defaults to in-memory; the app entry point overrides this with
/// a file-backed store (app/bootstrap.dart).
final pixelaRegistrationStoreProvider = Provider<PixelaRegistrationStore>(
  (ref) => InMemoryPixelaRegistrationStore(),
);

/// Generic DTCP-IP discovery (docs/generic-dtcp-live-design.md
/// section 2): SSDP only — the subnet scans are nasne / PIXELA
/// specific probes. On Android the search holds a
/// WifiManager.MulticastLock, like the other SSDP searches.
final genericDtcpDiscoveryServiceProvider =
    Provider<GenericDtcpDiscoveryService>(
  (ref) => SsdpDiscoveryService(
    client: ref.watch(httpClientProvider),
    lockGuard: MethodChannelMulticastLockGuard(),
  ),
);

final genericDtcpRegistrationServiceProvider =
    Provider<GenericDtcpRegistrationService>(
  (ref) => BrowseGenericDtcpRegistrationService(
      client: ref.watch(httpClientProvider)),
);

/// Defaults to in-memory; the app entry point overrides this with
/// a file-backed store (app/bootstrap.dart).
final genericDtcpRegistrationStoreProvider =
    Provider<GenericDtcpRegistrationStore>(
  (ref) => InMemoryGenericDtcpRegistrationStore(),
);

/// The generic DTCP-IP live catalog for one registered device
/// (docs/generic-dtcp-live-design.md section 4).
final genericLiveCatalogProvider =
    Provider.family<GenericLiveCatalogService, RegisteredGenericDtcp>(
  (ref, registration) => GenericLiveCatalogService(
    registration: registration,
    discovery: ref.watch(genericDtcpDiscoveryServiceProvider),
    soap: SoapTransport(client: ref.watch(httpClientProvider)),
  ),
);

/// Pairing sessions live in secure storage (design section 3.2);
/// there is no file-backed variant to override.
final pairingSessionStoreProvider = Provider<PairingSessionStore>(
  (ref) => SecurePairingSessionStore(),
);

final pixelaPairingServiceProvider = Provider<PixelaPairingService>(
  (ref) => PixelaPairingService(
    soap: SoapTransport(client: ref.watch(httpClientProvider)),
  ),
);

/// The PIXELA live catalog for one registered tuner (design
/// section 5). The SOAP transport carries its own client so the
/// Browse calls share the pairing calls' connection behaviour.
final pixelaLiveCatalogProvider =
    Provider.family<PixelaLiveCatalog, RegisteredPixela>(
  (ref, registration) => PixelaLiveCatalog(
    registration: registration,
    discovery: ref.watch(pixelaDiscoveryServiceProvider),
    soap: SoapTransport(client: ref.watch(httpClientProvider)),
  ),
);

/// The PIXELA programme-guide service (design section 9).
final pixelaEpgGuideServiceProvider =
    Provider.family<PixelaEpgGuideService, RegisteredPixela>(
  (ref, registration) => PixelaEpgGuideService(
    registration: registration,
    client: ref.watch(httpClientProvider),
  ),
);

/// The PIXELA reservation service (design section 10):
/// plain SOAP, no pairing.
final pixelaScheduleServiceProvider =
    Provider.family<PixelaScheduleService, RegisteredPixela>(
  (ref, registration) => PixelaScheduleService(
    registration: registration,
    soap: SoapTransport(client: ref.watch(httpClientProvider)),
  ),
);

/// The per-device ネットdeナビ credential store for REGZA
/// devices (docs/regza-reservation-design.md section 3-7):
/// pairs live only in the OS vault.
final regzaNaviCredentialStoreProvider =
    Provider<RegzaNaviCredentialStore>(
  (ref) => SecureRegzaNaviCredentialStore(),
);

/// The REGZA reservation service for one registered generic
/// DTCP-IP device (docs/regza-reservation-design.md): the
/// ネットdeナビ PHP API behind Digest authentication.
final regzaNaviScheduleServiceProvider =
    Provider.family<RegzaNaviScheduleService, RegisteredGenericDtcp>(
  (ref, registration) => RegzaNaviScheduleService(
    registration: registration,
    credentialStore: ref.watch(regzaNaviCredentialStoreProvider),
    client: ref.watch(httpClientProvider),
  ),
);

/// The PIXELA recordings service (design section 11):
/// ContentDirectory Browse, no pairing.
final pixelaRecordingServiceProvider =
    Provider.family<PixelaRecordingService, RegisteredPixela>(
  (ref, registration) => PixelaRecordingService(
    registration: registration,
    discovery: ref.watch(pixelaDiscoveryServiceProvider),
    soap: SoapTransport(client: ref.watch(httpClientProvider)),
  ),
);

/// The PIXELA live playback engine for one registered tuner.
final pixelaPlaybackEngineProvider =
    Provider.family<PixelaPlaybackEngine, RegisteredPixela>(
  (ref, registration) => PixelaPlaybackEngine(
    registration: registration,
    discovery: ref.watch(pixelaDiscoveryServiceProvider),
    keyStore: ref.watch(atdrmKeyStoreProvider),
    pairingService: ref.watch(pixelaPairingServiceProvider),
    sessionStore: ref.watch(pairingSessionStoreProvider),
    tunerControl: PixelaTunerControl(
      soap: SoapTransport(client: ref.watch(httpClientProvider)),
    ),
    diag: ref.watch(diagLogProvider),
  ),
);

/// Defaults to in-memory; the app entry point overrides this with a
/// file-backed store in the documents directory (app/bootstrap.dart).
final registrationStoreProvider = Provider<RegistrationStore>(
  (ref) => InMemoryRegistrationStore(),
);

final keyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

/// The key-value store behind the channel cache. Caches live in
/// their own files, away from the settings file: they are
/// rewritten on every fetch while settings are near-fixed, and
/// the standing rule is that writers of different volatility
/// never share a file (plan 96). Defaults to in-memory; the app
/// entry point overrides it (app/bootstrap.dart).
final channelCacheStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

final channelCacheProvider = Provider<ChannelCache>(
  (ref) => ChannelCache(ref.watch(channelCacheStoreProvider)),
);

/// The key-value store behind the programme-guide accumulation
/// cache — its own file again (plan 96). The guide is by far the
/// largest value in the app and is rewritten on every guide
/// fetch, so it shares a file with nothing else.
final epgGuideCacheStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

/// The DTCP-IP credential vault (Phase 5, plan 26.4). The pair
/// itself is read only by the playback engine; the UI uses the
/// summary provider below.
final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => SecureCredentialStore(),
);

/// The key-value store behind [srmStoreProvider]. The SRM is
/// DTCP protocol state (a revocation list) rewritten during AKE,
/// so it lives in its own file, away from both the settings file
/// and the caches (plan 96). Defaults to in-memory; the app
/// entry point overrides it (app/bootstrap.dart).
final srmKeyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => InMemoryKeyValueStore(),
);

/// SRM persistence: signed public data in its own key-value
/// store (plan 26.4; split out in plan 96).
final srmStoreProvider = Provider<KeyValueSrmStore>(
  (ref) => KeyValueSrmStore(ref.watch(srmKeyValueStoreProvider)),
);

/// Non-sensitive facts about the imported pair for the settings UI
/// (presence, device ID, certificate fingerprint). Invalidated
/// after import / delete.
final credentialSummaryProvider = FutureProvider<CredentialSummary?>((
  ref,
) async {
  final credentials = await ref.watch(credentialStoreProvider).load();
  return credentials == null ? null : CredentialSummary.of(credentials);
});

/// The PIXELA credential vault. Independent of the DTCP-IP pair:
/// importing or deleting one never touches the other. The pair
/// itself is read only by the pairing / playback code; the UI
/// uses the presence provider below.
final atdrmKeyStoreProvider = Provider<AtdrmKeyStore>(
  (ref) => SecureAtdrmKeyStore(),
);

/// Whether a PIXELA credential pair has been imported, for the
/// settings UI. Invalidated after import / delete. (There is no
/// summary object: unlike a DTLA certificate, an atDRM pair has
/// no non-sensitive identifier worth showing.)
final atdrmKeysPresentProvider = FutureProvider<bool>((ref) async {
  return await ref.watch(atdrmKeyStoreProvider).load() != null;
});

/// Whether the programme guide shows subchannels (plan 25;
/// default off), persisted in the key-value store.
class ShowSubchannelsNotifier extends Notifier<bool> {
  static const _key = 'epg_show_subchannels';

  @override
  bool build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (value != null && value == 'true' && !state) state = true;
    });
    return false;
  }

  Future<void> set(bool value) async {
    state = value;
    await ref.read(keyValueStoreProvider).write(_key, value ? 'true' : 'false');
  }
}

final showSubchannelsProvider = NotifierProvider<ShowSubchannelsNotifier, bool>(
  ShowSubchannelsNotifier.new,
);

/// Programme-guide genres the viewer does not watch
/// (Discord request, 2026-11-21): events of these genres
/// paint blank in the guide grid, so the guide only draws
/// the eye to programmes of genres the viewer cares about.
/// Persisted in the key-value store as the comma-separated
/// ARIB level-1 values.
class HiddenEpgGenresNotifier extends Notifier<Set<int>> {
  static const _key = 'epg_hidden_genres';

  @override
  Set<int> build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final restored = decode(await store.read(_key));
      if (restored.isNotEmpty && state.isEmpty) state = restored;
    });
    return const {};
  }

  /// The stored form: comma-separated level-1 values.
  /// Anything unparsable is dropped, never fatal.
  static Set<int> decode(String? raw) {
    final values = <int>{};
    for (final part in (raw ?? '').split(',')) {
      final value = int.tryParse(part.trim());
      if (value != null) values.add(value);
    }
    return values;
  }

  Future<void> setHidden(int genreLevel1, bool hidden) async {
    final next = {...state};
    if (hidden) {
      next.add(genreLevel1);
    } else {
      next.remove(genreLevel1);
    }
    state = next;
    final sorted = next.toList()..sort();
    await ref.read(keyValueStoreProvider).write(_key, sorted.join(','));
  }
}

final hiddenEpgGenresProvider =
    NotifierProvider<HiddenEpgGenresNotifier, Set<int>>(
      HiddenEpgGenresNotifier.new,
    );

/// How the programme guide marks an event that already
/// has a reservation (see ui/epg_reserved_style.dart for
/// the styles). Nothing stored is the frame the guide has
/// always painted (plan 120), so an install that never
/// touches the setting is unchanged. The guide reads the
/// value as it builds, so a change applies at once.
class EpgReservedStyleNotifier extends Notifier<EpgReservedStyle> {
  static const _key = 'epg_reserved_style';

  @override
  EpgReservedStyle build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted) return;
      state = parseEpgReservedStyle(value);
    });
    return EpgReservedStyle.frame;
  }

  Future<void> set(EpgReservedStyle style) async {
    state = style;
    await ref.read(keyValueStoreProvider).write(_key, style.name);
  }
}

final epgReservedStyleProvider =
    NotifierProvider<EpgReservedStyleNotifier, EpgReservedStyle>(
      EpgReservedStyleNotifier.new,
    );

/// The playback quality every viewing starts with (Discord
/// request, 2026-11-21): false = the content's original quality
/// (DR / 3倍 as recorded), true = the mobile transcode. One
/// value serves live viewing and recordings alike — the plan-33
/// choice is the same original/mobile pair on both detail
/// screens. The value is the single one the settings screen's
/// default and the detail screens' choices both read and
/// write: changing the quality on a detail screen updates it,
/// so the next viewing starts where the last one left off.
/// Nothing stored means the variant's starting quality
/// (app/variant.dart): the original quality for the standard
/// edition, the mobile transcode for the TV edition.
class PlaybackQualityNotifier extends Notifier<bool> {
  static const _key = 'playback_use_mobile';

  @override
  bool build() {
    final variant = ref.watch(appVariantProvider);
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (value != null) state = value == 'true';
    });
    return variant.defaultUseMobilePlayback;
  }

  Future<void> set(bool useMobile) async {
    state = useMobile;
    await ref.read(keyValueStoreProvider).write(_key, '$useMobile');
  }
}

final playbackQualityProvider = NotifierProvider<PlaybackQualityNotifier, bool>(
  PlaybackQualityNotifier.new,
);

/// The viewer's playback buffer choice (plan 126): how much
/// content the playback path banks ahead of the play position,
/// in seconds (see core/playback_buffer.dart for the design).
/// The state is one of playbackBufferChoicesSeconds; the
/// standard value (0) keeps every layer's long-standing cap,
/// so nothing stored reproduces the behaviour from before
/// this setting existed. One value serves live viewing and
/// recordings alike, like the quality above. The playback
/// engine and the player screen read it at each start, so a
/// change applies from the next playback.
class PlaybackBufferNotifier extends Notifier<int> {
  static const _key = 'playback_buffer_seconds';

  @override
  int build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      state = parsePlaybackBufferSeconds(value);
    });
    return playbackBufferStandardSeconds;
  }

  Future<void> set(int seconds) async {
    final normalized = normalizePlaybackBufferSeconds(seconds);
    state = normalized;
    await ref.read(keyValueStoreProvider).write(_key, '$normalized');
  }
}

final playbackBufferProvider = NotifierProvider<PlaybackBufferNotifier, int>(
  PlaybackBufferNotifier.new,
);

/// The viewer's video decode mode (plan 139): how much of the
/// video decoding mpv may hand to the device's hardware
/// decoder (see ui/player_hwdec_policy.dart for the modes and
/// the failure they answer). The state is a VideoHwdecMode;
/// auto — nothing stored — leaves mpv's and media_kit_video's
/// defaults exactly as they were. The player screen snapshots
/// the value as it opens, so a change applies from the next
/// playback.
class VideoHwdecModeNotifier extends Notifier<VideoHwdecMode> {
  static const _key = 'video_hwdec_mode';

  @override
  VideoHwdecMode build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      state = parseVideoHwdecMode(value);
    });
    return VideoHwdecMode.auto;
  }

  Future<void> set(VideoHwdecMode mode) async {
    state = mode;
    await ref.read(keyValueStoreProvider).write(_key, mode.name);
  }
}

final videoHwdecModeProvider =
    NotifierProvider<VideoHwdecModeNotifier, VideoHwdecMode>(
      VideoHwdecModeNotifier.new,
    );

/// The Niconico Jikkyo overlay's master switch (plan 176):
/// whether viewings show the comment overlay. Default off —
/// the feature is opt-in, and the player screen's own toggle
/// and the settings screen's switch both read and write this
/// one value, so a viewing starts the way the last one left
/// it. The display and mapping settings live in
/// [jikkyoSettingsProvider].
class JikkyoEnabledNotifier extends Notifier<bool> {
  static const _key = 'jikkyo_enabled';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null) return;
      final restored = raw == 'true';
      if (restored != state) {
        state = restored;
      }
    });
    return false;
  }

  Future<void> set(bool enabled) async {
    _dirty = true;
    state = enabled;
    await ref.read(keyValueStoreProvider).write(_key, '$enabled');
  }
}

final jikkyoEnabledProvider = NotifierProvider<JikkyoEnabledNotifier, bool>(
  JikkyoEnabledNotifier.new,
);

/// The Niconico Jikkyo display and mapping settings
/// (plan 176), persisted as one JSON value (see
/// JikkyoSettings for the shape and its field-by-field
/// restore). The restore is guarded the way the Nasuka
/// notifiers' is: a value the viewer changed before the
/// stored one landed is never overwritten by it.
class JikkyoSettingsNotifier extends Notifier<JikkyoSettings> {
  static const _key = 'jikkyo_settings';
  bool _dirty = false;

  @override
  JikkyoSettings build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty || raw == null || raw.isEmpty) return;
      final restored = JikkyoSettings.fromJsonString(raw);
      if (restored != state) {
        state = restored;
      }
    });
    return JikkyoSettings.defaults;
  }

  Future<void> _update(JikkyoSettings next) async {
    if (next == state) return;
    _dirty = true;
    state = next;
    await ref.read(keyValueStoreProvider).write(_key, next.toJsonString());
  }

  Future<void> setOpacity(int opacityPercent) {
    if (!jikkyoOpacityOptions.contains(opacityPercent)) {
      return Future.value();
    }
    return _update(state.copyWith(opacityPercent: opacityPercent));
  }

  Future<void> setTextSize(JikkyoTextSizePreset size) =>
      _update(state.copyWith(textSize: size));

  Future<void> setSpeed(JikkyoSpeedPreset speed) =>
      _update(state.copyWith(speed: speed));

  Future<void> setMaxConcurrent(int count) {
    if (!jikkyoMaxConcurrentOptions.contains(count)) {
      return Future.value();
    }
    return _update(state.copyWith(maxConcurrentComments: count));
  }

  Future<void> setAvoidSubtitleArea(bool avoid) =>
      _update(state.copyWith(avoidSubtitleArea: avoid));

  Future<void> setLiveDelaySeconds(int seconds) {
    if (!jikkyoLiveDelayOptions.contains(seconds)) {
      return Future.value();
    }
    return _update(state.copyWith(liveDelaySeconds: seconds));
  }

  Future<void> setManualOffsetSeconds(int seconds) => _update(
    state.copyWith(manualOffsetSeconds: clampJikkyoManualOffset(seconds)),
  );

  Future<void> setForceWhiteText(bool enabled) =>
      _update(state.copyWith(forceWhiteText: enabled));

  Future<void> setHideFixedComments(bool enabled) =>
      _update(state.copyWith(hideFixedComments: enabled));

  Future<void> addNgWord(String word) => _update(state.withAddedNgWord(word));

  Future<void> removeNgWord(String word) => _update(state.withoutNgWord(word));

  Future<void> clearNgWords() => _update(state.withoutAllNgWords());

  Future<void> setChannelOverride(
    String key,
    String jkIdOrOff, {
    String? label,
  }) => _update(state.withChannelOverride(key, jkIdOrOff, label: label));

  Future<void> removeChannelOverride(String key) =>
      _update(state.withoutChannelOverride(key));

  Future<void> clearChannelOverrides() =>
      _update(state.withoutAllChannelOverrides());

  Future<void> resetDefaults() async {
    if (state == JikkyoSettings.defaults) return;
    _dirty = true;
    state = JikkyoSettings.defaults;
    await ref.read(keyValueStoreProvider).write(_key, state.toJsonString());
  }
}

final jikkyoSettingsProvider =
    NotifierProvider<JikkyoSettingsNotifier, JikkyoSettings>(
      JikkyoSettingsNotifier.new,
    );

/// The NX-Jikkyo client (plan 176): one for the app, shared
/// by every viewing's comment session. Disposed with the
/// provider scope; a viewing's own connection is separate
/// (see JikkyoPlaybackController).
final jikkyoClientProvider = Provider<JikkyoClient>((ref) {
  final client = NxJikkyoClient();
  ref.onDispose(client.dispose);
  return client;
});

/// The app store directory (file stores and the debug log
/// destination, plan 28; location rule in plan 47).
/// The bootstrap overrides this with the real directory; null in
/// tests / headless contexts (debug logging then stays off).
final storeDirectoryProvider = Provider<Directory?>((ref) => null);

/// Debug mode settings (plan 28): the master switch and the
/// enabled category set, persisted in the key-value store.
class DebugSettingsNotifier extends Notifier<DebugSettings> {
  static const _masterKey = 'debug_mode_enabled';
  static const _categoriesKey = 'debug_categories';

  @override
  DebugSettings build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final master = await store.read(_masterKey);
      final categories = await store.read(_categoriesKey);
      state = DebugSettings(
        master: master == 'true',
        categories: DebugSettings.decodeCategories(categories),
      );
    });
    return const DebugSettings();
  }

  Future<void> setMaster(bool value) async {
    state = state.copyWith(master: value);
    await ref.read(keyValueStoreProvider).write(_masterKey, '$value');
  }

  Future<void> setCategory(DiagCategory category, bool enabled) async {
    final next = {...state.categories};
    if (enabled) {
      next.add(category);
    } else {
      next.remove(category);
    }
    state = state.copyWith(categories: next);
    await ref
        .read(keyValueStoreProvider)
        .write(_categoriesKey, state.encodeCategories());
  }
}

final debugSettingsProvider =
    NotifierProvider<DebugSettingsNotifier, DebugSettings>(
      DebugSettingsNotifier.new,
    );

/// The app-wide diagnostics logger (plan 28). Reflects the current
/// debug settings on every record: master off, the category off,
/// or no store directory records nothing.
final diagLogProvider = Provider<DiagLog>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return const DiagLog.none();
  final sink = FileDebugLogSink(dir);
  return DiagLog((category, message) => sink.write(category, message), (
    category,
  ) {
    final settings = ref.read(debugSettingsProvider);
    return settings.master && settings.categories.contains(category);
  });
});

/// Shares the recorded debug logs through the OS share sheet
/// (plan 46). Null when there is no store directory (tests /
/// headless contexts) — the settings screen then hides the share
/// action, like the log destination display.
final debugLogSharerProvider = Provider<DebugLogSharer?>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return null;
  return DebugLogSharer(storeDirectory: dir);
});

/// Opens the debug log folder in the desktop file manager
/// (plan 71) — the desktop counterpart of the share action
/// above. Null under the same conditions as
/// [debugLogSharerProvider]; the settings screen shows the
/// folder action on desktop instead of the share action.
final debugLogFolderOpenerProvider = Provider<DebugLogFolderOpener?>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return null;
  return DebugLogFolderOpener(storeDirectory: dir);
});

/// Opens URLs in the system browser (plan 154): the
/// registered-nasne menu's nasneHOME action. Needs no store
/// or platform setup, so it is never null.
final externalBrowserOpenerProvider = Provider<ExternalBrowserOpener>(
  (ref) => ExternalBrowserOpener(),
);

/// Exports the recorded debug logs into `Downloads/tmhb-log/`
/// (plan 142) — the TV edition's second way out for the logs,
/// next to the share action above: the TV share sheet offers
/// too few destinations to get a log off the device (plan
/// 140), while Downloads is reachable by adb and file tools.
/// Android only, and null under the same store conditions as
/// [debugLogSharerProvider]; the settings screen shows the
/// action on the TV edition only.
final debugLogDownloadsExporterProvider = Provider<DebugLogDownloadsExporter?>((
  ref,
) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null || !Platform.isAndroid) return null;
  return DebugLogDownloadsExporter(storeDirectory: dir);
});

/// The always-on playback event ring (fork import): records
/// playback session events even while debug mode is off, into
/// `debug_logs/playback_events.log`, where the share / folder /
/// Downloads-export paths above collect it together with the
/// debug logs. Null when there is no store directory (tests /
/// headless contexts) — recording then simply does not happen.
final playbackEventLogProvider = Provider<PlaybackEventRingLog?>((ref) {
  final dir = ref.watch(storeDirectoryProvider);
  if (dir == null) return null;
  return PlaybackEventRingLog(dir);
});

/// Picks a file's bytes for the credential import (plan 84).
/// Unlike the log actions above this needs no store directory,
/// so it is always available.
final fileBytesPickerProvider = Provider<FileBytesPicker>(
  (ref) => FileBytesPicker(),
);

/// Scans the Downloads folder for credential files (plan 127).
/// Android only: the other platforms have a working file picker
/// and no Downloads convention this app targets, so the provider
/// is null there and the import screen hides the entry.
final credentialDownloadsScannerProvider =
    Provider<CredentialDownloadsScanner?>(
      (ref) => Platform.isAndroid ? CredentialDownloadsScanner() : null,
    );

final playbackEngineProvider = Provider<PlaybackEngine>(
  (ref) => DtcpPlaybackEngine(
    credentialStore: ref.watch(credentialStoreProvider),
    srmStore: ref.watch(srmStoreProvider),
    diag: ref.watch(diagLogProvider),
    // Automatic drop recovery (plan 129) is Android-only: the
    // platform of the in-car / tethering environments it was
    // built for. Other platforms keep the previous behaviour.
    autoReconnect: Platform.isAndroid,
    bufferSecondsSource: () => ref.read(playbackBufferProvider),
    eventLog: (event, [fields = const {}]) =>
        ref.read(playbackEventLogProvider)?.record(event, fields),
    akeConnectionFactory: (host, port) =>
        nativeAkeConnectionFactory(host, port, diag: ref.read(diagLogProvider)),
  ),
);

/// The per-device service bundle, assembled from a registration.
/// Control URLs come from [NasneDevice.direct] (the measured
/// fallback forms, plan 11.6) unless a described device is supplied.
class DeviceServices {
  const DeviceServices({
    required this.deviceInfo,
    required this.settings,
    required this.schedules,
    required this.titles,
    required this.metadata,
    required this.live,
    required this.playback,
  });

  final DeviceInfoService deviceInfo;
  final SettingsService settings;
  final ScheduleService schedules;
  final TitleCatalogService titles;
  final MetadataService metadata;
  final LiveCatalogService live;
  final PlaybackEngine playback;
}

DeviceServices assembleDeviceServices(
  RegisteredNasne reg, {
  NasneDevice? describedDevice,
  http.Client? client,
  KeyValueStore? epgCacheStore,
  KeyValueStore? srmKeyValueStore,
  CredentialStore? credentialStore,
  SrmStore? srmStore,
  DiagLog? diagLog,
  int Function()? bufferSecondsSource,
  PlaybackEventSink? eventLog,
}) {
  final device = describedDevice ?? NasneDevice.direct(reg.host);
  final plain = WebApiTransport(reg.host, client: client);
  final authed = WebApiTransport(
    reg.host,
    client: client,
    tokenProvider: reg.tokenProvider,
  );
  final soap = SoapTransport(client: client);
  final xsrs = device.controlUrl(SoapServices.scheduledRecording.serviceType);
  final cds = device.controlUrl(SoapServices.contentDirectory.serviceType);
  // X_PvrControl carries X_GetTitleInfo (chapters, plan
  // 112). Unlike the two services above it is not
  // load-bearing — a description without it simply has
  // no chapters — so it is passed through as nullable.
  final pvr = device.controlUrl(SoapServices.pvrControl.serviceType);
  if (xsrs == null || cds == null) {
    throw NasneError.validation(
      'providers',
      'device exposes no XSRS/ContentDirectory control URL',
    );
  }
  final metadata = CompositeMetadataService(
    dlna: DlnaMetadataService(soap: soap, controlUrl: cds),
    epg: WebApiEpgService(
      plain: plain,
      authed: authed,
      diag: diagLog ?? const DiagLog.none(),
      // Persistent guide accumulation (plan 23), backed by the
      // guide cache's own key-value store when one is wired.
      guideCache: epgCacheStore == null ? null : EpgGuideCache(epgCacheStore),
      cacheHost: reg.host,
    ),
  );
  final catalog = SoapTitleCatalogService(
    soap: soap,
    xsrsControlUrl: xsrs,
    webApi: plain,
    metadata: metadata,
    pvrControlUrl: pvr,
  );
  return DeviceServices(
    deviceInfo: WebApiDeviceInfoService(plain),
    settings: WebApiSettingsService(authed),
    schedules: SoapScheduleService(soap: soap, controlUrl: xsrs),
    titles: catalog,
    metadata: metadata,
    live: DlnaLiveCatalogService(metadata: metadata),
    playback: DtcpPlaybackEngine(
      bufferSecondsSource: bufferSecondsSource,
      eventLog: eventLog,
      chaseStatusSource: (title) async {
        // Chase playback state (fork import): the catalog's
        // fresh list carries the title's current recording
        // flag and growing size snapshot.
        final titles = await catalog.listTitles(withMetadata: false);
        for (final t in titles) {
          if (t.id == title.id) {
            return ChaseRecordingStatus(
              stillRecording: t.recordingFlag,
              cleartextSize: t.res.isEmpty
                  ? null
                  : (t.originalRes ?? t.res.first).cleartextSize,
              scheduledStart: t.scheduledStart ?? title.scheduledStart,
            );
          }
        }
        return const ChaseRecordingStatus(stillRecording: false);
      },
      autoReconnect: Platform.isAndroid,
      credentialStore: credentialStore ?? SecureCredentialStore(),
      srmStore:
          srmStore ??
          KeyValueSrmStore(srmKeyValueStore ?? InMemoryKeyValueStore()),
      diag: diagLog ?? const DiagLog.none(),
      akeConnectionFactory: (host, port) => nativeAkeConnectionFactory(
        host,
        port,
        diag: diagLog ?? const DiagLog.none(),
      ),
    ),
  );
}

final deviceServicesProvider = Provider.family<DeviceServices, RegisteredNasne>(
  (ref, reg) => assembleDeviceServices(
    reg,
    client: ref.watch(httpClientProvider),
    epgCacheStore: ref.watch(epgGuideCacheStoreProvider),
    srmKeyValueStore: ref.watch(srmKeyValueStoreProvider),
    credentialStore: ref.watch(credentialStoreProvider),
    srmStore: ref.watch(srmStoreProvider),
    diagLog: ref.watch(diagLogProvider),
    bufferSecondsSource: () => ref.read(playbackBufferProvider),
    eventLog: (event, [fields = const {}]) =>
        ref.read(playbackEventLogProvider)?.record(event, fields),
  ),
);

// ---------------------------------------------------------------------------
// Nasuka, the Home assistant Easter egg (plan 166). Ported from
// nullpon19's fork; the settings screen credits the source.
// ---------------------------------------------------------------------------

/// Lifecycle stage of the hidden Home assistant ("ナスカ").
enum HomeAssistantStage { hidden, entering, idle, dismissingAuto, exiting }

/// State of the Home assistant Easter egg.
class HomeAssistantState {
  const HomeAssistantState({
    required this.enabled,
    required this.everActivated,
    required this.stage,
    required this.triggerSeq,
  });

  /// Whether the assistant is currently summoned (persisted).
  final bool enabled;

  /// Whether the assistant has ever been summoned on this
  /// install. The speech-suffix setting in the settings screen
  /// is gated on this: the setting stays hidden until the
  /// Easter egg has been found (plan 166).
  final bool everActivated;

  final HomeAssistantStage stage;
  final int triggerSeq;

  HomeAssistantState copyWith({
    bool? enabled,
    bool? everActivated,
    HomeAssistantStage? stage,
    int? triggerSeq,
  }) => HomeAssistantState(
    enabled: enabled ?? this.enabled,
    everActivated: everActivated ?? this.everActivated,
    stage: stage ?? this.stage,
    triggerSeq: triggerSeq ?? this.triggerSeq,
  );
}

/// Persisted toggle & animation stage for the Home assistant
/// ("ナスカ"). Unlocked and dismissed via 5 rapid Home-tab
/// reselections, or via the non-TV Office balloon
/// ("お前を消す方法").
class HomeAssistantNotifier extends Notifier<HomeAssistantState> {
  static const storageKey = 'easter_egg_assistant_enabled';
  static const seenKey = 'easter_egg_assistant_seen';
  bool _dirty = false;

  @override
  HomeAssistantState build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final rawEnabled = await store.read(storageKey);
      final rawSeen = await store.read(seenKey);
      if (!ref.mounted || _dirty) return;
      final enabled = rawEnabled == 'true';
      final seen = enabled || rawSeen == 'true';
      if (enabled && state.stage == HomeAssistantStage.hidden) {
        state = HomeAssistantState(
          enabled: true,
          everActivated: true,
          stage: HomeAssistantStage.entering,
          triggerSeq: state.triggerSeq + 1,
        );
      } else if (seen && !state.everActivated) {
        state = state.copyWith(everActivated: true);
      }
    });
    return const HomeAssistantState(
      enabled: false,
      everActivated: false,
      stage: HomeAssistantStage.hidden,
      triggerSeq: 0,
    );
  }

  Future<void> toggleFromEasterEgg({bool autoDismissDialog = false}) async {
    switch (state.stage) {
      case HomeAssistantStage.hidden:
        await activate();
      case HomeAssistantStage.entering:
      case HomeAssistantStage.idle:
        if (autoDismissDialog) {
          startAutoDismiss();
        } else {
          startDismiss();
        }
      case HomeAssistantStage.dismissingAuto:
      case HomeAssistantStage.exiting:
        return;
    }
  }

  Future<void> activate() async {
    _dirty = true;
    state = HomeAssistantState(
      enabled: true,
      everActivated: true,
      stage: HomeAssistantStage.entering,
      triggerSeq: state.triggerSeq + 1,
    );
    await ref.read(keyValueStoreProvider).write(storageKey, 'true');
    await ref.read(keyValueStoreProvider).write(seenKey, 'true');
  }

  void markEntered() {
    if (state.stage == HomeAssistantStage.entering) {
      state = state.copyWith(stage: HomeAssistantStage.idle);
    }
  }

  void startAutoDismiss() {
    if (state.stage == HomeAssistantStage.hidden ||
        state.stage == HomeAssistantStage.dismissingAuto ||
        state.stage == HomeAssistantStage.exiting) {
      return;
    }
    _dirty = true;
    state = HomeAssistantState(
      enabled: false,
      everActivated: state.everActivated,
      stage: HomeAssistantStage.dismissingAuto,
      triggerSeq: state.triggerSeq + 1,
    );
    unawaited(ref.read(keyValueStoreProvider).write(storageKey, 'false'));
  }

  void startDismiss() {
    if (state.stage == HomeAssistantStage.hidden ||
        state.stage == HomeAssistantStage.exiting) {
      return;
    }
    _dirty = true;
    state = HomeAssistantState(
      enabled: false,
      everActivated: state.everActivated,
      stage: HomeAssistantStage.exiting,
      triggerSeq: state.triggerSeq + 1,
    );
    unawaited(ref.read(keyValueStoreProvider).write(storageKey, 'false'));
  }

  void markExited() {
    if (state.stage == HomeAssistantStage.exiting) {
      state = state.copyWith(enabled: false, stage: HomeAssistantStage.hidden);
    }
  }
}

final homeAssistantProvider =
    NotifierProvider<HomeAssistantNotifier, HomeAssistantState>(
      HomeAssistantNotifier.new,
    );

/// Nasuka's speech suffix (plan 166): the ending substituted
/// into every line the assistant speaks. Free text, persisted;
/// an empty entry falls back to the default ending (see
/// nasuka_speech_policy.dart). The overlay reads the value as
/// each line is built, so a change applies to the next line.
class NasukaSpeechSuffixNotifier extends Notifier<String> {
  static const storageKey = 'nasuka_speech_suffix';
  bool _dirty = false;

  @override
  String build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      // A set() that landed before this restore must not be
      // overwritten by the value it replaced.
      if (!ref.mounted || _dirty) return;
      state = parseNasukaSpeechSuffix(raw);
    });
    return nasukaDefaultSpeechSuffix;
  }

  Future<void> set(String suffix) async {
    _dirty = true;
    final normalized = normalizeNasukaSpeechSuffix(suffix);
    state = normalized;
    await ref.read(keyValueStoreProvider).write(storageKey, normalized);
  }
}

final nasukaSpeechSuffixProvider =
    NotifierProvider<NasukaSpeechSuffixNotifier, String>(
      NasukaSpeechSuffixNotifier.new,
    );

/// The platform switch behind the app icon setting (plan 173).
final appIconSwitcherProvider = Provider<AppIconSwitcher>(
  (ref) => MethodChannelAppIconSwitcher(),
);

/// The launcher icon selected in the settings screen
/// (plan 173), persisted like the Nasuka suffix. The platform
/// side keeps its own state (the enabled activity-alias on
/// Android, the alternate icon on iOS) across restarts, so
/// this provider only records the choice and drives changes;
/// nothing re-applies it at startup.
class AppIconChoiceNotifier extends Notifier<AppIconChoice> {
  static const storageKey = 'app_icon_choice';
  bool _dirty = false;

  @override
  AppIconChoice build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(storageKey);
      // A set() that landed before this restore must not be
      // overwritten by the value it replaced.
      if (!ref.mounted || _dirty) return;
      state = AppIconChoice.fromId(raw);
    });
    return AppIconChoice.newIcon;
  }

  /// Persists [choice] and applies it through the platform
  /// switch; returns whether the platform took it (false on
  /// the desktop platforms, which have no switch to take it).
  ///
  /// When the platform has a switch but refuses the change —
  /// the alternate-icon call can be rejected, e.g. under
  /// LiveContainer (plan 181) — the recorded choice rolls back
  /// to the one in force before the attempt, so the settings
  /// screen keeps showing the icon actually in use. On a
  /// platform with no switch nothing can fail: the choice is
  /// recorded as before.
  Future<bool> set(AppIconChoice choice) async {
    _dirty = true;
    final previous = state;
    state = choice;
    final store = ref.read(keyValueStoreProvider);
    await store.write(storageKey, choice.id);
    final switcher = ref.read(appIconSwitcherProvider);
    final applied = await switcher.apply(choice);
    if (!applied && switcher.isSupported) {
      state = previous;
      await store.write(storageKey, previous.id);
    }
    return applied;
  }
}

final appIconChoiceProvider =
    NotifierProvider<AppIconChoiceNotifier, AppIconChoice>(
      AppIconChoiceNotifier.new,
    );
