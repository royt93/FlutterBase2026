// Widget tests for NativeAdWidget — mirrors mrec_ad_widget_test.dart's
// gating coverage, minus route-pause/auto-refresh (not applicable to native:
// no adaptive width, and AppLovin's MaxNativeAdView is self-contained).

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/applovin_adapter.dart';
import 'package:applovin_admob_sdk/src/widget/shimmer_view.dart';
import 'package:applovin_max/applovin_max.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'ad_badge_contrast_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'applovin_adapter_test.dart' show FakeAppLovinBridge;

class _NativeCountingAdapter implements AdProviderAdapter {
  @override
  final AdSlot appOpenSlot = AdSlot(type: AdSlotType.appOpen);
  @override
  final AdSlot interstitialSlot = AdSlot(type: AdSlotType.interstitial);
  @override
  final AdSlot rewardedSlot = AdSlot(type: AdSlotType.rewarded);
  @override
  final AdSlot rewardedInterstitialSlot =
      AdSlot(type: AdSlotType.rewardedInterstitial);
  final AdSlot _bannerSlot = AdSlot(type: AdSlotType.banner);
  @override
  AdSlot bannerSlot(Object key) => _bannerSlot;
  final AdSlot _mrecSlot = AdSlot(type: AdSlotType.mrec);
  @override
  AdSlot mrecSlot(Object key) => _mrecSlot;

  // T65 (phase 1) — keyed by widget instance, mirroring the real adapters.
  final Map<Object, AdSlot> nativeSlotsByKey = {};
  final Map<Object, BannerListenables> nativeListenablesByKey = {};
  int loadNativeCalls = 0;
  int disposeNativeCalls = 0;
  final List<TemplateType> requestedTemplateTypes = [];
  final List<String?> requestedFactoryIds = [];

  final BannerListenables _mrec = BannerListenables(
    isLoaded: ValueNotifier<bool>(false),
    hasError: ValueNotifier<bool>(false),
    adSize: ValueNotifier<Size?>(null),
    autoRefreshEnabled: ValueNotifier<bool>(true),
    visible: ValueNotifier<bool>(true),
  );

  @override
  AdSlot nativeSlot(Object key) =>
      nativeSlotsByKey.putIfAbsent(key, () => AdSlot(type: AdSlotType.native));

  @override
  BannerListenables native(Object key) {
    return nativeListenablesByKey.putIfAbsent(
        key,
        () => BannerListenables(
              isLoaded: ValueNotifier<bool>(false),
              hasError: ValueNotifier<bool>(false),
              adSize: ValueNotifier<Size?>(null),
              autoRefreshEnabled: ValueNotifier<bool>(true),
              visible: ValueNotifier<bool>(true),
            ));
  }

  @override
  void disposeNativeInstance(Object key) {
    disposeNativeCalls++;
    nativeSlotsByKey.remove(key);
    nativeListenablesByKey.remove(key);
  }

  @override
  String get tag => 'counting';
  TemplateType? lastRequestedTemplateType;
  String? lastRequestedFactoryId;
  @override
  Future<void> preloadNative(Object key,
      {TemplateType templateType = TemplateType.medium,
      String? factoryId}) async {
    lastRequestedTemplateType = templateType;
    lastRequestedFactoryId = factoryId;
    requestedTemplateTypes.add(templateType);
    requestedFactoryIds.add(factoryId);
    loadNativeCalls++;
  }

  // Round 44 — settable so tests can tell "hidden" apart from "no view yet".
  Widget? nativeViewToReturn;
  @override
  Widget? buildAdmobNativeView(Object key) => nativeViewToReturn;
  @override
  String? get appLovinNativeId => 'native-id';
  @override
  BannerListenables mrec(Object key) => _mrec;
  @override
  Future<void> loadMrecIfNeeded(Object key, double widthPx) async {}
  @override
  Future<void> preloadMrec(Object key) async {}
  // No-ops so _retryRefillAds (fired on reconnect) doesn't hit noSuchMethod.
  @override
  Future<void> preloadBanner(Object key) async {}
  @override
  Future<void> loadInterstitial() async {}
  @override
  Future<void> loadRewarded() async {}
  @override
  Future<void> loadRewardedInterstitial() async {}
  @override
  Future<void> loadAppOpen({void Function(bool)? onAdLoaded}) async {}
  @override
  Widget? buildAdmobMrecView(Object key) => null;
  @override
  void applyConsent(AdConsent consent) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _admobConfig = AdConfig(
  provider: AdProvider.admob,
  admob: AdMobConfig(
    bannerId: 'ca-app-pub-3940256099942544/6300978111',
    interstitialId: 'ca-app-pub-3940256099942544/1033173712',
    appOpenId: 'ca-app-pub-3940256099942544/9257395921',
    rewardedId: 'ca-app-pub-3940256099942544/5224354917',
    nativeId: 'ca-app-pub-3940256099942544/2247696110',
  ),
);

const _appLovinConfig = AdConfig(
  provider: AdProvider.appLovin,
  appLovin: AppLovinConfig(
    sdkKey: 'key',
    bannerId: 'banner-id',
    interstitialId: 'inter-id',
    appOpenId: 'appopen-id',
    rewardedId: 'rewarded-id',
    nativeId: 'native-id',
  ),
);

void main() {
  Widget host(Widget child) => MaterialApp(
        navigatorObservers: [adRouteObserver],
        home: Scaffold(body: Center(child: child)),
      );

  // M1 twin of banner_ad_widget_test.dart — withdrawing personalisation must
  // drop the mounted, loaded native ad through the widget's own listener; the
  // canRequestAds gate stays open, so nothing else would replace it.
  testWidgets(
      'withdrawing personalisation drops the mounted, loaded native instance',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 1);
    final key = adapter.nativeListenablesByKey.keys.single;
    adapter.nativeListenablesByKey[key]!.isLoaded.value = true;
    await tester.pump();
    final disposedBefore = adapter.disposeNativeCalls;

    AdManager().personalisationRevision.value =
        AdManager().personalisationRevision.value + 1;
    await tester.pump();

    expect(adapter.disposeNativeCalls, greaterThan(disposedBefore),
        reason: 'M1: the real widget listener must dispose the mounted '
            'instance — its personalised ad has no verified consent basis');
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 2,
        reason: 'a fresh load must replace the dropped instance');
  });

  testWidgets('NativeAdWidget in a custom RawView without MediaQuery',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      tester.view.reset();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    Widget rawView(Widget child) => RawView(
        view: tester.view,
        child: Directionality(textDirection: TextDirection.ltr, child: child));

    await tester.pumpWidget(
        rawView(const SizedBox(width: 300, child: NativeAdWidget())),
        wrapWithView: false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull, reason: 'bounded parent');
    expect(adapter.loadNativeCalls, 1);

    await tester.pumpWidget(rawView(const Row(children: [NativeAdWidget()])),
        wrapWithView: false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull, reason: 'unbounded parent, View width');
    final below = tester.element(find.descendant(
        of: find.byType(NativeAdWidget),
        matching: find.byType(VisibilityDetector)));
    expect(MediaQuery.maybeOf(below), isNotNull,
        reason: "AppLovin's native view calls MediaQuery.of");
  });

  testWidgets('NativeAdWidget mounts without a MaterialApp above it',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(width: 300, child: NativeAdWidget()),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(adapter.loadNativeCalls, 1);
  });

  testWidgets('NativeAdWidget directly in a Row does not throw',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(const Row(children: [NativeAdWidget()])));
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(adapter.loadNativeCalls, 1);
  });

  testWidgets('renders an empty box when the SDK is not initialised',
      (tester) async {
    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pumpAndSettle();

    expect(find.byType(NativeAdWidget), findsOneWidget);
    final size = tester.getSize(find.byType(NativeAdWidget));
    expect(size.height, 0,
        reason: 'uninitialised native ad must collapse to zero height');
  });

  testWidgets('mounts and disposes without throwing', (tester) async {
    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pumpAndSettle();

    await tester.pumpWidget(host(const SizedBox()));
    await tester.pumpAndSettle();

    expect(find.byType(NativeAdWidget), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // T65 — before the keyed refactor, two simultaneous NativeAdWidgets on
  // AdMob shared one adapter-level NativeAd/AdSlot/BannerListenables bundle:
  // google_mobile_ads would throw "This AdWidget is already in the Widget
  // tree" once both mounted the same underlying ad. This fake adapter
  // doesn't reproduce that exact platform-channel crash, but it does prove
  // the widget layer now generates independent keys and independent state.
  testWidgets(
      'two simultaneous NativeAdWidgets on AdMob get independent slots, '
      'no crash', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(const SingleChildScrollView(
      child: Column(
        children: [NativeAdWidget(), NativeAdWidget()],
      ),
    )));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(NativeAdWidget), findsNWidgets(2));
    expect(adapter.nativeListenablesByKey.length, 2,
        reason:
            'each widget instance must get its own BannerListenables, not share one');
    expect(adapter.loadNativeCalls, 2,
        reason: 'each widget triggers its own load');
    expect(tester.takeException(), isNull);

    // One instance finishing loading must not affect the other.
    adapter.nativeListenablesByKey.values.first.isLoaded.value = true;
    await tester.pump();
    final loadedStates =
        adapter.nativeListenablesByKey.values.map((l) => l.isLoaded.value);
    expect(loadedStates, containsAllInOrder([true, false]),
        reason: 'flipping one instance loaded must not flip the other');
    expect(tester.takeException(), isNull);
  });

  group('T239 — runtime native configuration reload', () {
    late _NativeCountingAdapter adapter;

    setUp(() {
      adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
    });

    tearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugCanRequestAds = true;
      AdManager().debugVipManager = null;
      AdManager().debugConnectivityChanged(true);
    });

    test('reload-decision helper detects only factoryId/templateType changes',
        () {
      expect(
        NativeAdWidget.debugConfigChanged(
          const NativeAdWidget(factoryId: 'a'),
          const NativeAdWidget(factoryId: 'b'),
        ),
        isTrue,
      );
      expect(
        NativeAdWidget.debugConfigChanged(
          const NativeAdWidget(templateType: TemplateType.small),
          const NativeAdWidget(templateType: TemplateType.medium),
        ),
        isTrue,
      );
      expect(
        NativeAdWidget.debugConfigChanged(
          const NativeAdWidget(factoryId: 'a'),
          const NativeAdWidget(factoryId: 'a', height: 420),
        ),
        isFalse,
        reason: 'height is Flutter layout only; it must not replace the native ad',
      );
    });

    testWidgets('AdMob factoryId A→B disposes and reloads exactly once using B',
        (tester) async {
      final factoryId = ValueNotifier<String>('a');
      await tester.pumpWidget(host(ValueListenableBuilder<String>(
        valueListenable: factoryId,
        builder: (context, value, _) => NativeAdWidget(factoryId: value),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.requestedFactoryIds, ['a']);
      final disposesAfterInitialMount = adapter.disposeNativeCalls;

      factoryId.value = 'b';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.requestedFactoryIds, ['a', 'b']);
      expect(adapter.loadNativeCalls, 2,
          reason: 'one initial load + exactly one replacement load');
      expect(adapter.disposeNativeCalls, disposesAfterInitialMount + 1,
          reason: 'old native instance must be disposed before replacement');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AdMob templateType small→medium disposes and reloads exactly once',
        (tester) async {
      final template = ValueNotifier<TemplateType>(TemplateType.small);
      await tester.pumpWidget(host(ValueListenableBuilder<TemplateType>(
        valueListenable: template,
        builder: (context, value, _) => NativeAdWidget(templateType: value),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.requestedTemplateTypes, [TemplateType.small]);
      final disposesAfterInitialMount = adapter.disposeNativeCalls;

      template.value = TemplateType.medium;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.requestedTemplateTypes,
          [TemplateType.small, TemplateType.medium]);
      expect(adapter.loadNativeCalls, 2);
      expect(adapter.disposeNativeCalls, disposesAfterInitialMount + 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unchanged AdMob config rebuilds without reload', (tester) async {
      final tick = ValueNotifier<int>(0);
      await tester.pumpWidget(host(ValueListenableBuilder<int>(
        valueListenable: tick,
        builder: (context, _, _) =>
            const NativeAdWidget(factoryId: 'same'),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      final disposesAfterInitialMount = adapter.disposeNativeCalls;

      tick.value++;
      await tester.pump();
      tick.value++;
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.requestedFactoryIds, ['same']);
      expect(adapter.disposeNativeCalls, disposesAfterInitialMount);
    });

    testWidgets(
        'rapid AdMob A→B→C rebuilds never replay stale config and end at C',
        (tester) async {
      final factoryId = ValueNotifier<String>('a');
      await tester.pumpWidget(host(ValueListenableBuilder<String>(
        valueListenable: factoryId,
        builder: (context, value, _) => NativeAdWidget(factoryId: value),
      )));
      await tester.pump(const Duration(milliseconds: 50));

      // Coalesced parent updates before one frame: Flutter delivers only the
      // latest widget config to didUpdateWidget, so no stale B request exists.
      factoryId.value = 'b';
      factoryId.value = 'c';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.requestedFactoryIds, ['a', 'c']);
      expect(adapter.lastRequestedFactoryId, 'c');
      expect(adapter.loadNativeCalls, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dispose during AdMob config reload is safe', (tester) async {
      final factoryId = ValueNotifier<String>('a');
      await tester.pumpWidget(host(ValueListenableBuilder<String>(
        valueListenable: factoryId,
        builder: (context, value, _) => NativeAdWidget(factoryId: value),
      )));
      await tester.pump(const Duration(milliseconds: 50));

      factoryId.value = 'b';
      await tester.pump();
      await tester.pumpWidget(host(const SizedBox()));
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(NativeAdWidget), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'config change while consent blocked waits; reopening loads latest config',
        (tester) async {
      AdManager().debugCanRequestAds = false;
      final factoryId = ValueNotifier<String>('a');
      await tester.pumpWidget(host(ValueListenableBuilder<String>(
        valueListenable: factoryId,
        builder: (context, value, _) => NativeAdWidget(factoryId: value),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 0);

      factoryId.value = 'b';
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 0,
          reason: 'config change cannot bypass the consent gate');

      AdManager().debugCanRequestAds = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.requestedFactoryIds, ['b'],
          reason: 'gate reopen must load current config, never stale A');
    });

    testWidgets(
        'config change while offline waits; reconnect loads latest config',
        (tester) async {
      AdManager().debugReconnectDebounce = Duration.zero;
      AdManager().debugConnectivityChanged(false);
      final factoryId = ValueNotifier<String>('a');
      await tester.pumpWidget(host(ValueListenableBuilder<String>(
        valueListenable: factoryId,
        builder: (context, value, _) => NativeAdWidget(factoryId: value),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 0);

      factoryId.value = 'b';
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 0,
          reason: 'config change cannot bypass the offline gate');

      AdManager().debugConnectivityChanged(true);
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump();
      await tester.pump();

      expect(adapter.requestedFactoryIds, ['b']);
    });

    testWidgets(
        'AppLovin ignores factory/template changes but custom builder rebuilds',
        (tester) async {
      AdManager().debugConfig = _appLovinConfig;
      final custom = ValueNotifier<bool>(false);
      await tester.pumpWidget(host(ValueListenableBuilder<bool>(
        valueListenable: custom,
        builder: (context, second, _) => NativeAdWidget(
          factoryId: second ? 'b' : 'a',
          templateType:
              second ? TemplateType.medium : TemplateType.small,
          customNativeAdBuilder: (context) => SizedBox(
            key: Key(second ? 'applovin-layout-b' : 'applovin-layout-a'),
            child: const MaxNativeAdTitleView(),
          ),
        ),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      final disposesAfterInitialMount = adapter.disposeNativeCalls;
      expect(find.byKey(const Key('applovin-layout-a')), findsOneWidget);

      custom.value = true;
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('applovin-layout-b')), findsOneWidget,
          reason: 'pure-Dart builder update must rebuild Flutter layout');
      expect(adapter.loadNativeCalls, 0,
          reason: 'AppLovin native loads on mount, never preloadNative');
      expect(adapter.disposeNativeCalls, disposesAfterInitialMount,
          reason: 'AdMob-only config changes must not tear down AppLovin view');
      expect(tester.takeException(), isNull);
    });
  });

  // T73 — templateType/height configuration.
  group('templateType / height (T73)', () {
    setUp(() {
      AdManager().debugSetAdapter(_NativeCountingAdapter());
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
    });
    tearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    testWidgets('default (no params) keeps the original 320 height',
        (tester) async {
      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.getSize(find.byType(NativeAdWidget)).height, 320);
    });

    testWidgets('templateType: small renders at the compact 90 height',
        (tester) async {
      await tester.pumpWidget(
          host(const NativeAdWidget(templateType: TemplateType.small)));
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.getSize(find.byType(NativeAdWidget)).height, 90);
    });

    testWidgets('explicit height overrides the templateType default',
        (tester) async {
      await tester.pumpWidget(host(
          const NativeAdWidget(templateType: TemplateType.small, height: 120)));
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.getSize(find.byType(NativeAdWidget)).height, 120,
          reason: 'an explicit height must win over the templateType default');
    });

    testWidgets('AdMob: templateType is threaded through to the adapter',
        (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      await tester.pumpWidget(
          host(const NativeAdWidget(templateType: TemplateType.small)));
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.lastRequestedTemplateType, TemplateType.small);
    });
  });

  group('T228 — custom native layout', () {
    setUp(() {
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
    });
    tearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    testWidgets(
        'AdMob factoryId opt-in is forwarded; default remains null for zero '
        'behavior change', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.lastRequestedFactoryId, isNull,
          reason: 'without opt-in, the existing NativeTemplateStyle path '
              'must remain byte-for-byte behaviorally unchanged');

      await tester.pumpWidget(host(const SizedBox()));
      await tester.pump();
      AdManager().debugResetNativeCooldown();
      await tester.pumpWidget(
          host(const NativeAdWidget(factoryId: 'customNativeAd')));
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.lastRequestedFactoryId, 'customNativeAd');
    });

    test('rejects an empty AdMob factoryId at the public boundary', () {
      expect(() => NativeAdWidget(factoryId: ''), throwsAssertionError);
    });

    testWidgets(
        'AppLovin custom builder renders host content plus the SDK-owned '
        'AdOptions attribution overlay — host cannot omit it', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _appLovinConfig;

      await tester.pumpWidget(host(NativeAdWidget(
        customNativeAdBuilder: (context) => const Center(
          key: Key('host-custom-native-layout'),
          child: MaxNativeAdTitleView(),
        ),
      )));
      await tester.pump(const Duration(milliseconds: 50));

      expect(
          find.byKey(const Key('host-custom-native-layout')), findsOneWidget,
          reason: 'the host-supplied builder must actually be used');
      expect(find.byType(MaxNativeAdOptionsView), findsOneWidget,
          reason: 'the SDK overlays attribution itself — the host builder '
              'above never referenced MaxNativeAdOptionsView at all');
      final hostRect = tester
          .getRect(find.byKey(const Key('host-custom-native-layout')));
      final badgeRect = tester.getRect(find.byType(MaxNativeAdOptionsView));
      expect(hostRect.overlaps(badgeRect), isFalse,
          reason: 'the SDK must reserve the badge square itself, not trust '
              'the host layout to leave top-right space voluntarily');
    });

    testWidgets(
        'AppLovin falls back to the standard compliant layout when the '
        'declared height leaves no room for the attribution overlay',
        (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _appLovinConfig;

      await tester.pumpWidget(host(NativeAdWidget(
        height: 16, // below kMinNativeAdAttributionSize
        customNativeAdBuilder: (context) => const SizedBox(
          key: Key('should-not-render-custom-layout'),
        ),
      )));
      await tester.pump(const Duration(milliseconds: 50));

      expect(
          find.byKey(const Key('should-not-render-custom-layout')),
          findsNothing,
          reason: 'too small for the badge — custom builder must be ignored');
      expect(find.byType(MaxNativeAdTitleView), findsOneWidget,
          reason: 'standard AppLovin layout is the fail-safe fallback');
      expect(find.byType(MaxNativeAdOptionsView), findsOneWidget,
          reason: 'fallback must still carry mandatory attribution');
    });
  });

  testWidgets('repeated rebuilds trigger exactly one AdMob native load',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));

    for (var i = 0; i < 5; i++) {
      AdManager().initRevision.value = AdManager().initRevision.value + 1;
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 50));

    expect(adapter.loadNativeCalls, 1,
        reason: 'native ad loads once despite repeated rebuilds');
    expect(tester.takeException(), isNull);
  });

  testWidgets('AppLovin provider never calls preloadNative (loads on mount)',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));

    expect(adapter.loadNativeCalls, 0,
        reason: 'AppLovin MaxNativeAdView loads itself on mount');
    expect(tester.takeException(), isNull);
  });

  // Audit round 42, BLOCKER (codex, independently verified) — AppLovin's
  // native-ad integration guide requires MaxNativeAdOptionsView (the
  // privacy-information/AdChoices-equivalent icon) somewhere in the custom
  // layout the package owns. Without it, every AppLovin native ad impression
  // is policy-non-compliant, unconditionally, on both platforms.
  testWidgets(
      'AppLovin native ad layout includes the mandatory privacy '
      'information view (MaxNativeAdOptionsView)', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(MaxNativeAdOptionsView), findsOneWidget,
        reason: 'AppLovin policy requires the privacy-information view to '
            'be present in every native ad layout the package renders');
  });

  testWidgets(
      'T257: AdMob native forwards active to its loading ShimmerView when the '
      'host flips it to false after mount', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    final active = ValueNotifier<bool>(true);
    addTearDown(active.dispose);
    await tester.pumpWidget(host(ValueListenableBuilder<bool>(
      valueListenable: active,
      builder: (context, isActive, _) => NativeAdWidget(active: isActive),
    )));
    await tester.pump(const Duration(milliseconds: 50));

    var shimmers = tester.widgetList<ShimmerView>(find.byType(ShimmerView));
    expect(shimmers.length, 1, reason: 'loading AdMob native shows one shimmer');
    expect(shimmers.every((s) => s.active), isTrue);

    active.value = false;
    await tester.pump();

    shimmers = tester.widgetList<ShimmerView>(find.byType(ShimmerView));
    expect(shimmers.length, 1,
        reason: 'still loading, so the AdMob placeholder stays mounted');
    expect(shimmers.every((s) => !s.active), isTrue,
        reason: 'a hidden tab must not keep animating its native placeholder');
  });

  testWidgets(
      'T257: AppLovin native forwards active to loading ShimmerViews when the '
      'host flips it to false after mount', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    final active = ValueNotifier<bool>(true);
    addTearDown(active.dispose);
    await tester.pumpWidget(host(ValueListenableBuilder<bool>(
      valueListenable: active,
      builder: (context, isActive, _) => NativeAdWidget(active: isActive),
    )));
    await tester.pump(const Duration(milliseconds: 50));

    var shimmers = tester.widgetList<ShimmerView>(find.byType(ShimmerView));
    expect(shimmers, isNotEmpty, reason: 'loading native must show shimmer');
    expect(shimmers.every((s) => s.active), isTrue);

    active.value = false;
    await tester.pump();

    shimmers = tester.widgetList<ShimmerView>(find.byType(ShimmerView));
    expect(shimmers, isNotEmpty,
        reason: 'still loading, so the placeholder stays mounted');
    expect(shimmers.every((s) => !s.active), isTrue,
        reason: 'a hidden tab must not keep animating its placeholder');
  });

  testWidgets('AppLovin native controller refresh remounts the plugin view',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    final controller = InlineAdController();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      controller.dispose();
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(NativeAdWidget(controller: controller)));
    await tester.pump(const Duration(milliseconds: 50));
    final firstViewState = tester.state(find.byType(MaxNativeAdView));

    AdManager().debugResetNativeCooldown();
    controller.refresh();
    await tester.pump();

    final replacementState = tester.state(find.byType(MaxNativeAdView));
    expect(identical(firstViewState, replacementState), isFalse);
    expect(adapter.disposeNativeCalls, 1);
    expect(tester.takeException(), isNull);
  });

  // Round-44 audit fix — a live native ad used to stay mounted and visible
  // underneath an App Open ad (its own adapter doc comment admitted native
  // was "never hidden the way banner/mrec are hidden"). `AdManager
  // .nativeVisible(key)` now drives the widget the same way `bannerVisible`
  // already does for BannerAdWidget.
  group('Round 44 — App Open hides native ad', () {
    testWidgets('AppLovin native view collapses while nativeVisible is false',
        (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _appLovinConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(MaxNativeAdView), findsOneWidget,
          reason: 'sanity — mounted normally with no fullscreen ad up');

      final l = adapter.nativeListenablesByKey.values.first;
      l.visible.value = false; // what setInlineAdsHidden(true) now does
      await tester.pump();

      expect(find.byType(MaxNativeAdView), findsNothing,
          reason: 'THE finding — a native ad drawn on top of an App Open ad '
              'is the placement round 23 already fixed for banner/MREC');

      l.visible.value = true; // App Open dismissed
      await tester.pump();

      expect(find.byType(MaxNativeAdView), findsOneWidget,
          reason: 'and it must come back once the fullscreen ad is gone');
    });

    testWidgets('AdMob native view collapses while nativeVisible is false',
        (tester) async {
      final adapter = _NativeCountingAdapter()
        ..nativeViewToReturn = Container(key: const Key('admob-native-view'));
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));
      adapter.nativeListenablesByKey.values.first.isLoaded.value = true;
      await tester.pump();

      expect(find.byKey(const Key('admob-native-view')), findsOneWidget,
          reason: 'sanity — mounted normally with no fullscreen ad up');

      final l = adapter.nativeListenablesByKey.values.first;
      l.visible.value = false;
      await tester.pump();

      expect(find.byKey(const Key('admob-native-view')), findsNothing,
          reason: 'THE finding — same placement violation as the AppLovin '
              'branch, for the AdMob provider');

      l.visible.value = true;
      await tester.pump();

      expect(find.byKey(const Key('admob-native-view')), findsOneWidget);
    });
  });

  // T62 — MaxNativeAdView "loads on mount" (its own dartdoc, and the
  // comment above) only works if it actually GETS mounted. _NativeContainer
  // gated `child()` behind `isLoaded`, but `isLoaded` is only ever flipped
  // true BY MaxNativeAdView's own onAdLoadedCallback — a callback that can
  // never fire if the widget carrying it is never built. AppLovin's
  // preloadNative() is a documented no-op, so nothing else can break this
  // cycle: native ads would never load on AppLovin, ever, in production.
  testWidgets(
      'AppLovin native view actually mounts on its own so it CAN load '
      '(not stuck behind its own isLoaded gate)', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    // Deliberately NOT touching adapter.native.isLoaded — that's the whole
    // point: in real production nothing else ever sets it, so MaxNativeAdView
    // must mount on its own merit, before any load ever completes.
    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(MaxNativeAdView), findsOneWidget,
        reason: 'MaxNativeAdView must mount on its own so its own '
            'onAdLoadedCallback can ever fire — gating it behind isLoaded '
            'is a deadlock: nothing else can ever set isLoaded true');
  });

  testWidgets('AppLovin native load error retries immediately on reconnect', (
    tester,
  ) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    AdManager().debugReconnectDebounce = Duration.zero;
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugConnectivityChanged(true);
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.nativeListenablesByKey, hasLength(1));
    final failedBundle = adapter.nativeListenablesByKey.values.single;
    final failedViewElement = tester.element(find.byType(MaxNativeAdView));

    AdManager().debugConnectivityChanged(false);
    failedBundle.hasError.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.nativeListenablesByKey.values.single, same(failedBundle));

    AdManager().debugConnectivityChanged(true);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    await tester.pump();

    expect(adapter.nativeListenablesByKey, hasLength(1));
    expect(
      adapter.nativeListenablesByKey.values.single,
      isNot(same(failedBundle)),
      reason: 'failed AppLovin native bundle must be replaced on reconnect',
    );
    expect(
      adapter.nativeListenablesByKey.values.single.hasError.value,
      isFalse,
    );
    expect(
      tester.element(find.byType(MaxNativeAdView)),
      isNot(same(failedViewElement)),
      reason: 'replacement bundle must mount a fresh platform view',
    );
    expect(tester.getSize(find.byType(NativeAdWidget)).height, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('healthy AppLovin native is left alone on reconnect', (
    tester,
  ) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugReconnectDebounce = Duration.zero;
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugConnectivityChanged(true);
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    final healthyBundle = adapter.nativeListenablesByKey.values.single;
    healthyBundle.isLoaded.value = true;

    AdManager().debugConnectivityChanged(false);
    AdManager().debugConnectivityChanged(true);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    await tester.pump();

    expect(adapter.nativeListenablesByKey.values.single, same(healthyBundle));
    expect(adapter.disposeNativeCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native ad collapses offline and reloads on reconnect',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    AdManager().debugReconnectDebounce = Duration.zero;
    AdManager().debugConnectivityChanged(false); // go offline
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugConnectivityChanged(true);
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 0, reason: 'offline → no native load');

    AdManager().debugConnectivityChanged(true);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    await tester.pump();
    expect(adapter.loadNativeCalls, 1, reason: 'reconnect → native reloads');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'round-29 audit (MINOR): a load failure retries after backoff '
      'instead of staying blank for the widget\'s lifetime', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 1);

    // The native ad fails to load.
    adapter.nativeListenablesByKey.values.first.hasError.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 1, reason: 'no retry yet — too soon');

    // `tester.pump(duration)` fast-forwards the fake Timer clock but not
    // real wall-clock `DateTime.now()`, which the adapter-level load
    // cooldown (separate from this retry timer) reads — reset it to
    // simulate the real time that would have also elapsed by the time a
    // 30s retry timer fires for real.
    AdManager().debugResetNativeCooldown();
    await tester.pump(const Duration(seconds: 31));
    expect(adapter.loadNativeCalls, 2,
        reason: 'must retry after backoff instead of staying blank until '
            'the widget is disposed and recreated');
    expect(tester.takeException(), isNull);
  });

  // Independent audit 2026-12-14: with a permanent no-fill the 30 s retry
  // disposed the bundle each time (dropping the slot backoff and the 5 s
  // cooldown), so a mounted native sent ~110 requests an hour.
  testWidgets('permanent no-fill backs off instead of retrying every 30 s',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugCanRequestAds = true;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 1);

    // Every load fails: flag the current bundle a moment after each request.
    for (var minute = 0; minute < 30; minute++) {
      for (final b in adapter.nativeListenablesByKey.values) {
        b.hasError.value = true;
      }
      await tester.pump(const Duration(seconds: 60));
    }

    expect(adapter.loadNativeCalls, lessThanOrEqualTo(8),
        reason: '30 min of permanent no-fill used to mean ~60 requests; '
            'the retry must back off (30 s, 60 s, 120 s, ... capped)');
    expect(adapter.loadNativeCalls, greaterThan(2),
        reason: 'it must still keep retrying');
  });

  // Independent audit 2026-12-14: a FAILED native whose tab goes inactive stayed
  // registered, so the adapter's resume/reconnect recovery re-requested it
  // while hidden.
  testWidgets('a failed native that becomes inactive is dropped from the '
      'adapter so recovery cannot reload it while hidden', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugCanRequestAds = true;
    });
    final active = ValueNotifier<bool>(true);
    addTearDown(active.dispose);
    await tester.pumpWidget(host(ValueListenableBuilder<bool>(
      valueListenable: active,
      builder: (_, isActive, _) => NativeAdWidget(active: isActive),
    )));
    await tester.pump(const Duration(milliseconds: 50));
    adapter.nativeListenablesByKey.values.single.hasError.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.nativeListenablesByKey, hasLength(1));

    active.value = false;
    await tester.pump();

    expect(adapter.nativeListenablesByKey, isEmpty,
        reason: 'the failed key must be unregistered so recovery skips it');
    active.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.nativeListenablesByKey, hasLength(1),
        reason: 'becoming active again must load it');
  });

  // Review 2026-12-14: while another route covers the widget the retry waits;
  // once it is uncovered the reload must come within seconds, not after a whole
  // extra backoff period.
  testWidgets('a retry deferred by a covering route reloads soon after the '
      'route is popped', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugCanRequestAds = true;
    });
    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navKey,
      navigatorObservers: [adRouteObserver],
      home: const Scaffold(body: NativeAdWidget()),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 1);

    adapter.nativeListenablesByKey.values.single.hasError.value = true;
    await tester.pump(const Duration(seconds: 10));
    navKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('covering'))));
    await tester.pump(const Duration(seconds: 25)); // timer fires while covered
    expect(adapter.loadNativeCalls, 1, reason: 'no request while covered');

    navKey.currentState!.pop();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 6));
    expect(adapter.loadNativeCalls, 2,
        reason: 'reloads within a few seconds of being uncovered');
  });

  testWidgets('a successful load resets the retry backoff to 30 s', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugCanRequestAds = true;
    });
    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));

    // Two failures: the delays grow to 30 s then 60 s.
    adapter.nativeListenablesByKey.values.single.hasError.value = true;
    await tester.pump(const Duration(seconds: 31));
    adapter.nativeListenablesByKey.values.single.hasError.value = true;
    await tester.pump(const Duration(seconds: 61));
    final afterTwo = adapter.loadNativeCalls;

    // The next load succeeds, then fails again: back to a 30 s retry.
    final b = adapter.nativeListenablesByKey.values.single;
    b.isLoaded.value = true;
    await tester.pump();
    b.isLoaded.value = false;
    b.hasError.value = true;
    await tester.pump(const Duration(seconds: 31));
    expect(adapter.loadNativeCalls, afterTwo + 1,
        reason: 'after a success the next retry is the first-level 30 s again');
  });

  // L-02: a retry timer whose error already cleared is stale and must not count
  // as a retry, or the next real failure backs off longer than it should.
  testWidgets('a stale retry timer does not lengthen the next backoff',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugCanRequestAds = true;
    });
    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    final bundle = adapter.nativeListenablesByKey.values.single;

    // First failure arms a 30 s retry timer.
    bundle.hasError.value = true;
    await tester.pump(const Duration(seconds: 5));
    // The ad recovers by itself before that timer fires.
    bundle.hasError.value = false;
    bundle.isLoaded.value = true;
    await tester.pump(const Duration(seconds: 30));
    final afterStale = adapter.loadNativeCalls;

    // A fresh failure must retry after the first-level 30 s again.
    bundle.isLoaded.value = false;
    bundle.hasError.value = true;
    await tester.pump(const Duration(seconds: 31));
    expect(adapter.loadNativeCalls, afterStale + 1,
        reason: 'the stale timer must not have counted as a retry (that would '
            'make this one wait 60 s)');
  });

  testWidgets(
      'round-31 audit (MAJOR): the retry-after-backoff mechanism survives '
      'a consent-gate dispose/revive cycle, not just the widget\'s own '
      'initState lifetime', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugCanRequestAds = true;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 1);

    // Revive cycle: gate closes (disposeNativeInstance drops the bundle —
    // and with it the OLD `nativeHasError` notifier), then reopens (a
    // BRAND NEW bundle/notifier is created on the next access).
    AdManager().debugCanRequestAds = false;
    await tester.pumpAndSettle();
    expect(adapter.nativeListenablesByKey, isEmpty);
    AdManager().debugResetNativeCooldown();
    AdManager().debugCanRequestAds = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 2, reason: 'sanity: revive reloaded');

    // Fail on the NEW (post-revive) notifier.
    adapter.nativeListenablesByKey.values.single.hasError.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 2, reason: 'no retry yet — too soon');

    AdManager().debugResetNativeCooldown();
    await tester.pump(const Duration(seconds: 31));

    expect(adapter.loadNativeCalls, 3,
        reason: 'the retry listener must be subscribed to the POST-REVIVE '
            'notifier — if it is still attached to the notifier from '
            'before the revive, this failure is never observed and no '
            'retry ever fires');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'round-38 audit (MAJOR): AppLovin native ad error-retry disposes the '
      'stale bundle so the widget can actually recover, not just re-trigger '
      'a load that a still-true hasError notifier keeps hidden forever',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _appLovinConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.nativeListenablesByKey, isNotEmpty);
    final firstBundle = adapter.nativeListenablesByKey.values.first;

    // The native ad fails to load once (transient no-fill/network blip).
    firstBundle.hasError.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getSize(find.byType(NativeAdWidget)).height, 0,
        reason: 'collapses while hasError is true, same as before the fix');

    AdManager().debugResetNativeCooldown();
    await tester.pump(const Duration(seconds: 31));
    await tester.pump();
    await tester.pump();

    expect(adapter.nativeListenablesByKey, isNotEmpty);
    final rebuiltBundle = adapter.nativeListenablesByKey.values.first;
    expect(identical(rebuiltBundle, firstBundle), isFalse,
        reason: 'the retry must dispose the stale, permanently-errored '
            'bundle and let mount recreate a fresh one — before the fix, '
            'nothing ever disposed it, so the same stuck-true hasError '
            'notifier lived on forever and the widget stayed blank');
    expect(rebuiltBundle.hasError.value, isFalse);
    expect(tester.getSize(find.byType(NativeAdWidget)).height, greaterThan(0),
        reason: 'AppLovin native ad recovers and renders again after retry');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a stale retry timer from an earlier failure must not dispose a native '
      'ad that has since recovered', (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
    });

    final controller = InlineAdController();
    await tester.pumpWidget(host(NativeAdWidget(controller: controller)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 1);

    // A: the first load fails and arms the 30s retry timer.
    adapter.nativeListenablesByKey.values.single.hasError.value = true;
    await tester.pump(const Duration(milliseconds: 50));

    // The host refreshes by hand well before that timer fires, and B loads.
    AdManager().debugResetNativeCooldown();
    controller.refresh();
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.loadNativeCalls, 2, reason: 'sanity: manual refresh reloaded');
    adapter.nativeListenablesByKey.values.single.isLoaded.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    final disposesBefore = adapter.disposeNativeCalls;
    final loadsBefore = adapter.loadNativeCalls;

    // A's stale timer fires. B is healthy, so nothing may be torn down.
    AdManager().debugResetNativeCooldown();
    await tester.pump(const Duration(seconds: 31));

    expect(adapter.disposeNativeCalls, disposesBefore,
        reason: 'the recovered ad must not be disposed by a timer armed for '
            'a failure that no longer applies');
    expect(adapter.loadNativeCalls, loadsBefore,
        reason: 'and no extra request may be issued for it');
    expect(tester.takeException(), isNull);
  });

  testWidgets('VIP active → native ad collapses to empty box, never loads',
      (tester) async {
    final adapter = _NativeCountingAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _admobConfig;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetNativeCooldown();
    AdManager().debugVipManager = _FakeVip(true);
    addTearDown(() {
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager().debugVipManager = null;
    });

    await tester.pumpWidget(host(const NativeAdWidget()));
    await tester.pump(const Duration(milliseconds: 50));

    expect(adapter.loadNativeCalls, 0, reason: 'VIP member → no native load');
    final size = tester.getSize(find.byType(NativeAdWidget));
    expect(size.height, 0,
        reason: 'VIP member must collapse to zero height, like uninitialised');
    expect(tester.takeException(), isNull);
  });

  group('Compliance — "Ad" badge', () {
    testWidgets(
        'AppLovin custom layout shows an "Ad" badge once loaded (compliance)',
        (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _appLovinConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      // Not yet loaded: shimmer placeholder, no "Ad" text yet.
      expect(find.text('Ad'), findsNothing);

      // Simulate MaxNativeAdView's onAdLoadedCallback firing.
      adapter.nativeListenablesByKey.values.single.isLoaded.value = true;
      await tester.pump();

      expect(find.text('Ad'), findsOneWidget,
          reason:
              'AppLovin custom native layout must self-draw an "Ad" compliance badge once loaded');
      expect(adBadgeContrast(tester), greaterThanOrEqualTo(4.5),
          reason: 'A1: the "Ad" badge text must meet WCAG AA (4.5:1)');
      expect(find.bySemanticsLabel('Advertisement'), findsOneWidget,
          reason: 'A2: screen readers must hear "Advertisement", not "Ad"');
    });

    testWidgets(
        'AdMob native branch does not add its own badge (template '
        'auto-draws it, avoiding a double label)', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      adapter.nativeListenablesByKey.values.single.isLoaded.value = true;
      await tester.pump();

      expect(find.text('Ad'), findsNothing,
          reason:
              'AdMob native template already draws its own "Ad"/AdChoices label');
    });
  });

  group(
      'R45-02 — AppLovin native click after widget disposal (audit round '
      '45)', () {
    // codex exec (round-45 independent audit) found this: unlike
    // onAdRevenuePaidCallback (round-33 fix, R33-03), onAdClickedCallback
    // had no `isNativeInstanceDisposed` check, so a click callback that
    // arrives after the user has already navigated away (widget disposed,
    // instanceKey tombstoned) was still recorded against the shared
    // click/invalid-traffic counters and emitted through eventSink — and,
    // if the adapter had since been reinitialised, could be misattributed
    // to a brand-new session. Needs a *real* AppLovinAdapter, not the
    // lightweight `_NativeCountingAdapter` fake used elsewhere in this
    // file, because the guard is specifically `adapter is AppLovinAdapter
    // && adapter.isNativeInstanceDisposed(instanceKey)`.
    testWidgets(
        'a click callback delivered after the widget (and its native '
        'instance) is disposed is neither recorded nor emitted',
        (tester) async {
      final bridge = FakeAppLovinBridge();
      final adapter = AppLovinAdapter(bridge: bridge);
      expect(
        await adapter.initialize(_appLovinConfig,
            consent: const AdConsent(hasUserConsent: true)),
        isTrue,
      );
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _appLovinConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        adapter.dispose();
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      final listener =
          tester.widget<MaxNativeAdView>(find.byType(MaxNativeAdView)).listener;
      expect(listener, isNotNull);

      // Unmount — same as navigating away from the screen. This tombstones
      // the widget's instanceKey on the real adapter.
      await tester.pumpWidget(host(const SizedBox()));
      await tester.pump();
      expect(find.byType(NativeAdWidget), findsNothing);

      final events = <Object>[];
      adapter.eventSink = events.add;

      // The platform side queued this click before dispose and delivers it
      // late — the exact race R45-02 fixed.
      listener!.onAdClickedCallback(MaxAd(
          'native-id',
          'NATIVE',
          null,
          'net',
          '',
          0.0,
          'exact',
          'cid',
          'dsp',
          '',
          0,
          MaxAdWaterfallInfo('', '', const [], 0),
          null,
          null));

      expect(events, isEmpty,
          reason: 'a click for an already-disposed native instance must '
              'not be recorded or emitted — the instance no longer exists '
              'and, if the adapter has since been reinitialised, must not '
              'be misattributed to a new session');
      expect(tester.takeException(), isNull);
    });

    // Round-46 audit fix (R46-03, codex) — R45-02's `isNativeInstanceDisposed`
    // guard is a per-`AppLovinAdapter`-instance tombstone set: after
    // `AdManager.destroy()` + a fresh `initialize()`, a late callback still
    // carrying the OLD widget's instanceKey finds an EMPTY tombstone set on
    // the NEW adapter and would pass that check — landing on, and
    // contaminating, a brand-new SDK session. Simulates that swap directly
    // (without a full destroy()/re-init cycle) by installing a second real
    // adapter after capturing the listener, the same way a real
    // destroy()+initialize() would replace `AdManager().adapter`.
    testWidgets(
        'a click callback whose adapter has since been replaced (destroy + '
        're-init) is neither recorded nor emitted on the new adapter',
        (tester) async {
      final oldBridge = FakeAppLovinBridge();
      final oldAdapter = AppLovinAdapter(bridge: oldBridge);
      expect(
        await oldAdapter.initialize(_appLovinConfig,
            consent: const AdConsent(hasUserConsent: true)),
        isTrue,
      );
      AdManager().debugSetAdapter(oldAdapter);
      AdManager().debugConfig = _appLovinConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();

      final newBridge = FakeAppLovinBridge();
      final newAdapter = AppLovinAdapter(bridge: newBridge);
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        oldAdapter.dispose();
        newAdapter.dispose();
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      final listener =
          tester.widget<MaxNativeAdView>(find.byType(MaxNativeAdView)).listener;
      expect(listener, isNotNull);

      // Simulates AdManager.destroy() + a fresh initialize(): the global
      // adapter is now a DIFFERENT AppLovinAdapter instance that never knew
      // about this widget's instanceKey — its tombstone set is empty.
      expect(
        await newAdapter.initialize(_appLovinConfig,
            consent: const AdConsent(hasUserConsent: true)),
        isTrue,
      );
      AdManager().debugSetAdapter(newAdapter);

      final oldEvents = <Object>[];
      oldAdapter.eventSink = oldEvents.add;
      final newEvents = <Object>[];
      newAdapter.eventSink = newEvents.add;

      // A click the OLD adapter's platform side queued before the swap,
      // delivered late.
      listener!.onAdClickedCallback(MaxAd(
          'native-id',
          'NATIVE',
          null,
          'net',
          '',
          0.0,
          'exact',
          'cid',
          'dsp',
          '',
          0,
          MaxAdWaterfallInfo('', '', const [], 0),
          null,
          null));

      expect(newEvents, isEmpty,
          reason: 'the new adapter never registered this instanceKey, so '
              'its own isNativeInstanceDisposed check alone would wrongly '
              'pass this late callback through — it must be rejected '
              'because AdManager().adapter is no longer the adapter this '
              'listener was built for');
      expect(oldEvents, isEmpty);
      expect(tester.takeException(), isNull);
    });

    // Round-65 audit fix — R46-03's `capturedAdapter` identity check was
    // only ever applied to onAdClickedCallback/onAdRevenuePaidCallback.
    // onAdLoadedCallback/onAdLoadFailedCallback still went straight to
    // `AdManager().adapter` — after a destroy()+re-init swap, that's a
    // DIFFERENT AppLovinAdapter instance whose native registry has never
    // heard of this widget's instanceKey, so `adapter.native(instanceKey)`
    // doesn't hit the disposed-sentinel throw the old comment relied on —
    // it silently creates a brand-new live entry in the NEW adapter's
    // registry, keyed by an instance that no longer belongs to it.
    testWidgets(
        'a load callback whose adapter has since been replaced (destroy + '
        're-init) does not contaminate the new adapter with a stray entry',
        (tester) async {
      final oldBridge = FakeAppLovinBridge();
      final oldAdapter = AppLovinAdapter(bridge: oldBridge);
      expect(
        await oldAdapter.initialize(_appLovinConfig,
            consent: const AdConsent(hasUserConsent: true)),
        isTrue,
      );
      AdManager().debugSetAdapter(oldAdapter);
      AdManager().debugConfig = _appLovinConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();

      final newBridge = FakeAppLovinBridge();
      final newAdapter = AppLovinAdapter(bridge: newBridge);
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        oldAdapter.dispose();
        newAdapter.dispose();
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      final listener =
          tester.widget<MaxNativeAdView>(find.byType(MaxNativeAdView)).listener;
      expect(listener, isNotNull);
      final instanceKey =
          tester.state<State<NativeAdWidget>>(find.byType(NativeAdWidget));

      expect(
        await newAdapter.initialize(_appLovinConfig,
            consent: const AdConsent(hasUserConsent: true)),
        isTrue,
      );
      AdManager().debugSetAdapter(newAdapter);

      // A load result the OLD adapter's platform side queued before the
      // swap, delivered late.
      listener!.onAdLoadedCallback(MaxAd(
          'native-id',
          'NATIVE',
          null,
          'net',
          '',
          0.0,
          'exact',
          'cid',
          'dsp',
          '',
          0,
          MaxAdWaterfallInfo('', '', const [], 0),
          null,
          null));

      // `native(key)` creates-on-demand: if the callback above already
      // planted a live, isLoaded=true entry for this instanceKey in the
      // NEW adapter's registry, this fetch returns that SAME contaminated
      // entry. If the callback was correctly rejected, this creates a
      // fresh, untouched one instead.
      expect(newAdapter.native(instanceKey).isLoaded.value, isFalse,
          reason: 'a late onAdLoadedCallback for an instanceKey the new '
              'adapter never registered must not create a live, '
              'isLoaded=true entry for it — that entry would never be '
              'cleaned up (this widget will call disposeNativeInstance on '
              'whatever adapter is current when IT disposes, but this '
              'stray entry belongs to a session it was never part of)');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'a load-failed callback whose adapter has since been replaced '
        '(destroy + re-init) does not contaminate the new adapter with a '
        'stray entry', (tester) async {
      final oldBridge = FakeAppLovinBridge();
      final oldAdapter = AppLovinAdapter(bridge: oldBridge);
      expect(
        await oldAdapter.initialize(_appLovinConfig,
            consent: const AdConsent(hasUserConsent: true)),
        isTrue,
      );
      AdManager().debugSetAdapter(oldAdapter);
      AdManager().debugConfig = _appLovinConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();

      final newBridge = FakeAppLovinBridge();
      final newAdapter = AppLovinAdapter(bridge: newBridge);
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        oldAdapter.dispose();
        newAdapter.dispose();
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      final listener =
          tester.widget<MaxNativeAdView>(find.byType(MaxNativeAdView)).listener;
      expect(listener, isNotNull);
      final instanceKey =
          tester.state<State<NativeAdWidget>>(find.byType(NativeAdWidget));

      expect(
        await newAdapter.initialize(_appLovinConfig,
            consent: const AdConsent(hasUserConsent: true)),
        isTrue,
      );
      AdManager().debugSetAdapter(newAdapter);

      // A load failure the OLD adapter's platform side queued before the
      // swap, delivered late.
      listener!.onAdLoadFailedCallback(
          'native-id', MaxError(ErrorCode.values.first, 'no fill', null, null));

      expect(newAdapter.native(instanceKey).hasError.value, isFalse,
          reason: 'a late onAdLoadFailedCallback for an instanceKey the '
              'new adapter never registered must not create a live, '
              'hasError=true entry for it — same contamination risk as '
              'onAdLoadedCallback above');
      expect(tester.takeException(), isNull);
    });
  });

  group('T100 — gate re-check when state changes mid-flight', () {
    testWidgets(
        'consent revoked after the gate passes disposes the mounted instance '
        'immediately, before any in-flight load can land and render',
        (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        AdManager().debugCanRequestAds = true;
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 1,
          reason: 'gate passed while consent was still granted');
      // AppLovin native has no adapter-level "slot" — the widget only ever
      // reads/writes listenables via adapter.native(key). nativeSlotsByKey
      // stays empty on this path; nativeListenablesByKey is the map that
      // actually tracks the mounted instance.
      expect(adapter.nativeListenablesByKey, isNotEmpty);

      // Consent revoked NOW — strictly after the load request already went
      // out. A real ad network's own SDK already dispatched this request
      // with whatever consent state applied at THAT moment; revoking
      // consent afterwards cannot un-send it. Audit fix: the widget no
      // longer waits for that in-flight load to land and render anyway — it
      // reactively disposes its mounted instance the moment the gate closes.
      AdManager().debugCanRequestAds = false;
      await tester.pump();

      expect(adapter.nativeListenablesByKey, isEmpty,
          reason: 'disposeNativeInstance must run as soon as the gate closes');
      expect(tester.getSize(find.byType(NativeAdWidget)).height, 0,
          reason: 'widget collapses immediately, not just once a still-'
              'in-flight load happens to land');
    });

    testWidgets(
        'a later consent revoke does not stop a SUBSEQUENT rebuild from '
        'requesting a fresh load either — the gate is re-evaluated fresh '
        'on the retry path, it is just never revoked once already granted',
        (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = false; // starts WITHOUT consent
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        AdManager().debugCanRequestAds = true;
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 0,
          reason: 'no consent yet — must not load');
      expect(tester.getSize(find.byType(NativeAdWidget)).height, 0);

      // Consent granted later; a rebuild (route change, parent setState,
      // ...) is what actually re-runs the gate — confirms the retry path
      // in build() does re-check every condition fresh, not just cache the
      // first failure forever.
      AdManager().debugCanRequestAds = true;
      await tester.pumpWidget(host(const NativeAdWidget(key: Key('rebuilt'))));
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 1,
          reason: 'the gate must be re-evaluated once consent is granted');
    });

    testWidgets(
        'consent revoked while mounted disposes the instance and collapses; '
        'reopening reloads a fresh one', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        AdManager().debugCanRequestAds = true;
      });

      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 1);
      final listenables = adapter.nativeListenablesByKey.values.single;
      listenables.isLoaded.value = true;
      listenables.visible.value = true;
      listenables.adSize.value = const Size(300, 250);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(NativeAdWidget)).height, greaterThan(0),
          reason: 'loaded native ad is visible before consent is revoked');

      AdManager().debugCanRequestAds = false;
      await tester.pumpAndSettle();

      expect(adapter.nativeListenablesByKey, isEmpty,
          reason: 'disposeNativeInstance must run as soon as the gate closes');
      expect(tester.getSize(find.byType(NativeAdWidget)).height, 0,
          reason: 'mounted native ad collapses immediately on consent '
              'revoke, not just when it happens to unmount');

      // The per-widget 30s throttle is keyed by `this` and survived the
      // dispose above (it isn't part of consent state) — reset it here the
      // same way a real 30s wait would, so the reload assertion below is
      // isolated to the consent-gate behavior under test.
      AdManager().debugResetNativeCooldown();
      AdManager().debugCanRequestAds = true;
      // Not pumpAndSettle: the reloaded native ad goes back through the
      // placeholder shimmer, which animates forever.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 2,
          reason: 'reopening the gate re-triggers a fresh load');
    });
  });

  group('T154 — active (IndexedStack visibility)', () {
    // The actual bug: a native ad mounted on a hidden IndexedStack tab
    // loaded (and counted an impression for) content nobody ever saw.
    // Mirrors MrecAdWidget's identical test for the identical gap.
    testWidgets(
        'mounting directly with active:false never loads, flipping to true '
        'afterward loads it for the first time', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      final active = ValueNotifier<bool>(false);
      await tester.pumpWidget(host(ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (context, isActive, _) => NativeAdWidget(active: isActive),
      )));
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 0,
          reason: 'a widget that starts inactive must never load an ad it '
              'was never allowed to show in the first place — the T154 '
              'bug this test pins');

      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 1,
          reason: 'switching to active must load it for the first time');
    });

    // Codex re-review (P2) of the first version of this fix: the retry-
    // after-failure timer used to early-return while inactive, skipping the
    // dispose+reset it must always do — leaving the bundle stuck
    // `_allowed == true` + errored forever, so reactivating the widget
    // later never loaded anything again (didUpdateWidget's own retry only
    // fires on `!_allowed.value`).
    testWidgets(
        'a load failure while hidden still resets so reactivating later '
        'retries, instead of staying blank forever', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      final active = ValueNotifier<bool>(true);
      await tester.pumpWidget(host(ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (context, isActive, _) => NativeAdWidget(active: isActive),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 1);

      // The load fails, then the tab is hidden before the 30s retry timer
      // fires.
      adapter.nativeListenablesByKey.values.first.hasError.value = true;
      active.value = false;
      await tester.pump(const Duration(milliseconds: 50));

      AdManager().debugResetNativeCooldown();
      await tester.pump(const Duration(seconds: 31));
      expect(adapter.loadNativeCalls, 1,
          reason: 'still hidden — must not reload while nobody can see it');

      // Tab becomes visible again — the bundle must have been reset by the
      // timer above (even though it skipped the reload itself), or this
      // never recovers.
      active.value = true;
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 2,
          reason: 'T154 (codex re-review) — reactivating must retry, not '
              'stay stuck errored forever because the retry timer fired '
              'while hidden');
      expect(tester.takeException(), isNull);
    });

    // Codex re-review (P1) of the second version of this fix: consent-reopen/
    // personalisation-withdrawn/build's own retry all defer the actual
    // _initNative() call through addPostFrameCallback, checking `active` only
    // at SCHEDULE time — a parent rebuild can flip it to hidden before the
    // callback actually FIRES, one or more frames later.
    testWidgets(
        'a deferred reload scheduled while active must not fire once the '
        'tab has since become hidden', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        AdManager().debugCanRequestAds = true;
      });

      final active = ValueNotifier<bool>(true);
      await tester.pumpWidget(host(ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (context, isActive, _) => NativeAdWidget(active: isActive),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 1);

      // Close the gate (disposes the instance, _allowed → false), then
      // reopen it — _onCanRequestAdsChanged sees widget.active == true right
      // now and schedules a post-frame reload.
      AdManager().debugCanRequestAds = false;
      await tester.pump(const Duration(milliseconds: 50));
      AdManager().debugCanRequestAds = true;

      // The tab is hidden before that scheduled callback actually runs.
      active.value = false;
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 1,
          reason: 'T154 (codex re-review, P1) — the deferred reload must '
              'recheck active at fire time, not just when it was scheduled, '
              'or a hidden tab still loads (and counts an impression for) '
              'an ad nobody sees');
      expect(tester.takeException(), isNull);
    });

    // Codex re-review (P1) of the third version of this fix: a queued
    // post-frame reload (scheduled while `_allowed` was false) can be
    // overtaken by `didUpdateWidget` firing a SYNCHRONOUS `_initNative()`
    // earlier in the same frame — ANY parent rebuild re-triggers
    // didUpdateWidget, not just an active flip. Without a guard, both calls
    // pass every gate and the real provider load fires twice for one
    // transition (double impression/request — an ad-network policy risk).
    testWidgets(
        'a post-frame reload racing a synchronous didUpdateWidget reload '
        'must only load once', (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
        AdManager().debugCanRequestAds = true;
      });

      final rebuildTick = ValueNotifier<int>(0);
      await tester.pumpWidget(host(ValueListenableBuilder<int>(
        valueListenable: rebuildTick,
        // Deliberately NOT const: a canonicalized const widget is
        // `identical()` across rebuilds, so Flutter's Element.update skips
        // `didUpdateWidget` entirely — this test needs a genuinely new
        // instance each rebuild, exactly like the real IndexedStack demo's
        // `NativeAdWidget(active: _tabIndex == 1)` is.
        builder: (context, tick, _) => NativeAdWidget(active: tick >= 0),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(adapter.loadNativeCalls, 1);

      // Close then reopen the gate: _onCanRequestAdsChanged schedules a
      // post-frame _initNative() (still `_allowed == false` at this point).
      AdManager().debugCanRequestAds = false;
      await tester.pump(const Duration(milliseconds: 50));
      AdManager().debugCanRequestAds = true;

      // Before that scheduled callback fires, an unrelated parent rebuild
      // hands this State a brand new NativeAdWidget instance (active still
      // true) — didUpdateWidget fires SYNCHRONOUSLY, during this same
      // frame's build phase, i.e. strictly before the post-frame callback.
      rebuildTick.value++;
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 2,
          reason: 'T154 (codex re-review, P1) — exactly one real reload for '
              'one gate-reopen event: didUpdateWidget\'s synchronous reload '
              'must win and the already-queued post-frame callback must '
              'back off once `_allowed` is already true, not double-load');
      expect(tester.takeException(), isNull);
    });

    testWidgets('active:true (the default) behaves exactly as before',
        (tester) async {
      final adapter = _NativeCountingAdapter();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _admobConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      addTearDown(() {
        AdManager().debugSetAdapter(null);
        AdManager().debugConfig = null;
      });

      await tester.pumpWidget(host(const NativeAdWidget(active: true)));
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('T107 — placement', () {
    test('defaults to AdPlacement.unspecified', () {
      const widget = NativeAdWidget();
      expect(widget.placement, AdPlacement.unspecified);
    });

    test('accepts a custom placement', () {
      const widget = NativeAdWidget(placement: AdPlacement.shop);
      expect(widget.placement, AdPlacement.shop);
    });
  });

  group('T236 Flight Recorder visibility evidence', () {
    late _NativeCountingAdapter adapter;
    late AdFlightRecorder recorder;

    setUp(() {
      adapter = _NativeCountingAdapter();
      recorder = AdFlightRecorder();
      AdManager().debugSetAdapter(adapter);
      AdManager().debugConfig = _appLovinConfig;
      AdManager().debugCanRequestAds = true;
      AdManager().debugResetNativeCooldown();
      AdManager.debugForceSkipRealAppLovinNativeView = true;
      AdManager().enableFlightRecorder(recorder);
    });

    tearDown(() {
      AdManager().disableFlightRecorder();
      AdManager().debugSetAdapter(null);
      AdManager().debugConfig = null;
      AdManager.debugForceSkipRealAppLovinNativeView = false;
    });

    testWidgets('visible transition records native bounds and placement, '
        'and scrolling away records nativeHidden', (tester) async {
      final controller = ScrollController();
      await tester.pumpWidget(MaterialApp(
        navigatorObservers: [adRouteObserver],
        home: Scaffold(
          body: SingleChildScrollView(
            controller: controller,
            child: const Column(children: [
              SizedBox(height: 100, child: Text('spacer')),
              SizedBox(
                width: 320,
                child: NativeAdWidget(placement: AdPlacement.home),
              ),
              SizedBox(height: 1000),
            ]),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(recorder.entries, isEmpty,
          reason: 'loading ShimmerView is not a real provider impression');

      await tester.runAsync(() async {
        adapter.nativeListenablesByKey.values.single.isLoaded.value = true;
        for (var i = 0; i < 100; i++) {
          if (recorder.entries.any((e) => e.label == 'nativeVisible')) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();

      expect(recorder.entries, isNotEmpty);
      final visible =
          recorder.entries.firstWhere((e) => e.label == 'nativeVisible');
      expect(visible.slotType, 'native');
      expect(visible.placement, 'home');
      expect(visible.viewabilityFraction, greaterThan(0));
      expect(visible.widthPx, greaterThan(0));
      expect(await verifyFlightRecorderChain(recorder.entries), isTrue);

      await tester.runAsync(() async {
        controller.jumpTo(1000);
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 10));
          if (recorder.entries.any((e) => e.label == 'nativeHidden')) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

      expect(recorder.entries.any((e) => e.label == 'nativeHidden'), isTrue);
      expect(await verifyFlightRecorderChain(recorder.entries), isTrue);
    });

    testWidgets('same visible state dedups to one nativeVisible entry',
        (tester) async {
      await tester.pumpWidget(host(const SizedBox(
        width: 320,
        child: NativeAdWidget(),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        adapter.nativeListenablesByKey.values.single.isLoaded.value = true;
        for (var i = 0; i < 100; i++) {
          if (recorder.entries.any((e) => e.label == 'nativeVisible')) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();

      expect(recorder.entries.where((e) => e.label == 'nativeVisible'),
          hasLength(1));
    });

    testWidgets('mounted native reload closes old visible creative and records '
        'the replacement as a new visible interval', (tester) async {
      AdManager().debugConfig = _admobConfig;
      adapter.nativeViewToReturn = const SizedBox(
        key: Key('t236-loaded-native'),
      );
      final factoryId = ValueNotifier<String>('a');
      addTearDown(factoryId.dispose);

      await tester.pumpWidget(host(ValueListenableBuilder<String>(
        valueListenable: factoryId,
        builder: (context, id, _) => NativeAdWidget(factoryId: id),
      )));
      await tester.pump(const Duration(milliseconds: 50));

      await tester.runAsync(() async {
        adapter.nativeListenablesByKey.values.single.isLoaded.value = true;
        for (var i = 0; i < 100; i++) {
          if (recorder.entries.any((e) => e.label == 'nativeVisible')) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

      await tester.runAsync(() async {
        factoryId.value = 'b';
        await tester.pump();
        for (var i = 0; i < 100; i++) {
          if (recorder.entries.any((e) => e.label == 'nativeHidden')) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

      // didUpdateWidget disposed the old adapter bundle and created a fresh
      // one for factoryId B; mark only that replacement loaded.
      final replacement = adapter.nativeListenablesByKey.values.single;
      await tester.runAsync(() async {
        replacement.isLoaded.value = true;
        for (var i = 0; i < 300; i++) {
          if (recorder.entries
                  .where((e) => e.label == 'nativeVisible')
                  .length ==
              2) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });

      expect(
        recorder.entries
            .where((e) => e.label.startsWith('native'))
            .map((e) => e.label)
            .toList(),
        ['nativeVisible', 'nativeHidden', 'nativeVisible'],
      );
      expect(await verifyFlightRecorderChain(recorder.entries), isTrue);
    });

    testWidgets('disabled recorder leaves native loading unchanged',
        (tester) async {
      AdManager().disableFlightRecorder();
      AdManager().debugConfig = _admobConfig;
      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pump(const Duration(milliseconds: 50));

      expect(adapter.loadNativeCalls, 1);
      final detector =
          tester.widget<VisibilityDetector>(find.byType(VisibilityDetector));
      expect(detector.onVisibilityChanged, isNull,
          reason: 'zero overhead: VisibilityDetector is mounted but disabled '
              '(null callback = no observation/timer overhead)');
      expect(AdManager().flightRecorder, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('enabling recorder after mount updates detector callback '
        'without remounting subtree', (tester) async {
      AdManager().disableFlightRecorder();
      AdManager().debugConfig = _admobConfig;
      final rebuildTick = ValueNotifier<int>(0);
      addTearDown(rebuildTick.dispose);

      await tester.pumpWidget(host(ValueListenableBuilder<int>(
        valueListenable: rebuildTick,
        // Deliberately NOT const: a canonicalised const widget is identical
        // across parent rebuilds, so Flutter skips updating this element and
        // `_NativeAdWidgetState.build()` would never re-read flightRecorder.
        builder: (context, _, _) => NativeAdWidget(),
      )));
      await tester.pump(const Duration(milliseconds: 50));

      final detectorBefore =
          tester.widget<VisibilityDetector>(find.byType(VisibilityDetector));
      expect(detectorBefore.onVisibilityChanged, isNull);
      final elementBefore = tester.element(find.byType(NativeAdWidget));

      final recorder = AdFlightRecorder();
      AdManager().enableFlightRecorder(recorder);
      // Trigger a host layout rebuild so build() picks up the newly-assigned
      // flightRecorder wrapper properties (since the detector sits OUTSIDE
      // the widget's internal initRevision builder).
      rebuildTick.value++;
      await tester.pump();

      final detectorAfter =
          tester.widget<VisibilityDetector>(find.byType(VisibilityDetector));
      expect(detectorAfter.onVisibilityChanged, isNotNull,
          reason: 'detector callback must now be active');
      final elementAfter = tester.element(find.byType(NativeAdWidget));
      expect(identical(elementBefore, elementAfter), isTrue,
          reason: 'root type stays VisibilityDetector, so the platform view '
              'subtree is never torn down and remounted');
    });

    testWidgets('disposing before a queued visibility callback cannot write '
        'an orphan nativeHidden or throw', (tester) async {
      await tester.pumpWidget(host(const NativeAdWidget()));
      await tester.pumpWidget(host(const SizedBox()));
      final countAfterDispose = recorder.entries.length;
      await tester.pump(const Duration(milliseconds: 100));

      expect(recorder.entries, hasLength(countAfterDispose),
          reason: 'the mounted guard rejects any post-dispose callback');
      expect(recorder.entries.where((e) => e.label == 'nativeHidden'), isEmpty,
          reason: 'never-visible unmount must not create an orphan close');
      expect(tester.takeException(), isNull);
    });

    // T241 — mirrors BannerAdWidget/MrecAdWidget's own T241 test: unmounting
    // a widget that was last known visible must close the evidence interval
    // instead of leaving the chain's last entry dangling as "still visible".
    testWidgets('T241: unmount while visible records exactly one nativeHidden',
        (tester) async {
      await tester.pumpWidget(host(const SizedBox(
        width: 320,
        child: NativeAdWidget(placement: AdPlacement.home),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        adapter.nativeListenablesByKey.values.single.isLoaded.value = true;
        for (var i = 0; i < 100; i++) {
          if (recorder.entries.any((e) => e.label == 'nativeVisible')) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
      expect(recorder.entries.where((e) => e.label == 'nativeVisible'),
          hasLength(1));

      await tester.runAsync(() async {
        await tester.pumpWidget(host(const SizedBox()));
        for (var i = 0; i < 100; i++) {
          if (recorder.entries.any((e) => e.label == 'nativeHidden')) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump(const Duration(milliseconds: 50));

      expect(recorder.entries.where((e) => e.label == 'nativeHidden'),
          hasLength(1),
          reason: 'dispose closes the visible evidence interval exactly once');
      expect(recorder.entries.last.label, 'nativeHidden');
      expect(await verifyFlightRecorderChain(recorder.entries), isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}

/// Fake VipManager whose `isActive` is fixed — the only member AdManager
/// reads for gating (`_isVipMember => _vipManager?.isActive ?? false`).
class _FakeVip implements VipManager {
  _FakeVip(this._active);
  final bool _active;

  @override
  bool get isActive => _active;

  @override
  ValueListenable<bool> get activeListenable => ValueNotifier<bool>(_active);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
