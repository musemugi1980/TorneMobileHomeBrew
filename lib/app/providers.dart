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
import '../ui/player_deinterlace_policy.dart';
import '../ui/auto_record_policy.dart';
import '../ui/schedule_destination.dart';
import '../ui/player_hwdec_policy.dart';
import 'ake_socket.dart';
import 'auto_record_checker.dart';
import 'background_session_notifier.dart';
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
/// app/tailscale.dart). Unsupported platforms answer safe
/// defaults; iOS supports opening the Tailscale app.
final tailscaleHelperProvider = Provider<TailscaleHelper>(
  (ref) => TailscaleHelper(),
);

/// Whether the Tailscale app is installed (plan 175). The
/// Android settings entry and startup guard read it; iOS
/// shows its entry regardless because this answer can be a
/// false negative in a sideload host (see
/// tailscaleLaunchTileVisible), and logs it on launch.
final tailscaleInstalledProvider = FutureProvider<bool>((ref) async {
  final helper = ref.watch(tailscaleHelperProvider);
  if (!helper.isAndroid && !helper.isIOS) return false;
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

/// The generic DTCP-IP recordings catalog for one registered
/// device (docs/generic-dtcp-live-design.md section 0,
/// amended 2026-12-29).
final genericRecordingsCatalogProvider = Provider.family<
    GenericRecordingsCatalogService, RegisteredGenericDtcp>(
  (ref, registration) => BrowseGenericRecordingsCatalogService(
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

/// The REGZA programme guide service for one registered
/// generic DTCP-IP device: the ネットdeナビ /epg/ API
/// (docs/regza-reservation-design.md, EPG phase).
final regzaNaviEpgServiceProvider =
    Provider.family<RegzaNaviEpgService, RegisteredGenericDtcp>(
  (ref, registration) => RegzaNaviEpgService(
    registration: registration,
    credentialStore: ref.watch(regzaNaviCredentialStoreProvider),
    client: ref.watch(httpClientProvider),
    diag: ref.watch(diagLogProvider),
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
      if (!ref.mounted) return;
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
      if (!ref.mounted) return;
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

/// The playback quality every viewing starts with: an
/// explicit DR / 3倍 / モバイル choice (fork import: tak's
/// torne mobile HB KAI; the model and its per-content
/// fallback live in core/playback_quality.dart). One value
/// serves live viewing and recordings alike — the choice is
/// the same on both detail screens, each presenting only
/// the qualities its content actually offers. The value is
/// the single one the settings screen's default and the
/// detail screens' choices both read and write: changing
/// the quality on a detail screen updates it, so the next
/// viewing starts where the last one left off.
///
/// Persistence migrates the legacy boolean
/// ('playback_use_mobile', false = the original quality,
/// true = the mobile transcode): a stored explicit value
/// ('playback_quality') wins, the legacy boolean is read
/// when no explicit value exists, and every write stores
/// both — the boolean as mobile-or-not — so a downgrade to
/// a build predating the explicit model keeps the closest
/// equivalent of the choice. Nothing stored means the
/// variant's starting quality (app/variant.dart): DR for
/// the standard edition, the mobile transcode for the TV
/// edition.
class PlaybackQualityNotifier extends Notifier<PlaybackQuality> {
  static const _key = 'playback_quality';
  static const _legacyKey = 'playback_use_mobile';

  @override
  PlaybackQuality build() {
    final variant = ref.watch(appVariantProvider);
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final explicit = parsePlaybackQuality(await store.read(_key));
      final restored =
          explicit ??
          playbackQualityFromLegacyUseMobile(await store.read(_legacyKey));
      if (restored != null && ref.mounted) state = restored;
    });
    return variant.defaultPlaybackQuality;
  }

  Future<void> set(PlaybackQuality quality) async {
    state = quality;
    final store = ref.read(keyValueStoreProvider);
    await store.write(_key, quality.value);
    await store.write(
      _legacyKey,
      quality == PlaybackQuality.mobile ? 'true' : 'false',
    );
  }
}

final playbackQualityProvider =
    NotifierProvider<PlaybackQualityNotifier, PlaybackQuality>(
      PlaybackQualityNotifier.new,
    );

/// The viewer's recording-destination (internal / external HDD)
/// choice, remembered per device (plan 191). The meaning follows
/// the playback-quality memory (plan 111): the saved value is the
/// next form's starting value, and changing the choice in the
/// form writes the saved value back. The memory is keyed by
/// device (see [nasneDisplayNameKey]) because HDD identities
/// differ per unit — one global value could point at a drive
/// another unit does not have. The whole map lives in its own
/// key-value entry, apart from the registration records, so a
/// corrupt value degrades to "no memory" and can never erase a
/// registration. The restore is guarded like the other settings
/// notifiers: a choice made before the stored value lands is
/// never overwritten by it.
class RecordDestinationMemoryNotifier extends Notifier<Map<String, String>> {
  static const _key = 'record_destinations';
  bool _dirty = false;

  @override
  Map<String, String> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final restored = parseRecordDestinationMemory(raw);
      if (restored.isNotEmpty) state = restored;
    });
    return const {};
  }

  /// Remembers [destinationId] as [reg]'s starting destination
  /// and persists the whole map. Values that are not a
  /// destination id are ignored (never stored).
  Future<void> remember(RegisteredNasne reg, String destinationId) async {
    if (!isRecordDestinationId(destinationId)) return;
    final key = nasneDisplayNameKey(reg);
    if (state[key] == destinationId) return;
    final next = {...state, key: destinationId};
    _dirty = true;
    state = Map.unmodifiable(next);
    await ref
        .read(keyValueStoreProvider)
        .write(_key, encodeRecordDestinationMemory(next));
  }
}

final recordDestinationMemoryProvider =
    NotifierProvider<RecordDestinationMemoryNotifier, Map<String, String>>(
      RecordDestinationMemoryNotifier.new,
    );

/// The viewer's おまかせ録画 rules (plan 192), in priority
/// order. The rules live in their own key-value entry, apart
/// from the registrations and from the volatile run state
/// (the consumed-once record below), and this key is written
/// only by [save] — an explicit viewer edit. A checker run
/// never writes it, so a stored value that does not parse is
/// never overwritten by anything automatic: [AutoRecordRulesState.corrupt]
/// reports it, the rules read as empty, and only a viewer edit
/// (which calls [save]) replaces the value.
class AutoRecordRulesState {
  const AutoRecordRulesState({required this.rules, this.corrupt = false});

  final List<AutoRecordRule> rules;

  /// The stored value was present but not a rule list. The
  /// value itself is left untouched until the viewer saves.
  final bool corrupt;
}

class AutoRecordRulesNotifier extends Notifier<AutoRecordRulesState> {
  static const _key = 'auto_record_rules';
  bool _dirty = false;

  @override
  AutoRecordRulesState build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final parsed = tryParseAutoRecordRules(raw);
      if (parsed == null) {
        state = const AutoRecordRulesState(rules: [], corrupt: true);
      } else if (parsed.isNotEmpty) {
        state = AutoRecordRulesState(rules: parsed);
      }
    });
    return const AutoRecordRulesState(rules: []);
  }

  /// Persists [rules] as the whole rule list. This is the only
  /// writer of the rules key, and every call site is a viewer
  /// edit on the auto-record screen (add / edit / reorder /
  /// toggle / delete, plan 192).
  Future<void> save(List<AutoRecordRule> rules) async {
    _dirty = true;
    state = AutoRecordRulesState(rules: List.unmodifiable(rules));
    await ref
        .read(keyValueStoreProvider)
        .write(_key, encodeAutoRecordRules(rules));
    ref.read(diagLogProvider)(
      DiagCategory.autoRecord,
      'rules saved: count=${rules.length}',
    );
  }
}

final autoRecordRulesProvider =
    NotifierProvider<AutoRecordRulesNotifier, AutoRecordRulesState>(
      AutoRecordRulesNotifier.new,
    );

/// The consumed-once record for おまかせ録画 (plan 192): rule
/// id -> the event key the rule fired on. Volatile run state,
/// so it lives in its own key-value entry, apart from the
/// rules: a corrupt value here degrades to "nothing consumed"
/// and can never erase a rule.
class AutoRecordConsumedNotifier extends Notifier<Map<String, String>> {
  static const _key = 'auto_record_consumed_once';
  bool _dirty = false;

  @override
  Map<String, String> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final restored = parseAutoRecordConsumed(raw);
      if (restored.isNotEmpty) state = restored;
    });
    return const {};
  }

  /// Replaces the record with the checker's post-run record
  /// and persists it (awaited: consumption must not be lost to
  /// a process exit between runs, or a once-only rule could
  /// fire twice).
  Future<void> replaceAll(Map<String, String> consumed) async {
    _dirty = true;
    state = Map.unmodifiable(consumed);
    await ref
        .read(keyValueStoreProvider)
        .write(_key, encodeAutoRecordConsumed(consumed));
  }
}

final autoRecordConsumedProvider =
    NotifierProvider<AutoRecordConsumedNotifier, Map<String, String>>(
      AutoRecordConsumedNotifier.new,
    );

/// The last checker run's result, for the auto-record screen's
/// result area. Session-only: a run the viewer has not seen
/// the outcome of is not replayed after a restart; the created
/// reservations themselves are on the devices.
class AutoRecordLastResultNotifier extends Notifier<AutoRecordRunResult?> {
  @override
  AutoRecordRunResult? build() => null;

  void set(AutoRecordRunResult result) => state = result;
}

final autoRecordLastResultProvider =
    NotifierProvider<AutoRecordLastResultNotifier, AutoRecordRunResult?>(
      AutoRecordLastResultNotifier.new,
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
      if (!ref.mounted) return;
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

/// The background-pause auto-release delay (fork import,
/// mod.15): how many minutes a viewing paused in the
/// background may hold the unit's tuner / stream slot
/// before the session releases it (0 = never). The choices
/// and the countdown wording live in
/// app/background_session_notifier.dart. Mobile only in
/// effect — the player screen gates the flow to iOS /
/// Android non-TV — and the settings screen shows the
/// choice on the same terms.
class BackgroundIdleReleaseMinutesNotifier extends Notifier<int> {
  static const _key = 'background_idle_release_minutes';
  bool _dirty = false;

  @override
  int build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted) return;
      // A viewer decision in this session wins over a late
      // restore, and a corrupt stored value reads as the
      // default rather than disabling the release.
      if (!_dirty) state = parseBackgroundIdleReleaseMinutes(value);
    });
    return backgroundIdleReleaseDefaultMinutes;
  }

  Future<void> set(int minutes) async {
    final normalized = normalizeBackgroundIdleReleaseMinutes(minutes);
    _dirty = true;
    state = normalized;
    await ref.read(keyValueStoreProvider).write(_key, '$normalized');
  }
}

final backgroundIdleReleaseMinutesProvider =
    NotifierProvider<BackgroundIdleReleaseMinutesNotifier, int>(
      BackgroundIdleReleaseMinutesNotifier.new,
    );

/// The viewer's video decode mode (plan 139): how much of the
/// video decoding mpv may hand to the device's hardware
/// decoder (see ui/player_hwdec_policy.dart for the modes and
/// the failure they answer). The state is a VideoHwdecMode.
/// Nothing stored means the variant's starting mode
/// (ui/player_hwdec_policy.dart, plan 193): auto for the
/// standard edition — which leaves mpv's and media_kit_video's
/// defaults exactly as they were — and full software for the
/// TV edition's first run. A stored value always wins over
/// the starting mode, exactly as stored, and the restore
/// never writes anything back. The player screen snapshots
/// the value as it opens, so a change applies from the next
/// playback.
class VideoHwdecModeNotifier extends Notifier<VideoHwdecMode> {
  static const _key = 'video_hwdec_mode';

  @override
  VideoHwdecMode build() {
    final variant = ref.watch(appVariantProvider);
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      // Nothing stored: keep the variant's starting mode.
      // Only an actually stored value replaces it.
      if (value == null || !ref.mounted) return;
      state = parseVideoHwdecMode(value);
    });
    return defaultVideoHwdecMode(isTv: variant.isTv);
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

/// The viewer's deinterlace mode (plan 187): whether mpv
/// removes the comb artifacts of interlaced video (see
/// ui/player_deinterlace_policy.dart for the modes and the
/// property each one sets). The state is a DeinterlaceMode;
/// auto — nothing stored — is the default. The player screen
/// snapshots the value as it opens, so a change applies from
/// the next playback.
class DeinterlaceModeNotifier extends Notifier<DeinterlaceMode> {
  static const _key = 'deinterlace_mode';

  @override
  DeinterlaceMode build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted) return;
      state = parseDeinterlaceMode(value);
    });
    return DeinterlaceMode.auto;
  }

  Future<void> set(DeinterlaceMode mode) async {
    state = mode;
    await ref.read(keyValueStoreProvider).write(_key, mode.name);
  }
}

final deinterlaceModeProvider =
    NotifierProvider<DeinterlaceModeNotifier, DeinterlaceMode>(
      DeinterlaceModeNotifier.new,
    );

/// Persisted player volume (0-100). Slider and gesture updates
/// change the state immediately; the write is deferred to
/// [PlayerVolumeNotifier.save] so a drag does not write the
/// settings store on every pointer event.
class PlayerVolumeNotifier extends Notifier<double> {
  static const key = 'player_volume_v1';
  bool _dirty = false;

  @override
  double build() {
    _restore();
    return 100.0;
  }

  Future<void> _restore() async {
    try {
      final raw = await ref.read(keyValueStoreProvider).read(key);
      final value = raw == null ? null : double.tryParse(raw);
      if (value != null && value.isFinite && !_dirty) {
        state = value.clamp(0.0, 100.0).toDouble();
      }
    } catch (_) {
      // A broken settings store keeps the default volume.
    }
  }

  void setVolume(double value) {
    if (!value.isFinite) return;
    _dirty = true;
    state = value.clamp(0.0, 100.0).toDouble();
  }

  Future<void> save() async {
    try {
      await ref.read(keyValueStoreProvider).write(key, state.toString());
    } catch (_) {
      // The next change retries the write.
    }
  }
}

final playerVolumeProvider = NotifierProvider<PlayerVolumeNotifier, double>(
  PlayerVolumeNotifier.new,
);

/// Persisted player mute flag. The stored volume is kept intact
/// while muted; only the effective output volume becomes zero.
class PlayerMutedNotifier extends Notifier<bool> {
  static const key = 'player_muted_v1';
  bool _dirty = false;

  @override
  bool build() {
    _restore();
    return false;
  }

  Future<void> _restore() async {
    try {
      final raw = await ref.read(keyValueStoreProvider).read(key);
      if (raw != null && !_dirty) state = raw == 'true';
    } catch (_) {
      // A broken settings store keeps sound on.
    }
  }

  void setMuted(bool value) {
    _dirty = true;
    state = value;
  }

  Future<void> save() async {
    try {
      await ref
          .read(keyValueStoreProvider)
          .write(key, state ? 'true' : 'false');
    } catch (_) {
      // The next change retries the write.
    }
  }
}

final playerMutedProvider = NotifierProvider<PlayerMutedNotifier, bool>(
  PlayerMutedNotifier.new,
);

/// Windows only: show the player operation menu by clicking the
/// picture instead of by moving the mouse over it. Default off,
/// preserving the stock hover controls.
class PlayerClickOsdNotifier extends Notifier<bool> {
  static const key = 'player_click_osd_v1';
  bool _dirty = false;

  @override
  bool build() {
    _restore();
    return false;
  }

  Future<void> _restore() async {
    try {
      final raw = await ref.read(keyValueStoreProvider).read(key);
      if (raw != null && !_dirty) state = raw == 'true';
    } catch (_) {
      // A broken settings store keeps the stock controls.
    }
  }

  Future<void> setEnabled(bool value) async {
    _dirty = true;
    state = value;
    try {
      await ref
          .read(keyValueStoreProvider)
          .write(key, value ? 'true' : 'false');
    } catch (_) {
      // The in-memory choice still applies for this run.
    }
  }
}

final playerClickOsdProvider = NotifierProvider<PlayerClickOsdNotifier, bool>(
  PlayerClickOsdNotifier.new,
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
    if (opacityPercent < 0 || opacityPercent > 100) {
      return Future.value();
    }
    return _update(state.copyWith(opacityPercent: opacityPercent));
  }

  Future<void> setFontSizePercent(int percent) {
    if (percent < jikkyoFontSizePercentMin ||
        percent > jikkyoFontSizePercentMax) {
      return Future.value();
    }
    return _update(state.copyWith(fontSizePercent: percent));
  }

  Future<void> setSpeedPercent(int percent) {
    if (percent < jikkyoSpeedPercentMin || percent > jikkyoSpeedPercentMax) {
      return Future.value();
    }
    return _update(state.copyWith(speedPercent: percent));
  }

  Future<void> setBaseColorValue(int value) =>
      _update(state.copyWith(baseColorValue: 0xFF000000 | (value & 0xFFFFFF)));

  Future<void> setOutlineColorValue(int value) => _update(
    state.copyWith(outlineColorValue: 0xFF000000 | (value & 0xFFFFFF)),
  );

  Future<void> setOutlineWidthTenths(int tenths) {
    if (tenths < jikkyoOutlineWidthAuto ||
        tenths > jikkyoOutlineWidthTenthsMax) {
      return Future.value();
    }
    return _update(state.copyWith(outlineWidthTenths: tenths));
  }

  Future<void> setMaxPerSecond(int count) {
    if (count < 0 || count > jikkyoMaxPerSecondMax) {
      return Future.value();
    }
    return _update(state.copyWith(maxPerSecond: count));
  }

  Future<void> setUsePosterSize(bool enabled) =>
      _update(state.copyWith(usePosterSize: enabled));

  Future<void> setUsePosterPosition(bool enabled) =>
      _update(state.copyWith(usePosterPosition: enabled));

  /// Display choices only back to their defaults; timing,
  /// NG words and channel mappings stay.
  Future<void> resetDisplay() => _update(state.resetDisplay());

  Future<void> setTextSize(JikkyoTextSizePreset size) =>
      _update(state.copyWith(textSize: size));

  Future<void> setSpeed(JikkyoSpeedPreset speed) =>
      _update(state.copyWith(speed: speed));

  Future<void> setMaxConcurrent(int count) {
    if (count < jikkyoMaxConcurrentMin || count > jikkyoMaxConcurrentMax) {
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
  static const _knownCategoriesKey = 'debug_categories_known';

  @override
  DebugSettings build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final master = await store.read(_masterKey);
      final categories = await store.read(_categoriesKey);
      final knownCategories = await store.read(_knownCategoriesKey);
      if (!ref.mounted) return;
      state = DebugSettings(
        master: master == 'true',
        categories: DebugSettings.decodeCategories(
          categories,
          knownRaw: knownCategories,
        ),
      );
      // Persist the migration: newly added switches have just
      // defaulted on, and recording them as known from here
      // makes a later explicit off stick.
      if (knownCategories != DebugSettings.encodeKnownCategories()) {
        await store.write(_categoriesKey, state.encodeCategories());
        await store.write(
          _knownCategoriesKey,
          DebugSettings.encodeKnownCategories(),
        );
      }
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
    final store = ref.read(keyValueStoreProvider);
    await store.write(_categoriesKey, state.encodeCategories());
    await store.write(
      _knownCategoriesKey,
      DebugSettings.encodeKnownCategories(),
    );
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
    // DeviceInfo also carries the antenna measurement
    // Start/Stop POSTs, which require X-DTVToken; the
    // tokenless transport made those fail client-side
    // before any request was sent.
    deviceInfo: WebApiDeviceInfoService(authed),
    settings: WebApiSettingsService(authed),
    schedules: SoapScheduleService(soap: soap, controlUrl: xsrs, diagLog: diagLog),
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
  /// install. This seen record is kept after dismissal; the
  /// speech-suffix setting itself is shown only while
  /// [enabled] (plan 166).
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
/// (plan 173), persisted like the Nasuka suffix.
///
/// The recorded choice is confirmed only after the platform
/// accepts a switch. Saving first left a false record behind
/// when Android ended the process during the activity-alias
/// change: the settings screen showed the new choice while
/// the launcher kept the old icon. On Android, startup also
/// reads the effectively enabled aliases and repairs a
/// mismatch against the stored choice (or the default when
/// nothing is stored), including a switch interrupted
/// halfway.
class AppIconChoiceNotifier extends Notifier<AppIconChoice> {
  static const storageKey = 'app_icon_choice';

  Future<void> _queue = Future<void>.value();
  Object? _restoreStore;

  DiagLog get _diag => ref.read(diagLogProvider);

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  AppIconChoice build() {
    final store = ref.watch(keyValueStoreProvider);
    if (!identical(_restoreStore, store)) {
      _restoreStore = store;
      unawaited(_enqueue(() => _restoreAndReconcile(store)));
    }
    return AppIconChoice.newIcon;
  }

  Future<void> _restoreAndReconcile(KeyValueStore store) async {
    final raw = await store.read(storageKey);
    if (!ref.mounted) return;
    final stored = AppIconChoice.fromId(raw);
    final switcher = ref.read(appIconSwitcherProvider);
    if (!switcher.supportsStartupReconcile) {
      state = stored;
      return;
    }

    _diag(
      DiagCategory.ui,
      'app icon reconcile: stored=${stored.id} '
      'raw=${raw == null ? 'absent' : 'present'}',
    );
    final platform = await switcher.currentState();
    if (!ref.mounted) return;
    if (platform == null) {
      state = stored;
      _diag(
        DiagCategory.ui,
        'app icon reconcile: platform state unknown; '
        'keeping stored=${stored.id}',
      );
      return;
    }

    final enabled = platform.enabledChoices;
    final enabledText = enabled.isEmpty
        ? 'none'
        : enabled.map((choice) => choice.id).join(',');
    if (platform.isExactly(stored)) {
      state = stored;
      _diag(DiagCategory.ui, 'app icon reconcile: ok enabled=$enabledText');
      return;
    }

    _diag(
      DiagCategory.ui,
      'app icon reconcile: mismatch enabled=$enabledText '
      'stored=${stored.id}; repairing',
    );
    final repaired = await switcher.apply(stored);
    if (!ref.mounted) return;
    if (repaired) {
      state = stored;
      await store.write(storageKey, stored.id);
      _diag(DiagCategory.ui, 'app icon reconcile: repaired to ${stored.id}');
      return;
    }

    if (enabled.length == 1) {
      final actual = enabled.single;
      state = actual;
      await store.write(storageKey, actual.id);
      _diag(
        DiagCategory.ui,
        'app icon reconcile: repair failed; synced to '
        'actual=${actual.id}',
      );
      return;
    }

    state = stored;
    _diag(
      DiagCategory.ui,
      'app icon reconcile: repair failed with '
      'enabled=$enabledText; keeping stored=${stored.id}',
    );
  }

  /// Applies [choice] through the platform switch and, only
  /// after the platform accepts it, confirms it in state and
  /// storage. Returns whether the platform took it (false on
  /// the desktop platforms, which have no switch to take it).
  ///
  /// When the platform has a switch but refuses the change —
  /// the alternate-icon call can be rejected, e.g. under
  /// LiveContainer (plan 181) — the previous choice stays in
  /// force. On a platform with no switch nothing can fail:
  /// the choice is recorded as before.
  Future<bool> set(AppIconChoice choice) {
    return _enqueue(() async {
      final previous = state;
      final store = ref.read(keyValueStoreProvider);
      final switcher = ref.read(appIconSwitcherProvider);
      _diag(
        DiagCategory.ui,
        'app icon switch: start ${previous.id} -> ${choice.id} '
        'supported=${switcher.isSupported}',
      );
      if (!switcher.isSupported) {
        state = choice;
        await store.write(storageKey, choice.id);
        _diag(
          DiagCategory.ui,
          'app icon switch: recorded ${choice.id} on an '
          'unsupported platform',
        );
        return false;
      }

      final applied = await switcher.apply(choice);
      if (!ref.mounted) return applied;
      if (applied) {
        state = choice;
        await store.write(storageKey, choice.id);
        _diag(DiagCategory.ui, 'app icon switch: success ${choice.id}');
        return true;
      }

      state = previous;
      await store.write(storageKey, previous.id);
      _diag(
        DiagCategory.ui,
        'app icon switch: failed ${choice.id}; '
        'keeping ${previous.id}',
      );
      return false;
    });
  }
}

final appIconChoiceProvider =
    NotifierProvider<AppIconChoiceNotifier, AppIconChoice>(
      AppIconChoiceNotifier.new,
    );
