// T306 — an AdMob MrecAdWidget without a `houseAd` that VisibilityDetector hid
// (scrolled away) was disposed and rendered nothing (0x0), so it was never
// reported visible again and not reloaded on scroll-back, whether it had loaded
// or was still loading. Fixed with a kept full-width frame plus a scheduled
// frame for the deferred reload. A houseAd keeps a size and is the control.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/core/ad_provider_adapter.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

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

  final Map<Object, AdSlot> _slots = {};
  bool failLoads = false;
  bool fillsLoads = false;
  int loadMrecCalls = 0;
  int disposeMrecCalls = 0;
  final Map<Object, AdSlot> _mrecSlots = {};
  final Map<Object, BannerListenables> _mrecListenables = {};

  @override
  AdSlot bannerSlot(Object key) =>
      _slots.putIfAbsent(key, () => AdSlot(type: AdSlotType.banner));
  @override
  Iterable<AdSlot> get bannerSlots => _slots.values;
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
  void disposeMrecInstance(Object key) {
    disposeMrecCalls++;
    _mrecSlots.remove(key);
    _mrecListenables.remove(key);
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
  Future<void> loadMrecIfNeeded(Object key, double widthPx) async {
    loadMrecCalls++;
    // Never fills: isLoaded stays false. With [failLoads] the request also
    // reports an error, as a real no-fill does.
    if (failLoads) mrec(key).hasError.value = true;
    if (fillsLoads) {
      mrec(key).isLoaded.value = true;
      mrec(key).adSize.value = const Size(300, 250);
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
  Widget? buildAdmobMrecView(Object key) =>
      const SizedBox(key: ValueKey('fake-mrec-view'), height: 250);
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
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });

  tearDown(() async {
    VisibilityDetectorController.instance.updateInterval = const Duration(
      milliseconds: 500,
    );
    AdManager.debugAdapterFactory = null;
    await AdManager().destroy();
    AdManager().debugSetAdapter(null);
    AdManager().debugConfig = null;
    AdManager().debugVipManager = null;
    messenger.setMockMethodCallHandler(alChannel, null);
    messenger.setMockMethodCallHandler(gmaChannel, null);
  });

  Widget host(ScrollController controller, {HouseAdItem? houseAd}) =>
      MaterialApp(
        navigatorObservers: [adRouteObserver],
        home: Scaffold(
          body: SingleChildScrollView(
            controller: controller,
            child: Column(
              children: [
                MrecAdWidget(houseAd: houseAd, houseAdDelay: Duration.zero),
                const SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> scrollAwayAndBack(
    WidgetTester tester,
    ScrollController controller,
    _NeverLoadsAdapter adapter, {
    HouseAdItem? houseAd,
  }) async {
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetMrecCooldown();
    AdManager().debugConnectivityReady = false;
    AdManager().debugConnectivityChanged(true);
    AdManager().debugVipManager = _FakeVip();
    AdManager().debugConfig = _config;
    AdManager().debugSetAdapter(adapter);

    await tester.pumpWidget(host(controller, houseAd: houseAd));
    await settle(tester);
    expect(
      adapter.loadMrecCalls,
      1,
      reason: 'precondition: requested once on first mount',
    );

    controller.jumpTo(controller.position.maxScrollExtent);
    await settle(tester);
    expect(
      find.byType(MrecAdWidget, skipOffstage: false),
      findsOneWidget,
      reason: 'precondition: still mounted, only off screen',
    );

    AdManager().debugResetMrecCooldown();
    controller.jumpTo(0);
    await settle(tester);
    // Past the 5 s return-reload delay, so a deferred reload would show up.
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
  }

  testWidgets('a MREC that DID fill, no houseAd: scrolling back requests a '
      'new MREC', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final adapter = _NeverLoadsAdapter()..fillsLoads = true;
    await scrollAwayAndBack(tester, controller, adapter);

    expect(
      adapter.loadMrecCalls,
      2,
      reason:
          'a MREC that had loaded is disposed while away and collapses to '
          '0x0, so it is not requested again (got ${adapter.loadMrecCalls} '
          'requests in total)',
    );
  });

  testWidgets('control: with a houseAd the widget keeps a size and scrolling '
      'back requests a new MREC', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final adapter = _NeverLoadsAdapter()..fillsLoads = true;
    await scrollAwayAndBack(
      tester,
      controller,
      adapter,
      houseAd: const HouseAdItem(
        assetPath: 'assets/house_ad.png',
        title: 'house',
      ),
    );

    expect(
      adapter.loadMrecCalls,
      2,
      reason:
          'harness check: with a houseAd the MREC is not 0x0 (got '
          '${adapter.loadMrecCalls} requests in total)',
    );
  });

  testWidgets('never filled, still loading (shimmer): scrolling back '
      'requests a new MREC', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final adapter = _NeverLoadsAdapter();
    await scrollAwayAndBack(tester, controller, adapter);

    expect(
      adapter.loadMrecCalls,
      2,
      reason:
          'the MREC was disposed while away; scrolling back must request a '
          'new one (got ${adapter.loadMrecCalls} requests in total)',
    );
  });

  // A MREC whose load FAILED collapses by design (T173) and is retried by the
  // slot's own backoff, not by scrolling back; it was never reported visible,
  // so the scroll-away hide path does not apply to it. Not covered here.
}
