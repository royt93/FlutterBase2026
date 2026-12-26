// Behavioural tests for AdMobAdapter via the injectable GmaBridge. A
// FakeGmaBridge hands back fake fullscreen ads that capture the show callbacks,
// so the reward earned-vs-dismissed logic, the dismiss(true)/fail(false)
// resolution and the load-failure path are all exercised without the native
// google_mobile_ads plugin — giving AdMob the same behavioural coverage as
// AppLovin (a partner may run either provider).

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:applovin_admob_sdk/src/adapters/gma_bridge.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart'
    show AgeRestrictedTreatment;
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

class FakeGmaFullscreenAd implements GmaFullscreenAd {
  /// Audit round 76 — production wrappers compare by the native ad they wrap
  /// (a new wrapper is built per callback). Two fakes sharing a non-null key
  /// model "the same native ad delivered twice"; null keeps identity equality.
  String? equalityKey;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (equalityKey != null &&
          other is FakeGmaFullscreenAd &&
          other.equalityKey == equalityKey);

  @override
  int get hashCode => equalityKey?.hashCode ?? identityHashCode(this);

  GmaShowCallbacks? shown;
  int showCount = 0;
  int disposeCount = 0;

  /// MJ25 + M5 (second independent review) — the fake had no way to make
  /// `show()` throw, so the four `show* THREW` catch branches were untestable
  /// and shipped unverified. The throw is reachable in production:
  /// `gma_bridge` awaits `setServerSideOptions()` before showing, and a
  /// platform call can fail.
  bool throwOnShow = false;

  /// T302 — the native ad reached the screen (`onShowed` fired) and the
  /// platform call then failed, the case `throwOnShow` cannot model.
  bool throwAfterShown = false;

  /// MJ24 — a `show()` that never completes. Before the fix the watchdog was
  /// armed AFTER `await ad.show(...)`, so this exact case — the hang the
  /// watchdog exists for — left it never armed at all.
  bool hangOnShow = false;

  /// The pending `show()` while [hangOnShow] holds it; lets a test fail it
  /// late with `completeError`, after the watchdog already resolved the cycle.
  Completer<void>? hungShow;

  /// While set, a show() carrying SSV options waits on it (the pending
  /// `setServerSideOptions` round-trip) before the `canShow` re-check.
  Completer<void>? pendingSsvOptions;

  // Captured SSV params from the most recent show() call.
  String? lastSsvCustomData;
  String? lastSsvUserId;

  @override
  Future<void> show(
    GmaShowCallbacks callbacks, {
    String? ssvCustomData,
    String? ssvUserId,
  }) async {
    if (throwOnShow) throw PlatformException(code: 'show-failed');
    if (throwAfterShown) {
      shown = callbacks;
      showCount++;
      callbacks.onShowed?.call();
      throw PlatformException(code: 'show-failed-after-shown');
    }
    // Mirrors the real bridge's rewarded path: await setServerSideOptions(),
    // then honour canShow before presenting. Null when a test does not need it.
    final ssvGate = pendingSsvOptions;
    if (ssvGate != null && (ssvUserId != null || ssvCustomData != null)) {
      await ssvGate.future;
      if (callbacks.canShow?.call() == false) {
        callbacks.onFailedToShow?.call('cancelled while SSV was pending');
        return;
      }
    }
    if (hangOnShow) {
      shown = callbacks;
      showCount++;
      // Never completes by itself, and never invokes a callback.
      await (hungShow = Completer<void>()).future;
      return;
    }
    shown = callbacks;
    showCount++;
    lastSsvCustomData = ssvCustomData;
    lastSsvUserId = ssvUserId;
  }

  /// T116 — captured (was previously discarded) so contract tests can fire
  /// a paid event without needing a real AdMob mediation waterfall.
  void Function(num, String, String)? paidCallback;

  @override
  void setPaidEventListener(void Function(num, String, String) cb) {
    paidCallback = cb;
  }

  @override
  List<String>? get mediationWaterfall => null;

  @override
  void dispose() => disposeCount++;
}

class FakeGmaBridge implements GmaBridge {
  bool failNextLoad = false;

  // Round-27 audit — when true, the next load's onFailed is captured instead
  // of invoked immediately, so a test can call adapter.dispose() first and
  // then fire the failure late, simulating a request that was still in
  // flight when dispose() ran.
  bool deferNextFailure = false;
  void Function(int, String)? pendingAppOpenOnFailed;
  void Function(int, String)? pendingInterOnFailed;
  void Function(int, String)? pendingRewardedOnFailed;
  void Function(int, String)? pendingRewardedInterstitialOnFailed;

  // Audit round 76 — hold the NEXT load's platform call open; a test completes
  // `heldLoads` (normally or with an error) when it wants that platform call to
  // return or throw. Models a request still in flight.
  bool holdNextLoadOpen = false;
  final List<Completer<void>> heldLoads = [];
  // Only awaited when a test asked to hold the load: an unconditional await
  // would delay every fake load by a microtask and change when the adapter's
  // post-dismiss reload arms its watchdog.
  Future<void> _holdLoad() {
    holdNextLoadOpen = false;
    final c = Completer<void>();
    heldLoads.add(c);
    return c.future; // completes with an error from the test
  }

  // Per-request token (T246): EVERY load's callbacks, in request order, per
  // format, so a test can answer request A and request B independently
  // (A = loads[0], B = loads[1]) instead of only the most recent one.
  final Map<String, List<({
    void Function(GmaFullscreenAd) onLoaded,
    void Function(int, String) onFailed,
  })>> loads = {
    'appOpen': [],
    'interstitial': [],
    'rewarded': [],
    'rewardedInterstitial': [],
  };

  // Audit round 76 — the callbacks of the MOST RECENT load per format, kept
  // after the load already answered, so a test can replay a late/duplicate
  // result into a slot that is `showing`. `loads` above keeps every request.
  void Function(GmaFullscreenAd)? lastAppOpenOnLoaded;
  void Function(int, String)? lastAppOpenOnFailed;
  void Function(GmaFullscreenAd)? lastInterOnLoaded;
  void Function(int, String)? lastInterOnFailed;
  void Function(GmaFullscreenAd)? lastRewardedOnLoaded;
  void Function(int, String)? lastRewardedOnFailed;
  void Function(GmaFullscreenAd)? lastRewardedInterstitialOnLoaded;
  void Function(int, String)? lastRewardedInterstitialOnFailed;

  // Captured from the most recent updateRequestConfiguration() call.
  List<String>? capturedTestDeviceIds;
  AgeRestrictedTreatment? capturedAgeRestrictedTreatment;

  // Round-31 audit — records call order so a test can assert
  // updateRequestConfiguration (COPPA/TFUA tags) reaches the native side
  // before initialize() lets mediation adapters spin up and fire their own
  // first request.
  final List<String> callLog = [];

  FakeGmaFullscreenAd? lastAppOpen;
  FakeGmaFullscreenAd? lastInter;
  FakeGmaFullscreenAd? lastRewarded;
  FakeGmaFullscreenAd? lastRewardedInterstitial;

  // Captured non-personalized (npa) flag from the most recent load per slot.
  bool? npaAppOpen;
  bool? npaInter;
  bool? npaRewarded;

  // Captured restricted-data-processing (CCPA RDP) flag from the most recent
  // load per slot.
  bool? rdpAppOpen;
  bool? rdpInter;
  bool? rdpRewarded;

  // RequestConfiguration replaces rather than merges, so the age treatment
  // must travel with every updateRequestConfiguration call.


  @override
  Future<void> initialize() async {
    callLog.add('initialize');
  }
  @override
  Future<void> updateRequestConfiguration(
    List<String> ids, {
    required AgeRestrictedTreatment ageRestrictedTreatment,
  }) async {
    callLog.add('updateRequestConfiguration');
    capturedTestDeviceIds = ids;
    capturedAgeRestrictedTreatment = ageRestrictedTreatment;
  }

  @override
  Future<void> loadAppOpen(String id,
      {required bool nonPersonalizedAds,
      bool restrictedDataProcessing = false,
      required void Function(GmaFullscreenAd) onLoaded,
      required void Function(int, String) onFailed}) async {
    npaAppOpen = nonPersonalizedAds;
    rdpAppOpen = restrictedDataProcessing;
    loads['appOpen']!.add((onLoaded: onLoaded, onFailed: onFailed));
    lastAppOpenOnLoaded = onLoaded;
    lastAppOpenOnFailed = onFailed;
    if (holdNextLoadOpen) {
      await _holdLoad();
      return; // held requests are answered explicitly through loads[]
    }
    if (failNextLoad) {
      if (deferNextFailure) {
        pendingAppOpenOnFailed = onFailed;
        return;
      }
      return onFailed(3, 'no fill');
    }
    final ad = FakeGmaFullscreenAd();
    lastAppOpen = ad;
    onLoaded(ad);
  }

  @override
  Future<void> loadInterstitial(String id,
      {required bool nonPersonalizedAds,
      bool restrictedDataProcessing = false,
      required void Function(GmaFullscreenAd) onLoaded,
      required void Function(int, String) onFailed}) async {
    npaInter = nonPersonalizedAds;
    rdpInter = restrictedDataProcessing;
    loads['interstitial']!.add((onLoaded: onLoaded, onFailed: onFailed));
    lastInterOnLoaded = onLoaded;
    lastInterOnFailed = onFailed;
    if (holdNextLoadOpen) {
      await _holdLoad();
      return; // held requests are answered explicitly through loads[]
    }
    if (failNextLoad) {
      if (deferNextFailure) {
        pendingInterOnFailed = onFailed;
        return;
      }
      return onFailed(3, 'no fill');
    }
    final ad = FakeGmaFullscreenAd();
    lastInter = ad;
    onLoaded(ad);
  }

  @override
  Future<void> loadRewarded(String id,
      {required bool nonPersonalizedAds,
      bool restrictedDataProcessing = false,
      required void Function(GmaFullscreenAd) onLoaded,
      required void Function(int, String) onFailed}) async {
    npaRewarded = nonPersonalizedAds;
    rdpRewarded = restrictedDataProcessing;
    loads['rewarded']!.add((onLoaded: onLoaded, onFailed: onFailed));
    lastRewardedOnLoaded = onLoaded;
    lastRewardedOnFailed = onFailed;
    if (holdNextLoadOpen) {
      await _holdLoad();
      return; // held requests are answered explicitly through loads[]
    }
    if (failNextLoad) {
      if (deferNextFailure) {
        pendingRewardedOnFailed = onFailed;
        return;
      }
      return onFailed(3, 'no fill');
    }
    final ad = FakeGmaFullscreenAd();
    lastRewarded = ad;
    onLoaded(ad);
  }

  @override
  Future<void> loadRewardedInterstitial(String id,
      {required bool nonPersonalizedAds,
      bool restrictedDataProcessing = false,
      required void Function(GmaFullscreenAd) onLoaded,
      required void Function(int, String) onFailed}) async {
    loads['rewardedInterstitial']!.add((onLoaded: onLoaded, onFailed: onFailed));
    lastRewardedInterstitialOnLoaded = onLoaded;
    lastRewardedInterstitialOnFailed = onFailed;
    if (holdNextLoadOpen) {
      await _holdLoad();
      return; // held requests are answered explicitly through loads[]
    }
    if (failNextLoad) {
      if (deferNextFailure) {
        pendingRewardedInterstitialOnFailed = onFailed;
        return;
      }
      return onFailed(3, 'no fill');
    }
    final ad = FakeGmaFullscreenAd();
    lastRewardedInterstitial = ad;
    onLoaded(ad);
  }
}

const _config = AdConfig(
  provider: AdProvider.admob,
  admob: AdMobConfig(
    bannerId: 'b',
    interstitialId: 'i',
    appOpenId: 'ao',
    rewardedId: 'r',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeGmaBridge bridge;
  var sharedCalls = 0;
  late AdMobAdapter adapter;

  setUp(() async {
    bridge = FakeGmaBridge();
    adapter = AdMobAdapter(bridge: bridge);
    expect(await adapter.initialize(_config), isTrue);
  });

  group('onFullscreenShown fires once per current show cycle', () {
    final shows = <AdSlotType, Future<void> Function()>{
      AdSlotType.appOpen: () => adapter.showAppOpen(onDismiss: (_) {}),
      AdSlotType.interstitial: () => adapter.showInterstitial(onDone: (_) {}),
      AdSlotType.rewarded: () => adapter.showRewarded(onDone: (_) {}),
      AdSlotType.rewardedInterstitial: () =>
          adapter.showRewardedInterstitial(onDone: (_) {}),
    };
    final loads = <AdSlotType, Future<void> Function()>{
      AdSlotType.appOpen: () => adapter.loadAppOpen(),
      AdSlotType.interstitial: () => adapter.loadInterstitial(),
      AdSlotType.rewarded: () => adapter.loadRewarded(),
      AdSlotType.rewardedInterstitial: () => adapter.loadRewardedInterstitial(),
    };
    final ads = <AdSlotType, FakeGmaFullscreenAd? Function()>{
      AdSlotType.appOpen: () => bridge.lastAppOpen,
      AdSlotType.interstitial: () => bridge.lastInter,
      AdSlotType.rewarded: () => bridge.lastRewarded,
      AdSlotType.rewardedInterstitial: () => bridge.lastRewardedInterstitial,
    };

    for (final type in shows.keys) {
      test('${type.name}: native shown calls the hook once, a late one never',
          () async {
        final shown = <AdSlotType>[];
        await loads[type]!();
        adapter.onFullscreenShown = shown.add;
        await shows[type]!();
        final cb = ads[type]!()!.shown!;

        cb.onShowed!();
        cb.onShowed!();
        expect(shown, [type], reason: 'one show, one report');

        cb.onDismissed!();
        cb.onShowed!();
        expect(shown, [type], reason: 'a late onShowed after dismiss is stale');
      });

      test('${type.name}: the hook is bound to the show it started with',
          () async {
        final shown = <AdSlotType>[];
        await loads[type]!();
        adapter.onFullscreenShown = shown.add;
        await shows[type]!();
        final cb = ads[type]!()!.shown!;
        adapter.onFullscreenShown = (_) => fail('a newer hook must not run');

        cb.onShowed!();
        expect(shown, [type]);
      });

      test('${type.name}: nothing is reported after dispose()', () async {
        final shown = <AdSlotType>[];
        await loads[type]!();
        adapter.onFullscreenShown = shown.add;
        await shows[type]!();
        final cb = ads[type]!()!.shown!;

        await adapter.dispose();
        cb.onShowed!();
        expect(shown, isEmpty);
        expect(adapter.onFullscreenShown, isNull);
      });
    }
  });

  // Audit round 76 — a load result that lands while the slot is `showing` (a
  // straggler from an earlier request, or a duplicate) used to call
  // markReady()/markFailed(): the slot left `showing`, the busy mutex read
  // "not busy" while the ad was on screen, and the on-screen ad's reference
  // was overwritten so its dismiss could no longer be honoured.
  group(
    'audit round 76: a late load result mid-show leaves `showing` alone',
    () {
      // format name -> (load, show, slot, last ad, replay load, replay failure,
      //                 current requestId)
      final formats = <String, Map<String, dynamic>>{};

      // Several tests here end with a show still running; disposing the adapter
      // cancels its hard-cap / show-confirm timers so none outlive the test.
      tearDown(() => adapter.dispose());

      setUp(() {
        formats
          ..clear()
          ..addAll({
            'appOpen': {
              'load': () => adapter.loadAppOpen(),
              'show': () => adapter.showAppOpen(onDismiss: (_) {}),
              'slot': () => adapter.appOpenSlot,
              'ad': () => bridge.lastAppOpen!,
              'late': (GmaFullscreenAd a) => bridge.lastAppOpenOnLoaded!(a),
              'fail': () => bridge.lastAppOpenOnFailed!(3, 'late'),
            },
            'interstitial': {
              'load': () => adapter.loadInterstitial(),
              'show': () => adapter.showInterstitial(onDone: (_) {}),
              'slot': () => adapter.interstitialSlot,
              'ad': () => bridge.lastInter!,
              'late': (GmaFullscreenAd a) => bridge.lastInterOnLoaded!(a),
              'fail': () => bridge.lastInterOnFailed!(3, 'late'),
            },
            'rewarded': {
              'load': () => adapter.loadRewarded(),
              'show': () => adapter.showRewarded(onDone: (_) {}),
              'slot': () => adapter.rewardedSlot,
              'ad': () => bridge.lastRewarded!,
              'late': (GmaFullscreenAd a) => bridge.lastRewardedOnLoaded!(a),
              'fail': () => bridge.lastRewardedOnFailed!(3, 'late'),
            },
            'rewardedInterstitial': {
              'load': () => adapter.loadRewardedInterstitial(),
              'show': () => adapter.showRewardedInterstitial(onDone: (_) {}),
              'slot': () => adapter.rewardedInterstitialSlot,
              'ad': () => bridge.lastRewardedInterstitial!,
              'late': (GmaFullscreenAd a) =>
                  bridge.lastRewardedInterstitialOnLoaded!(a),
              'fail': () => bridge.lastRewardedInterstitialOnFailed!(3, 'late'),
            },
          });
      });

      for (final name in [
        'appOpen',
        'interstitial',
        'rewarded',
        'rewardedInterstitial',
      ]) {
        test('$name: a late load SUCCESS keeps the slot showing, keeps its '
            'requestId, and disposes the straggler ad', () async {
          final f = formats[name]!;
          await f['load']();
          final slot = f['slot']() as AdSlot;
          final shownAd = f['ad']() as FakeGmaFullscreenAd;
          final requestIdBefore = slot.requestId;
          await f['show']();
          expect(slot.isShowing, isTrue, reason: 'precondition');

          final straggler = FakeGmaFullscreenAd();
          f['late'](straggler);

          expect(
            slot.isShowing,
            isTrue,
            reason: 'a result for an earlier request must not end the show',
          );
          expect(
            slot.requestId,
            requestIdBefore,
            reason: 'the on-screen ad keeps its own requestId',
          );
          expect(
            straggler.disposeCount,
            1,
            reason: 'the rejected ad would otherwise leak its native object',
          );
          expect(
            shownAd.disposeCount,
            0,
            reason: 'the ad currently on screen must not be disposed',
          );
        });

        test('$name: a late load FAILURE keeps the slot showing', () async {
          final f = formats[name]!;
          await f['load']();
          final slot = f['slot']() as AdSlot;
          await f['show']();
          expect(slot.isShowing, isTrue, reason: 'precondition');

          f['fail']();

          expect(
            slot.isShowing,
            isTrue,
            reason: 'a failed earlier request must not end a live show',
          );
        });
        // A duplicate delivery of the SAME ad must never dispose the ad that is
        // on screen: dispose() nulls its content callback, so the dismiss would
        // never arrive and the slot would sit in `showing` forever.
        // The production shape: a duplicate native callback yields a DIFFERENT
        // wrapper object around the same native ad. Pure identical() on the
        // wrappers would dispose the live ad here; both this and the bridge
        // equality test must hold for the guard to work on a device.
        test('$name: an EQUAL but not identical wrapper of the on-screen ad is '
            'not disposed', () async {
          final f = formats[name]!;
          await f['load']();
          final slot = f['slot']() as AdSlot;
          final shownAd = f['ad']() as FakeGmaFullscreenAd;
          shownAd.equalityKey = 'native-ad-1';
          await f['show']();
          expect(slot.isShowing, isTrue, reason: 'precondition');

          final duplicate = FakeGmaFullscreenAd()..equalityKey = 'native-ad-1';
          expect(identical(duplicate, shownAd), isFalse);
          f['late'](duplicate);

          expect(duplicate.disposeCount, 0,
              reason: 'it wraps the live native ad; disposing it would clear '
                  'the content callback and strand the slot');
          expect(shownAd.disposeCount, 0);
          expect(slot.isShowing, isTrue);
          shownAd.shown!.onDismissed!();
          expect(slot.isShowing, isFalse,
              reason: 'the real dismiss must still release the slot');
        });

        test('$name: the SAME ad delivered again mid-show is not disposed, '
            'and its dismiss still arrives', () async {
          final f = formats[name]!;
          await f['load']();
          final slot = f['slot']() as AdSlot;
          final shownAd = f['ad']() as FakeGmaFullscreenAd;
          await f['show']();
          expect(slot.isShowing, isTrue, reason: 'precondition');

          f['late'](shownAd);

          expect(shownAd.disposeCount, 0,
              reason: 'the live ad must not be disposed by its own duplicate');
          expect(slot.isShowing, isTrue);
          shownAd.shown!.onDismissed!();
          expect(slot.isShowing, isFalse,
              reason: 'the real dismiss must still release the slot');
        });
      }

      // Failure side-effects, not just the state: no AdLoadEvent (FillRateMonitor
      // and the failover advisor read those), no failure counted against the
      // slot's backoff, and the on-screen ad stays referenced.
      for (final name in [
        'appOpen',
        'interstitial',
        'rewarded',
        'rewardedInterstitial'
      ]) {
        test('$name: a late load FAILURE emits no load event and counts no '
            'failure', () async {
          final f = formats[name]!;
          await f['load']();
          final slot = f['slot']() as AdSlot;
          await f['show']();
          final events = <AdEvent>[];
          adapter.eventSink = events.add;
          final failuresBefore = slot.consecutiveFailures;

          f['fail']();

          expect(events.whereType<AdLoadEvent>(), isEmpty,
              reason: 'a discarded straggler must not look like a real failure');
          expect(slot.consecutiveFailures, failuresBefore);
          expect(slot.isShowing, isTrue);
        });
      }

      // The user-visible consequence, through the REAL AdManager: while an ad is
      // on screen the fullscreen mutex must stay held so a second fullscreen ad
      // cannot be stacked on top of it.
      test('through AdManager: a late fill keeps the fullscreen mutex held',
          () async {
        final manager = AdManager();
        manager.debugSetAdapter(adapter);
        addTearDown(() => manager.debugSetAdapter(null));
        await adapter.loadAppOpen();
        await adapter.showAppOpen(onDismiss: (_) {});
        expect(manager.debugFullscreenBusyReason, isNotNull,
            reason: 'precondition: an ad on screen holds the mutex');

        bridge.lastAppOpenOnLoaded!(FakeGmaFullscreenAd());

        expect(manager.debugFullscreenBusyReason, isNotNull,
            reason: 'before the fix the slot left `showing` and this read null, '
                'so a second fullscreen ad could stack');
        expect(manager.fullscreenBusy.value, isTrue);
      });

      // The SAME request's fill arrives before its platform Future completes;
      // the host shows it, then the platform call throws. This pins the catch
      // state guard, not cross-request ownership (covered by the T246 group).
      // The synchronous `catch` of each load method used
      // to run `_xAd = null; slot.markFailed()` unconditionally, nulling the
      // on-screen ad and dropping the live show into cooldown.
      for (final name in [
        'appOpen',
        'interstitial',
        'rewarded',
        'rewardedInterstitial'
      ]) {
        test('$name: the SAME request fills and is shown, then throws: the live show '
            'survives', () async {
          final f = formats[name]!;
          final slot = f['slot']() as AdSlot;
          bridge.holdNextLoadOpen = true;
          final inFlight = (f['load']() as Future<void>);
          await Future<void>.delayed(Duration.zero);
          expect(slot.isLoading, isTrue, reason: 'precondition: in flight');
          expect(bridge.heldLoads, hasLength(1));

          final lateA = FakeGmaFullscreenAd();
          f['late'](lateA);
          expect(slot.isReady, isTrue, reason: 'the request\'s own fill landed');
          await f['show']();
          expect(slot.isShowing, isTrue, reason: 'precondition: on screen');

          bridge.heldLoads.single
              .completeError(PlatformException(code: 'load-failed'));
          await inFlight;

          expect(slot.isShowing, isTrue,
              reason: 'a throw after the fill was shown must not end the show');
          expect(lateA.disposeCount, 0);
          lateA.shown!.onDismissed!();
          expect(slot.isShowing, isFalse,
              reason: 'the real dismiss must still release the slot');
        });
      }

      // Same-request variant, one step earlier: its fill landed (`ready`) but
      // the host has NOT shown it yet when its platform Future throws. The catch used
      // to null `_xAd` and mark the slot failed, throwing away a good loaded ad
      // and leaking its native object.
      for (final name in [
        'appOpen',
        'interstitial',
        'rewarded',
        'rewardedInterstitial'
      ]) {
        test('$name: the SAME request fills and is ready, then throws: the ad '
            'is kept and still shows', () async {
          final f = formats[name]!;
          final slot = f['slot']() as AdSlot;
          bridge.holdNextLoadOpen = true;
          final inFlight = (f['load']() as Future<void>);
          await Future<void>.delayed(Duration.zero);
          expect(slot.isLoading, isTrue, reason: 'precondition: in flight');

          final lateA = FakeGmaFullscreenAd();
          f['late'](lateA);
          expect(slot.isReady, isTrue, reason: 'precondition: loaded');

          bridge.heldLoads.single
              .completeError(PlatformException(code: 'load-failed'));
          await inFlight;

          expect(slot.isReady, isTrue,
              reason: 'a throw after the fill landed must not discard a '
                  'good, already loaded ad');
          expect(lateA.disposeCount, 0);
          await f['show']();
          expect(slot.isShowing, isTrue, reason: 'the ad must still be showable');
          lateA.shown!.onDismissed!();
        });
      }

      // Guard against over-correction: the widened catch guard must NOT swallow
      // the ordinary case. A load whose platform call throws while the slot is
      // merely `loading` (nothing loaded, nothing shown) still fails the slot.
      for (final name in [
        'appOpen',
        'interstitial',
        'rewarded',
        'rewardedInterstitial'
      ]) {
        test('$name: a load that throws while only loading still fails the '
            'slot into cooldown and counts one failure', () async {
          final f = formats[name]!;
          final slot = f['slot']() as AdSlot;
          bridge.holdNextLoadOpen = true;
          final inFlight = (f['load']() as Future<void>);
          await Future<void>.delayed(Duration.zero);
          expect(slot.isLoading, isTrue, reason: 'precondition');
          final before = slot.consecutiveFailures;

          bridge.heldLoads.single
              .completeError(PlatformException(code: 'load-failed'));
          await inFlight;

          expect(slot.isCooldown, isTrue,
              reason: 'an ordinary failed load must still reach markFailed');
          expect(slot.consecutiveFailures, before + 1);
          expect(slot.isReady, isFalse);
        });
      }

      // A `ready` slot has no load of its own pending (a new load goes through
      // beginLoad -> `loading`), so a failure reported while `ready` belongs to an
      // earlier, superseded request. It used to run `_xAd = null; markFailed()`,
      // discarding a good loaded ad (native object leaked), moving the slot to
      // cooldown and emitting a failed AdLoadEvent.
      for (final name in [
        'appOpen',
        'interstitial',
        'rewarded',
        'rewardedInterstitial'
      ]) {
        test('$name: a stale load FAILURE while a good ad is ready is ignored',
            () async {
          final f = formats[name]!;
          await f['load']();
          final slot = f['slot']() as AdSlot;
          final readyAd = f['ad']() as FakeGmaFullscreenAd;
          expect(slot.isReady, isTrue, reason: 'precondition');
          final events = <AdEvent>[];
          adapter.eventSink = events.add;
          final failuresBefore = slot.consecutiveFailures;

          f['fail']();

          expect(slot.isReady, isTrue,
              reason: 'a failure from a superseded request must not discard a '
                  'good, already loaded ad');
          expect(readyAd.disposeCount, 0);
          expect(slot.consecutiveFailures, failuresBefore);
          expect(events.whereType<AdLoadEvent>(), isEmpty,
              reason: 'a discarded straggler must not look like a real failure');
          await f['show']();
          expect(slot.isShowing, isTrue, reason: 'the ready ad must still show');
          readyAd.shown!.onDismissed!();
        });
      }

    test('appOpen: after the discarded load, the real dismiss still resolves '
          'the caller and the slot can load again', () async {
        await adapter.loadAppOpen();
        bool? dismissed;
        await adapter.showAppOpen(onDismiss: (d) => dismissed = d);
        final shown = bridge.lastAppOpen!;

        bridge.lastAppOpenOnLoaded!(FakeGmaFullscreenAd());
        shown.shown!.onShowed?.call();
        shown.shown!.onDismissed!();

        expect(
          dismissed,
          isTrue,
          reason: 'the on-screen ad dismiss must still reach the caller',
        );
        expect(adapter.appOpenSlot.isShowing, isFalse);
        await adapter.loadAppOpen();
        expect(
          adapter.appOpenSlot.isReady,
          isTrue,
          reason:
              'the slot must be able to load a fresh ad afterwards, '
              'not be stuck on a stale cached one',
        );
      });
    },
  );

  // T246 — per-request load token. A request that the load watchdog abandoned
  // (A) and a newer request (B) share one slot. A's late result must not touch
  // B: state guards (`showing`/`ready`) cannot tell them apart while B is
  // `loading`, which is the case reproduced by a probe and found by the audit.
  group('T246: a stale request cannot act on the current one', () {
    final formats = <String, Map<String, dynamic>>{};

    tearDown(() async {
      // Release every platform call a test left held open so no Future dangles,
      // then dispose the adapter (cancels its timers).
      for (final c in bridge.heldLoads) {
        if (!c.isCompleted) c.complete();
      }
      await adapter.dispose();
    });

    setUp(() {
      formats
        ..clear()
        ..addAll({
          'appOpen': {
            'load': () => adapter.loadAppOpen(),
            'slot': () => adapter.appOpenSlot,
          },
          'interstitial': {
            'load': () => adapter.loadInterstitial(),
            'slot': () => adapter.interstitialSlot,
          },
          'rewarded': {
            'load': () => adapter.loadRewarded(),
            'slot': () => adapter.rewardedSlot,
          },
          'rewardedInterstitial': {
            'load': () => adapter.loadRewardedInterstitial(),
            'slot': () => adapter.rewardedInterstitialSlot,
          },
        });
    });

    // Starts A (held open), lets the watchdog abandon it, then starts B (held
    // open) so B is the current `loading` request. Returns A's and B's callbacks.
    Future<
        ({
          void Function(GmaFullscreenAd) aLoaded,
          void Function(int, String) aFailed,
          void Function(GmaFullscreenAd) bLoaded,
          void Function(int, String) bFailed,
          Future<void> aFuture,
          Future<void> bFuture,
        })> abandonAThenStartB(String name) async {
      final f = formats[name]!;
      final slot = f['slot']() as AdSlot;
      bridge.holdNextLoadOpen = true;
      final aFuture = f['load']() as Future<void>;
      await Future<void>.delayed(Duration.zero);
      expect(slot.isLoading, isTrue, reason: 'precondition: A in flight');
      slot.armLoadWatchdog(name, const Duration(seconds: 30));
      slot.debugFireLoadWatchdogNow();
      expect(slot.isCooldown, isTrue, reason: 'precondition: A abandoned');
      slot.lastErrorAt = null; // let B start without waiting out the backoff

      bridge.holdNextLoadOpen = true;
      final bFuture = f['load']() as Future<void>;
      await Future<void>.delayed(Duration.zero);
      expect(slot.isLoading, isTrue, reason: 'precondition: B is current');
      final reqs = bridge.loads[name]!;
      expect(reqs, hasLength(2), reason: 'precondition: A and B reached the bridge');
      return (
        aLoaded: reqs[0].onLoaded,
        aFailed: reqs[0].onFailed,
        bLoaded: reqs[1].onLoaded,
        bFailed: reqs[1].onFailed,
        aFuture: aFuture,
        bFuture: bFuture,
      );
    }

    const formatNames = [
      'appOpen',
      'interstitial',
      'rewarded',
      'rewardedInterstitial',
    ];

    // The OTHER direction of the token: when the watchdog abandons A and NO
    // newer request starts, A's result is still the current request's result
    // and must be accepted (a good ad, and markReady() is correct). The token
    // is only superseded by a new beginLoad(), not by the timeout itself, so a
    // future "bump the token when the watchdog fires" change must turn this red.
    for (final name in formatNames) {
      test('$name: watchdog abandoned A, no B started: A\'s late fill is still '
          'accepted', () async {
        final f = formats[name]!;
        final slot = f['slot']() as AdSlot;
        bridge.holdNextLoadOpen = true;
        final aFuture = f['load']() as Future<void>;
        await Future<void>.delayed(Duration.zero);
        slot.armLoadWatchdog(name, const Duration(seconds: 30));
        slot.debugFireLoadWatchdogNow();
        expect(slot.isCooldown, isTrue, reason: 'precondition: A abandoned');
        expect(bridge.loads[name], hasLength(1),
            reason: 'precondition: no newer request reached the bridge');

        final lateFill = FakeGmaFullscreenAd();
        bridge.loads[name]!.single.onLoaded(lateFill);

        expect(slot.isReady, isTrue,
            reason: 'with no newer request, the late fill is a good ad');
        expect(lateFill.disposeCount, 0);
        bridge.heldLoads.first.complete();
        await aFuture;
      });
    }

    // App Open is the only format whose load takes a host callback. A's late
    // failure used to flow through B's slot and answer B's pending callback
    // `false` before B had a result; B's later success could not retract it.
    test('appOpen: A\'s late failure does not answer the host\'s callback for B',
        () async {
      bridge.holdNextLoadOpen = true;
      final aFuture = adapter.loadAppOpen(onAdLoaded: (_) {});
      await Future<void>.delayed(Duration.zero);
      final slot = adapter.appOpenSlot;
      slot.armLoadWatchdog('appOpen', const Duration(seconds: 30));
      slot.debugFireLoadWatchdogNow();
      slot.lastErrorAt = null;

      bool? bAnswer;
      bridge.holdNextLoadOpen = true;
      final bFuture = adapter.loadAppOpen(onAdLoaded: (ok) => bAnswer = ok);
      await Future<void>.delayed(Duration.zero);
      expect(slot.isLoading, isTrue, reason: 'precondition: B is current');
      final reqs = bridge.loads['appOpen']!;

      reqs[0].onFailed(3, 'stale failure from A');
      expect(bAnswer, isNull,
          reason: 'B has no result yet; A must not have answered for it');

      final ad = FakeGmaFullscreenAd();
      reqs[1].onLoaded(ad);
      expect(bAnswer, isTrue,
          reason: 'B\'s own success must still reach the host');
      bridge.heldLoads
        ..first.complete()
        ..last.complete();
      await aFuture;
      await bFuture;
    });

    // The success twin of the failure test above: A's late SUCCESS must not
    // answer the host's pending callback for B with `true` either.
    test('appOpen: A\'s late SUCCESS does not answer the host\'s callback for B',
        () async {
      bridge.holdNextLoadOpen = true;
      final aFuture = adapter.loadAppOpen(onAdLoaded: (_) {});
      await Future<void>.delayed(Duration.zero);
      final slot = adapter.appOpenSlot;
      slot.armLoadWatchdog('appOpen', const Duration(seconds: 30));
      slot.debugFireLoadWatchdogNow();
      slot.lastErrorAt = null;

      bool? bAnswer;
      bridge.holdNextLoadOpen = true;
      final bFuture = adapter.loadAppOpen(onAdLoaded: (ok) => bAnswer = ok);
      await Future<void>.delayed(Duration.zero);
      final reqs = bridge.loads['appOpen']!;

      final staleAd = FakeGmaFullscreenAd();
      reqs[0].onLoaded(staleAd);

      expect(bAnswer, isNull,
          reason: 'A\'s fill must not answer B\'s host callback with true');
      expect(slot.isLoading, isTrue);
      expect(staleAd.disposeCount, 1);
      reqs[1].onLoaded(FakeGmaFullscreenAd());
      expect(bAnswer, isTrue, reason: 'B\'s own fill answers it');
      bridge.heldLoads
        ..first.complete()
        ..last.complete();
      await aFuture;
      await bFuture;
    });

    // The token must NOT be bumped by a consent discard: that path deliberately
    // lets the in-flight request finish and be rejected by
    // `_discardIfConsentStale`. If a discard invalidated the request, the
    // result would be dropped early, skipping that path and leaving the slot
    // `loading` with the host's callback still pending.
    for (final name in formatNames) {
      test('$name: a consent withdrawal during loading still resolves the slot '
          'through the consent path, not as a stale request', () async {
        final f = formats[name]!;
        final slot = f['slot']() as AdSlot;
        bridge.holdNextLoadOpen = true;
        final inFlight = f['load']() as Future<void>;
        await Future<void>.delayed(Duration.zero);
        expect(slot.isLoading, isTrue, reason: 'precondition');
        final events = <AdEvent>[];
        adapter.eventSink = events.add;

        await adapter.discardCachedFullscreenAds(); // consent narrowed
        final fill = FakeGmaFullscreenAd();
        bridge.loads[name]!.single.onLoaded(fill);

        expect(slot.isLoading, isFalse,
            reason: 'the slot must not stay stuck in loading');
        expect(slot.isReady, isFalse,
            reason: 'an ad requested under the old consent must not be cached');
        expect(fill.disposeCount, 1);
        expect(events.whereType<AdLoadEvent>(), hasLength(1),
            reason: 'the consent path reports the discarded load');
        bridge.heldLoads.first.complete();
        await inFlight;
      });
    }

    for (final name in formatNames) {
      test('$name: A\'s late FAILURE does not fail the current request B',
          () async {
        final r = await abandonAThenStartB(name);
        final slot = (formats[name]!['slot'] as Function)() as AdSlot;
        final events = <AdEvent>[];
        adapter.eventSink = events.add;
        final failuresBefore = slot.consecutiveFailures;

        r.aFailed(3, 'stale failure from A');

        expect(slot.isLoading, isTrue,
            reason: 'a failure belonging to the abandoned request A ended B');
        expect(slot.consecutiveFailures, failuresBefore);
        expect(events.whereType<AdLoadEvent>(), isEmpty);
      });

      test('$name: A\'s late SUCCESS does not become the current ad and is '
          'disposed', () async {
        final r = await abandonAThenStartB(name);
        final slot = (formats[name]!['slot'] as Function)() as AdSlot;
        final staleAd = FakeGmaFullscreenAd();

        r.aLoaded(staleAd);

        expect(slot.isLoading, isTrue,
            reason: 'A\'s fill must not mark the slot ready for request B');
        expect(staleAd.disposeCount, 1,
            reason: 'a rejected fill must release its native object');
      });

      test('$name: B\'s own result is still applied after A was ignored',
          () async {
        final r = await abandonAThenStartB(name);
        final slot = (formats[name]!['slot'] as Function)() as AdSlot;
        r.aFailed(3, 'stale');
        final ownAd = FakeGmaFullscreenAd();

        r.bLoaded(ownAd);

        expect(slot.isReady, isTrue, reason: 'the current request still works');
        expect(ownAd.disposeCount, 0);
      });

      test('$name: A\'s late THROW does not fail the current request B',
          () async {
        final r = await abandonAThenStartB(name);
        final slot = (formats[name]!['slot'] as Function)() as AdSlot;
        final failuresBefore = slot.consecutiveFailures;

        // A's platform call finally throws.
        bridge.heldLoads.first
            .completeError(PlatformException(code: 'load-failed'));
        await r.aFuture;

        expect(slot.isLoading, isTrue,
            reason: 'a throw from the abandoned request A ended B');
        expect(slot.consecutiveFailures, failuresBefore);
      });
    }
  });

  group('QA test-device hashes (always merged into RequestConfiguration)',
      () {
    test('no custom testDeviceIds configured → the known QA hashes still '
        'go to AdMob', () {
      expect(bridge.capturedTestDeviceIds, isNotNull);
      for (final hash in kQaTestDeviceHashes) {
        expect(bridge.capturedTestDeviceIds, contains(hash));
      }
    });

    test('a host app\'s own custom testDeviceIds are merged with, not '
        'replaced by, the QA hashes', () async {
      final customBridge = FakeGmaBridge();
      final customAdapter = AdMobAdapter(bridge: customBridge);
      const customConfig = AdConfig(
        provider: AdProvider.admob,
        admob: AdMobConfig(
          bannerId: 'b',
          interstitialId: 'i',
          appOpenId: 'ao',
          rewardedId: 'r',
          testDeviceIds: ['host-apps-own-test-device'],
        ),
      );

      expect(await customAdapter.initialize(customConfig), isTrue);

      expect(customBridge.capturedTestDeviceIds,
          contains('host-apps-own-test-device'),
          reason: 'the merge must not drop what the host app configured');
      for (final hash in kQaTestDeviceHashes) {
        expect(customBridge.capturedTestDeviceIds, contains(hash),
            reason: 'the merge must not drop the always-on QA fleet either');
      }
    });
  });

  // m8 (round 5) + M5 (independent review) — the fake captured these tags so
  // this could be asserted; nothing read them until now. RequestConfiguration
  // REPLACES rather than merges, so passing only test-device ids wiped whatever
  // COPPA/TFUA state had just been set.
  group('m8: RequestConfiguration carries the age treatment', () {
    for (final isAgeRestrictedUser in [false, true]) {
      for (final underAge in [false, true]) {
        test(
            'COPPA=$isAgeRestrictedUser, under-age=$underAge maps to '
            '${isAgeRestrictedUser || underAge ? 'child' : 'unspecified'}',
            () async {
          final b = FakeGmaBridge();
          final a = AdMobAdapter(bridge: b);
          expect(
            await a.initialize(
              AdConfig(
                provider: AdProvider.admob,
                umpTagForUnderAgeOfConsent: underAge,
                admob: const AdMobConfig(
                    bannerId: 'b',
                    interstitialId: 'i',
                    appOpenId: 'ao',
                    rewardedId: 'r'),
              ),
              consent: AdConsent(isAgeRestrictedUser: isAgeRestrictedUser),
            ),
            isTrue,
          );
          expect(
            b.capturedAgeRestrictedTreatment,
            isAgeRestrictedUser || underAge
                ? AgeRestrictedTreatment.child
                : AgeRestrictedTreatment.unspecified,
          );
          addTearDown(() => a.dispose());
        });
      }
    }

    test('no declaration never claims a negative age status', () async {
      expect(bridge.capturedAgeRestrictedTreatment,
          AgeRestrictedTreatment.unspecified,
          reason: 'claiming a user is not restricted is a statement we have '
              'no basis for');
    });

    test(
        'updateRequestConfiguration (COPPA/TFUA tags) reaches the bridge '
        'BEFORE initialize() so mediation adapters spun up inside '
        'initialize() see the tags on their very first request', () async {
      final b = FakeGmaBridge();
      final a = AdMobAdapter(bridge: b);
      expect(
        await a.initialize(_config,
            consent: const AdConsent(isAgeRestrictedUser: true)),
        isTrue,
      );
      expect(b.callLog, ['updateRequestConfiguration', 'initialize']);
      addTearDown(() => a.dispose());
    });
  });

  group('Interstitial dismiss resolution', () {
    test('dismiss → onDone(true) and the ad is disposed', () async {
      await adapter.loadInterstitial();
      expect(adapter.interstitialSlot.isReady, isTrue);

      bool? shown;
      await adapter.showInterstitial(onDone: (s) => shown = s);
      bridge.lastInter!.shown!.onDismissed!();

      expect(shown, isTrue);
      expect(bridge.lastInter!.disposeCount, 1);
    });

    test('fail-to-show → onDone(false)', () async {
      await adapter.loadInterstitial();
      bool? shown;
      await adapter.showInterstitial(onDone: (s) => shown = s);
      bridge.lastInter!.shown!.onFailedToShow!('boom');
      expect(shown, isFalse);
    });
  });

  // T11 — single-use guard: a fullscreen ad can never be shown twice, and the
  // slot state machine (isReady + atomic beginShow + null-on-dismiss) blocks a
  // second show from ever touching a shown/disposed ad object.
  group('single-use / double-show guard', () {
    test('second showInterstitial while showing is rejected (shown once)',
        () async {
      await adapter.loadInterstitial();
      final ad = bridge.lastInter!;

      bool? first;
      await adapter.showInterstitial(onDone: (s) => first = s);
      expect(ad.showCount, 1);

      // Second call BEFORE dismiss — slot is `showing`, must be rejected and
      // must NOT invoke show() again or dispose the live ad.
      bool? second;
      await adapter.showInterstitial(onDone: (s) => second = s);
      expect(second, isFalse, reason: 'blocked by slot state');
      expect(ad.showCount, 1, reason: 'never shown twice');
      expect(ad.disposeCount, 0, reason: 'live ad not disposed mid-show');

      // Dismiss resolves the first call and disposes exactly once.
      ad.shown!.onDismissed!();
      expect(first, isTrue);
      expect(ad.disposeCount, 1);
    });

    test(
        'showInterstitial after dismiss is not-ready (no reuse of disposed ad)',
        () async {
      await adapter.loadInterstitial();
      final ad = bridge.lastInter!;
      await adapter.showInterstitial(onDone: (_) {});
      ad.shown!.onDismissed!(); // ad nulled + disposed, slot idle

      bool? again;
      await adapter.showInterstitial(onDone: (s) => again = s);
      expect(again, isFalse, reason: 'no ad loaded → not ready');
      expect(ad.showCount, 1, reason: 'disposed ad never shown again');
      expect(ad.disposeCount, 1, reason: 'no double dispose');
    });
  });

  // Round-37 audit BLOCKER — a reload call must never dispose an ad that is
  // currently on screen just because its cache looks stale. Doing so
  // null-outs the native listener before the real dismiss callback can
  // arrive, wedging the slot in `showing` for the rest of the session (no
  // other recovery timer exists once `markDisplayed` has confirmed the ad
  // reached the screen — see AdSlot.beginShow's doc comment).
  group('round-37 audit (BLOCKER): reload must not dispose a showing ad', () {
    test(
        'loadInterstitial while showing does not dispose the live ad even '
        'when its load timestamp looks stale', () async {
      await adapter.loadInterstitial();
      final ad = bridge.lastInter!;

      bool? shown;
      await adapter.showInterstitial(onDone: (s) => shown = s);
      expect(ad.showCount, 1);
      expect(adapter.interstitialSlot.isShowing, isTrue);

      // A long-running show (video ad, or a click-out to the app store and
      // back) can easily outlive the 1h freshness window while still on
      // screen.
      adapter.interstitialSlot.lastLoadedAt =
          DateTime.now().subtract(const Duration(hours: 2));

      // A background refill/preload call lands while the ad is still
      // showing.
      await adapter.loadInterstitial();

      expect(ad.disposeCount, 0,
          reason: 'a live, on-screen ad must never be disposed by a reload '
              'call');
      expect(adapter.interstitialSlot.isShowing, isTrue);

      // The real dismiss must still resolve normally afterwards.
      ad.shown!.onDismissed!();
      expect(shown, isTrue);
      expect(ad.disposeCount, 1);
    });

    test(
        'loadRewarded while showing does not dispose the live ad even when '
        'its load timestamp looks stale', () async {
      await adapter.loadRewarded();
      final ad = bridge.lastRewarded!;

      await adapter.showRewarded(onDone: (_) {});
      expect(adapter.rewardedSlot.isShowing, isTrue);

      adapter.rewardedSlot.lastLoadedAt =
          DateTime.now().subtract(const Duration(hours: 2));
      await adapter.loadRewarded();

      expect(ad.disposeCount, 0,
          reason: 'a live, on-screen ad must never be disposed by a reload '
              'call');
      expect(adapter.rewardedSlot.isShowing, isTrue);
    });

    test(
        'loadRewardedInterstitial while showing does not dispose the live '
        'ad even when its load timestamp looks stale', () async {
      await adapter.loadRewardedInterstitial();
      final ad = bridge.lastRewardedInterstitial!;

      await adapter.showRewardedInterstitial(onDone: (_) {});
      expect(adapter.rewardedInterstitialSlot.isShowing, isTrue);

      adapter.rewardedInterstitialSlot.lastLoadedAt =
          DateTime.now().subtract(const Duration(hours: 2));
      await adapter.loadRewardedInterstitial();

      expect(ad.disposeCount, 0,
          reason: 'a live, on-screen ad must never be disposed by a reload '
              'call');
      expect(adapter.rewardedInterstitialSlot.isShowing, isTrue);
    });

    test(
        'loadAppOpen while showing does not dispose the live ad even when '
        'its load timestamp looks stale', () async {
      await adapter.loadAppOpen();
      final ad = bridge.lastAppOpen!;

      await adapter.showAppOpen(onDismiss: (_) {});
      expect(adapter.appOpenSlot.isShowing, isTrue);

      adapter.appOpenSlot.lastLoadedAt =
          DateTime.now().subtract(const Duration(hours: 5));
      await adapter.loadAppOpen();

      expect(ad.disposeCount, 0,
          reason: 'a live, on-screen ad must never be disposed by a reload '
              'call');
      expect(adapter.appOpenSlot.isShowing, isTrue);
    });
  });

  group('Rewarded earned vs dismissed', () {
    test('earning then dismiss → earned=true exactly once', () async {
      await adapter.loadRewarded();
      var calls = 0;
      RewardResult? result;
      await adapter.showRewarded(onDone: (r) {
        calls++;
        result = r;
      });

      bridge.lastRewarded!.shown!.onUserEarnedReward!(10, 'coins');
      bridge.lastRewarded!.shown!.onDismissed!(); // dismiss after earning

      expect(result, isNotNull);
      expect(result!.earned, isTrue);
      expect(result!.amount, 10);
      expect(calls, 1,
          reason: 'reward must fire once (earned wins over dismiss)');
    });

    // Found by on-device smoke test on 2026-08-25 (OPPO CPH1989, real AdMob
    // test ads): cycle 1 of rewarded_ad_test.dart passed and cycle 2 failed
    // with "rewarded ad must reload and finish loading before Cycle 2 show".
    // AdMob delivers `onUserEarnedReward` BEFORE `onAdDismissed`, and
    // AdManager's reload hangs off the reward callback — so it ran against the
    // still-cached ad and no-op'd, and the slot stayed empty for the whole
    // session. The AppLovin adapter never had this because it reloads inside
    // its own `onAdHiddenCallback`.
    test('earn-then-dismiss refills the slot for the next show', () async {
      await adapter.loadRewarded();
      final first = bridge.lastRewarded!;
      await adapter.showRewarded(onDone: (_) {});

      first.shown!.onUserEarnedReward!(10, 'coins');
      first.shown!.onDismissed!();
      await Future<void>.delayed(Duration.zero);

      expect(bridge.lastRewarded, isNot(same(first)),
          reason: 'the dismiss must request a fresh rewarded ad');
      expect(adapter.rewardedSlot.isReady, isTrue,
          reason: 'the refilled slot must be showable again');
    });

    test('a dismiss with the AdManager gate closed does NOT reload', () async {
      await adapter.loadRewarded();
      final first = bridge.lastRewarded!;
      await adapter.showRewarded(onDone: (_) {});
      // VIP / daily cap / consent-not-granted / offline all come through here.
      adapter.canReload = () => false;

      first.shown!.onUserEarnedReward!(10, 'coins');
      first.shown!.onDismissed!();
      await Future<void>.delayed(Duration.zero);

      expect(bridge.lastRewarded, same(first),
          reason: 'a closed gate must never be bypassed by the refill');
    });
    test('dismiss WITHOUT earning → skipped (no reward)', () async {
      await adapter.loadRewarded();
      RewardResult? result;
      await adapter.showRewarded(onDone: (r) => result = r);

      bridge.lastRewarded!.shown!.onDismissed!(); // no reward fired

      expect(result, isNotNull);
      expect(result!.earned, isFalse);
    });

    // Round-23 audit, MAJOR — `shown` is the impression signal AdManager
    // charges the daily/hourly/placement caps on. It used to be hardcoded
    // `true` (the default), which made it worthless in both directions.
    test('a displayed-then-closed rewarded reports shown=true, earned=false',
        () async {
      await adapter.loadRewarded();
      RewardResult? result;
      await adapter.showRewarded(onDone: (r) => result = r);

      bridge.lastRewarded!.shown!.onShowed!(); // the ad reached the screen
      bridge.lastRewarded!.shown!.onDismissed!(); // closed before the reward

      expect(result!.earned, isFalse);
      expect(result!.shown, isTrue,
          reason: 'the user saw an ad — it must consume cap budget');
    });

    test('a rewarded that never reached the screen reports shown=false',
        () async {
      await adapter.loadRewarded();
      RewardResult? result;
      await adapter.showRewarded(onDone: (r) => result = r);

      // No onShowed: GMA failed to present it at all.
      bridge.lastRewarded!.shown!.onFailedToShow!('no fill on show');

      expect(result!.shown, isFalse);
    });
  });

  // T89 — Rewarded Interstitial (AdMob only). Mirrors the plain Rewarded
  // group above; the adapter implementation is a close copy of
  // loadRewarded/showRewarded, so the same earn/dismiss/fail behaviors must
  // hold for this ad type too.
  group('Rewarded Interstitial (T89)', () {
    test('load success → slot ready, bridge received the fake ad', () async {
      await adapter.loadRewardedInterstitial();

      expect(adapter.rewardedInterstitialSlot.isReady, isTrue);
      expect(bridge.lastRewardedInterstitial, isNotNull);
    });

    test('load failure → slot goes to cooldown, not stuck loading', () async {
      bridge.failNextLoad = true;
      await adapter.loadRewardedInterstitial();

      expect(adapter.rewardedInterstitialSlot.isLoading, isFalse);
      expect(adapter.rewardedInterstitialSlot.isReady, isFalse);
    });

    test('earning then dismiss → earned=true exactly once', () async {
      await adapter.loadRewardedInterstitial();
      var calls = 0;
      RewardResult? result;
      await adapter.showRewardedInterstitial(onDone: (r) {
        calls++;
        result = r;
      });

      bridge.lastRewardedInterstitial!.shown!.onUserEarnedReward!(5, 'gems');
      bridge.lastRewardedInterstitial!.shown!.onDismissed!();

      expect(result, isNotNull);
      expect(result!.earned, isTrue);
      expect(result!.amount, 5);
      expect(result!.label, 'gems');
      expect(calls, 1);
    });

    test('fail-to-show disposes old ad, skips reward and enters cooldown', () async {
      await adapter.loadRewardedInterstitial();
      final old = bridge.lastRewardedInterstitial!;
      RewardResult? result;
      await adapter.showRewardedInterstitial(onDone: (r) => result = r);

      old.shown!.onFailedToShow!('show failed');
      expect(result, isNotNull);
      expect(result!.earned, isFalse);
      expect(result!.shown, isFalse);
      expect(old.disposeCount, 1);
      expect(bridge.loads['rewardedInterstitial'], hasLength(1));
      expect(adapter.rewardedInterstitialSlot.value, AdSlotState.cooldown);
    });

    test('dismiss WITHOUT earning → skipped (no reward)', () async {
      await adapter.loadRewardedInterstitial();
      RewardResult? result;
      await adapter.showRewardedInterstitial(onDone: (r) => result = r);

      bridge.lastRewardedInterstitial!.shown!.onDismissed!();

      expect(result, isNotNull);
      expect(result!.earned, isFalse);
    });

    test('show without a loaded ad → skipped immediately, no throw',
        () async {
      RewardResult? result;
      await adapter.showRewardedInterstitial(onDone: (r) => result = r);

      expect(result, isNotNull);
      expect(result!.earned, isFalse);
    });
  });

  group('App Open dismiss resolution', () {
    test('fail-to-show disposes old ad, reports false and enters cooldown', () async {
      await adapter.loadAppOpen();
      final old = bridge.lastAppOpen!;
      bool? dismissed;
      await adapter.showAppOpen(onDismiss: (value) => dismissed = value);

      old.shown!.onFailedToShow!('show failed');
      expect(dismissed, isFalse);
      expect(old.disposeCount, 1);
      expect(bridge.loads['appOpen'], hasLength(1));
      expect(adapter.appOpenSlot.value, AdSlotState.cooldown);
    });

    test('dismiss → onDismiss(true) and ad disposed', () async {
      await adapter.loadAppOpen();
      expect(adapter.appOpenSlot.isReady, isTrue);

      bool? dismissed;
      await adapter.showAppOpen(onDismiss: (d) => dismissed = d);
      bridge.lastAppOpen!.shown!.onDismissed!();

      expect(dismissed, isTrue);
      expect(bridge.lastAppOpen!.disposeCount, 1);
      addTearDown(() => adapter.dispose());
    });
  });

  // MJ15 (round 5 audit) + M5 (independent review). Drives the REAL
  // GmaShowCallbacks the adapter registered — an earlier version of this test
  // called a debug seam that re-implemented the two lines under test, so
  // deleting the fix from the real callbacks left it green.
  group('App Open late callback (MJ15)', () {
    test('a late duplicate callback must not clear a reloaded ad', () async {
      await adapter.loadAppOpen();
      final first = bridge.lastAppOpen!;

      await adapter.showAppOpen(onDismiss: (_) {});
      // Resolve this show normally: `_appOpenDismiss` is now null, which is the
      // state the hard-cap watchdog also leaves behind.
      first.shown!.onDismissed!();
      expect(first.disposeCount, 1);

      // AdManager reloads — a different ad object takes the field.
      await adapter.loadAppOpen();
      final second = bridge.lastAppOpen!;
      expect(identical(first, second), isFalse,
          reason: 'the fake bridge must hand out a fresh ad per load');
      expect(adapter.appOpenSlot.isReady, isTrue);

      // Now the FIRST ad's native callback fires again, late.
      first.shown!.onDismissed!();

      expect(adapter.appOpenSlot.isReady, isTrue,
          reason: 'the reloaded ad must still be showable');
      expect(second.disposeCount, 0,
          reason: 'the replacement must not be disposed by a stale callback');

      // The decisive check: the ad the adapter would actually show. Before the
      // fix `_appOpenAd` was nulled here while the slot stayed ready, so
      // showAppOpen() returned false against a null ad forever.
      bool? shownOk;
      await adapter.showAppOpen(onDismiss: (d) => shownOk = d);
      expect(second.showCount, 1,
          reason: 'THE regression: a stale callback cleared _appOpenAd, so this '
              'show found nothing and bailed');
      second.shown!.onDismissed!();
      expect(shownOk, isTrue);
      addTearDown(() => adapter.dispose());
    });
  });

  // MJ25 + M5 (second independent review). All four `show*` catch branches used
  // to drop the ad object without disposing it, leaking the native ad. The
  // local `ad` is the last reference at that point, so "forget" and "leak" are
  // the same thing.
  // MJ24 (round 5) + M5 (second independent review). `_armAppOpenWatchdog` used
  // to be called AFTER `await ad.show(...)`. If the platform call itself never
  // resolved — precisely the hang the watchdog exists to survive — it was never
  // armed, and on the resume path there is no other recovery timer, so
  // `_appOpenDismiss` stayed pending forever and App Open was dead for the
  // session.
  group('MJ24: the App Open watchdog is armed before show() can hang', () {
    test('a show() that never returns still leaves the watchdog armed',
        () async {
      await adapter.loadAppOpen();
      bridge.lastAppOpen!.hangOnShow = true;

      // Deliberately NOT awaited: the point is that show() never completes.
      unawaited(adapter.showAppOpen(onDismiss: (_) {}));
      await Future<void>.delayed(Duration.zero);

      expect(bridge.lastAppOpen!.showCount, 1,
          reason: 'the show call must have been made and then hung');
      expect(adapter.debugWatchdogArmed, isTrue,
          reason: 'armed BEFORE the await, so a hung platform call still has a '
              'way out. Armed after, this is the one case that gets none.');
      addTearDown(() => adapter.dispose());
    });
  });

  // M-4 (independent review) — `_armAppOpenWatchdog`'s hard-cap timer used to
  // read `_appOpenAd` fresh when it fired and compare that field to itself
  // (`_clearAppOpenIfSame(_appOpenAd)`), which is trivially always true, i.e.
  // no guard at all. No load/show path today can actually swap `_appOpenAd`
  // out from under a still-armed watchdog (see the method's own doc comment
  // for why), so `debugReplaceAppOpenAdUnsafe` pokes the field directly to
  // construct the scenario the identity check exists to guard — a regression
  // backstop against a future change that reintroduces that possibility.
  group('M-4: the hard-cap watchdog must not touch a swapped-in ad', () {
    test('fires against the ad it was armed for, not whatever _appOpenAd is '
        'when it goes off', () {
      fakeAsync((async) {
        adapter.loadAppOpen();
        async.flushMicrotasks();
        final original = bridge.lastAppOpen!;
        original.hangOnShow = true;

        bool? dismissed;
        unawaited(adapter.showAppOpen(onDismiss: (d) => dismissed = d));
        async.flushMicrotasks();
        expect(adapter.debugWatchdogArmed, isTrue);

        // Something else takes the field while this show's watchdog is still
        // the pending one — unreachable via any real path today, but exactly
        // what the identity check must survive if that ever changes.
        final swappedIn = FakeGmaFullscreenAd();
        adapter.debugReplaceAppOpenAdUnsafe(swappedIn);

        async.elapse(const Duration(seconds: 91));

        expect(dismissed, isFalse, reason: 'the hard cap must still fire');
        expect(swappedIn.disposeCount, 0,
            reason: 'M-4: the watchdog must never dispose an ad it was not '
                'armed for, no matter what _appOpenAd holds when it fires');
        expect(original.disposeCount, 1,
            reason: 'the ad actually abandoned must still be released');
      });
    });
  });

  group('MJ25: a show() that throws still disposes the ad', () {
    test('interstitial', () async {
      await adapter.loadInterstitial();
      final ad = bridge.lastInter!..throwOnShow = true;
      bool? done;
      await adapter.showInterstitial(onDone: (d) => done = d);
      expect(done, isFalse, reason: 'caller must be resolved, not left hanging');
      expect(ad.disposeCount, 1, reason: 'the native ad would otherwise leak');
      expect(adapter.interstitialSlot.isShowing, isFalse);
    });

    test('rewarded', () async {
      await adapter.loadRewarded();
      final ad = bridge.lastRewarded!..throwOnShow = true;
      RewardResult? result;
      await adapter.showRewarded(onDone: (r) => result = r);
      expect(result, RewardResult.skipped);
      expect(ad.disposeCount, 1);
    });

    test('app open', () async {
      await adapter.loadAppOpen();
      final ad = bridge.lastAppOpen!..throwOnShow = true;
      bool? dismissed;
      await adapter.showAppOpen(onDismiss: (d) => dismissed = d);
      expect(dismissed, isFalse);
      expect(ad.disposeCount, 1);
      addTearDown(() => adapter.dispose());
    });

    test('rewarded interstitial', () async {
      await adapter.loadRewardedInterstitial();
      final ad = bridge.lastRewardedInterstitial!..throwOnShow = true;
      RewardResult? result;
      await adapter.showRewardedInterstitial(onDone: (r) => result = r);
      expect(result, RewardResult.skipped);
      expect(ad.disposeCount, 1);
    });
  });

  // A show() that outlives the watchdog and only THEN throws must not touch the
  // next cycle: the catch would otherwise drop a live `showing` slot into
  // cooldown (letting another fullscreen stack) and resolve cycle 2's caller.
  group('a late show() throw after the watchdog ended the cycle is dropped',
      () {
    const lateError = 'late-platform-error';

    test('interstitial', () {
      fakeAsync((async) {
        unawaited(adapter.loadInterstitial());
        async.flushMicrotasks();
        final first = bridge.lastInter!..hangOnShow = true;
        bool? firstDone;
        unawaited(adapter.showInterstitial(onDone: (d) => firstDone = d));
        async.flushMicrotasks();
        async.elapse(AdSlot.showConfirmTimeout + const Duration(seconds: 1));
        expect(firstDone, isFalse, reason: 'watchdog resolved cycle 1');

        // The watchdog's failure put the slot in its backoff cooldown, which
        // is wall-clock (DateTime.now), so fakeAsync cannot elapse it.
        adapter.interstitialSlot.reset();
        unawaited(adapter.loadInterstitial());
        async.flushMicrotasks();
        bool? secondDone;
        unawaited(adapter.showInterstitial(onDone: (d) => secondDone = d));
        async.flushMicrotasks();
        expect(adapter.interstitialSlot.isShowing, isTrue);
        final failures = adapter.interstitialSlot.consecutiveFailures;

        first.hungShow!.completeError(PlatformException(code: lateError));
        async.flushMicrotasks();

        expect(adapter.interstitialSlot.isShowing, isTrue,
            reason: 'cycle 2 is on screen; a stale throw must not end it');
        expect(secondDone, isNull);
        expect(adapter.interstitialSlot.consecutiveFailures, failures);
      });
    });

    test('rewarded interstitial', () {
      fakeAsync((async) {
        unawaited(adapter.loadRewardedInterstitial());
        async.flushMicrotasks();
        final first = bridge.lastRewardedInterstitial!..hangOnShow = true;
        RewardResult? firstResult;
        unawaited(
            adapter.showRewardedInterstitial(onDone: (r) => firstResult = r));
        async.flushMicrotasks();
        async.elapse(AdSlot.showConfirmTimeout + const Duration(seconds: 1));
        expect(firstResult, RewardResult.skipped);

        // The watchdog's failure put the slot in its backoff cooldown, which
        // is wall-clock (DateTime.now), so fakeAsync cannot elapse it.
        adapter.rewardedInterstitialSlot.reset();
        unawaited(adapter.loadRewardedInterstitial());
        async.flushMicrotasks();
        RewardResult? secondResult;
        unawaited(
            adapter.showRewardedInterstitial(onDone: (r) => secondResult = r));
        async.flushMicrotasks();
        expect(adapter.rewardedInterstitialSlot.isShowing, isTrue);
        final failures = adapter.rewardedInterstitialSlot.consecutiveFailures;

        first.hungShow!.completeError(PlatformException(code: lateError));
        async.flushMicrotasks();

        expect(adapter.rewardedInterstitialSlot.isShowing, isTrue);
        expect(secondResult, isNull);
        expect(adapter.rewardedInterstitialSlot.consecutiveFailures, failures);
      });
    });

    test('app open', () {
      fakeAsync((async) {
        unawaited(adapter.loadAppOpen());
        async.flushMicrotasks();
        final first = bridge.lastAppOpen!..hangOnShow = true;
        bool? firstDismissed;
        unawaited(adapter.showAppOpen(onDismiss: (d) => firstDismissed = d));
        async.flushMicrotasks();
        // AdMobAdapter._appOpenShowHardCap is 90s and private.
        async.elapse(const Duration(seconds: 91));
        expect(firstDismissed, isFalse, reason: 'hard cap resolved cycle 1');

        // The watchdog's failure put the slot in its backoff cooldown, which
        // is wall-clock (DateTime.now), so fakeAsync cannot elapse it.
        adapter.appOpenSlot.reset();
        unawaited(adapter.loadAppOpen());
        async.flushMicrotasks();
        bool? secondDismissed;
        unawaited(adapter.showAppOpen(onDismiss: (d) => secondDismissed = d));
        async.flushMicrotasks();
        expect(adapter.appOpenSlot.isShowing, isTrue);
        final failures = adapter.appOpenSlot.consecutiveFailures;

        first.hungShow!.completeError(PlatformException(code: lateError));
        async.flushMicrotasks();

        expect(adapter.appOpenSlot.isShowing, isTrue);
        expect(secondDismissed, isNull);
        expect(adapter.appOpenSlot.consecutiveFailures, failures);
        addTearDown(() => adapter.dispose());
      });
    });
  });

  // Review follow-ups for the late-throw guard.
  group('late show() throw guard: teardown and shared callbacks', () {
    test('App Open: the SAME callback object for two shows does not defeat it',
        () {
      fakeAsync((async) {
        // One tear-off reused by the host for every show; equal by `==`.
        void shared(bool _) => sharedCalls++;
        sharedCalls = 0;

        unawaited(adapter.loadAppOpen());
        async.flushMicrotasks();
        final first = bridge.lastAppOpen!..hangOnShow = true;
        unawaited(adapter.showAppOpen(onDismiss: shared));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 91));
        expect(sharedCalls, 1, reason: 'hard cap resolved cycle 1');

        adapter.appOpenSlot.reset();
        unawaited(adapter.loadAppOpen());
        async.flushMicrotasks();
        unawaited(adapter.showAppOpen(onDismiss: shared));
        async.flushMicrotasks();
        expect(adapter.appOpenSlot.isShowing, isTrue);

        first.hungShow!.completeError(PlatformException(code: 'late'));
        async.flushMicrotasks();

        expect(adapter.appOpenSlot.isShowing, isTrue,
            reason: 'cycle 2 is live; cycle 1\'s stale throw must not end it');
        expect(sharedCalls, 1, reason: 'cycle 2 must not be resolved');
        addTearDown(() => adapter.dispose());
      });
    });

    test('interstitial: a throw landing after dispose() is dropped', () {
      fakeAsync((async) {
        unawaited(adapter.loadInterstitial());
        async.flushMicrotasks();
        final ad = bridge.lastInter!..hangOnShow = true;
        var calls = 0;
        unawaited(adapter.showInterstitial(onDone: (_) => calls++));
        async.flushMicrotasks();

        unawaited(adapter.dispose()); // resolves the pending caller once
        async.flushMicrotasks();
        expect(calls, 1);
        final failures = adapter.interstitialSlot.consecutiveFailures;
        final disposed = ad.disposeCount;

        ad.hungShow!.completeError(PlatformException(code: 'late'));
        async.flushMicrotasks();

        expect(calls, 1, reason: 'no second resolution');
        expect(adapter.interstitialSlot.consecutiveFailures, failures);
        expect(ad.disposeCount, disposed);
      });
    });

    test('rewarded interstitial: a throw landing after dispose() is dropped',
        () {
      fakeAsync((async) {
        unawaited(adapter.loadRewardedInterstitial());
        async.flushMicrotasks();
        final ad = bridge.lastRewardedInterstitial!..hangOnShow = true;
        var calls = 0;
        unawaited(adapter.showRewardedInterstitial(onDone: (_) => calls++));
        async.flushMicrotasks();

        unawaited(adapter.dispose());
        async.flushMicrotasks();
        expect(calls, 1);
        final failures = adapter.rewardedInterstitialSlot.consecutiveFailures;

        ad.hungShow!.completeError(PlatformException(code: 'late'));
        async.flushMicrotasks();

        expect(calls, 1);
        expect(adapter.rewardedInterstitialSlot.consecutiveFailures, failures);
      });
    });
  });

  // gma_bridge awaits setServerSideOptions() and then re-checks canShow. If
  // consent is withdrawn (or the SDK torn down) during that round-trip the
  // healthy ad must be released, not shown, and the caller resolved skipped.
  group('rewarded: show cancelled while SSV options are pending', () {
    test('releases the ad, resolves skipped and never presents', () async {
      await adapter.loadRewarded();
      final ad = bridge.lastRewarded!..pendingSsvOptions = Completer<void>();
      RewardResult? result;
      final shown = adapter.showRewarded(
          ssvUserId: 'u', onDone: (r) => result = r);
      await Future<void>.delayed(Duration.zero);
      expect(adapter.rewardedSlot.isShowing, isTrue,
          reason: 'still waiting on the SSV round-trip');

      adapter.canPresent = () => false; // consent withdrawn mid-flight
      ad.pendingSsvOptions!.complete();
      await shown;

      expect(result, RewardResult.skipped);
      expect(ad.showCount, 0, reason: 'a cancelled show must never present');
      expect(ad.disposeCount, 1, reason: 'the native ad would otherwise leak');
      expect(adapter.rewardedSlot.isShowing, isFalse);
    });

    test('canPresent stays true: SSV show proceeds normally', () async {
      await adapter.loadRewarded();
      final ad = bridge.lastRewarded!..pendingSsvOptions = Completer<void>();
      final shown = adapter.showRewarded(ssvUserId: 'u', onDone: (_) {});
      await Future<void>.delayed(Duration.zero);
      ad.pendingSsvOptions!.complete();
      await shown;

      expect(ad.showCount, 1);
      expect(ad.lastSsvUserId, 'u');
      expect(ad.disposeCount, 0);
    });
  });

  group('Load failure', () {
    test('a failed load drops the slot into cooldown', () async {
      bridge.failNextLoad = true;
      await adapter.loadInterstitial();
      expect(adapter.interstitialSlot.isReady, isFalse);
      expect(adapter.interstitialSlot.value, AdSlotState.cooldown);
    });
  });

  // T02 — every AdMob AdRequest must carry the non-personalized (npa) flag
  // derived from consent. Conservative default = non-personalized.
  group('Non-personalized (npa) consent propagation', () {
    test('conservative default: npa=true before any consent applied', () async {
      expect(adapter.debugNonPersonalizedAds, isTrue,
          reason: 'adapter must default to non-personalized');
      await adapter.loadInterstitial();
      expect(bridge.npaInter, isTrue);
    });

    test('consent granted → npa=false on all fullscreen loads', () async {
      adapter.applyConsent(const AdConsent(hasUserConsent: true));
      expect(adapter.debugNonPersonalizedAds, isFalse);

      await adapter.loadInterstitial();
      await adapter.loadRewarded();
      await adapter.loadAppOpen();
      addTearDown(() => adapter.dispose());

      expect(bridge.npaInter, isFalse);
      expect(bridge.npaRewarded, isFalse);
      expect(bridge.npaAppOpen, isFalse);
    });

    test('consent declined → npa=true on all fullscreen loads', () async {
      adapter.applyConsent(const AdConsent(hasUserConsent: false));
      expect(adapter.debugNonPersonalizedAds, isTrue);

      await adapter.loadInterstitial();
      await adapter.loadRewarded();
      await adapter.loadAppOpen();
      addTearDown(() => adapter.dispose());

      expect(bridge.npaInter, isTrue);
      expect(bridge.npaRewarded, isTrue);
      expect(bridge.npaAppOpen, isTrue);
    });

    test('accept then revoke → later loads flip back to npa=true', () async {
      adapter.applyConsent(const AdConsent(hasUserConsent: true));
      await adapter.loadInterstitial();
      expect(bridge.npaInter, isFalse);

      adapter.applyConsent(const AdConsent(hasUserConsent: false));
      await adapter.loadRewarded();
      expect(bridge.npaRewarded, isTrue);
    });

    test('age-restricted/doNotSell alone do not enable personalization',
        () async {
      // Only hasUserConsent controls npa; other flags are orthogonal.
      adapter.applyConsent(
          const AdConsent(isAgeRestrictedUser: true, doNotSell: true));
      expect(adapter.debugNonPersonalizedAds, isTrue);
    });

    test('dispose resets to conservative (npa=true)', () async {
      adapter.applyConsent(const AdConsent(hasUserConsent: true));
      expect(adapter.debugNonPersonalizedAds, isFalse);
      await adapter.dispose();
      expect(adapter.debugNonPersonalizedAds, isTrue,
          reason: 're-init before consent must stay non-personalized');
    });
  });

  // T05 — CCPA `doNotSell` must map to AdMob restricted-data-processing (RDP),
  // forwarded per-request via GmaBridge, and must stay independent of the
  // GDPR (npa) and COPPA (age-restricted) flags.
  group('Restricted-data-processing (RDP/CCPA) consent propagation', () {
    test('conservative default: rdp=false before any consent applied',
        () async {
      expect(adapter.debugRestrictedDataProcessing, isFalse,
          reason: 'adapter must default to unrestricted');
      await adapter.loadInterstitial();
      expect(bridge.rdpInter, isFalse);
    });

    test('doNotSell=true → rdp=true on all fullscreen loads', () async {
      adapter.applyConsent(const AdConsent(doNotSell: true));
      expect(adapter.debugRestrictedDataProcessing, isTrue);

      await adapter.loadInterstitial();
      await adapter.loadRewarded();
      await adapter.loadAppOpen();
      addTearDown(() => adapter.dispose());

      expect(bridge.rdpInter, isTrue);
      expect(bridge.rdpRewarded, isTrue);
      expect(bridge.rdpAppOpen, isTrue);
    });

    test('doNotSell=false → rdp=false on all fullscreen loads', () async {
      adapter.applyConsent(const AdConsent(doNotSell: false));
      expect(adapter.debugRestrictedDataProcessing, isFalse);

      await adapter.loadInterstitial();
      await adapter.loadRewarded();
      await adapter.loadAppOpen();
      addTearDown(() => adapter.dispose());

      expect(bridge.rdpInter, isFalse);
      expect(bridge.rdpRewarded, isFalse);
      expect(bridge.rdpAppOpen, isFalse);
    });

    test('opt-out then opt-in → later loads flip back to rdp=false', () async {
      adapter.applyConsent(const AdConsent(doNotSell: true));
      await adapter.loadInterstitial();
      expect(bridge.rdpInter, isTrue);

      adapter.applyConsent(const AdConsent(doNotSell: false));
      await adapter.loadRewarded();
      expect(bridge.rdpRewarded, isFalse);
    });

    test('hasUserConsent/isAgeRestrictedUser alone do not trigger RDP',
        () async {
      // Only doNotSell controls rdp; other flags are orthogonal.
      adapter.applyConsent(
          const AdConsent(hasUserConsent: true, isAgeRestrictedUser: true));
      expect(adapter.debugRestrictedDataProcessing, isFalse);
    });

    test('doNotSell alone does not enable personalization (npa unaffected)',
        () async {
      adapter.applyConsent(const AdConsent(doNotSell: true));
      expect(adapter.debugRestrictedDataProcessing, isTrue);
      expect(adapter.debugNonPersonalizedAds, isTrue,
          reason: 'doNotSell must not flip npa');
    });

    test('dispose resets to conservative (rdp=false)', () async {
      adapter.applyConsent(const AdConsent(doNotSell: true));
      expect(adapter.debugRestrictedDataProcessing, isTrue);
      await adapter.dispose();
      expect(adapter.debugRestrictedDataProcessing, isFalse,
          reason: 're-init before consent must stay unrestricted');
    });
  });

  group('round-29 audit (MAJOR): cross-cycle late callback must not '
      'hijack a newer show cycle', () {
    test(
        'interstitial — a stale cycle\'s late callback does not steal a '
        'newer cycle\'s caller or tear down its slot', () async {
      await adapter.loadInterstitial();
      final ad1 = bridge.lastInter!;
      bool? result1;
      await adapter.showInterstitial(onDone: (s) => result1 = s);
      final cycle1 = ad1.shown!;

      cycle1.onDismissed!(); // cycle 1 resolves normally
      expect(result1, isTrue);

      await adapter.loadInterstitial();
      final ad2 = bridge.lastInter!;
      expect(ad2, isNot(same(ad1)));
      bool? result2;
      await adapter.showInterstitial(onDone: (s) => result2 = s);

      // Cycle 1's callbacks object fires again late — simulates a duplicate
      ///delayed native delivery landing after cycle 2 already claimed
      // `_interstitialDone`.
      cycle1.onFailedToShow!('late stale delivery');

      expect(result2, isNull,
          reason: 'cycle 2 is still genuinely showing — its caller must '
              'not be resolved by cycle 1\'s stale late arrival');
      expect(adapter.interstitialSlot.isShowing, isTrue,
          reason: 'cycle 2\'s slot must not be torn down by a stale cycle '
              '1 callback');
    });

    test(
        'rewarded — a stale cycle\'s late dismiss does not steal a newer '
        'cycle\'s reward callback', () async {
      await adapter.loadRewarded();
      final ad1 = bridge.lastRewarded!;
      RewardResult? result1;
      await adapter.showRewarded(onDone: (r) => result1 = r);
      final cycle1 = ad1.shown!;

      cycle1.onDismissed!(); // cycle 1 resolves normally (no reward)
      expect(result1?.earned, isFalse);

      await adapter.loadRewarded();
      final ad2 = bridge.lastRewarded!;
      expect(ad2, isNot(same(ad1)));
      RewardResult? result2;
      await adapter.showRewarded(onDone: (r) => result2 = r);

      // Cycle 1's stale callback fires again late.
      cycle1.onDismissed!();

      expect(result2, isNull,
          reason: 'a user genuinely still watching cycle 2 must not have '
              'its reward callback resolved by cycle 1\'s stale late '
              'dismiss — this is exactly how a real reward could be lost');
      expect(adapter.rewardedSlot.isShowing, isTrue);
    });
  });

  test(
      'round-29 audit (MINOR): onImpression is wired through to an '
      'AdImpressionEvent (was dead — captured at the bridge layer but never '
      'passed by any adapter call site)', () async {
    final events = <AdEvent>[];
    adapter.eventSink = events.add;

    await adapter.loadInterstitial();
    await adapter.showInterstitial(onDone: (_) {});
    bridge.lastInter!.shown!.onImpression!();

    expect(events.whereType<AdImpressionEvent>(), hasLength(1));
    expect(events.whereType<AdImpressionEvent>().first.type,
        AdSlotType.interstitial);
  });

  group('T185: requestId stamped on load reaches the revenue event', () {
    test('interstitial: slot.requestId is set on load, and the SAME id '
        'reaches the AdRevenueEvent from the paid-event callback', () async {
      final events = <AdEvent>[];
      adapter.eventSink = events.add;

      await adapter.loadInterstitial();
      final requestId = adapter.interstitialSlot.requestId;
      expect(requestId, isNotNull);

      bridge.lastInter!.paidCallback!(1.0, 'USD', 'estimated');

      final revenue = events.whereType<AdRevenueEvent>().single;
      expect(revenue.requestId, requestId);
      expect(revenue.valueMicros, 1);
      expect(revenue.currencyCode, 'USD');
      expect(revenue.precision, 'estimated');
      expect(revenue.type, AdSlotType.interstitial);
      expect(revenue.placement, AdPlacement.unspecified);
    });

    test('rewarded: same guarantee', () async {
      final events = <AdEvent>[];
      adapter.eventSink = events.add;

      await adapter.loadRewarded();
      final requestId = adapter.rewardedSlot.requestId;
      expect(requestId, isNotNull);

      bridge.lastRewarded!.paidCallback!(1.0, 'USD', 'estimated');

      final revenue = events.whereType<AdRevenueEvent>().single;
      expect(revenue.requestId, requestId);
      expect(revenue.valueMicros, 1);
      expect(revenue.currencyCode, 'USD');
      expect(revenue.precision, 'estimated');
      expect(revenue.type, AdSlotType.rewarded);
      expect(revenue.placement, AdPlacement.unspecified);
    });

    test('app open: same guarantee', () async {
      final events = <AdEvent>[];
      adapter.eventSink = events.add;

      await adapter.loadAppOpen();
      final requestId = adapter.appOpenSlot.requestId;
      expect(requestId, isNotNull);

      bridge.lastAppOpen!.paidCallback!(1.0, 'USD', 'estimated');

      final revenue = events.whereType<AdRevenueEvent>().single;
      expect(revenue.requestId, requestId);
      expect(revenue.valueMicros, 1);
      expect(revenue.currencyCode, 'USD');
      expect(revenue.precision, 'estimated');
      expect(revenue.type, AdSlotType.appOpen);
      expect(revenue.placement, AdPlacement.splash);
    });

    test('rewarded interstitial: same guarantee', () async {
      final events = <AdEvent>[];
      adapter.eventSink = events.add;

      await adapter.loadRewardedInterstitial();
      final requestId = adapter.rewardedInterstitialSlot.requestId;
      expect(requestId, isNotNull);

      bridge.lastRewardedInterstitial!.paidCallback!(1.0, 'USD', 'estimated');

      final revenue = events.whereType<AdRevenueEvent>().single;
      expect(revenue.requestId, requestId);
      expect(revenue.valueMicros, 1);
      expect(revenue.currencyCode, 'USD');
      expect(revenue.precision, 'estimated');
      expect(revenue.type, AdSlotType.rewardedInterstitial);
      expect(revenue.placement, AdPlacement.unspecified);
    });

    test('two consecutive loads of the same format get two DIFFERENT '
        'request IDs', () async {
      await adapter.loadInterstitial();
      final first = adapter.interstitialSlot.requestId;
      await adapter.showInterstitial(onDone: (_) {});
      bridge.lastInter!.shown!.onDismissed!();
      await adapter.loadInterstitial();
      final second = adapter.interstitialSlot.requestId;

      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(second, isNot(first));
    });
  });

  // Dispose with a pending show whose host callback throws: cleanup must still
  // finish, the callback must run exactly once, and the show watchdog (10s)
  // must not deliver the result a second time.
  group('dispose() with pending callbacks that throw', () {
    // name -> (load, show, slot, last ad)
    final formats = <String,
        ({
      Future<void> Function() load,
      Future<void> Function(void Function(Object?) done) show,
      AdSlot Function() slot,
      FakeGmaFullscreenAd? Function() ad,
    })>{};
    setUp(() {
      formats
        ..clear()
        ..['app open'] = (
          load: () => adapter.loadAppOpen(),
          show: (d) => adapter.showAppOpen(onDismiss: (v) => d(v)),
          slot: () => adapter.appOpenSlot,
          ad: () => bridge.lastAppOpen,
        )
        ..['interstitial'] = (
          load: () => adapter.loadInterstitial(),
          show: (d) => adapter.showInterstitial(onDone: (v) => d(v)),
          slot: () => adapter.interstitialSlot,
          ad: () => bridge.lastInter,
        )
        ..['rewarded'] = (
          load: () => adapter.loadRewarded(),
          show: (d) => adapter.showRewarded(onDone: (v) => d(v)),
          slot: () => adapter.rewardedSlot,
          ad: () => bridge.lastRewarded,
        )
        ..['rewarded interstitial'] = (
          load: () => adapter.loadRewardedInterstitial(),
          show: (d) => adapter.showRewardedInterstitial(onDone: (v) => d(v)),
          slot: () => adapter.rewardedInterstitialSlot,
          ad: () => bridge.lastRewardedInterstitial,
        );
    });

    for (final name in [
      'app open',
      'interstitial',
      'rewarded',
      'rewarded interstitial'
    ]) {
      test('$name: a throwing callback cannot skip cleanup or fire twice', () {
        fakeAsync((async) {
          final f = formats[name]!;
          unawaited(f.load());
          async.flushMicrotasks();
          f.ad()!.hangOnShow = true;
          var calls = 0;
          unawaited(f.show((_) {
            calls++;
            throw StateError('synthetic host callback failure');
          }));
          async.flushMicrotasks();

          Object? disposeError;
          unawaited(adapter.dispose().catchError((Object e) {
            disposeError = e;
          }));
          async.flushMicrotasks();
          expect(disposeError, isNull, reason: 'host errors must not escape');
          expect(calls, 1);
          expect(f.ad()!.disposeCount, 1, reason: 'native ad released once');

          async.elapse(const Duration(seconds: 31));
          expect(calls, 1, reason: 'the watchdog must not resolve it again');
        });
      });
    }

    test('two pending callbacks that both throw are both attempted', () {
      fakeAsync((async) {
        final calls = <String>[];
        // Interstitial and rewarded can be pending together: arm each with its
        // own hung show, bypassing the manager's cross-format mutex.
        for (final entry in <String, Future<void> Function()>{
          'interstitial': () async {
            await adapter.loadInterstitial();
            bridge.lastInter!.hangOnShow = true;
            unawaited(adapter.showInterstitial(onDone: (_) {
              calls.add('interstitial');
              throw StateError('interstitial failed');
            }));
          },
          'rewarded': () async {
            await adapter.loadRewarded();
            bridge.lastRewarded!.hangOnShow = true;
            unawaited(adapter.showRewarded(onDone: (_) {
              calls.add('rewarded');
              throw StateError('rewarded failed');
            }));
          },
        }.entries) {
          unawaited(entry.value());
          async.flushMicrotasks();
        }

        Object? disposeError;
        unawaited(adapter.dispose().catchError((Object e) {
          disposeError = e;
        }));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 31));

        expect(disposeError, isNull);
        expect(calls.toSet(), {'interstitial', 'rewarded'},
            reason: 'one throwing callback must not stop the next');
        expect(calls, hasLength(2), reason: 'each exactly once');
      });
    });
  });
}
