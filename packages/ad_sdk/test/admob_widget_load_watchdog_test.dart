// MJ20 + M3 + MJ21 (2026-08-22 audit): banner/mrec/native depend entirely on
// GMA calling a listener back — unlike the four fullscreen formats, they had
// no load watchdog of their own, so a listener that never fired left the
// slot `loading` forever (M3: even fixing the slot state alone isn't enough
// — the adapter also caches the dead ad object per key and early-returns on
// it, so the cache must be dropped too). MJ21 covers a different race: the
// banner path suspends on a real platform call (adaptive-size lookup) before
// creating its ad, and a widget disposed mid-await must not resurrect a
// BannerAd for a key nobody owns any more.

import 'dart:async';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
// AdMessageCodec isn't exported from the public API — same workaround as
// gma_bridge_test.dart / admob_adapter_test.dart.
import 'package:google_mobile_ads/src/ad_instance_manager.dart'
    show AdMessageCodec, instanceManager;

import 'admob_behavioral_test.dart' show FakeGmaBridge;

const _config = AdConfig(
  provider: AdProvider.admob,
  admob: AdMobConfig(
    bannerId: 'b',
    interstitialId: 'i',
    appOpenId: 'ao',
    rewardedId: 'r',
    mrecId: 'm',
    nativeId: 'n',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final channel = MethodChannel(
    'plugins.flutter.io/google_mobile_ads',
    StandardMethodCodec(AdMessageCodec()),
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  late AdMobAdapter adapter;

  setUp(() async {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    adapter = AdMobAdapter(bridge: FakeGmaBridge());
    expect(await adapter.initialize(_config), isTrue);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('MJ20 + M3 — widget load watchdog', () {
    test(
        'mrec: a GMA listener that never calls back must not strand the slot '
        'in loading forever', () {
      fakeAsync((async) {
        adapter.loadMrecIfNeeded('k', 300);
        async.flushMicrotasks();
        expect(adapter.debugMrecListenerFor('k'), isNotNull,
            reason: 'a real BannerAd must be pending, waiting on GMA');
        expect(adapter.mrecSlot('k').isLoading, isTrue);

        async.elapse(const Duration(seconds: 31));

        expect(adapter.mrecSlot('k').isLoading, isFalse,
            reason: 'MJ20: the watchdog must move the slot out of loading');
        expect(adapter.mrec('k').hasError.value, isTrue);
        expect(adapter.debugMrecListenerFor('k'), isNull,
            reason: 'M3: the dead BannerAd must be dropped from the cache, '
                'not just the slot state — otherwise the next '
                'loadMrecIfNeeded early-returns on the stale cache entry');
      });
    });

    test(
        'native: a GMA listener that never calls back must not strand the '
        'slot in loading forever', () {
      fakeAsync((async) {
        adapter.preloadNative('k');
        async.flushMicrotasks();
        expect(adapter.debugNativeListenerFor('k'), isNotNull);
        expect(adapter.nativeSlot('k').isLoading, isTrue);

        async.elapse(const Duration(seconds: 31));

        expect(adapter.nativeSlot('k').isLoading, isFalse,
            reason: 'MJ20: the watchdog must move the slot out of loading');
        // T152 — native's watchdog was missing this call (banner/mrec
        // above both have it): without markError(), needsRecovery (only
        // set inside markError()) never flips, so onAppResumed()'s native
        // mirror never retries — the widget can be stuck on its shimmer
        // placeholder forever, with hasError staying false, instead of
        // showing an error state or self-healing on resume.
        expect(adapter.native('k').hasError.value, isTrue);
        expect(adapter.debugNativeListenerFor('k'), isNull,
            reason: 'M3: the dead NativeAd must be dropped from the cache');
        // T152 — the actual end-to-end claim: needsRecovery is what
        // onAppResumed()'s native mirror checks before retrying (see
        // admob_resume_recovery_test.dart for the same pattern on a
        // real onAdFailedToLoad callback instead of a watchdog timeout).
        expect(adapter.native('k').needsRecovery, isTrue);

        // Clear the failure backoff so the resume retry isn't refused by
        // it, then prove the resume mirror actually fires a new request.
        adapter.nativeSlot('k').lastErrorAt =
            DateTime.now().subtract(const Duration(seconds: 20));
        adapter.onAppResumed();
        async.flushMicrotasks();

        expect(adapter.debugNativeListenerFor('k'), isNotNull,
            reason: 'T152 — resume must self-heal a watchdog-timed-out '
                'native slot, same as it already does for banner/mrec');
      });
    });

    test(
        'banner: a GMA listener that never calls back must not strand the '
        'slot in loading forever', () {
      fakeAsync((async) {
        adapter.loadBannerIfNeeded('k', 300);
        // Let the adaptive-size platform call (mocked to return null) resolve
        // so the real BannerAd gets created, same as production.
        async.elapse(const Duration(seconds: 1));
        expect(adapter.debugBannerListenerFor('k'), isNotNull);
        expect(adapter.bannerSlot('k').isLoading, isTrue);

        async.elapse(const Duration(seconds: 31));

        expect(adapter.bannerSlot('k').isLoading, isFalse,
            reason: 'MJ20: the watchdog must move the slot out of loading');
        expect(adapter.banner('k').hasError.value, isTrue);
        expect(adapter.debugBannerListenerFor('k'), isNull,
            reason: 'M3: the dead BannerAd must be dropped from the cache');
      });
    });

    test('banner load callback after watchdog cannot revive the timed-out slot', () {
        fakeAsync((async) {
          adapter.loadBannerIfNeeded('late', 300);
          async.elapse(const Duration(seconds: 1));
          final listener = adapter.debugBannerListenerFor('late')!;
          final adId = calls.last.arguments['adId'] as int;
          final ad = instanceManager.adFor(adId)! as BannerAd;
          expect(adapter.bannerSlot('late').isLoading, isTrue);

          async.elapse(const Duration(seconds: 31));
          expect(adapter.bannerSlot('late').value, AdSlotState.cooldown);
          expect(adapter.banner('late').hasError.value, isTrue);
          expect(adapter.debugBannerListenerFor('late'), isNull);

          listener.onAdLoaded!(ad);
          expect(adapter.bannerSlot('late').value, AdSlotState.cooldown);
          expect(adapter.banner('late').hasError.value, isTrue);
          expect(adapter.banner('late').isLoaded.value, isFalse);
          expect(adapter.debugBannerListenerFor('late'), isNull);
        });
      });

    test('MREC load callback after watchdog cannot revive timed-out slot', () {
      fakeAsync((async) {
        adapter.loadMrecIfNeeded('late', 300);
        async.flushMicrotasks();
        final listener = adapter.debugMrecListenerFor('late')!;
        final adId = calls.last.arguments['adId'] as int;
        final ad = instanceManager.adFor(adId)! as BannerAd;

        async.elapse(const Duration(seconds: 31));
        expect(adapter.mrecSlot('late').value, AdSlotState.cooldown);
        expect(adapter.mrec('late').hasError.value, isTrue);
        expect(adapter.debugMrecListenerFor('late'), isNull);

        listener.onAdLoaded!(ad);
        expect(adapter.mrecSlot('late').value, AdSlotState.cooldown);
        expect(adapter.mrec('late').hasError.value, isTrue);
        expect(adapter.mrec('late').isLoaded.value, isFalse);
        expect(adapter.debugMrecListenerFor('late'), isNull);
      });
    });

    test('Native load callback after watchdog cannot revive timed-out slot', () {
      fakeAsync((async) {
        adapter.preloadNative('late');
        async.flushMicrotasks();
        final listener = adapter.debugNativeListenerFor('late')!;
        final adId = calls.last.arguments['adId'] as int;
        final ad = instanceManager.adFor(adId)! as NativeAd;

        async.elapse(const Duration(seconds: 31));
        expect(adapter.nativeSlot('late').value, AdSlotState.cooldown);
        expect(adapter.native('late').hasError.value, isTrue);
        expect(adapter.debugNativeListenerFor('late'), isNull);

        listener.onAdLoaded!(ad);
        expect(adapter.nativeSlot('late').value, AdSlotState.cooldown);
        expect(adapter.native('late').hasError.value, isTrue);
        expect(adapter.native('late').isLoaded.value, isFalse);
        expect(adapter.debugNativeListenerFor('late'), isNull);
      });
    });
  });

  group('MJ21 — dispose-during-await race', () {
    test('a late adaptive-size error after widget disposal is ignored', () async {
      calls.clear();
      final sizeLookup = Completer<num?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'AdSize#getAnchoredAdaptiveBannerAdSize') {
          return sizeLookup.future;
        }
        return null;
      });

      final loadFuture = adapter.loadBannerIfNeeded('late_size_error', 300);
      await Future<void>.delayed(Duration.zero);
      final slot = adapter.bannerSlot('late_size_error');
      final listenables = adapter.banner('late_size_error');
      expect(slot.isLoading, isTrue);

      adapter.disposeBannerInstance('late_size_error');
      sizeLookup.completeError(PlatformException(code: 'size_failed'));
      await loadFuture;

      expect(adapter.bannerSlot('late_size_error').value, AdSlotState.idle,
          reason: 'the replacement key gets a fresh idle slot');
      expect(listenables.hasError.value, isFalse,
          reason: 'the late lookup error must not mutate disposed listenables');
      expect(calls.where((c) => c.method == 'loadBannerAd'), isEmpty);
    });

    test(
        'banner disposed while the adaptive-size lookup is in flight must '
        'not resurrect a BannerAd for the abandoned key', () async {
      final sizeLookup = Completer<num?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'AdSize#getAnchoredAdaptiveBannerAdSize') {
          return sizeLookup.future;
        }
        return null;
      });

      final loadFuture = adapter.loadBannerIfNeeded('k', 300);
      // Pump one microtask turn so loadBannerIfNeeded reaches the await.
      await Future<void>.delayed(Duration.zero);
      expect(adapter.bannerSlot('k').isLoading, isTrue,
          reason: 'sanity: the load must be in flight, suspended on the '
              'platform call, before the widget goes away');

      // Widget torn down mid-load (fast scroll away). Same key would be
      // reused by a freshly-mounted widget with a brand-new AdSlot, so an
      // identity check (not a per-key tombstone) is what must catch this.
      adapter.disposeBannerInstance('k');
      sizeLookup.complete(50);
      await loadFuture;

      expect(adapter.debugBannerListenerFor('k'), isNull,
          reason: 'a load nobody owns any more must not create a BannerAd');
    });

    test(
        'R78 — size lookup resolving after watchdog timeout must not instantiate '
        'or load a BannerAd for the timed-out slot', () async {
      calls.clear();
      final sizeLookup = Completer<num?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'AdSize#getAnchoredAdaptiveBannerAdSize') {
          return sizeLookup.future;
        }
        return null;
      });

      final loadFuture = adapter.loadBannerIfNeeded('timed_out_lookup', 300);
      await Future<void>.delayed(Duration.zero);
      expect(adapter.bannerSlot('timed_out_lookup').isLoading, isTrue);

      adapter.bannerSlot('timed_out_lookup').debugFireLoadWatchdogNow();
      expect(adapter.bannerSlot('timed_out_lookup').value, AdSlotState.cooldown);
      expect(adapter.banner('timed_out_lookup').hasError.value, isTrue);

      sizeLookup.complete(50);
      await loadFuture;

      expect(calls.where((c) => c.method == 'loadBannerAd'), isEmpty,
          reason: 'a size lookup that resolves after the watchdog timed out '
              'must not create or start loading a BannerAd');
    });

    for (final lateError in [false, true]) {
      test('expired size lookup ${lateError ? "failure" : "success"} '
          'cannot alter a successful retry', () async {
        final firstLookup = Completer<num?>();
        var lookups = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'AdSize#getAnchoredAdaptiveBannerAdSize') {
            if (lookups++ == 0) return firstLookup.future;
            return 50;
          }
          return null;
        });
        final firstLoad = adapter.loadBannerIfNeeded('retry', 300);
        await Future<void>.delayed(Duration.zero);
        final slot = adapter.bannerSlot('retry');
        slot.debugFireLoadWatchdogNow();
        adapter.recoverInlineAdsAfterReconnect();
        await Future<void>.delayed(Duration.zero);
        final request = calls.singleWhere((c) => c.method == 'loadBannerAd');
        final ad = instanceManager.adFor(request.arguments['adId'] as int)!;
        adapter.debugBannerListenerFor('retry')!.onAdLoaded!(ad);
        expect(slot.isReady, isTrue);

        if (lateError) {
          firstLookup.completeError(PlatformException(code: 'old_lookup'));
        } else {
          firstLookup.complete(50);
        }
        await firstLoad;
        expect(slot.isReady, isTrue);
        expect(adapter.banner('retry').hasError.value, isFalse);
        expect(calls.where((c) => c.method == 'loadBannerAd'), hasLength(1));
        adapter.disposeBannerInstance('retry');
      });
    }

    test(
        'R78 — canReload closing during size lookup (e.g. VIP/offline/consent) '
        'must drop the pending load before native BannerAd creation', () async {
      calls.clear();
      final sizeLookup = Completer<num?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'AdSize#getAnchoredAdaptiveBannerAdSize') {
          return sizeLookup.future;
        }
        return null;
      });

      var allowReload = true;
      adapter.canReload = () => allowReload;

      final loadFuture = adapter.loadBannerIfNeeded('gate_closed_mid_lookup', 300);
      await Future<void>.delayed(Duration.zero);
      expect(adapter.bannerSlot('gate_closed_mid_lookup').isLoading, isTrue);

      allowReload = false; // e.g. VIP activated or consent revoked mid-await
      sizeLookup.complete(50);
      await loadFuture;

      // Reset, not cooldown: nothing failed, and a cooldown would block the
      // honest reload once the gate reopens (audit 2026-12-13).
      expect(adapter.bannerSlot('gate_closed_mid_lookup').value,
          AdSlotState.idle);
      expect(adapter.banner('gate_closed_mid_lookup').needsRecovery, isTrue,
          reason: 'a gate closed mid-flight must leave inline recovery debt');
      expect(calls.where((c) => c.method == 'loadBannerAd'), isEmpty,
          reason: 'when canReload flips false while suspended on size lookup, '
              'the continuation must not request a native banner');

      allowReload = true;
      adapter.recoverInlineAdsAfterReconnect();
      await Future<void>.delayed(Duration.zero);
      expect(calls.where((c) => c.method == 'loadBannerAd'), hasLength(1),
          reason: 'the failed request must be eligible for reconnect recovery');
    });
  });
}
