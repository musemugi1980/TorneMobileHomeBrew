/// CS EPG providers, mirroring the BS ones
/// (bs_epg_providers.dart): the terrestrial and BS data paths,
/// including their cache keys, are unchanged.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/core.dart';
import 'providers.dart';

/// Measured nasne WebAPI broadcastingType for 110-degree CS
/// digital television (plan 165).
const int csBroadcastingType = 4;

final csChannelsProvider =
    FutureProvider.family<List<Channel>, RegisteredNasne>((ref, reg) async {
      final service = ref.watch(deviceServicesProvider(reg)).deviceInfo;
      final cache = ref.watch(channelCacheProvider);
      try {
        final channels = await service.listChannels(csBroadcastingType);
        await cache.save(reg.host, csBroadcastingType, channels);
        return channels;
      } on NasneError {
        final cached = await cache.load(reg.host, csBroadcastingType);
        if (cached != null) return cached;
        rethrow;
      }
    });

final csEpgGuideProvider = FutureProvider.family<EpgGuide, RegisteredNasne>((
  ref,
  reg,
) async {
  final channels = await ref.watch(csChannelsProvider(reg).future);
  // A unit without CS channels has no CS guide to fetch. Return
  // the empty guide directly so all-band consumers (programme
  // search, the mini guide) can watch this provider without
  // provoking a version-table request that can only fail or
  // return nothing.
  if (channels.isEmpty) {
    return const EpgGuide(broadcastingType: csBroadcastingType, services: []);
  }
  return ref
      .watch(deviceServicesProvider(reg))
      .metadata
      .getProgrammeGuide(csBroadcastingType, channels);
});

final csChannelLogosProvider =
    FutureProvider.family<Map<int, List<int>>, RegisteredNasne>((
      ref,
      reg,
    ) async {
      try {
        return await ref
            .watch(deviceServicesProvider(reg))
            .metadata
            .getChannelLogos(csBroadcastingType);
      } on NasneError {
        return const {};
      }
    });
