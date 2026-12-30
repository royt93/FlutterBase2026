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

  Widget rawView(WidgetTester tester, Widget child) => RawView(
        view: tester.view,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(builder: (context) {
            expect(MediaQuery.maybeOf(context), isNull);
            return child;
          }),
        ),
      );

  // A bounded parent never needs the screen width, so a custom RawView that
  // supplies no MediaQuery must keep working for it (as in 3.8.0).
  testWidgets('inline widgets in a bounded parent need no MediaQuery',
      (tester) async {
    arm(_Adapter()..fillsLoads = true);
    for (final ad in <Widget>[
      const BannerAdWidget(),
      const MrecAdWidget(),
    ]) {
      await tester.pumpWidget(rawView(tester, SizedBox(width: 300, child: ad)),
          wrapWithView: false);
      expect(tester.takeException(), isNull,
          reason: '${ad.runtimeType} must not require MediaQuery here');
      await tester.pumpWidget(const SizedBox());
      await pumpFor(tester, 500);
    }
  });

  // The unbounded-width fallback uses the View's size when there is no
  // MediaQuery, instead of throwing.
  testWidgets('inline widgets in an unbounded RawView use the view width',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    final adapter = _Adapter()..fillsLoads = true;
    arm(adapter);
    await tester.pumpWidget(rawView(tester, Row(children: [const BannerAdWidget()])),
        wrapWithView: false);
    await pumpFor(tester, 3000);
    expect(tester.takeException(), isNull);
    expect(adapter.widthsPx.last, 360,
        reason: 'no MediaQuery: the View size is the adaptive width');
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
    for (final ad in <Widget>[const MrecAdWidget()]) {
      await tester.pumpWidget(rawView(tester, Row(children: [ad])),
          wrapWithView: false);
      await pumpFor(tester, 500);
      expect(tester.takeException(), isNull, reason: ad.runtimeType.toString());
      await tester.pumpWidget(const SizedBox());
      await pumpFor(tester, 500);
    }
  });

  testWidgets('AdaptiveAdSurface honours a parent minWidth when unbounded',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    arm(_Adapter()..fillsLoads = true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 720),
            child: const AdaptiveAdSurface(),
          ),
        ),
      ),
    ));
    await pumpFor(tester, 1000);
    expect(tester.takeException(), isNull);
    expect(find.byType(MrecAdWidget), findsOneWidget,
        reason: 'a 720 dp wide slot is at least the 600 dp breakpoint');
    expect(find.byType(BannerAdWidget), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
  });

  // AppLovin's own views call MediaQuery.of, so the SDK must supply one.
  testWidgets('inline widgets supply a MediaQuery below a RawView',
      (tester) async {
    arm(_Adapter()..fillsLoads = true);
    for (final ad in <Widget>[
      const BannerAdWidget(),
      const MrecAdWidget(),
    ]) {
      await tester.pumpWidget(rawView(tester, SizedBox(width: 300, child: ad)),
          wrapWithView: false);
      final below = tester.element(find.descendant(
          of: find.byWidget(ad), matching: find.byType(VisibilityDetector)));
      expect(MediaQuery.maybeOf(below), isNotNull,
          reason: ad.runtimeType.toString());
      await tester.pumpWidget(const SizedBox());
      await pumpFor(tester, 500);
    }
  });

  testWidgets('an unbounded ad in a RawView follows a window resize',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    final adapter = _Adapter()..fillsLoads = true;
    arm(adapter);
    await tester.pumpWidget(
        rawView(tester, const Row(children: [BannerAdWidget()])),
        wrapWithView: false);
    await pumpFor(tester, 3000);
    expect(adapter.widthsPx.last, 360);

    AdManager().debugResetBannerCooldown();
    tester.view.physicalSize = const Size(800, 800);
    await pumpFor(tester, 6000);
    expect(adapter.widthsPx.last, 800);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
  });

  testWidgets('AdaptiveAdSurface in a RawView follows a window resize',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    arm(_Adapter()..fillsLoads = true);
    await tester.pumpWidget(
        rawView(tester, const Row(children: [AdaptiveAdSurface()])),
        wrapWithView: false);
    await pumpFor(tester, 1000);
    expect(find.byType(BannerAdWidget), findsOneWidget);

    tester.view.physicalSize = const Size(840, 800);
    await pumpFor(tester, 1000);
    expect(tester.takeException(), isNull);
    expect(find.byType(MrecAdWidget), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, 1000);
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
