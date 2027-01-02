/// App-level state (plan 12.7): the registration list, the selected
/// device, the current tab, and the per-device data providers.
///
/// Everything UI-facing goes through the domain interfaces assembled
/// by the composition root (app/providers.dart); these providers only
/// add caching, selection, and refresh semantics on top. Tests can
/// substitute fakes by overriding the composition-root providers.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/core.dart';
import 'providers.dart';

/// Tab indices of the app shell (plan 5.6; live viewing added
/// in plan 39).
abstract final class AppTabs {
  static const int home = 0;
  static const int live = 1;
  static const int schedules = 2;
  static const int titles = 3;
  static const int epg = 4;
  static const int settings = 5;
}

/// The WebAPI broadcasting type of terrestrial digital (measured,
/// plan 11.4: 0/1 are rejected with 400 on FW 2.60).
const int terrestrialBroadcastingType = 2;

/// The persisted registration list, loaded from the store.
class RegistrationsNotifier extends AsyncNotifier<List<RegisteredNasne>> {
  @override
  Future<List<RegisteredNasne>> build() =>
      ref.watch(registrationStoreProvider).loadAll();

  Future<void> add(RegisteredNasne registration) async {
    await ref.read(registrationStoreProvider).save(registration);
    ref.invalidateSelf();
    await future;
  }

  Future<void> remove(String host) async {
    await ref.read(registrationStoreProvider).remove(host);
    ref.invalidateSelf();
    await future;
  }

  Future<void> reload() async {
    ref.invalidateSelf();
    await future;
  }
}

final registrationsProvider =
    AsyncNotifierProvider<RegistrationsNotifier, List<RegisteredNasne>>(
      RegistrationsNotifier.new,
    );

/// Viewer-chosen display names for registered devices,
/// keyed by [nasneDisplayNameKey] and persisted in their own
/// key-value entry, apart from the registration records: a
/// corrupt names value degrades to "no custom names" and can
/// never erase a registration. The restore is guarded like
/// the other settings notifiers: a name set before the
/// stored value lands is never overwritten by it.
class NasneDisplayNamesNotifier extends Notifier<Map<String, String>> {
  static const _key = 'nasne_display_names';
  bool _dirty = false;

  @override
  Map<String, String> build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      final restored = parseNasneDisplayNames(raw);
      if (restored.isNotEmpty) state = restored;
    });
    return const {};
  }

  /// Sets (or, with an empty [name], clears) the display
  /// name for [reg] and persists the whole map.
  Future<void> setName(RegisteredNasne reg, String name) async {
    final key = nasneDisplayNameKey(reg);
    final normalized = normalizeNasneDisplayName(name);
    final next = Map<String, String>.from(state);
    if (normalized.isEmpty) {
      next.remove(key);
    } else {
      next[key] = normalized;
    }
    _dirty = true;
    state = Map.unmodifiable(next);
    await ref
        .read(keyValueStoreProvider)
        .write(_key, encodeNasneDisplayNames(next));
  }
}

final nasneDisplayNamesProvider =
    NotifierProvider<NasneDisplayNamesNotifier, Map<String, String>>(
      NasneDisplayNamesNotifier.new,
    );

/// Host of the device the user explicitly selected; null means
/// "the first registered device" (the v1 UI is single-device,
/// plan 9 item 5c). The selection is persisted in the key-value
/// store so it survives restarts when several devices are
/// registered; without it a restart always fell back to the
/// first registered device.
class SelectedHostNotifier extends Notifier<String?> {
  static const _key = 'selected_host';

  @override
  String? build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted) return;
      if (value != null && state == null) state = value;
    });
    return null;
  }

  Future<void> select(String? host) async {
    state = host;
    final store = ref.read(keyValueStoreProvider);
    if (host == null) {
      await store.delete(_key);
    } else {
      await store.write(_key, host);
    }
  }
}

final selectedHostProvider = NotifierProvider<SelectedHostNotifier, String?>(
  SelectedHostNotifier.new,
);

/// The persisted PIXELA registration list, loaded from the store.
class PixelaRegistrationsNotifier
    extends AsyncNotifier<List<RegisteredPixela>> {
  @override
  Future<List<RegisteredPixela>> build() =>
      ref.watch(pixelaRegistrationStoreProvider).loadAll();

  Future<void> add(RegisteredPixela registration) async {
    await ref.read(pixelaRegistrationStoreProvider).save(registration);
    ref.invalidateSelf();
    await future;
  }

  Future<void> remove(String udn) async {
    await ref.read(pixelaRegistrationStoreProvider).remove(udn);
    ref.invalidateSelf();
    await future;
  }
}

final pixelaRegistrationsProvider =
    AsyncNotifierProvider<PixelaRegistrationsNotifier,
        List<RegisteredPixela>>(PixelaRegistrationsNotifier.new);

/// Host of the selected PIXELA tuner. Independent of the nasne
/// selection (design section 2.2); persisted in the key-value
/// store under its own key.
class SelectedPixelaHostNotifier extends Notifier<String?> {
  static const _key = 'selected_pixela_host';

  @override
  String? build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted) return;
      if (value != null && state == null) state = value;
    });
    return null;
  }

  Future<void> select(String? host) async {
    state = host;
    final store = ref.read(keyValueStoreProvider);
    if (host == null) {
      await store.delete(_key);
    } else {
      await store.write(_key, host);
    }
  }
}

final selectedPixelaHostProvider =
    NotifierProvider<SelectedPixelaHostNotifier, String?>(
  SelectedPixelaHostNotifier.new,
);

/// The PIXELA registration the UI currently operates on.
final selectedPixelaProvider = Provider<RegisteredPixela?>((ref) {
  final registrations = ref.watch(pixelaRegistrationsProvider).value;
  if (registrations == null || registrations.isEmpty) return null;
  final host = ref.watch(selectedPixelaHostProvider);
  for (final r in registrations) {
    if (r.host == host) return r;
  }
  return registrations.first;
});

/// The persisted generic DTCP-IP registration list, loaded from
/// the store.
class GenericDtcpRegistrationsNotifier
    extends AsyncNotifier<List<RegisteredGenericDtcp>> {
  @override
  Future<List<RegisteredGenericDtcp>> build() =>
      ref.watch(genericDtcpRegistrationStoreProvider).loadAll();

  Future<void> add(RegisteredGenericDtcp registration) async {
    await ref.read(genericDtcpRegistrationStoreProvider).save(registration);
    ref.invalidateSelf();
    await future;
  }

  Future<void> remove(String udn) async {
    await ref.read(genericDtcpRegistrationStoreProvider).remove(udn);
    ref.invalidateSelf();
    await future;
  }
}

final genericDtcpRegistrationsProvider = AsyncNotifierProvider<
    GenericDtcpRegistrationsNotifier,
    List<RegisteredGenericDtcp>>(GenericDtcpRegistrationsNotifier.new);

/// Host of the selected generic DTCP-IP device. Independent of
/// the nasne and PIXELA selections; persisted in the key-value
/// store under its own key.
class SelectedGenericDtcpHostNotifier extends Notifier<String?> {
  static const _key = 'selected_generic_dtcp_host';

  @override
  String? build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted) return;
      if (value != null && state == null) state = value;
    });
    return null;
  }

  Future<void> select(String? host) async {
    state = host;
    final store = ref.read(keyValueStoreProvider);
    if (host == null) {
      await store.delete(_key);
    } else {
      await store.write(_key, host);
    }
  }
}

final selectedGenericDtcpHostProvider =
    NotifierProvider<SelectedGenericDtcpHostNotifier, String?>(
  SelectedGenericDtcpHostNotifier.new,
);

/// The generic DTCP-IP registration the UI currently operates on.
final selectedGenericDtcpProvider = Provider<RegisteredGenericDtcp?>((ref) {
  final registrations = ref.watch(genericDtcpRegistrationsProvider).value;
  if (registrations == null || registrations.isEmpty) return null;
  final host = ref.watch(selectedGenericDtcpHostProvider);
  for (final r in registrations) {
    if (r.host == host) return r;
  }
  return registrations.first;
});

/// Which kind of device the unified selection points at
/// (design section 8.2). Persisted under its own key; the
/// per-kind host selections stay in their own keys, so the
/// kind is the only new state the unification adds.
enum SelectedDeviceKind { nasne, pixela, genericDtcp }

class SelectedDeviceKindNotifier extends Notifier<SelectedDeviceKind> {
  static const _key = 'selected_device_kind';

  /// Set by an explicit selection: the asynchronous restore
  /// must never override one (its read can land after the
  /// selection, and nasne is a real choice, not an empty
  /// marker the way the host selections use null).
  bool _selectionMade = false;

  @override
  SelectedDeviceKind build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted || _selectionMade || value == null) return;
      for (final kind in SelectedDeviceKind.values) {
        if (kind != SelectedDeviceKind.nasne && kind.name == value) {
          state = kind;
        }
      }
    });
    return SelectedDeviceKind.nasne;
  }

  Future<void> select(SelectedDeviceKind kind) async {
    _selectionMade = true;
    state = kind;
    await ref.read(keyValueStoreProvider).write(_key, kind.name);
  }
}

final selectedDeviceKindProvider =
    NotifierProvider<SelectedDeviceKindNotifier, SelectedDeviceKind>(
  SelectedDeviceKindNotifier.new,
);

/// The one device every tab operates on (design section 8.2):
/// a registration of exactly one kind.
sealed class SelectedDevice {
  const SelectedDevice();
}

final class SelectedNasneDevice extends SelectedDevice {
  const SelectedNasneDevice(this.registration);

  final RegisteredNasne registration;
}

final class SelectedPixelaDevice extends SelectedDevice {
  const SelectedPixelaDevice(this.registration);

  final RegisteredPixela registration;
}

final class SelectedGenericDtcpDevice extends SelectedDevice {
  const SelectedGenericDtcpDevice(this.registration);

  final RegisteredGenericDtcp registration;
}

/// Resolves the unified selection: the selected kind's device
/// when that kind has one registered, another kind's device
/// otherwise (the same first-registration fallback the
/// per-kind selections use), null when nothing is registered.
/// Fallback order after the selected kind is nasne, PIXELA,
/// generic DTCP-IP.
final selectedDeviceProvider = Provider<SelectedDevice?>((ref) {
  final kind = ref.watch(selectedDeviceKindProvider);
  final nasne = ref.watch(selectedRegistrationProvider);
  final pixela = ref.watch(selectedPixelaProvider);
  final generic = ref.watch(selectedGenericDtcpProvider);
  SelectedDevice? wrap(SelectedDeviceKind k) => switch (k) {
        SelectedDeviceKind.nasne =>
          nasne != null ? SelectedNasneDevice(nasne) : null,
        SelectedDeviceKind.pixela =>
          pixela != null ? SelectedPixelaDevice(pixela) : null,
        SelectedDeviceKind.genericDtcp =>
          generic != null ? SelectedGenericDtcpDevice(generic) : null,
      };
  for (final k in [
    kind,
    SelectedDeviceKind.nasne,
    SelectedDeviceKind.pixela,
    SelectedDeviceKind.genericDtcp,
  ]) {
    final device = wrap(k);
    if (device != null) return device;
  }
  return null;
});

/// The registration the UI currently operates on.
final selectedRegistrationProvider = Provider<RegisteredNasne?>((ref) {
  final registrations = ref.watch(registrationsProvider).value;
  if (registrations == null || registrations.isEmpty) return null;
  final host = ref.watch(selectedHostProvider);
  for (final r in registrations) {
    if (r.host == host) return r;
  }
  return registrations.first;
});

/// The current tab of the app shell; screens may request a switch
/// (e.g. the home screen's "go register" prompt).
class TabIndexNotifier extends Notifier<int> {
  @override
  int build() => AppTabs.home;

  void select(int index) => state = index;
}

final tabIndexProvider = NotifierProvider<TabIndexNotifier, int>(
  TabIndexNotifier.new,
);

/// The tab the app opens on (adopted from nullpon19's
/// fork): one of the AppTabs indices, chosen in the
/// settings. The state pairs the tab with whether the
/// stored value has been read yet — the shell applies the
/// start tab only once [restored] is true, and only
/// while the viewer has not picked a tab themselves, so
/// the asynchronous restore can never yank the app away
/// from a tab the viewer already chose. Nothing stored
/// (or an unreadable value) starts on Home, as before.
class StartTabNotifier extends Notifier<({int tab, bool restored})> {
  static const _key = 'start_tab';

  @override
  ({int tab, bool restored}) build() {
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final value = await store.read(_key);
      if (!ref.mounted) return;
      state = (tab: parseStartTab(value), restored: true);
    });
    return (tab: AppTabs.home, restored: false);
  }

  Future<void> set(int tab) async {
    state = (tab: tab, restored: true);
    await ref.read(keyValueStoreProvider).write(_key, '$tab');
  }
}

/// Parses a stored start tab: a valid AppTabs index, or
/// Home for anything else (absent, unparsable, out of
/// range) — a corrupt value falls back to the historical
/// start instead of breaking the launch.
int parseStartTab(String? value) {
  final parsed = int.tryParse(value ?? '');
  if (parsed == null || parsed < AppTabs.home || parsed > AppTabs.settings) {
    return AppTabs.home;
  }
  return parsed;
}

final startTabProvider =
    NotifierProvider<StartTabNotifier, ({int tab, bool restored})>(
      StartTabNotifier.new,
    );

/// The six tabs' names, in AppTabs order: the settings'
/// start-tab picker and any other tab naming outside the
/// shell's own destinations.
const appTabLabels = ['ホーム', 'TV視聴', '予約', '録画済み', '番組表', '設定'];

// ---------------------------------------------------------------------------
// Per-device data providers. The device is the truth; these are
// display fetches with manual refresh via ref.invalidate (plan 12.7).
// ---------------------------------------------------------------------------

final deviceInfoProvider = FutureProvider.family<DeviceInfo, RegisteredNasne>(
  (ref, reg) =>
      ref.watch(deviceServicesProvider(reg)).deviceInfo.getDeviceInfo(),
);

/// One HDD list entry together with its detail (null when the
/// entry is not mounted/registered or the detail fetch failed;
/// the entry alone still renders).
class HddDetail {
  const HddDetail(this.entry, this.info);

  final HddEntry entry;
  final HddInfo? info;
}

final hddDetailsProvider =
    FutureProvider.family<List<HddDetail>, RegisteredNasne>((ref, reg) async {
      final service = ref.watch(deviceServicesProvider(reg)).deviceInfo;
      final entries = await service.listHdds();
      final details = <HddDetail>[];
      for (final entry in entries) {
        HddInfo? info;
        // An entry that is not mounted or not registered has no
        // detail to fetch (the endpoint fails for it, plan 116);
        // the tile renders such an external entry as not
        // connected instead of as a fetch failure.
        if (entry.mounted && entry.registered) {
          try {
            info = await service.getHddInfo(entry.id);
          } on NasneError {
            info = null;
          }
        }
        details.add(HddDetail(entry, info));
      }
      return details;
    });

final liveStatusProvider = FutureProvider.family<LiveStatus, RegisteredNasne>(
  (ref, reg) =>
      ref.watch(deviceServicesProvider(reg)).deviceInfo.getLiveStatus(),
);

/// Whether the recorded titles list folds same-series
/// recordings into folder rows (fork import). On by default,
/// like the fork: a long-running series otherwise floods the
/// list. Persisted in the key-value store; the grouping itself
/// is pure view logic (ui/title_list_filter.dart).
class GroupTitlesNotifier extends Notifier<bool> {
  static const _key = 'group_titles';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (raw == '0') state = false;
      if (raw == '1') state = true;
    });
    return true;
  }

  Future<void> set(bool value) async {
    _dirty = true;
    state = value;
    await ref.read(keyValueStoreProvider).write(_key, value ? '1' : '0');
  }
}

final groupTitlesProvider = NotifierProvider<GroupTitlesNotifier, bool>(
  GroupTitlesNotifier.new,
);

/// Whether the player advances to the next episode of a series
/// when a recording ends (fork import). On by default, like the
/// fork. Persisted in the key-value store; the setting's toggle
/// lives in the settings screen's playback section.
class AutoPlayNextEpisodeNotifier extends Notifier<bool> {
  static const _key = 'auto_play_next_episode';
  bool _dirty = false;

  @override
  bool build() {
    _dirty = false;
    final store = ref.watch(keyValueStoreProvider);
    Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || _dirty) return;
      if (raw == '0') state = false;
      if (raw == '1') state = true;
    });
    return true;
  }

  Future<void> set(bool value) async {
    _dirty = true;
    state = value;
    await ref.read(keyValueStoreProvider).write(_key, value ? '1' : '0');
  }
}

final autoPlayNextEpisodeProvider =
    NotifierProvider<AutoPlayNextEpisodeNotifier, bool>(
      AutoPlayNextEpisodeNotifier.new,
    );

final recNgProvider = FutureProvider.family<List<RecNgItem>, RegisteredNasne>(
  (ref, reg) => ref.watch(deviceServicesProvider(reg)).deviceInfo.listRecNg(),
);

/// The recording-failure entries the viewer has confirmed and
/// dismissed (fork import; see ui/rec_ng_dismissal.dart). The
/// unit's failure list is read-only, so dismissal is an
/// app-side display set, persisted as the entries' composite
/// keys in the key-value store: the unit's history is never
/// touched, and the failure records themselves are not deleted
/// anywhere — a reinstall simply shows them again.
class DismissedRecNgKeysNotifier extends Notifier<Set<String>> {
  static const _key = 'dismissed_rec_ng_keys';

  /// The restore from the store, in flight from [build] until
  /// it lands. Every mutation awaits it first: a dismissal made
  /// while the restore is still reading must not be merged
  /// against (or overwritten by) a stale read — the restore and
  /// the saves form one serialized read-modify-write chain.
  Future<void> _restore = Future<void>.value();

  @override
  Set<String> build() {
    final store = ref.watch(keyValueStoreProvider);
    _restore = Future.microtask(() async {
      final raw = await store.read(_key);
      if (!ref.mounted || raw == null || raw.isEmpty) return;
      final restored = decodeDismissedRecNgKeys(raw);
      if (restored.isNotEmpty) state = {...state, ...restored};
    });
    return const {};
  }

  /// Decodes the stored key set. A corrupt value decodes to the
  /// empty set and is NOT written back: the stored value stays
  /// as it was rather than being replaced by a lossy read (the
  /// data-preservation rule).
  static Set<String> decodeDismissedRecNgKeys(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      return {
        for (final entry in decoded)
          if (entry is String && entry.isNotEmpty) entry,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> _save(Set<String> next) async {
    final sorted = next.toList()..sort();
    await ref.read(keyValueStoreProvider).write(_key, jsonEncode(sorted));
  }

  /// Dismisses one entry by its composite key.
  Future<void> dismiss(String key) async {
    await _restore;
    if (key.isEmpty || state.contains(key)) return;
    final next = {...state, key};
    state = next;
    await _save(next);
  }

  /// Dismisses several entries at once (the section's
  /// dismiss-all).
  Future<void> dismissAll(Iterable<String> keys) async {
    await _restore;
    final next = {...state};
    var changed = false;
    for (final k in keys) {
      if (k.isNotEmpty && next.add(k)) changed = true;
    }
    if (!changed) return;
    state = next;
    await _save(next);
  }

  /// Brings a dismissed entry back (the snackbar's undo, and
  /// the way back from a mistaken dismissal in general).
  Future<void> restore(String key) async {
    await _restore;
    if (!state.contains(key)) return;
    final next = {...state}..remove(key);
    state = next;
    await _save(next);
  }
}

final dismissedRecNgKeysProvider =
    NotifierProvider<DismissedRecNgKeysNotifier, Set<String>>(
      DismissedRecNgKeysNotifier.new,
    );

final networkInfoProvider = FutureProvider.family<NetworkInfo, RegisteredNasne>(
  (ref, reg) =>
      ref.watch(deviceServicesProvider(reg)).deviceInfo.getNetworkInfo(),
);

final bcasInfoProvider = FutureProvider.family<BcasInfo, RegisteredNasne>(
  (ref, reg) => ref.watch(deviceServicesProvider(reg)).deviceInfo.getBcasInfo(),
);

/// Terrestrial channel list, persisted through the channel cache.
/// A network failure falls back to the cached list when one exists.
final channelsProvider = FutureProvider.family<List<Channel>, RegisteredNasne>((
  ref,
  reg,
) async {
  final service = ref.watch(deviceServicesProvider(reg)).deviceInfo;
  final cache = ref.watch(channelCacheProvider);
  try {
    final channels = await service.listChannels(terrestrialBroadcastingType);
    await cache.save(reg.host, terrestrialBroadcastingType, channels);
    return channels;
  } on NasneError {
    final cached = await cache.load(reg.host, terrestrialBroadcastingType);
    if (cached != null) return cached;
    rethrow;
  }
});

/// The full programme guide (terrestrial), anchored on the channel
/// list (plan 21). Fetched as one dataset (8 days on the measured
/// unit); the screen slices it by day.
final epgGuideProvider = FutureProvider.family<EpgGuide, RegisteredNasne>((
  ref,
  reg,
) async {
  final channels = await ref.watch(channelsProvider(reg).future);
  return ref
      .watch(deviceServicesProvider(reg))
      .metadata
      .getProgrammeGuide(terrestrialBroadcastingType, channels);
});

/// Channel logos (terrestrial): serviceId -> PNG bytes (plan 21).
/// A logo failure must not sink the guide, so errors degrade to an
/// empty map.
final channelLogosProvider =
    FutureProvider.family<Map<int, List<int>>, RegisteredNasne>((
      ref,
      reg,
    ) async {
      try {
        return await ref
            .watch(deviceServicesProvider(reg))
            .metadata
            .getChannelLogos(terrestrialBroadcastingType);
      } on NasneError {
        return const {};
      }
    });

/// Reservations in chronological order (the device returns them in
/// its own order; the UI contract is time order, plan 5.6).
///
/// The whole list is read, paging past the service's 50-item page:
/// the device holds up to 100 reservations, and a consumer that
/// only saw the first page would silently miss the rest (the
/// guide's reserved marking, plan 120, is one such consumer).
/// Paging stops at a short page, or at a page that adds no new
/// reservation id — the second rule keeps doubles that ignore
/// paging from looping forever.
final schedulesProvider =
    FutureProvider.family<List<RecordSchedule>, RegisteredNasne>((
      ref,
      reg,
    ) async {
      final service = ref.watch(deviceServicesProvider(reg)).schedules;
      final all = <RecordSchedule>[];
      final seen = <String>{};
      var index = 0;
      while (true) {
        final page = await service.listSchedules(
          startingIndex: index,
          requestedCount: 50,
        );
        var added = 0;
        for (final s in page) {
          if (seen.add(s.id)) {
            all.add(s);
            added++;
          }
        }
        if (page.length < 50 || added == 0) break;
        index += page.length;
      }
      return all..sort((a, b) => a.start.compareTo(b.start));
    });

/// Recorded titles, loaded progressively (plan 100): the stream
/// emits the titles fetched so far — a first chunk, then page by
/// page — and a final stage marked complete once every page is
/// in and the DIDL complement is merged. Only the complete
/// stage is the whole list; consumers that search, filter or
/// sort (whole-set operations) must treat an incomplete stage
/// as provisional.
///
/// A notifier rather than a plain stream provider so a
/// successful protection update can rewrite the one title's
/// flag in the loaded list (plan 103, [TitlesNotifier.applyProtection])
/// and a successful resume report can rewrite the one title's
/// resume point (plan 104, [TitlesNotifier.applyResumePoint]),
/// instead of refetching the whole list: the refetch cost grows
/// with the library, and the unit's own list can lag the update
/// anyway.
class TitlesNotifier extends StreamNotifier<TitleListProgress> {
  TitlesNotifier(this.reg);

  final RegisteredNasne reg;

  @override
  Stream<TitleListProgress> build() =>
      ref.watch(deviceServicesProvider(reg)).titles.listTitlesProgressively();

  /// Rewrites the protection flag of the loaded title [titleId]
  /// in place, after the unit accepted the update (plan 103).
  ///
  /// The list the UI holds becomes the up-to-date one at once:
  /// the row's lock icon and the detail's switch both read this
  /// state, so neither waits for — or is clobbered by — a
  /// refetch. A later stream stage or an explicit refresh still
  /// replaces the state with what the unit answers; that is the
  /// unit's list catching up, not a state this patch defends.
  /// Does nothing while no stage has loaded, or when the title
  /// is not in the loaded stage.
  void applyProtection(String titleId, bool protect) {
    final stage = state.value;
    if (stage == null) return;
    final i = stage.titles.indexWhere((t) => t.id == titleId);
    if (i < 0 || stage.titles[i].protectFlag == protect) return;
    final titles = [...stage.titles];
    titles[i] = titles[i].withProtectFlag(protect);
    state = AsyncData(TitleListProgress(titles, complete: stage.complete));
  }

  /// Rewrites the resume point of the loaded title [titleId]
  /// in place, after the unit accepted the resume report a
  /// closing player made (plan 104 follow-up).
  ///
  /// The detail's resume row and the resume choice at the
  /// next play both read this state, so they follow the
  /// viewing that just ended instead of the snapshot from
  /// before it: without the patch, a position the unit
  /// already held looked unrecorded until a manual refresh.
  /// A reported zero (the viewing ran to the end) clears
  /// the point. The stamp moves with the point — the unit
  /// re-stamps lastPlaybackTime on every accepted report
  /// (plan 102). Does nothing while no stage has loaded, or
  /// when the title is not in the loaded stage.
  void applyResumePoint(String titleId, int resumePointSeconds) {
    final stage = state.value;
    if (stage == null) return;
    final i = stage.titles.indexWhere((t) => t.id == titleId);
    if (i < 0 || stage.titles[i].resumePointSeconds == resumePointSeconds) {
      return;
    }
    final titles = [...stage.titles];
    titles[i] = titles[i].withResumePoint(resumePointSeconds, DateTime.now());
    state = AsyncData(TitleListProgress(titles, complete: stage.complete));
  }
}

final titlesProvider =
    StreamNotifierProvider.family<
      TitlesNotifier,
      TitleListProgress,
      RegisteredNasne
    >(TitlesNotifier.new);

/// A recorded title's thumbnail image (plan 86.6), fetched
/// lazily per title when its row or detail is shown; null when
/// the unit offers none. Keyed by a record so the family cache
/// is per (device, title).
final titleThumbnailProvider =
    FutureProvider.family<Uint8List?, ({RegisteredNasne reg, String titleId})>(
      (ref, key) => ref
          .watch(deviceServicesProvider(key.reg))
          .titles
          .fetchThumbnail(key.titleId),
    );

/// Live bands and channels with the programme currently on air
/// (plan 39). The programme information is a snapshot of the
/// fetch moment; the screen's refresh action re-fetches it.
final liveChannelsProvider =
    FutureProvider.family<List<LiveBand>, RegisteredNasne>(
      (ref, reg) =>
          ref.watch(deviceServicesProvider(reg)).live.listLiveChannels(),
    );

/// A PIXELA tuner's live bands and channels (design sections
/// 5 / 8.4): the counterpart of [liveChannelsProvider] for
/// the unified TV tab.
final pixelaLiveChannelsProvider =
    FutureProvider.family<List<LiveBand>, RegisteredPixela>(
      (ref, reg) =>
          ref.watch(pixelaLiveCatalogProvider(reg)).listLiveChannels(),
    );

/// A generic DTCP-IP device's recordings list
/// (docs/generic-dtcp-live-design.md section 0, amended
/// 2026-12-29).
final genericRecordingsProvider =
    FutureProvider.family<List<DidlItem>, RegisteredGenericDtcp>(
      (ref, reg) =>
          ref.watch(genericRecordingsCatalogProvider(reg)).listRecordings(),
    );

/// One folder of a generic DTCP-IP device's recordings (the
/// folder view of the titles tab). Dropped when its screen
/// closes, so opening a folder always shows its current content.
final genericRecordingsFolderProvider = FutureProvider.autoDispose
    .family<DidlDocument, (RegisteredGenericDtcp, String)>((ref, key) async {
      final (registration, folderId) = key;
      final log = ref.read(diagLogProvider);
      try {
        final page = await ref
            .watch(genericRecordingsCatalogProvider(registration))
            .browseFolder(folderId);
        log(
          DiagCategory.genericRecording,
          'folder: root=${folderId == genericRecordingsRootId} '
          'folders=${page.containers.length} items=${page.items.length}',
        );
        return page;
      } catch (e) {
        log(
          DiagCategory.genericRecording,
          'folder failed: '
          '${e is NasneError ? '${e.category.name} ${e.code ?? ''}' : e.runtimeType}',
        );
        rethrow;
      }
    });

/// A generic DTCP-IP device's live bands and channels
/// (docs/generic-dtcp-live-design.md section 4). When the
/// catalog had to walk for them, the found band locations
/// are written back into the registration record, so the
/// next open goes straight to the bands.
final genericLiveChannelsProvider =
    FutureProvider.family<List<LiveBand>, RegisteredGenericDtcp>((
      ref,
      reg,
    ) async {
      final bands = await ref
          .watch(genericLiveCatalogProvider(reg))
          .listLiveChannels(
            onWalked: (walked) async {
              final refs = [
                for (final band in walked)
                  GenericLiveBandRef(
                    containerId: band.containerId,
                    title: band.title,
                  ),
              ];
              final changed =
                  refs.length != reg.liveBands.length ||
                  refs.indexed.any(
                    (e) =>
                        e.$2.containerId != reg.liveBands[e.$1].containerId ||
                        e.$2.title != reg.liveBands[e.$1].title,
                  );
              if (changed) {
                await ref
                    .read(genericDtcpRegistrationsProvider.notifier)
                    .add(reg.withLiveBands(refs));
              }
            },
          );
      return bands;
    });

/// A PIXELA tuner's programme guide (design section 9): the
/// per-TS EPG databases converted to the shared guide model.
/// In-memory only; the screen's refresh action re-fetches.
final pixelaEpgGuideProvider =
    FutureProvider.autoDispose.family<EpgGuide, RegisteredPixela>(
  (ref, reg) async {
    final bands = await ref.watch(pixelaLiveChannelsProvider(reg).future);
    final channels = [for (final band in bands) ...band.channels];
    return ref.watch(pixelaEpgGuideServiceProvider(reg)).fetchGuide(channels);
  },
);

/// A PIXELA tuner's reservations (design section 10), in
/// start order.
final pixelaSchedulesProvider = FutureProvider.autoDispose
    .family<List<PixelaRecordSchedule>, RegisteredPixela>(
  (ref, reg) => ref.watch(pixelaScheduleServiceProvider(reg)).listSchedules(),
);

/// A REGZA device's reservations (docs/regza-reservation-
/// design.md), in start order.
final regzaSchedulesProvider = FutureProvider.autoDispose
    .family<List<RegzaSchedule>, RegisteredGenericDtcp>(
  (ref, reg) => ref.watch(regzaNaviScheduleServiceProvider(reg)).listSchedules(),
);

/// A REGZA device's channel list, for resolving reservation
/// channel names and for the create form's choices.
final regzaChannelsProvider = FutureProvider.autoDispose
    .family<List<RegzaChannel>, RegisteredGenericDtcp>(
  (ref, reg) => ref.watch(regzaNaviScheduleServiceProvider(reg)).listChannels(),
);

/// One window of a REGZA device's programme guide (docs/
/// regza-reservation-design.md, EPG phase). The key's second
/// element is the requested window start; null is the unit's
/// current window. Not autoDispose, like the nasne guide
/// provider: a window fetch takes seconds on the unit, and a
/// listener gap (tab rebuild) must not restart it from zero.
final regzaEpgGuideProvider =
    FutureProvider.family<RegzaEpgGuide, (RegisteredGenericDtcp, DateTime?)>(
  (ref, key) => ref
      .watch(regzaNaviEpgServiceProvider(key.$1))
      .fetchGuide(windowStart: key.$2),
);

/// One REGZA programme's detail (the long description). The
/// key is (registration, programId, areaCode, channelCode).
final regzaEpgDetailProvider = FutureProvider
    .family<RegzaEpgDetail, (RegisteredGenericDtcp, String, String, String)>(
  (ref, key) => ref.watch(regzaNaviEpgServiceProvider(key.$1)).fetchDetail(
        programId: key.$2,
        areaCode: key.$3,
        channelCode: key.$4,
      ),
);

/// Whether ネットdeナビ credentials are stored for a REGZA
/// device. The reservation screen shows its setup guidance
/// instead of the list while this is false.
final regzaNaviHasCredentialsProvider =
    FutureProvider.autoDispose.family<bool, RegisteredGenericDtcp>(
  (ref, reg) =>
      ref.watch(regzaNaviCredentialStoreProvider).hasCredentials(reg.udn),
);

/// The selected PIXELA tuner's recorded titles (design
/// section 11).
final pixelaRecordingsProvider = FutureProvider.autoDispose
    .family<List<PixelaRecording>, RegisteredPixela>(
  (ref, reg) =>
      ref.watch(pixelaRecordingServiceProvider(reg)).listRecordings(),
);

/// Recorded-title counts (current / maximum).
class TitleCounts {
  const TitleCounts(this.count, this.max);

  final int count;
  final int max;
}

final titleCountsProvider = FutureProvider.family<TitleCounts, RegisteredNasne>(
  (ref, reg) async {
    final service = ref.watch(deviceServicesProvider(reg)).titles;
    return TitleCounts(await service.countTitles(), await service.maxTitles());
  },
);

/// Invalidates every per-device data provider for [reg]; used by the
/// refresh actions. The device stays the source of truth.
void invalidateDeviceData(WidgetRef ref, RegisteredNasne reg) {
  ref.invalidate(deviceInfoProvider(reg));
  ref.invalidate(hddDetailsProvider(reg));
  ref.invalidate(liveStatusProvider(reg));
  ref.invalidate(recNgProvider(reg));
  ref.invalidate(networkInfoProvider(reg));
  ref.invalidate(bcasInfoProvider(reg));
  ref.invalidate(channelsProvider(reg));
  ref.invalidate(epgGuideProvider(reg));
  ref.invalidate(channelLogosProvider(reg));
  ref.invalidate(schedulesProvider(reg));
  ref.invalidate(titlesProvider(reg));
  ref.invalidate(titleCountsProvider(reg));
  ref.invalidate(liveChannelsProvider(reg));
}

/// Invalidates what a generic DTCP-IP device's home shows; its
/// refresh actions use this. The ネットdeナビ providers only
/// ever run for REGZA units.
void invalidateGenericDeviceData(WidgetRef ref, RegisteredGenericDtcp reg) {
  ref.invalidate(genericLiveChannelsProvider(reg));
  ref.invalidate(genericRecordingsProvider(reg));
  if (reg.isRegza) {
    ref.invalidate(regzaNaviHasCredentialsProvider(reg));
    ref.invalidate(regzaSchedulesProvider(reg));
  }
}

/// Drops the shared HTTP client and refreshes every registered
/// unit's data (plan 175): after the network path changes under
/// the app — the Tailscale VPN coming up is the case this serves
/// — the pooled sockets the client holds predate the change and
/// can point at a route that no longer exists. Invalidating
/// [httpClientProvider] cascades through the service providers
/// to every per-device provider; [invalidateDeviceData] then
/// drops the data itself so the screens re-fetch.
void resetNetworkAndInvalidateDevices(
  WidgetRef ref,
  Iterable<RegisteredNasne> regs,
) {
  ref.invalidate(httpClientProvider);
  for (final reg in regs) {
    invalidateDeviceData(ref, reg);
  }
}

/// Deletes [schedule] on [reg]'s device and invalidates the
/// reservation list, so every consumer of it — the schedules
/// tab, the guide's reserved marking (plan 120) — repaints
/// from the device. Used by the guide detail's delete action
/// on a reserved event (plan 124); the schedules tab keeps
/// its own flow, which also pops its detail pane.
Future<void> deleteScheduleAndInvalidate(
  WidgetRef ref,
  RegisteredNasne reg,
  RecordSchedule schedule,
) async {
  await ref
      .read(deviceServicesProvider(reg))
      .schedules
      .deleteSchedule(schedule.id);
  ref.invalidate(schedulesProvider(reg));
}
