// M4 (round-6 audit) — the widget-format load listeners capture `listenables`
// and `slot` as locals. The MJ21/B-2 identity guard covers only the `await`
// window BEFORE the ad is created; after `..load()` there is a much longer
// window — until the native fill lands — during which a fast scroll or a route
// pop runs disposeXInstance(key) and disposes exactly those notifiers.
//
// The callback then writes to a disposed ValueNotifier. In debug/profile that
// throws out of the plugin's method-channel handler; release is benign because
// the asserts are compiled out. So this is a developer-facing crash rather than
// a store crash — but it is 6 call sites (onAdLoaded + onAdFailedToLoad across
// banner, MREC and native) where the family fix was applied to one half only.
//
// These drive the REAL listeners the production load path created, via the
// existing debug seams — not re-implemented copies — so reverting a guard makes
// the matching test fail for real.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:google_mobile_ads/src/ad_instance_manager.dart'
    show AdMessageCodec;

import 'admob_behavioral_test.dart' show FakeGmaBridge;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const config = AdConfig(
    provider: AdProvider.admob,
    admob: AdMobConfig(
      bannerId: 'b',
      interstitialId: 'i',
      appOpenId: 'ao',
      mrecId: 'm',
      nativeId: 'n',
    ),
  );

  // The banner path (unlike MREC/native) asks the platform for an adaptive
  // size before it creates the ad, and returns early if that comes back null —
  // which is why an unstubbed channel leaves no listener to drive.
  final channel = MethodChannel(
    'plugins.flutter.io/google_mobile_ads',
    StandardMethodCodec(AdMessageCodec()),
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAnchoredAdaptiveBannerAdSize') {
        return AdSize.banner;
      }
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  BannerAd dummyBanner() => BannerAd(
        adUnitId: 'b',
        size: AdSize.banner,
        request: const AdRequest(),
        listener: const BannerAdListener(),
      );

  NativeAd dummyNative() => NativeAd(
        adUnitId: 'n',
        request: const AdRequest(),
        listener: NativeAdListener(),
        nativeTemplateStyle:
            NativeTemplateStyle(templateType: TemplateType.medium),
      );

  Future<AdMobAdapter> newAdapter() async {
    final adapter = AdMobAdapter(bridge: FakeGmaBridge());
    expect(await adapter.initialize(config), isTrue);
    addTearDown(adapter.dispose);
    return adapter;
  }

  // Independent audit 2026-12-14: a load that fails AFTER the 30s watchdog had
  // already moved the slot to cooldown was charged a second time, doubling the
  // backoff step and emitting a second AdLoadEvent(success:false).
  for (final format in ['interstitial', 'appOpen', 'rewarded', 'rewardedInterstitial']) {
    test('a late $format failure after the load watchdog is not counted twice',
        () async {
      final bridge = FakeGmaBridge();
      final adapter = AdMobAdapter(bridge: bridge);
      expect(await adapter.initialize(config), isTrue);
      addTearDown(adapter.dispose);
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      bridge.holdNextLoadOpen = false;

      final slot = switch (format) {
        'interstitial' => adapter.interstitialSlot,
        'appOpen' => adapter.appOpenSlot,
        'rewarded' => adapter.rewardedSlot,
        _ => adapter.rewardedInterstitialSlot,
      };
      bridge.failNextLoad = true;
      bridge.deferNextFailure = true;
      switch (format) {
        case 'interstitial':
          await adapter.loadInterstitial();
        case 'appOpen':
          await adapter.loadAppOpen();
        case 'rewarded':
          await adapter.loadRewarded();
        default:
          await adapter.loadRewardedInterstitial();
      }
      expect(slot.isLoading, isTrue);

      slot.armLoadWatchdog(format, const Duration(seconds: 30));
      slot.debugFireLoadWatchdogNow();
      expect(slot.isCooldown, isTrue);
      expect(slot.consecutiveFailures, 1);

      final late = switch (format) {
        'interstitial' => bridge.pendingInterOnFailed,
        'appOpen' => bridge.pendingAppOpenOnFailed,
        'rewarded' => bridge.pendingRewardedOnFailed,
        _ => bridge.pendingRewardedInterstitialOnFailed,
      };
      expect(late, isNotNull, reason: 'the in-flight request must be captured');
      late!(3, 'no fill');

      expect(slot.consecutiveFailures, 1,
          reason: 'one failed load must count once');
      expect(events.whereType<AdLoadEvent>().where((e) => !e.success), isEmpty,
          reason: 'the adapter emits nothing on the watchdog path (AdManager does); the late failure '
              'must not invent a second record of the same load');
    });
  }

  // Independent audit 2026-12-13: the gate closing during the adaptive-size
  // lookup was charged to the slot as a load failure, so after the gate
  // reopened (VIP expired) the slot sat in cooldown and refused to load.
  test('a gate that closes during the size lookup is not a load failure',
      () async {
    final adapter = await newAdapter();
    var open = true;
    adapter.canReload = () => open;
    var lookups = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      lookups++;
      open = false; // VIP activated / consent revoked mid-lookup
      return call.method == 'getAnchoredAdaptiveBannerAdSize'
          ? AdSize.banner
          : null;
    });

    await adapter.loadBannerIfNeeded('k', 320);
    expect(lookups, greaterThan(0), reason: 'the size lookup really ran');
    expect(adapter.bannerSlot('k').isCooldown, isFalse,
        reason: 'nothing failed; a cooldown would block the honest reload');

    open = true;
    messenger.setMockMethodCallHandler(channel, (call) async =>
        call.method == 'getAnchoredAdaptiveBannerAdSize' ? AdSize.banner : null);
    await adapter.loadBannerIfNeeded('k', 320);
    expect(adapter.debugBannerListenerFor('k'), isNotNull,
        reason: 'once the gate reopens the banner must load at once');
  });

  group('a callback arriving after disposeXInstance must be dropped', () {
    test('banner onAdLoaded', () async {
      final adapter = await newAdapter();
      await adapter.loadBannerIfNeeded('k', 320);
      final listener = adapter.debugBannerListenerFor('k');
      expect(listener, isNotNull);

      adapter.disposeBannerInstance('k');

      expect(() => listener!.onAdLoaded!(dummyBanner()), returnsNormally,
          reason: 'the widget is gone and its notifiers are disposed; a late '
              'fill must be dropped, not written through');
    });

    test('banner onAdFailedToLoad', () async {
      final adapter = await newAdapter();
      await adapter.loadBannerIfNeeded('k', 320);
      final listener = adapter.debugBannerListenerFor('k');

      adapter.disposeBannerInstance('k');

      expect(
          () => listener!.onAdFailedToLoad!(
              dummyBanner(), LoadAdError(0, 'd', 'm', null)),
          returnsNormally);
    });

    test('mrec onAdLoaded', () async {
      final adapter = await newAdapter();
      await adapter.loadMrecIfNeeded('k', 0);
      final listener = adapter.debugMrecListenerFor('k');
      expect(listener, isNotNull);

      adapter.disposeMrecInstance('k');

      expect(() => listener!.onAdLoaded!(dummyBanner()), returnsNormally);
    });

    test('mrec onAdFailedToLoad', () async {
      final adapter = await newAdapter();
      await adapter.loadMrecIfNeeded('k', 0);
      final listener = adapter.debugMrecListenerFor('k');

      adapter.disposeMrecInstance('k');

      expect(
          () => listener!.onAdFailedToLoad!(
              dummyBanner(), LoadAdError(0, 'd', 'm', null)),
          returnsNormally);
    });

    test('native onAdLoaded', () async {
      final adapter = await newAdapter();
      await adapter.preloadNative('k');
      final listener = adapter.debugNativeListenerFor('k');
      expect(listener, isNotNull);

      adapter.disposeNativeInstance('k');

      expect(() => listener!.onAdLoaded!(dummyBanner()), returnsNormally);
    });

    test('native onAdFailedToLoad', () async {
      final adapter = await newAdapter();
      await adapter.preloadNative('k');
      final listener = adapter.debugNativeListenerFor('k');

      adapter.disposeNativeInstance('k');

      expect(
          () => listener!.onAdFailedToLoad!(
              dummyBanner(), LoadAdError(0, 'd', 'm', null)),
          returnsNormally);
    });

    // T105 — onAdClicked had no identity guard at all (unlike
    // onAdLoaded/onAdFailedToLoad above), so a click arriving after dispose
    // still counted against CTR-fraud tracking and emitted an AdClickEvent
    // for a placement that no longer exists.
    //
    // Round-31 audit (MINOR) — banner/mrec used to wire this to onAdOpened
    // ("an overlay is presented in response to the user clicking"), not
    // onAdClicked ("the ad is clicked") like native — two events the
    // plugin documents as distinct with no guaranteed 1:1 mapping. Now
    // consistent across all three formats.
    test('banner onAdClicked (click) after dispose is dropped, not counted',
        () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.loadBannerIfNeeded('k', 320);
      final listener = adapter.debugBannerListenerFor('k');
      expect(listener, isNotNull);

      adapter.disposeBannerInstance('k');
      listener!.onAdClicked!(dummyBanner());

      expect(events, isEmpty,
          reason: 'a click landing after disposeBannerInstance() must not '
              'emit an AdClickEvent for a placement that no longer exists');
    });

    test('mrec onAdClicked (click) after dispose is dropped, not counted',
        () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.loadMrecIfNeeded('k', 0);
      final listener = adapter.debugMrecListenerFor('k');
      expect(listener, isNotNull);

      adapter.disposeMrecInstance('k');
      listener!.onAdClicked!(dummyBanner());

      expect(events, isEmpty);
    });

    test('native onAdClicked after dispose is dropped, not counted',
        () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.preloadNative('k');
      final listener = adapter.debugNativeListenerFor('k');
      expect(listener, isNotNull);

      adapter.disposeNativeInstance('k');
      listener!.onAdClicked!(dummyBanner());

      expect(events, isEmpty);
    });

    // T239 — NativeAdWidget.didUpdateWidget's factoryId/templateType reload
    // calls disposeNativeInstance(key) then preloadNative(key, ...B) for the
    // SAME key. This reuses exactly the slot-identity guard above: config A's
    // NativeAd is still in flight when the widget swaps to config B, so its
    // late onAdLoaded must be dropped instead of marking config B "loaded".
    test(
        'a late onAdLoaded for the OLD config, arriving after a T239 '
        'reload to a new config, is dropped — not mistaken for the new '
        'config loading', () async {
      final adapter = await newAdapter();
      await adapter.preloadNative('k', factoryId: 'A');
      final staleListener = adapter.debugNativeListenerFor('k');
      expect(staleListener, isNotNull);

      // Simulates NativeAdWidget.didUpdateWidget's reload path.
      adapter.disposeNativeInstance('k');
      await adapter.preloadNative('k', factoryId: 'B');
      expect(adapter.native('k').isLoaded.value, isFalse,
          reason: 'config B has not fired its own onAdLoaded yet');

      // Config A's stale in-flight callback finally lands.
      staleListener!.onAdLoaded!(dummyBanner());

      expect(adapter.native('k').isLoaded.value, isFalse,
          reason: 'a config-A fill must never mark config B as loaded');
    });
  });

  // BannerAd.load() was fired and forgotten for banner/MREC (native awaits it).
  // A rejected load must release the dead ad and the slot, otherwise the key
  // stays "already cached" and every later load is refused until the watchdog.
  group('a rejected BannerAd.load() releases the key instead of wedging it', () {
    var loadCalls = 0;
    void rejectLoads() {
      loadCalls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getAnchoredAdaptiveBannerAdSize') {
          return AdSize.banner;
        }
        if (call.method == 'loadBannerAd') {
          loadCalls++;
          throw PlatformException(code: 'load-rejected');
        }
        return null;
      });
    }

    test('banner', () async {
      rejectLoads();
      final adapter = await newAdapter();
      await adapter.loadBannerIfNeeded('k', 320);
      await Future<void>.delayed(Duration.zero);

      expect(loadCalls, 1);
      expect(adapter.bannerSlot('k').value, AdSlotState.cooldown,
          reason: 'the slot must fail promptly, not sit in loading for 30s');
      expect(adapter.banner('k').isLoaded.value, isFalse);

      // Clear the failure backoff and retry: a dead ad left in the map would
      // make this stop at "already cached" and never reach the platform again.
      adapter.bannerSlot('k').reset();
      await adapter.loadBannerIfNeeded('k', 320);
      await Future<void>.delayed(Duration.zero);
      expect(loadCalls, 2, reason: 'the key must be loadable again');
    });

    test('mrec', () async {
      rejectLoads();
      final adapter = await newAdapter();
      await adapter.loadMrecIfNeeded('k', 0);
      await Future<void>.delayed(Duration.zero);

      expect(loadCalls, 1);
      expect(adapter.mrecSlot('k').value, AdSlotState.cooldown);
      expect(adapter.mrec('k').isLoaded.value, isFalse);

      adapter.mrecSlot('k').reset();
      await adapter.loadMrecIfNeeded('k', 0);
      await Future<void>.delayed(Duration.zero);
      expect(loadCalls, 2, reason: 'the key must be loadable again');
    });

    test('a rejection landing after dispose leaves the next instance alone',
        () async {
      rejectLoads();
      final adapter = await newAdapter();
      await adapter.loadBannerIfNeeded('k', 320);
      adapter.disposeBannerInstance('k'); // before the rejection is delivered
      await Future<void>.delayed(Duration.zero);

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getAnchoredAdaptiveBannerAdSize') {
          return AdSize.banner;
        }
        return null;
      });
      await adapter.loadBannerIfNeeded('k', 320);
      await Future<void>.delayed(Duration.zero);
      expect(adapter.bannerSlot('k').value, AdSlotState.loading,
          reason: 'the stale rejection must not fail the new instance');
    });
  });

  group('inline paid-event object request IDs', () {
    test('banner keeps one ID across paid callbacks', () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.loadBannerIfNeeded('k', 320);
      final listener = adapter.debugBannerListenerFor('k')!;
      final requestId = adapter.bannerSlot('k').requestId;

      expect(requestId, isNotNull);
      listener.onPaidEvent!(dummyBanner(), 1234, PrecisionType.estimated, 'USD');
      listener.onPaidEvent!(dummyBanner(), 5678, PrecisionType.precise, 'USD');

      final revenue = events.whereType<AdRevenueEvent>().toList();
      expect(revenue, hasLength(2));
      expect(revenue[0].requestId, requestId);
      expect(revenue[1].requestId, requestId);
      expect(revenue[0].type, AdSlotType.banner);
    });

    test('separate Banner instances get distinct IDs', () async {
      final adapter = await newAdapter();
      await adapter.loadBannerIfNeeded('one', 320);
      await adapter.loadBannerIfNeeded('two', 320);

      final first = adapter.bannerSlot('one').requestId;
      final second = adapter.bannerSlot('two').requestId;
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(second, isNot(first));
    });

    test('MREC and Native get distinct IDs per ad object', () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;

      await adapter.loadMrecIfNeeded('mrec', 0);
      final mrecListener = adapter.debugMrecListenerFor('mrec')!;
      final mrecId = adapter.mrecSlot('mrec').requestId;
      await adapter.preloadNative('native');
      final nativeListener = adapter.debugNativeListenerFor('native')!;
      final nativeId = adapter.nativeSlot('native').requestId;

      expect(mrecId, isNotNull);
      expect(nativeId, isNotNull);
      expect(nativeId, isNot(mrecId));

      mrecListener.onPaidEvent!(dummyBanner(), 1234, PrecisionType.estimated, 'USD');
      nativeListener.onPaidEvent!(dummyNative(), 5678, PrecisionType.precise, 'USD');

      final revenue = events.whereType<AdRevenueEvent>().toList();
      expect(revenue, hasLength(2));
      expect(revenue[0].requestId, mrecId);
      expect(revenue[0].type, AdSlotType.mrec);
      expect(revenue[1].requestId, nativeId);
      expect(revenue[1].type, AdSlotType.native);
    });

    test('late callback from replaced object retains its original ID', () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.loadMrecIfNeeded('k', 0);
      final oldListener = adapter.debugMrecListenerFor('k')!;
      final oldId = adapter.mrecSlot('k').requestId;

      adapter.disposeMrecInstance('k');
      await adapter.loadMrecIfNeeded('k', 0);
      final newId = adapter.mrecSlot('k').requestId;
      expect(newId, isNotNull);
      expect(newId, isNot(oldId));

      oldListener.onPaidEvent!(dummyBanner(), 1234, PrecisionType.estimated, 'USD');

      final revenue = events.whereType<AdRevenueEvent>().single;
      expect(revenue.requestId, oldId);
      expect(revenue.requestId, isNot(newId));
    });
  });

  // Round-31 audit (MAJOR) — banner/mrec/native used to count an impression
  // (and never emitted AdImpressionEvent at all) at onAdLoaded time — a fill,
  // not an actual on-screen impression. Now wired to the real onAdImpression
  // callback the plugin provides for exactly this.
  group('onAdImpression is the real impression signal, not onAdLoaded', () {
    test('banner: onAdLoaded alone emits no AdImpressionEvent; '
        'onAdImpression does', () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.loadBannerIfNeeded('k', 320);
      final listener = adapter.debugBannerListenerFor('k');
      expect(listener, isNotNull);

      listener!.onAdLoaded!(dummyBanner());
      expect(events.whereType<AdImpressionEvent>(), isEmpty,
          reason: 'a fill is not an impression');

      listener.onAdImpression!(dummyBanner());
      expect(events.whereType<AdImpressionEvent>(), hasLength(1));
      expect(events.whereType<AdImpressionEvent>().single.type,
          AdSlotType.banner);
    });

    test('mrec: onAdLoaded alone emits no AdImpressionEvent; '
        'onAdImpression does', () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.loadMrecIfNeeded('k', 0);
      final listener = adapter.debugMrecListenerFor('k');
      expect(listener, isNotNull);

      listener!.onAdLoaded!(dummyBanner());
      expect(events.whereType<AdImpressionEvent>(), isEmpty);

      listener.onAdImpression!(dummyBanner());
      expect(events.whereType<AdImpressionEvent>(), hasLength(1));
      expect(
          events.whereType<AdImpressionEvent>().single.type, AdSlotType.mrec);
    });

    test('native: onAdLoaded alone emits no AdImpressionEvent; '
        'onAdImpression does', () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.preloadNative('k');
      final listener = adapter.debugNativeListenerFor('k');
      expect(listener, isNotNull);

      listener!.onAdLoaded!(dummyBanner());
      expect(events.whereType<AdImpressionEvent>(), isEmpty);

      listener.onAdImpression!(dummyBanner());
      expect(events.whereType<AdImpressionEvent>(), hasLength(1));
      expect(events.whereType<AdImpressionEvent>().single.type,
          AdSlotType.native);
    });

    test(
        'a late onAdImpression arriving after dispose is dropped, not counted',
        () async {
      final adapter = await newAdapter();
      final events = <AdEvent>[];
      adapter.eventSink = events.add;
      await adapter.loadBannerIfNeeded('k', 320);
      final listener = adapter.debugBannerListenerFor('k');
      expect(listener, isNotNull);

      adapter.disposeBannerInstance('k');
      listener!.onAdImpression!(dummyBanner());

      expect(events, isEmpty,
          reason: 'an impression landing after disposeBannerInstance() '
              'must not emit an event for a placement that no longer '
              'exists, nor count toward CTR-fraud tracking');
    });
  });
}
