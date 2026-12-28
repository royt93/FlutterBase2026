// Edge layouts: a bare Row, or View-provided MediaQuery without MaterialApp.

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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AdPreferences.resetForTest();
    messenger.setMockMethodCallHandler(alChannel, (call) async => null);
    messenger.setMockMethodCallHandler(gmaChannel, (call) async => null);
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });

  tearDown(() async {
    await AdManager().destroy();
    AdManager().debugSetAdapter(null);
    AdManager().debugConfig = null;
    AdManager().debugVipManager = null;
    messenger.setMockMethodCallHandler(alChannel, null);
    messenger.setMockMethodCallHandler(gmaChannel, null);
  });

  void arm(_Adapter adapter) {
    AdManager().debugCanRequestAds = true;
    AdManager().debugResetBannerCooldown();
    AdManager().debugConnectivityReady = false;
    AdManager().debugConnectivityChanged(true);
    AdManager().debugVipManager = _FakeVip();
    AdManager().debugConfig = _config;
    AdManager().debugSetAdapter(adapter);
  }

  Future<void> pumpFor(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('custom RawView must supply MediaQuery to inline widgets',
      (tester) async {
    expect(AdManager().isInitialised, isFalse);
    for (final ad in <Widget>[
      const BannerAdWidget(),
      const MrecAdWidget(),
      const NativeAdWidget(),
    ]) {
      await tester.pumpWidget(
        RawView(
          view: tester.view,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(builder: (context) {
              expect(MediaQuery.maybeOf(context), isNull);
              return SizedBox(width: 300, child: ad);
            }),
          ),
        ),
        wrapWithView: false,
      );
      final error = tester.takeException();
      expect(error, isFlutterError);
      expect(error.toString(), contains('No MediaQuery widget ancestor found'),
          reason: '${ad.runtimeType} requires a MediaQuery in a custom RawView');
      await tester.pumpWidget(const SizedBox());
      await pumpFor(tester, 500);
    }
  });

  testWidgets('AdaptiveAdSurface directly in a Row on a phone picks a banner',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    arm(_Adapter()..fillsLoads = true);

    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [adRouteObserver],
      home: const Scaffold(body: Row(children: [AdaptiveAdSurface()])),
    ));
    await pumpFor(tester, 1000);

    expect(tester.takeException(), isNull);
    expect(find.byType(BannerAdWidget), findsOneWidget,
        reason: 'a 360 dp wide screen must get a banner, not an MREC');
    expect(find.byType(MrecAdWidget), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
  });

  testWidgets('AdaptiveAdSurface in a Row follows screen resize',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    arm(_Adapter()..fillsLoads = true);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Row(children: [AdaptiveAdSurface()])),
    ));
    for (final width in [360.0, 840.0, 360.0]) {
      tester.view.physicalSize = Size(width, 800);
      await pumpFor(tester, 1000);
      expect(find.byType(BannerAdWidget),
          width < 600 ? findsOneWidget : findsNothing);
      expect(find.byType(MrecAdWidget),
          width >= 600 ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
  });

  testWidgets('AdaptiveAdSurface in a Row respects a custom breakpoint',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(840, 800);
    arm(_Adapter()..fillsLoads = true);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Row(children: [AdaptiveAdSurface(mrecBreakpoint: 900)]),
      ),
    ));
    await pumpFor(tester, 1000);
    expect(find.byType(BannerAdWidget), findsOneWidget);
    expect(find.byType(MrecAdWidget), findsNothing);
    tester.view.physicalSize = const Size(1000, 800);
    await pumpFor(tester, 1000);
    expect(find.byType(MrecAdWidget), findsOneWidget);
    expect(find.byType(BannerAdWidget), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
  });

  testWidgets('banner and MREC mount without a MaterialApp above them',
      (tester) async {
    arm(_Adapter()..fillsLoads = true);
    for (final ad in <Widget>[
      const BannerAdWidget(),
      const MrecAdWidget(),
    ]) {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 300, child: ad),
      ));
      await pumpFor(tester, 500);
      expect(tester.takeException(), isNull,
          reason: '${ad.runtimeType} uses the MediaQuery supplied by View');
      await tester.pumpWidget(const SizedBox());
      await pumpFor(tester, 500);
    }
  });
}
