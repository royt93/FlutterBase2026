// T304 / K-03 — an AdMob BannerAdWidget that VisibilityDetector reports as
// scrolled away disposes its banner (no pause API). While it stays off screen,
// a host rebuild or an init/consent signal must not request a new banner.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/core/ad_provider_adapter.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _CountingAdapter implements AdProviderAdapter {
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
  int loadBannerCalls = 0;
  int disposeBannerCalls = 0;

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
    disposeBannerCalls++;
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
    banner(key).isLoaded.value = true;
    banner(key).adSize.value = const Size(320, 50);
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
      const SizedBox(key: ValueKey('fake-banner-view'), height: 50);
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
    // Report visibility straight away instead of on the default 500 ms timer.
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

  // A list whose first row is the banner and whose second row is far enough
  // down that scrolling the controller to the end pushes the banner off screen.
  Widget host(ScrollController controller, ValueNotifier<int> rebuild) =>
      MaterialApp(
        navigatorObservers: [adRouteObserver],
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: rebuild,
            // SingleChildScrollView keeps the banner MOUNTED while it is off
            // screen (a lazy ListView would unmount it, a different path).
            builder: (context, n, _) => SingleChildScrollView(
              controller: controller,
              child: Column(
                children: [
                  const BannerAdWidget(),
                  Text('rebuild $n'),
                  const SizedBox(height: 3000),
                ],
              ),
            ),
          ),
        ),
      );

  Future<_CountingAdapter> mountAndScrollAway(
    WidgetTester tester,
    ScrollController controller,
    ValueNotifier<int> rebuild,
  ) async {
    final adapter = _CountingAdapter();
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetBannerCooldown();
    AdManager().debugConnectivityReady = false;
    AdManager().debugConnectivityChanged(true);
    AdManager().debugVipManager = _FakeVip();
    AdManager().debugConfig = _config;
    AdManager().debugSetAdapter(adapter);

    await tester.pumpWidget(host(controller, rebuild));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byKey(const ValueKey('fake-banner-view')),
      findsOneWidget,
      reason: 'precondition: the banner is on screen and loaded',
    );
    expect(
      adapter.loadBannerCalls,
      greaterThan(0),
      reason: 'precondition: loaded at least once',
    );

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byType(BannerAdWidget, skipOffstage: false),
      findsOneWidget,
      reason: 'precondition: the banner is still mounted, only off screen',
    );
    expect(
      adapter.disposeBannerCalls,
      greaterThan(0),
      reason: 'precondition: the hide path disposed the AdMob banner',
    );
    return adapter;
  }

  testWidgets(
    'scrolled away: a host rebuild plus an init signal does not request a '
    'new banner',
    (tester) async {
      final controller = ScrollController();
      final rebuild = ValueNotifier<int>(0);
      addTearDown(controller.dispose);
      addTearDown(rebuild.dispose);
      final adapter = await mountAndScrollAway(tester, controller, rebuild);
      final loadsWhileAway = adapter.loadBannerCalls;

      AdManager().debugResetBannerCooldown();
      rebuild.value++;
      await tester.pump(const Duration(milliseconds: 100));
      AdManager().initRevision.value++;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        adapter.loadBannerCalls,
        loadsWhileAway,
        reason:
            'banner is off screen: a rebuild/initRevision must not send a '
            'new AdMob request (got ${adapter.loadBannerCalls - loadsWhileAway} '
            'extra)',
      );
    },
  );

  testWidgets(
    'scrolled away: consent closing then reopening does not request a new '
    'banner',
    (tester) async {
      final controller = ScrollController();
      final rebuild = ValueNotifier<int>(0);
      addTearDown(controller.dispose);
      addTearDown(rebuild.dispose);
      final adapter = await mountAndScrollAway(tester, controller, rebuild);
      final loadsWhileAway = adapter.loadBannerCalls;

      AdManager().debugResetBannerCooldown();
      AdManager().debugCanRequestAds = false;
      await tester.pump(const Duration(milliseconds: 100));
      AdManager().debugCanRequestAds = true;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        adapter.loadBannerCalls,
        loadsWhileAway,
        reason:
            'banner is off screen: reopening consent must not send a new '
            'AdMob request (got ${adapter.loadBannerCalls - loadsWhileAway} '
            'extra)',
      );
    },
  );

  testWidgets(
    'scrolled away: personalisation withdrawn does not request a new banner',
    (tester) async {
      final controller = ScrollController();
      final rebuild = ValueNotifier<int>(0);
      addTearDown(controller.dispose);
      addTearDown(rebuild.dispose);
      final adapter = await mountAndScrollAway(tester, controller, rebuild);
      final loadsWhileAway = adapter.loadBannerCalls;

      AdManager().debugResetBannerCooldown();
      AdManager().personalisationRevision.value++;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        adapter.loadBannerCalls,
        loadsWhileAway,
        reason:
            'banner is off screen: a personalisation change must not send a '
            'new AdMob request (got ${adapter.loadBannerCalls - loadsWhileAway} '
            'extra)',
      );
    },
  );

  testWidgets('scrolling back brings the banner back (control)', (
    tester,
  ) async {
    final controller = ScrollController();
    final rebuild = ValueNotifier<int>(0);
    addTearDown(controller.dispose);
    addTearDown(rebuild.dispose);
    final adapter = await mountAndScrollAway(tester, controller, rebuild);
    final loadsWhileAway = adapter.loadBannerCalls;

    AdManager().debugResetBannerCooldown();
    controller.jumpTo(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 6));

    expect(
      adapter.loadBannerCalls,
      greaterThan(loadsWhileAway),
      reason: 'control: coming back on screen must load again',
    );
    await tester.pump(const Duration(milliseconds: 2500));
  });
}
