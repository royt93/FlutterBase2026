// Android 16/17 large-screen readiness (aos17.MD, April 2027 milestone):
// a foldable unfolding, folding back or a window resize must reload the AdMob
// adaptive banner once per settled width (never once per frame) and must flip
// AdaptiveAdSurface between banner and MREC, with no request when the size did
// not really change. Widget tests with a faked window; not a substitute for a
// real foldable.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/core/ad_provider_adapter.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _Adapter implements AdProviderAdapter {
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

  final Map<Object, AdSlot> _slots = {};
  final Map<Object, BannerListenables> _listenables = {};
  bool fillsLoads = false;
  int loadBannerCalls = 0;
  final List<double> widthsPx = [];

  @override
  AdSlot bannerSlot(Object key) =>
      _slots.putIfAbsent(key, () => AdSlot(type: AdSlotType.banner));
  @override
  Iterable<AdSlot> get bannerSlots => _slots.values;
  @override
  BannerListenables banner(Object key) => _listenables.putIfAbsent(
    key,
    () => BannerListenables(
      isLoaded: ValueNotifier<bool>(false),
      hasError: ValueNotifier<bool>(false),
      adSize: ValueNotifier<Size?>(null),
      autoRefreshEnabled: ValueNotifier<bool>(true),
      visible: ValueNotifier<bool>(true),
    ),
  );
  @override
  bool bannerRoutePaused(Object key) => false;
  @override
  void setBannerRoutePaused(Object key, bool paused) {}
  @override
  ValueNotifier<Object?> appLovinBannerAdViewId(Object key) =>
      ValueNotifier<Object?>(null);
  @override
  void disposeBannerInstance(Object key) {
    _slots.remove(key);
    _listenables.remove(key);
  }

  @override
  String get tag => 'counting';
  @override
  AdEventSink? eventSink;
  @override
  bool Function() canReload = () => true;

  @override
  Future<bool> initialize(
    AdConfig config, {
    String deviceGaid = '',
    bool isAgeRestrictedUser = false,
    AdConsent? consent,
  }) async => true;

  @override
  Future<void> loadBannerIfNeeded(Object key, double widthPx) async {
    loadBannerCalls++;
    widthsPx.add(widthPx);
    // Without [fillsLoads] isLoaded stays false: the banner keeps its shimmer.
    if (fillsLoads) {
      banner(key).isLoaded.value = true;
      banner(key).adSize.value = const Size(468, 60);
    }
  }

  final Map<Object, AdSlot> _mrecSlots = {};
  final Map<Object, BannerListenables> _mrecListenables = {};
  int loadMrecCalls = 0;

  @override
  AdSlot mrecSlot(Object key) =>
      _mrecSlots.putIfAbsent(key, () => AdSlot(type: AdSlotType.mrec));
  @override
  Iterable<AdSlot> get mrecSlots => _mrecSlots.values;
  @override
  BannerListenables mrec(Object key) => _mrecListenables.putIfAbsent(
    key,
    () => BannerListenables(
      isLoaded: ValueNotifier<bool>(false),
      hasError: ValueNotifier<bool>(false),
      adSize: ValueNotifier<Size?>(null),
      autoRefreshEnabled: ValueNotifier<bool>(true),
      visible: ValueNotifier<bool>(true),
    ),
  );
  @override
  bool mrecRoutePaused(Object key) => false;
  @override
  void setMrecRoutePaused(Object key, bool paused) {}
  @override
  ValueNotifier<Object?> appLovinMrecAdViewId(Object key) =>
      ValueNotifier<Object?>(null);
  @override
  void disposeMrecInstance(Object key) {
    _mrecSlots.remove(key);
    _mrecListenables.remove(key);
  }

  @override
  Future<void> loadMrecIfNeeded(Object key, double widthPx) async {
    loadMrecCalls++;
  }

  @override
  Widget? buildAdmobMrecView(Object key) =>
      const SizedBox(key: ValueKey('fake-mrec-view'), height: 250);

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
  Widget? buildAdmobBannerView(Object key) =>
      const SizedBox(key: ValueKey('fake-banner-view'), height: 60);
  @override
  Future<void> applyConsent(AdConsent consent) async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVip implements VipManager {
  _FakeVip() : activeListenable = ValueNotifier<bool>(false);
  @override
  final ValueNotifier<bool> activeListenable;
  @override
  bool get isActive => false;
  @override
  void dispose() => activeListenable.dispose();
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
  ),
  safety: AdSafetyParams(dryRun: true),
  firstInstallVipGrace: FirstInstallVipGrace.disabled,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const alChannel = MethodChannel('applovin_max');
  const gmaChannel = MethodChannel('plugins.flutter.io/google_mobile_ads');

  const folded = Size(360, 800);
  const unfolded = Size(840, 800);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AdPreferences.resetForTest();
    messenger.setMockMethodCallHandler(alChannel, (call) async => null);
    messenger.setMockMethodCallHandler(gmaChannel, (call) async => null);
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });

  tearDown(() async {
    AdManager.debugAdapterFactory = null;
    await AdManager().destroy();
    AdManager().debugSetAdapter(null);
    AdManager().debugConfig = null;
    AdManager().debugVipManager = null;
    messenger.setMockMethodCallHandler(alChannel, null);
    messenger.setMockMethodCallHandler(gmaChannel, null);
  });

  Future<void> pumpFor(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void arm(_Adapter adapter) {
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetBannerCooldown();
    AdManager().debugConnectivityReady = false;
    AdManager().debugConnectivityChanged(true);
    AdManager().debugVipManager = _FakeVip();
    AdManager().debugConfig = _config;
    AdManager().debugSetAdapter(adapter);
  }

  void setWindow(WidgetTester tester, Size logical) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = logical;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
  }

  testWidgets('banner: unfold then fold back reloads once per settled width', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final adapter = _Adapter()..fillsLoads = true;
    arm(adapter);
    setWindow(tester, folded);

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [adRouteObserver],
        home: const Scaffold(body: Column(children: [BannerAdWidget()])),
      ),
    );
    await pumpFor(tester, 3000);
    expect(adapter.loadBannerCalls, 1, reason: 'one request on first mount');
    expect(adapter.widthsPx.last, 360);

    setWindow(tester, unfolded);
    await pumpFor(tester, 6000);
    expect(adapter.loadBannerCalls, 2, reason: 'unfold reloads exactly once');
    expect(
      adapter.widthsPx.last,
      840,
      reason: 'the adaptive banner is requested at the new, wider width',
    );

    setWindow(tester, folded);
    await pumpFor(tester, 6000);
    expect(
      adapter.loadBannerCalls,
      3,
      reason: 'fold back reloads exactly once',
    );
    expect(adapter.widthsPx.last, 360);

    await unmount(tester);
  });

  testWidgets('banner: a resize that lands back on the same width requests '
      'nothing', (tester) async {
    addTearDown(tester.view.reset);
    final adapter = _Adapter()..fillsLoads = true;
    arm(adapter);
    setWindow(tester, folded);

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [adRouteObserver],
        home: const Scaffold(body: Column(children: [BannerAdWidget()])),
      ),
    );
    await pumpFor(tester, 3000);
    expect(adapter.loadBannerCalls, 1);

    // Unfold and fold back inside the 300 ms settle window.
    setWindow(tester, unfolded);
    await tester.pump(const Duration(milliseconds: 100));
    setWindow(tester, folded);
    await pumpFor(tester, 6000);

    expect(
      adapter.loadBannerCalls,
      1,
      reason: 'the width settled where it started: no wasted request',
    );
    await unmount(tester);
  });

  testWidgets('AdaptiveAdSurface: unfold flips banner to MREC, fold back flips '
      'it again, a settled size never flips twice', (tester) async {
    addTearDown(tester.view.reset);
    final adapter = _Adapter()..fillsLoads = true;
    arm(adapter);
    setWindow(tester, folded);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Column(children: [AdaptiveAdSurface()])),
      ),
    );
    await pumpFor(tester, 1000);
    expect(find.byType(BannerAdWidget), findsOneWidget);
    expect(find.byType(MrecAdWidget), findsNothing);

    setWindow(tester, unfolded);
    await pumpFor(tester, 1000);
    expect(find.byType(MrecAdWidget), findsOneWidget);
    expect(find.byType(BannerAdWidget), findsNothing);

    setWindow(tester, folded);
    await pumpFor(tester, 1000);
    expect(find.byType(BannerAdWidget), findsOneWidget);
    expect(find.byType(MrecAdWidget), findsNothing);

    await unmount(tester);
  });
}
