// L-01 "static page" (review of 3.7.27): when the adapter replaces the isLoaded
// notifier on a reload and NO new visibility callback follows (the widget keeps
// a fixed size and position), the recorder must still close the old visible
// interval and record the reloaded ad. Reproduction attempt only.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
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

  // A fixed box around the widget: the child's own size can change, the box
  // cannot, so VisibilityDetector sees no size or position change.
  Widget host(Widget child, double h) => MaterialApp(
    navigatorObservers: [adRouteObserver],
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: 320, height: h, child: child),
      ),
    ),
  );

  testWidgets('banner: static page reload (fixed box) closes then re-records', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const BannerAdWidget(collapseAnimationDuration: Duration.zero), 120),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final oldNotifier = adapter.bannerByKey.values.single.isLoaded;
    oldNotifier.value = true;
    await settle(tester);
    expect(labels('banner'), ['bannerVisible'], reason: 'precondition');

    AdManager().personalisationRevision.value++;
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final newBundle = adapter.bannerByKey.values.single;
    expect(
      identical(newBundle.isLoaded, oldNotifier),
      isFalse,
      reason: 'sanity: the adapter handed out a NEW isLoaded notifier',
    );

    newBundle.isLoaded.value = true;
    await settle(tester);

    expect(
      labels('banner'),
      ['bannerVisible', 'bannerHidden', 'bannerVisible'],
      reason:
          'old interval closed, reloaded ad recorded (got ${labels('banner')})',
    );
  });

  testWidgets('mrec: static page reload (fixed box) closes then re-records', (
    tester,
  ) async {
    await tester.pumpWidget(host(const MrecAdWidget(), 330));
    await tester.pump(const Duration(milliseconds: 100));
    final oldNotifier = adapter.mrecByKey.values.single.isLoaded;
    oldNotifier.value = true;
    await settle(tester);
    expect(labels('mrec'), ['mrecVisible'], reason: 'precondition');

    AdManager().personalisationRevision.value++;
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final newBundle = adapter.mrecByKey.values.single;
    expect(
      identical(newBundle.isLoaded, oldNotifier),
      isFalse,
      reason: 'sanity: the adapter handed out a NEW isLoaded notifier',
    );

    newBundle.isLoaded.value = true;
    await settle(tester);

    expect(
      labels('mrec'),
      ['mrecVisible', 'mrecHidden', 'mrecVisible'],
      reason:
          'old interval closed, reloaded ad recorded (got ${labels('mrec')})',
    );
  });
}
