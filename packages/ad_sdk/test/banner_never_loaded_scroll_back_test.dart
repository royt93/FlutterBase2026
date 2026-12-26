// An AdMob BannerAdWidget without a `houseAd` that the app scrolls out of view
// is disposed and (before the fix) rendered nothing (0x0). A zero-area box is
// never reported visible again, so scrolling back did not request a new banner.
// Reproduced on a TECNO KJ7: 0 requests on return before the fix, 1 after.
//
// Only a stay away of about a second or more shows it, and VisibilityDetector
// must run with its default 500 ms update interval (as in an app), which is why
// the older banner_reinit tests (a ~100 ms stay, interval zero) stayed green on
// the old code. Counts load requests exactly. With a houseAd the box keeps a
// size and the reload only needed a scheduled frame.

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
    // Without [fillsLoads] isLoaded stays false: the banner keeps its shimmer.
    if (fillsLoads) {
      banner(key).isLoaded.value = true;
      banner(key).adSize.value = const Size(468, 60);
    }
  }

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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AdPreferences.resetForTest();
    messenger.setMockMethodCallHandler(alChannel, (call) async => null);
    messenger.setMockMethodCallHandler(gmaChannel, (call) async => null);
    VisibilityDetectorController.instance.updateInterval = const Duration(
      milliseconds: 500,
    );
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
    for (var i = 0; i < ms ~/ 250; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  Widget host(ScrollController controller, {HouseAdItem? houseAd}) =>
      MaterialApp(
        navigatorObservers: [adRouteObserver],
        home: Scaffold(
          appBar: AppBar(title: const Text('scroll host')),
          body: SingleChildScrollView(
            controller: controller,
            child: Column(
              children: [
                BannerAdWidget(houseAd: houseAd, houseAdDelay: Duration.zero),
                const SizedBox(height: 2400),
              ],
            ),
          ),
        ),
      );

  /// Mounts the banner, scrolls it out of view, waits [awayMs], scrolls back
  /// and waits for the 5 s return-reload delay. Returns requests made [awayMs]
  /// later, i.e. after coming back.
  Future<({int load, int away, int back})> scrollAwayAndBack(
    WidgetTester tester,
    _Adapter adapter, {
    HouseAdItem? houseAd,
    bool drag = false,
    int awayMs = 3000,
  }) async {
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetBannerCooldown();
    AdManager().debugConnectivityReady = false;
    AdManager().debugConnectivityChanged(true);
    AdManager().debugVipManager = _FakeVip();
    AdManager().debugConfig = _config;
    AdManager().debugSetAdapter(adapter);
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(host(controller, houseAd: houseAd));
    await pumpFor(tester, 3000);
    final load = adapter.loadBannerCalls;
    expect(load, 1, reason: 'precondition: requested once on first mount');

    if (drag) {
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -3000),
      );
    } else {
      controller.jumpTo(controller.position.maxScrollExtent);
    }
    await pumpFor(tester, awayMs);
    expect(
      find.byType(BannerAdWidget, skipOffstage: false),
      findsOneWidget,
      reason: 'precondition: still mounted, only off screen',
    );
    final away = adapter.loadBannerCalls;

    AdManager().debugResetBannerCooldown();
    if (drag) {
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, 3000),
      );
    } else {
      controller.jumpTo(0);
    }
    await pumpFor(tester, 10000);
    final back = adapter.loadBannerCalls;

    // Unmount and let VisibilityDetector's pending 500 ms timer fire, so it
    // does not outlive the test and stall later tests in this process.
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
    return (load: load, away: away - load, back: back - away);
  }

  testWidgets('a banner that DID load, no houseAd: scrolling back after a '
      'while requests a new banner', (tester) async {
    final adapter = _Adapter()..fillsLoads = true;
    final r = await scrollAwayAndBack(tester, adapter);

    expect(r.away, 0, reason: 'nothing is requested while it is off screen');
    expect(
      r.back,
      1,
      reason:
          'the banner was disposed while away and must be requested again on '
          'return (got ${r.back} requests after coming back)',
    );
  });

  testWidgets('a banner still loading (shimmer), no houseAd: scrolling back '
      'after a while requests a new banner', (tester) async {
    final adapter = _Adapter();
    final r = await scrollAwayAndBack(tester, adapter);

    expect(r.away, 0);
    expect(r.back, 1, reason: 'got ${r.back} requests after coming back');
  });

  testWidgets('a real drag on a phone-sized screen behaves the same', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final adapter = _Adapter()..fillsLoads = true;
    final r = await scrollAwayAndBack(tester, adapter, drag: true);

    expect(r.away, 0);
    expect(r.back, 1, reason: 'got ${r.back} requests after coming back');
  });

  testWidgets('with a houseAd the widget keeps a size, and scrolling back '
      'still requests a new banner', (tester) async {
    final adapter = _Adapter()..fillsLoads = true;
    final r = await scrollAwayAndBack(
      tester,
      adapter,
      houseAd: const HouseAdItem(
        assetPath: 'assets/house_ad.png',
        title: 'house',
      ),
    );

    expect(r.away, 0);
    expect(
      r.back,
      1,
      reason:
          'with a houseAd the box is not 0x0, but no frame was scheduled for '
          'the queued reload (got ${r.back} requests after coming back)',
    );
  });
}
