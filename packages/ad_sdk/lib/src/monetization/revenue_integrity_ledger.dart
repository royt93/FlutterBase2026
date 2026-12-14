import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/ad_manager.dart';
import '../state/ad_event.dart';
import '../state/ad_placement.dart';
import '../state/ad_slot.dart' show AdSlotType;
import '../utils/safe_logger.dart';

/// T145 — "Cross-provider Revenue Integrity Ledger".
///
/// **Exact match when available, time-window HEURISTIC otherwise.** T185
/// added an optional `requestId` to both [AdShowEvent] and
/// [AdRevenueEvent] — a per-load correlation ID the adapter stamps once
/// and carries through to both events for that same ad instance (see
/// `AdSlot.requestId`'s doc comment for exactly how each adapter avoids
/// misattributing it). Whenever a revenue event carries a non-null
/// `requestId` that matches a pending show's, that pending show is
/// resolved EXACTLY — no guessing. `requestId` is null for banner/mrec/
/// native (no matching [AdShowEvent] exists for those to correlate
/// against) and for any adapter that hasn't been updated to set it, so
/// the ORIGINAL fallback below is unchanged and still runs for those:
/// for every successful show, expect a same-`(providerTag, type,
/// placement)` [AdRevenueEvent] within [matchWindow] (T150 — `type` added
/// to the key after a bug where two different ad formats shown at the
/// same placement could FIFO-match each other's revenue events). A show
/// with none is flagged as a **possible** revenue-integrity issue — most
/// often simply a revenue callback arriving later than [matchWindow] (a
/// slow network, a mediation SDK quirk), not proof of fraud or a lost
/// impression. Read [AdManager.incidentRecorder]'s own entries (or a
/// host's own listener on it) as a signal to investigate, not a verdict.
///
/// Completely on-device: only consumes events this SDK already emits from
/// AdMob/AppLovin — no third-party API calls, no backend.
///
/// Expiry is checked when an [AdEvent] arrives, by a [Timer] (at most once per
/// minute while pending), and when [sweepExpired] is called on app resume.
/// Deadlines use wall-clock time so time spent while the device sleeps counts;
/// clock corrections can shift an expiry, so entries remain a heuristic rather
/// than a verdict.
class RevenueIntegrityLedger {
  RevenueIntegrityLedger({
    this.matchWindow = const Duration(seconds: 60),
    @visibleForTesting DateTime Function() debugClock = DateTime.now,
  }) : _now = debugClock {
    AdManager().registerRevenueLedgerForResume(this);
    _sub = AdManager().events.listen(_onEvent);
  }

  /// How long a successful show waits for a matching [AdRevenueEvent]
  /// before being flagged. Configurable on purpose — too short trips on
  /// perfectly normal late revenue callbacks; too long delays detection of
  /// a real gap. No single default suits every mediation setup; tune
  /// against real on-device data for the specific app before relying on
  /// the default.
  final Duration matchWindow;

  final DateTime Function() _now;
  StreamSubscription<AdEvent>? _sub;
  Timer? _expiryTimer;

  final List<_PendingShow> _pending = [];
  final Map<(String, AdSlotType, String), DateTime> _earlyRevenue = {};
  static const _earlyRevenueTtl = Duration(hours: 1);

  /// Diagnostic: how many successful shows are currently waiting on a
  /// matching revenue event.
  int get pendingCount => _pending.length;

  void _onEvent(AdEvent event) {
    sweepExpired();
    if (event is AdShowEvent) {
      if (!event.success) return;
      if (event.requestId != null &&
          _earlyRevenue.remove((event.providerTag, event.type, event.requestId!)) != null) {
        _scheduleExpiry();
        return;
      }
      _pending.add(
        _PendingShow(
          providerTag: event.providerTag,
          type: event.type,
          placement: event.placement,
          requestId: event.requestId,
          at: _now(),
        ),
      );
      _scheduleExpiry();
      return;
    }
    if (event is AdRevenueEvent) {
      // T185 — an exact requestId match wins outright, regardless of
      // (providerTag, type, placement): it's a stronger signal than that
      // key ever was, and checking it first means a same-key show that
      // ISN'T actually this revenue event's match (e.g. an older still-
      // pending one from before this exact-ID pair) can never be picked
      // over the pending show that's genuinely this one.
      final requestId = event.requestId;
      final exactIndex = requestId == null
          ? -1
          : _pending.indexWhere((p) => p.requestId == requestId);
      if (exactIndex != -1) {
        _pending.removeAt(exactIndex);
        _scheduleExpiry();
        return;
      }
      // Fallback — FIFO: no EXACT requestId match was found, so the
      // OLDEST still-pending show for this (providerTag, type, placement)
      // is the best-effort match — matches the order revenue callbacks
      // almost always arrive in for a given key, and avoids an
      // arbitrary/unstable match choice.
      //
      // T150 — `type` was missing from this key until here: an app showing
      // two different ad formats at the same placement (e.g. both left at
      // AdPlacement.unspecified) with the same provider could have a
      // revenue event for one format FIFO-match a pending show of the
      // OTHER format, silently "paying off" the wrong show and hiding a
      // genuine gap on whichever format actually lost its callback.
      //
      // Audit finding (self-review, no codex available this session) —
      // this fallback pool used to include EVERY pending entry for the
      // key, even ones that themselves carry their own (different,
      // non-matching) requestId. Two fullscreen shows of the same
      // type/placement pending at once (show A dismissed → reload → show
      // B, before A's slow revenue callback arrives) let a late/orphaned
      // revenue event for A FIFO-match B's entry instead, even though B
      // has its own distinct requestId — silently "resolving" the wrong
      // show and masking a genuine gap. Restricting the fallback to
      // requestId-less entries is what "resolved EXACTLY — no guessing"
      // (this class's own doc comment) actually requires: an entry with
      // its own known ID may only ever be resolved by that exact ID.
      final index = _pending.indexWhere(
        (p) =>
            p.requestId == null &&
            p.providerTag == event.providerTag &&
            p.type == event.type &&
            p.placement == event.placement,
      );
      if (index != -1) {
        _pending.removeAt(index);
        _scheduleExpiry();
      } else {
        if (requestId != null &&
            const {AdSlotType.appOpen, AdSlotType.interstitial,
              AdSlotType.rewarded, AdSlotType.rewardedInterstitial}.contains(event.type)) {
          final key = (event.providerTag, event.type, requestId);
          _earlyRevenue.remove(key);
          _earlyRevenue[key] = _now();
          if (_earlyRevenue.length > 100) {
            _earlyRevenue.remove(_earlyRevenue.keys.first);
          }
          _scheduleExpiry();
        }
        // T150 (codex re-review) — with `type` now part of the key, a
        // revenue event that matches no pending show at all (as opposed
        // to one that matched the wrong entry, the bug this fixed) went
        // completely unlogged. Debug level, not a warning: a revenue
        // event for a show this ledger's window already expired (see
        // _sweepExpired) or one this particular instance never saw is
        // routine, not alarming on its own.
        SafeLogger.d(
          'RevenueIntegrityLedger',
          () =>
              'revenue event matched no pending show: '
              '${event.providerTag}/${event.type.name}/'
              '${event.placement.id}',
        );
      }
    }
  }

  @internal
  void sweepExpired() {
    final now = _now();
    _earlyRevenue.removeWhere((_, at) => now.difference(at) > _earlyRevenueTtl);
    _pending.removeWhere((p) {
      if (now.difference(p.at) <= matchWindow) return false;
      AdManager().incidentRecorder.record(
        'revenue_integrity_missing:${p.providerTag}:${p.type.name}:'
        '${p.placement.id}',
        AdManager().stateSnapshot.value,
        now: now,
      );
      return true;
    });
    _scheduleExpiry();
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    if ((_pending.isEmpty && _earlyRevenue.isEmpty) || _sub == null) return;

    final now = _now();
    final earliestExpiry = [
      ..._pending.map((p) => p.at.add(matchWindow)),
      ..._earlyRevenue.values.map((at) => at.add(_earlyRevenueTtl)),
    ].reduce((a, b) => a.isBefore(b) ? a : b)
        .add(const Duration(microseconds: 1));
    final untilDeadline = earliestExpiry.difference(now);
    const maxClockCheckInterval = Duration(minutes: 1);
    final delay = _pending.isNotEmpty && matchWindow.isNegative
        ? Duration.zero
        : untilDeadline.isNegative || untilDeadline > maxClockCheckInterval
        ? maxClockCheckInterval
        : untilDeadline;
    _expiryTimer = Timer(delay, () {
      _expiryTimer = null;
      sweepExpired();
    });
  }

  /// Stops listening for new events. Already-pending entries are dropped
  /// without being flagged — a host disposing this mid-session (e.g.
  /// `AdManager().destroy()`) isn't reporting a real integrity gap, just
  /// tearing down.
  void dispose() {
    AdManager().unregisterRevenueLedgerForResume(this);
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _sub?.cancel();
    _sub = null;
    _pending.clear();
    _earlyRevenue.clear();
  }
}

class _PendingShow {
  const _PendingShow({
    required this.providerTag,
    required this.type,
    required this.placement,
    required this.at,
    this.requestId,
  });

  final String providerTag;
  final AdSlotType type;
  final AdPlacement placement;
  final DateTime at;

  /// T185 — null unless the adapter that emitted the originating
  /// `AdShowEvent` stamped one.
  final String? requestId;
}
