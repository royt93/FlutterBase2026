// L-01 — the banner and MREC widgets write `bannerVisible` / `mrecVisible` into
// the flight recorder as soon as `visibleFraction > 0`, without asking whether
// an ad was ever loaded. Native gates this on `nativeIsLoaded` (T236). A shimmer
// placeholder on screen is not an ad impression, so the evidence chain should
// stay empty until the load finishes.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/widget/shimmer_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Never loads on its own: the test flips `isLoaded` by hand.
class _NeverLoadsAdapter implements AdProviderAdapter {
  @override
  final AdSlot appOpenSlot = AdSlot(type: AdSlotType.appOpen);
  @override
  final AdSlot interstitialSlot = AdSlot(type: AdSlotType.interstitial);
  @override
  final AdSlot rewardedSlot = AdSlot(type: AdSlotType.rewarded);
  @override
  final AdSlot rewardedInterstitialSlot = AdSlot(
    type: AdSlotType.rewardedInterstitial,
  );

  final Map<Object, AdSlot> bannerSlotsByKey = {};
  final Map<Object, BannerListenables> bannerByKey = {};
  final Map<Object, AdSlot> mrecSlotsByKey = {};
  final Map<Object, BannerListenables> mrecByKey = {};

  BannerListenables _listenables() => BannerListenables(
    isLoaded: ValueNotifier<bool>(false),
    hasError: ValueNotifier<bool>(false),
    adSize: ValueNotifier<Size?>(null),
    autoRefreshEnabled: ValueNotifier<bool>(true),
    visible: ValueNotifier<bool>(true),
  );

  @override
  AdSlot bannerSlot(Object key) =>
      bannerSlotsByKey.putIfAbsent(key, () => AdSlot(type: AdSlotType.banner));
  @override
  Iterable<AdSlot> get bannerSlots => bannerSlotsByKey.values;
  @override
  BannerListenables banner(Object key) =>
      bannerByKey.putIfAbsent(key, _listenables);
  @override
  void disposeBannerInstance(Object key) {
    bannerSlotsByKey.remove(key);
    bannerByKey.remove(key);
  }

  @override
  AdSlot mrecSlot(Object key) =>
      mrecSlotsByKey.putIfAbsent(key, () => AdSlot(type: AdSlotType.mrec));
  @override
  Iterable<AdSlot> get mrecSlots => mrecSlotsByKey.values;
  @override
  BannerListenables mrec(Object key) =>
      mrecByKey.putIfAbsent(key, _listenables);
  @override
  void disposeMrecInstance(Object key) {
    mrecSlotsByKey.remove(key);
    mrecByKey.remove(key);
  }

  @override
  String get tag => 'never-loads';
  @override
  Future<void> loadBannerIfNeeded(Object key, double widthPx) async {}
  @override
  Future<void> loadMrecIfNeeded(Object key, double widthPx) async {}
  @override
  Future<void> preloadBanner(Object key) async {}
  @override
  Future<void> preloadMrec(Object key) async {}
  @override
  Future<void> loadInterstitial() async {}
  @override
  Future<void> loadRewarded() async {}
  @override
  Future<void> loadRewardedInterstitial() async {}
  @override
  Future<void> loadAppOpen({void Function(bool)? onAdLoaded}) async {}
  @override
  Widget? buildAdmobBannerView(Object key) => null;
  @override
  Widget? buildAdmobMrecView(Object key) => null;
  final ValueNotifier<Object?> appLovinAdViewId = ValueNotifier<Object?>(null);
  @override
  ValueListenable<Object?> appLovinMrecAdViewId(Object key) => appLovinAdViewId;
  @override
  void setMrecRoutePaused(Object key, bool paused) {}
  @override
  void applyConsent(AdConsent consent) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _config = AdConfig(
  provider: AdProvider.admob,
  admob: AdMobConfig(
    bannerId: 'ca-app-pub-3940256099942544/6300978111',
    interstitialId: 'ca-app-pub-3940256099942544/1033173712',
    appOpenId: 'ca-app-pub-3940256099942544/9257395921',
    rewardedId: 'ca-app-pub-3940256099942544/5224354917',
    mrecId: 'ca-app-pub-3940256099942544/2247696110',
  ),
);

void main() {
  late _NeverLoadsAdapter adapter;
  late AdFlightRecorder recorder;

  setUp(() {
    adapter = _NeverLoadsAdapter();
    recorder = AdFlightRecorder();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugConfig = _config;
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetBannerCooldown();
    AdManager().debugResetMrecCooldown();
    AdManager().enableFlightRecorder(recorder);
  });

  tearDown(() {
    AdManager().disableFlightRecorder();
    AdManager().debugSetAdapter(null);
    AdManager().debugConfig = null;
  });

  Widget host(Widget child) => MaterialApp(
    navigatorObservers: [adRouteObserver],
    home: Scaffold(
      body: Center(child: SizedBox(width: 320, child: child)),
    ),
  );

  /// The recorder write goes through an async queue (it reads the TCF string),
  /// so give it real time to land before asserting that nothing was written.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  List<String> labels(String prefix) => recorder.entries
      .map((e) => e.label)
      .where((l) => l.startsWith(prefix))
      .toList();

  testWidgets('banner: a shimmer on screen is not recorded as bannerVisible '
      'before any ad loaded', (tester) async {
    await tester.pumpWidget(
      host(const BannerAdWidget(collapseAnimationDuration: Duration.zero)),
    );
    await settle(tester);

    expect(
      adapter.bannerByKey.values.single.isLoaded.value,
      isFalse,
      reason: 'sanity: nothing has loaded',
    );
    expect(
      find.byType(ShimmerView),
      findsWidgets,
      reason: 'sanity: a shimmer placeholder is on screen',
    );
    expect(
      labels('banner'),
      isEmpty,
      reason: 'no ad was ever shown, so no visibility evidence should exist',
    );
  });

  testWidgets('banner: the visible entry appears once the ad has loaded', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const BannerAdWidget(collapseAnimationDuration: Duration.zero)),
    );
    await tester.pump(const Duration(milliseconds: 100));

    adapter.bannerByKey.values.single.isLoaded.value = true;
    await settle(tester);

    expect(
      labels('banner'),
      contains('bannerVisible'),
      reason: 'control: once an ad is loaded and on screen it is recorded',
    );
  });

  testWidgets('mrec: a shimmer on screen is not recorded as mrecVisible '
      'before any ad loaded', (tester) async {
    await tester.pumpWidget(host(const MrecAdWidget()));
    await settle(tester);

    expect(
      adapter.mrecByKey.values.single.isLoaded.value,
      isFalse,
      reason: 'sanity: nothing has loaded',
    );
    expect(
      find.byType(ShimmerView),
      findsWidgets,
      reason: 'sanity: a shimmer placeholder is on screen',
    );
    expect(
      labels('mrec'),
      isEmpty,
      reason: 'no ad was ever shown, so no visibility evidence should exist',
    );
  });

  testWidgets('mrec: the visible entry appears once the ad has loaded', (
    tester,
  ) async {
    await tester.pumpWidget(host(const MrecAdWidget()));
    await tester.pump(const Duration(milliseconds: 100));

    adapter.mrecByKey.values.single.isLoaded.value = true;
    await settle(tester);

    expect(
      labels('mrec'),
      contains('mrecVisible'),
      reason: 'control: once an ad is loaded and on screen it is recorded',
    );
  });

  // Guard (3.7.27 review, finding 2; not red on the old code): the isLoaded
  // notifier is replaced when the widget disposes and re-requests its ad. The
  // recorder must follow it: close the old visible interval, record a new one.
  testWidgets('banner: a reload replaces the notifier and the recorder follows '
      'it (hidden, then visible again)', (tester) async {
    await tester.pumpWidget(
      host(const BannerAdWidget(collapseAnimationDuration: Duration.zero)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    adapter.bannerByKey.values.single.isLoaded.value = true;
    await settle(tester);
    expect(labels('banner'), ['bannerVisible']);

    AdManager().personalisationRevision.value++;
    await tester.pump(const Duration(milliseconds: 100));
    await settle(tester);
    expect(
      labels('banner'),
      ['bannerVisible', 'bannerHidden'],
      reason: 'the old ad is gone, so its visible interval must be closed',
    );

    adapter.bannerByKey.values.single.isLoaded.value = true;
    await settle(tester);
    expect(labels('banner'), [
      'bannerVisible',
      'bannerHidden',
      'bannerVisible',
    ], reason: 'the reloaded ad must be recorded when it loads');
  });

  testWidgets('mrec: a reload replaces the notifier and the recorder follows '
      'it (hidden, then visible again)', (tester) async {
    await tester.pumpWidget(host(const MrecAdWidget()));
    await tester.pump(const Duration(milliseconds: 100));
    adapter.mrecByKey.values.single.isLoaded.value = true;
    await settle(tester);
    expect(labels('mrec'), ['mrecVisible']);

    AdManager().personalisationRevision.value++;
    await tester.pump(const Duration(milliseconds: 100));
    await settle(tester);
    expect(labels('mrec'), ['mrecVisible', 'mrecHidden']);

    adapter.mrecByKey.values.single.isLoaded.value = true;
    await settle(tester);
    expect(labels('mrec'), ['mrecVisible', 'mrecHidden', 'mrecVisible']);
  });
}
