/// Channel identity pieces for list rows (adopted from
/// nullpon19's fork mod.16): the station logo on a tight
/// plate and the channel number as a fixed-width 3-digit
/// badge, so the recorded / reservation lists identify a
/// station at a glance instead of spelling it out in the
/// subtitle text.
///
/// The plate carries no padding of its own: the logo
/// bytes the unit serves already include their own
/// margins, and the fork's mod.15 fix removed the extra
/// white frame the switching overlay used to add around
/// them. Every logo in the app goes through
/// [ChannelLogoPlate] so that stays true everywhere.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/bs_epg_providers.dart';
import '../app/cs_epg_providers.dart';
import '../app/state.dart';
import '../core/core.dart';

/// A channel number as a 3-digit zero-padded label
/// (`031`, `101`, `296`), or null when there is no usable
/// number (absent, or outside 1..999 — a service id or a
/// physical channel must never be dressed up as one).
String? formatChannelNumber3(int? channelNumber) {
  if (channelNumber == null || channelNumber < 1 || channelNumber > 999) {
    return null;
  }
  return channelNumber.toString().padLeft(3, '0');
}

/// The 3-digit channel number badge: fixed width, tabular
/// figures, so numbers line up down a list.
class ChannelNumberBadge extends StatelessWidget {
  const ChannelNumberBadge({super.key, required this.channelNumber});

  final int? channelNumber;

  @override
  Widget build(BuildContext context) {
    final label = formatChannelNumber3(channelNumber);
    if (label == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.15,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// A station logo at a fixed size with no added padding
/// (see the library comment). The plate behind it is
/// white because the served logos are drawn for a light
/// ground; it hugs the image box exactly.
class ChannelLogoPlate extends StatelessWidget {
  const ChannelLogoPlate({
    super.key,
    required this.bytes,
    this.width = 44,
    this.height = 24,
  });

  final List<int> bytes;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Container(
        width: width,
        height: height,
        color: Colors.white,
        child: Image.memory(
          bytes is Uint8List ? bytes as Uint8List : Uint8List.fromList(bytes),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// The logo + number identity of one [ScheduleChannel],
/// resolved against the band's channel list and logo map.
/// Renders nothing when neither is known yet (the lists
/// keep their text fallbacks), and a logo failure never
/// sinks the row: the providers already degrade to empty.
class ChannelIdentity extends ConsumerWidget {
  const ChannelIdentity({
    super.key,
    required this.reg,
    required this.channel,
    this.logoWidth = 44,
    this.logoHeight = 24,
  });

  final RegisteredNasne reg;
  final ScheduleChannel? channel;
  final double logoWidth;
  final double logoHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channel = this.channel;
    if (channel == null) return const SizedBox.shrink();
    final (channels, logos) = switch (channel.broadcastingType) {
      bsBroadcastingType => (
        ref.watch(bsChannelsProvider(reg)).value,
        ref.watch(bsChannelLogosProvider(reg)).value,
      ),
      csBroadcastingType => (
        ref.watch(csChannelsProvider(reg)).value,
        ref.watch(csChannelLogosProvider(reg)).value,
      ),
      _ => (
        ref.watch(channelsProvider(reg)).value,
        ref.watch(channelLogosProvider(reg)).value,
      ),
    };
    int? channelNumber;
    if (channels != null) {
      for (final c in channels) {
        if (c.serviceId == channel.serviceId &&
            c.broadcastingType == channel.broadcastingType) {
          channelNumber = c.channelNumber;
          break;
        }
      }
    }
    final logo = logos?[channel.serviceId];
    if (logo == null && formatChannelNumber3(channelNumber) == null) {
      return const SizedBox.shrink();
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (logo != null)
          ChannelLogoPlate(bytes: logo, width: logoWidth, height: logoHeight),
        if (logo != null && formatChannelNumber3(channelNumber) != null)
          const SizedBox(width: 6),
        ChannelNumberBadge(channelNumber: channelNumber),
      ],
    );
  }
}
