import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core/ad_manager.dart';
import '../state/ad_event.dart';
import '../state/ad_slot.dart';
import '../utils/ad_preferences.dart';
import '../utils/safe_logger.dart';

/// T123 — opt-in on-device smart prefetch (v1).
///
/// Host apps call [notifySignal] at points in their own user journey that
/// typically precede showing a fullscreen ad (e.g. `"levelStarted"`,
/// `"screenEntered"`) along with the [AdSlotType] expected next. The first
/// time a signal fires for a given (signal, type) pair nothing is known
/// yet, so it preloads immediately — better ready than not. Every matching
/// `AdShowEvent` afterwards records how long ago the last matching signal
/// fired and folds that into a rolling average. Once that average exceeds
/// [maxHoldDuration], later firings of the same signal stop preloading —
/// this signal precedes the show by too long to be worth holding an ad for.
///
/// Never bypasses any safety/consent/VIP gate: [notifySignal] only ever
/// calls the SAME public `AdManager().loadX()` a host could call directly,
/// so every existing gate inside those still applies unchanged. Scoped to
/// the 4 fullscreen formats — banner/MREC/native are per-widget-instance,
/// not a single global slot, so "prefetch on signal" doesn't map onto them
/// the same way.
///
/// Completely opt-in via `AdManager().enableJourneyPrefetcher(...)` —
/// nothing is tracked and nothing is preloaded unless the host app calls
/// [notifySignal] itself, or opts into [autoRouteSignalType] (T139) and
/// registers [routeObserver] in its `navigatorObservers` so a named route
/// push calls [notifySignal] automatically instead.
class JourneyPrefetcher {
  JourneyPrefetcher({
    this.maxHoldDuration = const Duration(minutes: 5),
    this.maxPendingSignalAge = const Duration(minutes: 5),
    this.autoRouteSignalType,
    bool persist = true,
    @visibleForTesting DateTime Function() debugClock = DateTime.now,
  })  : _now = debugClock,
        _persist = persist {
    _ready = _init();
  }

  /// T183 — persists the rolling [_timeToShow] averages to [AdPreferences]
  /// (`ad_sdk_journey_prefetcher_state_v1`) so a cold start doesn't re-learn
  /// timing from zero every process launch. `true` by default; a host that
  /// doesn't want this local behavioral-timing data written to disk at all
  /// (see this class's own doc comment on what it tracks) can pass `false`.
  /// Note this only ever stores durations between an app-defined signal
  /// string and an ad type — never the signal's own content or any
  /// personally-identifying data.
  final bool _persist;

  bool _disposed = false;

  /// Completes once any persisted state from a prior session has finished
  /// hydrating [_timeToShow] AND this instance has started listening for
  /// new events (or immediately, with `persist: false`) — mirrors
  /// `WaterfallTuner.ready`'s exact contract and reasoning. [notifySignal]/
  /// [averageTimeToShow] never wait for this themselves (same as every
  /// other on-device signal in this SDK — nothing here blocks a host on
  /// disk I/O); await it explicitly if a caller needs last session's data
  /// guaranteed loaded first.
  Future<void> get ready => _ready;
  late final Future<void> _ready;

  // T136-style race (see WaterfallTuner._init's matching comment): the
  // event subscription is only attached AFTER hydration finishes, not from
  // the constructor directly — a real show event arriving during the
  // `await AdPreferences.getInstance()` gap inside `_loadPersisted` would
  // otherwise add a live sample first, only for hydrate's `target[key] =
  // ...` to clobber it with the stale on-disk snapshot right after.
  Future<void> _init() async {
    if (_persist) await _loadPersisted();
    // dispose() already ran while this was still hydrating (a host
    // disposing immediately after construction, before ever awaiting
    // `ready`) — don't attach a subscription on an already-disposed
    // instance.
    if (_disposed) return;
    _sub = AdManager().events.listen(_onEvent);
  }

  Future<void> _loadPersisted() async {
    final prefs = await AdPreferences.getInstance();
    final raw = prefs.getJourneyPrefetcherStateRaw();
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is! List) continue;
        final samples = value
            .whereType<int>()
            .map((ms) => Duration(milliseconds: ms))
            .toList();
        // Same rolling-window bound _onEvent enforces going forward — a
        // persisted blob from a session configured with a larger window
        // (or corrupted/oversized some other way) must not make this
        // instance's history start out longer than it's configured to keep.
        _timeToShow[entry.key] = samples.length > _rollingWindowSize
            ? samples.sublist(samples.length - _rollingWindowSize)
            : samples;
      }
    } catch (e) {
      // Malformed/corrupt persisted state (or a format from a future SDK
      // version) — fail safe, start with empty history rather than
      // throwing or half-applying it. Same convention as
      // WaterfallTuner._loadPersisted / applyRemoteSafetyOverrides.
      SafeLogger.w(_tag, '⚠️ persisted state unreadable, starting empty: $e');
    }
  }

  Future<void> _writeChain = Future.value();

  void _savePersisted() {
    if (!_persist) return;
    _writeChain = _writeChain.then((_) => _savePersistedAsync());
  }

  Future<void> _savePersistedAsync() async {
    final prefs = await AdPreferences.getInstance();
    final encoded = jsonEncode({
      for (final e in _timeToShow.entries)
        e.key: [for (final d in e.value) d.inMilliseconds],
    });
    await prefs.setJourneyPrefetcherStateRaw(encoded);
  }

  static const String _tag = 'JourneyPrefetcher';

  /// T139 — opt-in auto-mode: when set, [routeObserver] becomes a real
  /// `NavigatorObserver` that calls [notifySignal] automatically for every
  /// newly-pushed route, using [Route.settings.name] as the `signal`
  /// string and this field as the `type`. `null` (the default) — the
  /// pre-T139 behavior: nothing is called automatically, [notifySignal]
  /// stays the only entry point.
  ///
  /// One format only, on purpose — a route push alone doesn't say which ad
  /// format it precedes, and mapping individual route names to individual
  /// formats is a bigger feature than this ticket's scope. A host whose
  /// journey involves more than one fullscreen format should keep calling
  /// [notifySignal] manually for the others (or construct a second
  /// `JourneyPrefetcher` — auto-mode and manual calls are not mutually
  /// exclusive, see [notifySignal]'s own doc comment).
  ///
  /// Only worth enabling if this app's route names are actually meaningful
  /// as journey signals (e.g. named routes like `'level_complete'`) — many
  /// apps don't name routes at all, or name them after the screen widget
  /// class rather than the user's in-app behavior. If that's not the case
  /// here, prefer calling [notifySignal] by hand at the actual journey
  /// points instead; auto-mode is a convenience/approximation, not a
  /// replacement for a hand-tuned signal.
  final AdSlotType? autoRouteSignalType;

  NavigatorObserver? _routeObserver;

  /// `null` unless [autoRouteSignalType] was set at construction. Add this
  /// to your app's `navigatorObservers` (alongside `adRouteObserver`/
  /// `AdScreenRouteLogger()` — see the package README's integration
  /// contract) to have [notifySignal] fire automatically whenever a NAMED
  /// route becomes the active one — on push, on pop (the revealed
  /// PREVIOUS route counts, not the one being removed — T198), and on
  /// replace (the new route). An unnamed route (`settings.name == null`)
  /// is silently skipped — there is no signal value to key it by.
  NavigatorObserver? get routeObserver {
    final type = autoRouteSignalType;
    if (type == null) return null;
    return _routeObserver ??= _JourneyPrefetcherRouteObserver(this, type);
  }

  /// If the rolling average time-to-show for a (signal, type) pair would
  /// leave a preloaded ad sitting unused longer than this, [notifySignal]
  /// stops preloading eagerly for it — avoids holding a stale-feeling ad
  /// (and burning cap/impression budget) for a show that isn't imminent.
  final Duration maxHoldDuration;

  /// T133 — a DIFFERENT threshold from [maxHoldDuration], despite the
  /// similar-sounding names: this one guards a single pending signal
  /// against being matched to a show that comes long after it (the app
  /// was backgrounded for a long stretch, say) and having that huge gap
  /// recorded as a normal time-to-show sample — which would wrongly drag
  /// the rolling average up. [maxHoldDuration] instead reacts to that
  /// average AFTER it's already been computed from real, non-stale
  /// samples. Kept as a separate parameter (not reusing [maxHoldDuration])
  /// because a caller can legitimately configure a very short
  /// [maxHoldDuration] to test/tune preload-stop behavior without that
  /// also shrinking how old a pending signal is allowed to be before it's
  /// discarded outright — the two failure modes this class guards against
  /// are independent.
  final Duration maxPendingSignalAge;

  final DateTime Function() _now;

  final Map<String, DateTime> _lastSignalAt = {};

  /// Monotonically increasing per-key call order, used to break a genuine
  /// `DateTime` tie in [_onEvent] — [_now]'s resolution can return the same
  /// instant for two back-to-back [notifySignal] calls, and a tie must
  /// still resolve to whichever one actually fired last, not to whichever
  /// happens to iterate first in [_lastSignalAt].
  int _sequence = 0;
  final Map<String, int> _lastSignalSeq = {};
  final Map<String, List<Duration>> _timeToShow = {};
  static const int _rollingWindowSize = 10;
  static const int _maxSignalKeys = 100;

  StreamSubscription<AdEvent>? _sub;

  @visibleForTesting
  int get debugPendingSignalCount => _lastSignalAt.length;

  String _key(String signal, AdSlotType type) => '$signal|${type.name}';

  /// A single show can only have been preceded by ONE signal — matching
  /// every pending signal for [type] (as opposed to just the most recent
  /// one) would credit this one show as a sample for every one of them,
  /// conflating timing data between journey signals that have nothing to do
  /// with each other (e.g. `"levelStarted"` and `"screenEntered"` both
  /// pending for the same ad type at once). Only the most-recently-fired
  /// pending signal for this type is resolved; an older, still-pending
  /// signal for a different key is left alone rather than guessed at.
  void _onEvent(AdEvent event) {
    if (event is! AdShowEvent || !event.success) return;
    String? latestKey;
    DateTime? latestAt;
    int? latestSeq;
    for (final entry in _lastSignalAt.entries) {
      // T162 — `entry.key.split('|')` used to assume exactly 2 parts
      // (`[signal, type]`); a host's own `signal` string (or route name,
      // under auto-mode) containing a literal '|' produced a key with
      // MORE than 2 parts (e.g. `notifySignal('/store|deal', ...)` keyed
      // as `'/store|deal|interstitial'`), which then never matched here
      // (`parts.length != 2`) — silently disabling prefetch for that
      // signal forever, with no error. [_key] always appends the type
      // name LAST, so splitting at the LAST '|' instead correctly
      // recovers it regardless of how many '|' the signal itself
      // contains; everything before that is the signal, '|'s included.
      final sepIndex = entry.key.lastIndexOf('|');
      if (sepIndex == -1) continue;
      if (entry.key.substring(sepIndex + 1) != event.type.name) continue;
      // Compare by call-order sequence, not by DateTime — DateTime.now()'s
      // resolution can tie two back-to-back notifySignal() calls, and a tie
      // must still resolve to whichever one actually fired last.
      final seq = _lastSignalSeq[entry.key] ?? -1;
      if (latestSeq == null || seq > latestSeq) {
        latestAt = entry.value;
        latestSeq = seq;
        latestKey = entry.key;
      }
    }
    if (latestKey == null || latestAt == null) return;
    final elapsed = _now().difference(latestAt);
    _lastSignalAt.remove(latestKey);
    _lastSignalSeq.remove(latestKey);
    // T133 — a pending signal has no TTL otherwise: the app can be
    // backgrounded for a long stretch between notifySignal() and the next
    // matching show (which may be completely unrelated to the original
    // journey step), and that huge gap would get folded in as a normal
    // time-to-show sample, wrongly dragging the rolling average up (and
    // potentially disabling eager preload for a signal that's actually
    // fine). See maxPendingSignalAge's own doc comment for why this is a
    // separate threshold from maxHoldDuration, not a reuse of it.
    if (elapsed > maxPendingSignalAge) return;
    final samples = _timeToShow.putIfAbsent(latestKey, () => []);
    samples.add(elapsed);
    if (samples.length > _rollingWindowSize) samples.removeAt(0);
    // Dynamic signals (/item/<id>) must not grow this map forever: keep the
    // most recently added keys only (Map iterates in insertion order).
    while (_timeToShow.length > _maxSignalKeys) {
      _timeToShow.remove(_timeToShow.keys.first);
    }
    _savePersisted();
  }

  /// Rolling average time between [signal] firing and [type] actually being
  /// shown, or `null` if there's no sample yet.
  Duration? averageTimeToShow(String signal, AdSlotType type) {
    final samples = _timeToShow[_key(signal, type)];
    if (samples == null || samples.isEmpty) return null;
    final totalMs = samples.fold<int>(0, (sum, d) => sum + d.inMilliseconds);
    return Duration(milliseconds: totalMs ~/ samples.length);
  }

  /// Call at a point in the host's user journey that typically precedes
  /// showing [type] (e.g. "level started"). Preloads immediately unless the
  /// rolling average time-to-show for this exact (signal, type) pair is
  /// already known to exceed [maxHoldDuration].
  void notifySignal(String signal, AdSlotType type) {
    if (_disposed) return;
    final key = _key(signal, type);
    // Re-insert so a repeated key becomes newest, then cap: dynamic signals
    // that never reach a show would otherwise accumulate forever.
    _lastSignalAt.remove(key);
    _lastSignalAt[key] = _now();
    _lastSignalSeq.remove(key);
    _lastSignalSeq[key] = _sequence++;
    while (_lastSignalAt.length > _maxSignalKeys) {
      final oldest = _lastSignalAt.keys.first;
      _lastSignalAt.remove(oldest);
      _lastSignalSeq.remove(oldest);
    }

    final avg = averageTimeToShow(signal, type);
    if (avg != null && avg > maxHoldDuration) return;
    if (type != AdSlotType.appOpen &&
        type != AdSlotType.banner &&
        type != AdSlotType.mrec &&
        type != AdSlotType.native &&
        AdManager().deferAutoPreload()) {
      return;
    }

    switch (type) {
      case AdSlotType.appOpen:
        AdManager().loadAppOpenAd();
      case AdSlotType.interstitial:
        AdManager().loadInterstitial();
      case AdSlotType.rewarded:
        AdManager().loadRewardedAd();
      case AdSlotType.rewardedInterstitial:
        AdManager().loadRewardedInterstitialAd();
      case AdSlotType.banner:
      case AdSlotType.mrec:
      case AdSlotType.native:
        // Per-widget-instance formats — no single global slot to prefetch.
        break;
    }
  }

  /// T183 — async so a pending persisted write isn't silently dropped on
  /// teardown; bounded rather than unbounded so a wedged SharedPreferences
  /// write can't hang whoever is disposing this forever — same "wait a
  /// bit, then proceed anyway" convention as `WaterfallTuner.dispose` and
  /// this SDK's other teardown paths.
  Future<void> dispose({Duration timeout = const Duration(seconds: 2)}) async {
    _disposed = true;
    _sub?.cancel();
    _sub = null;
    if (!_persist) return;
    await _writeChain.timeout(timeout, onTimeout: () {});
  }
}

/// T139 — [JourneyPrefetcher.routeObserver]'s actual implementation. Same
/// registration shape as [AdScreenRouteLogger] (added directly to
/// `navigatorObservers`, no `RouteAware.subscribe` needed).
///
/// T198 — was `didPush`-only: a user journey that returns to a previous
/// screen via the back button/gesture (`didPop`), or one where a route is
/// swapped in place (`didReplace` — e.g. a deep link resolving to its real
/// destination, or an onboarding step replacing itself), never fired
/// [JourneyPrefetcher.notifySignal] at all — silently missing exactly the
/// kind of "user just arrived somewhere that precedes an ad" moment this
/// auto-mode exists to catch, and potentially leaving a stale preload
/// held from whatever the PUSH-only path last saw. All three callbacks
/// funnel through the same [_notify] helper and the same
/// [JourneyPrefetcher.notifySignal] entry point a host's own manual call
/// would use — no new API, no behavior change for a host that only ever
/// sees `didPush` fire in their app.
class _JourneyPrefetcherRouteObserver extends NavigatorObserver {
  _JourneyPrefetcherRouteObserver(this._prefetcher, this._type);

  final JourneyPrefetcher _prefetcher;
  final AdSlotType _type;

  void _notify(Route<dynamic>? route) {
    final name = route?.settings.name;
    if (name == null) return;
    _prefetcher.notifySignal(name, _type);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify(route);

  /// A pop REVEALS [previousRoute] — that's the screen the user is now
  /// looking at again, so it's the one that should count as the journey
  /// signal, not [route] (the one being removed).
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify(previousRoute);

  /// [newRoute] becomes the active route in [oldRoute]'s place.
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _notify(newRoute);
}
