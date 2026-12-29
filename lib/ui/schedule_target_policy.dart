/// Which device a new reservation is created on (plan 191).
///
/// Until now the create form always targeted the device the
/// user had selected in the app shell — the form carried no
/// destination of its own. With several devices registered the
/// form now offers the target explicitly. The policy here is
/// the pure part: when the selector is offered at all, and how
/// a chosen host resolves back to a registration.
///
/// Scope decisions (plan 191, extended by plan 194):
///  * Manual create may target any registered device. Every check that
///    follows (the target's channel table, its 100-reservation
///    cap, its conflict list) runs against the target, because
///    the form reads all of them through the target device.
///  * A create prefilled from the programme guide may also
///    switch (plan 194, viewer request on +66): the prefill's
///    channel and event id are broadcast-side SI identifiers
///    (network / TS / service / event), not device state, so
///    they carry to another unit exactly when that unit's
///    channel table carries the same service — the form
///    re-resolves the prefill channel against the target's
///    table (see [sameBroadcastService]) and the event id is
///    kept only while the resolved channel is that same
///    service. When the target does not carry it, the viewer
///    picks one of the target's channels and the reservation
///    becomes a time-based one on the target.
///  * Edit / time-change never switch: the reservation already
///    exists on its device.
///  * With a single registered device there is nothing to
///    choose, so the form shows no extra UI, as before.
library;

import '../core/core.dart';

/// Whether the create form offers the target-device selector.
/// [hasPrefill] no longer excludes the selector (plan 194);
/// it stays in the signature so call sites keep naming which
/// form they are.
bool canSelectReservationTarget({
  required int registrationCount,
  required bool isCreate,
  required bool hasPrefill,
}) => isCreate && registrationCount >= 2;

/// True when [a] and [b] name the same broadcast service: the
/// full SI identity (band, network, TS, service) the channel
/// selection keys on. A programme-guide prefill carries to a
/// different device only across this equality; a service that
/// merely shares a serviceId on another TS is a different
/// service (plan 194, following the BS regression rule).
bool sameBroadcastService(Channel a, Channel b) =>
    a.broadcastingType == b.broadcastingType &&
    a.networkId == b.networkId &&
    a.transportStreamId == b.transportStreamId &&
    a.serviceId == b.serviceId;

/// The registration a [host] selection names, or [fallback]
/// when the host is null or no longer registered (a device
/// removed while the form was open must not strand the form).
RegisteredNasne resolveReservationTarget(
  List<RegisteredNasne> registrations,
  String? host,
  RegisteredNasne fallback,
) {
  for (final reg in registrations) {
    if (reg.host == host) return reg;
  }
  for (final reg in registrations) {
    if (reg.host == fallback.host) return fallback;
  }
  return registrations.isEmpty ? fallback : registrations.first;
}

/// True when [a] and [b] are different devices (by host, the
/// registration identity the selection is keyed on).
bool reservationTargetChanged(RegisteredNasne a, RegisteredNasne b) =>
    a.host != b.host;
