import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admob_behavioral_test.dart' show FakeGmaBridge, FakeGmaFullscreenAd;

const _config = AdConfig(
  provider: AdProvider.admob,
  admob: AdMobConfig(
    bannerId: 'b',
    interstitialId: 'i',
    appOpenId: 'ao',
    rewardedId: 'r',
    rewardedInterstitialId: 'ri',
  ),
);
const _placement = AdPlacement.custom('fail-after-shown');
const _types = [
  AdSlotType.appOpen,
  AdSlotType.interstitial,
  AdSlotType.rewarded,
  AdSlotType.rewardedInterstitial,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manager = AdManager();
  late AdPreferences prefs;
  late AdMobAdapter adapter;
  late FakeGmaBridge bridge;

  setUp(() async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({});
    prefs = await AdPreferences.getInstance();
    AdSafetyConfig.resetForReinit();
    await AdSafetyConfig.init(
      prefs,
      params: AdSafetyParams.debug.copyWith(
        minTimeBetweenFullscreenAds: 600000,
      ),
    );
    bridge = FakeGmaBridge();
    adapter = AdMobAdapter(bridge: bridge);
    expect(await adapter.initialize(_config), isTrue);
    manager.debugResetGuardState();
    manager.debugConfig = _config;
    manager.debugSetAdapter(adapter);
    manager.debugCanRequestAds = true;
  });

  tearDown(() async {
    await manager.destroy();
    manager.debugResetGuardState();
  });

  FakeGmaFullscreenAd loaded(AdSlotType type) => switch (type) {
    AdSlotType.appOpen => bridge.lastAppOpen!,
    AdSlotType.interstitial => bridge.lastInter!,
    AdSlotType.rewarded => bridge.lastRewarded!,
    _ => bridge.lastRewardedInterstitial!,
  };

  Future<void> load(AdSlotType type) => switch (type) {
    AdSlotType.appOpen => adapter.loadAppOpen(),
    AdSlotType.interstitial => adapter.loadInterstitial(),
    AdSlotType.rewarded => adapter.loadRewarded(),
    _ => adapter.loadRewardedInterstitial(),
  };

  Future<void> show(AdSlotType type) => switch (type) {
    AdSlotType.appOpen => manager.showAppOpenAd(
      onAdDismiss: (_) {},
      bypassSafety: true,
    ),
    AdSlotType.interstitial => manager.showInterstitial(
      onDoneFlow: (_) {},
      placement: _placement,
    ),
    AdSlotType.rewarded => manager.showRewardedAd(
      onEarnedReward: (_) {},
      placement: _placement,
    ),
    _ => manager.showRewardedInterstitialAd(
      onDone: (_, _) {},
      placement: _placement,
    ),
  };

  for (final type in _types) {
    test('${type.name}: onFailedToShow after native shown counts once and '
        'arms the throttle', () async {
      await load(type);
      await show(type);
      final ad = loaded(type);
      ad.shown!.onShowed!();
      expect(prefs.getDailyAdCount(), 1);
      ad.shown!.onFailedToShow!('failed after display');
      expect(prefs.getDailyAdCount(), 1);
      expect(
        AdSafetyConfig.canShowFullscreenAdPeek().reason,
        contains('Throttle'),
        reason: 'the ad was on screen, so the cooldown must start',
      );
    });

    test('${type.name}: show() that throws after native shown counts once and '
        'arms the throttle', () async {
      await load(type);
      loaded(type).throwAfterShown = true;
      await show(type);
      expect(
        prefs.getDailyAdCount(),
        1,
        reason: 'native shown arrived before the platform call failed',
      );
      expect(
        AdSafetyConfig.canShowFullscreenAdPeek().reason,
        contains('Throttle'),
      );
    });

    test('${type.name}: repeated failures after shown never count as fast '
        'closes (no fatigue)', () async {
      // No throttle here: the loop needs four consecutive shows.
      await AdSafetyConfig.init(
        prefs,
        params: AdSafetyParams.debug.copyWith(minTimeBetweenFullscreenAds: 0),
      );
      for (var i = 0; i < 4; i++) {
        adapter.appOpenSlot.reset();
        adapter.interstitialSlot.reset();
        adapter.rewardedSlot.reset();
        adapter.rewardedInterstitialSlot.reset();
        await load(type);
        await show(type);
        final ad = loaded(type);
        ad.shown!.onShowed!();
        ad.shown!.onFailedToShow!('failed right after display');
      }
      expect(
        AdSafetyConfig.debugIsAdFatigued,
        isFalse,
        reason: 'the user did not close these ads, so no fast-close streak',
      );
    });
  }
}
