import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admob_behavioral_test.dart' show FakeGmaBridge, FakeGmaFullscreenAd;

const _config = AdConfig(
  provider: AdProvider.admob,
  admob: AdMobConfig(
    bannerId: 'b', interstitialId: 'i', appOpenId: 'ao',
    rewardedId: 'r', rewardedInterstitialId: 'ri',
  ),
);
const _placement = AdPlacement.custom('shown-accounting');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manager = AdManager();
  late AdPreferences prefs;
  late AdMobAdapter adapter;
  late FakeGmaBridge bridge;
  const types = [AdSlotType.appOpen, AdSlotType.interstitial,
    AdSlotType.rewarded, AdSlotType.rewardedInterstitial];

  setUp(() async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({});
    prefs = await AdPreferences.getInstance();
    AdSafetyConfig.resetForReinit();
    await AdSafetyConfig.init(prefs,
        params: AdSafetyParams.debug.copyWith(minTimeBetweenFullscreenAds: 0));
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

  Future<FakeGmaFullscreenAd> start(AdSlotType type) async {
    switch (type) {
      case AdSlotType.appOpen:
        await adapter.loadAppOpen();
        await manager.showAppOpenAd(onAdDismiss: (_) {},
            bypassSafety: true, placement: _placement);
        return bridge.lastAppOpen!;
      case AdSlotType.interstitial:
        await adapter.loadInterstitial();
        await manager.showInterstitial(onDoneFlow: (_) {}, placement: _placement);
        return bridge.lastInter!;
      case AdSlotType.rewarded:
        await adapter.loadRewarded();
        await manager.showRewardedAd(onEarnedReward: (_) {}, placement: _placement);
        return bridge.lastRewarded!;
      default:
        await adapter.loadRewardedInterstitial();
        await manager.showRewardedInterstitialAd(onDone: (_, _) {}, placement: _placement);
        return bridge.lastRewardedInterstitial!;
    }
  }

  for (final type in types) {
    test('${type.name}: shown counts once before dismiss, including placement', () async {
      final ad = await start(type);
      expect(ad.shown, isNotNull);
      expect(prefs.getDailyAdCount(), 0);
      ad.shown!.onShowed!();
      expect(prefs.getDailyAdCount(), 1);
      expect(prefs.getFullscreenCtrState().$1, 1);
      expect(prefs.getPlacementDailyCounts()[_placement.id], 1);
      ad.shown!.onShowed!();
      ad.shown!.onImpression?.call();
      expect(prefs.getDailyAdCount(), 1);
      ad.shown!.onDismissed!();
      expect(prefs.getDailyAdCount(), 1);
      expect(prefs.getPlacementDailyCounts()[_placement.id], 1);
    });

    // Rewarded results report `shown` only once the native shown was seen, so a
    // dismiss without it was never counted there; the other formats fall back.
    final rewardedFamily = type == AdSlotType.rewarded ||
        type == AdSlotType.rewardedInterstitial;
    test('${type.name}: dismiss without a shown signal ${rewardedFamily ? "is not counted" : "still counts once"}',
        () async {
      final ad = await start(type);
      ad.shown!.onDismissed!();
      final expected = rewardedFamily ? 0 : 1;
      expect(prefs.getDailyAdCount(), expected);
      expect(prefs.getPlacementDailyCounts()[_placement.id] ?? 0, expected);
    });

    test('${type.name}: failure before shown does not count', () async {
      final ad = await start(type);
      ad.shown!.onFailedToShow!('not shown');
      expect(prefs.getDailyAdCount(), 0);
      ad.shown!.onShowed!();
      expect(prefs.getDailyAdCount(), 0, reason: 'late shown belongs to ended cycle');
    });

    test('${type.name}: shown persists across destroy; late dismiss cannot recount', () async {
      final ad = await start(type);
      final callbacks = ad.shown!;
      callbacks.onShowed!();
      expect(prefs.getDailyAdCount(), 1);
      await manager.destroy();
      await AdSafetyConfig.init(prefs,
          params: AdSafetyParams.debug.copyWith(minTimeBetweenFullscreenAds: 0));
      callbacks.onDismissed!();
      expect(prefs.getDailyAdCount(), 1);
      expect(prefs.getFullscreenCtrState().$1, 1);
      expect(prefs.getPlacementDailyCounts()[_placement.id], 1);
    });
  }

  test('next cycle counts even when the preceding shown never dismissed', () async {
    final first = await start(AdSlotType.interstitial);
    first.shown!.onShowed!();
    expect(prefs.getDailyAdCount(), 1);
    adapter.interstitialSlot.reset();
    final second = await start(AdSlotType.interstitial);
    second.shown!.onShowed!();
    expect(prefs.getDailyAdCount(), 2);
    first.shown!.onShowed!();
    expect(prefs.getDailyAdCount(), 2);
    second.shown!.onDismissed!();
    expect(prefs.getDailyAdCount(), 2);
  });

  test('failed cycle after shown retains count without poisoning next show', () async {
    final first = await start(AdSlotType.interstitial);
    first.shown!.onShowed!();
    first.shown!.onFailedToShow!('failed after display');
    adapter.interstitialSlot.reset();
    final second = await start(AdSlotType.interstitial);
    second.shown!.onDismissed!();
    expect(prefs.getDailyAdCount(), 2);
    expect(prefs.getPlacementDailyCounts()[_placement.id], 2);
  });

  test('dismiss still arms throttle without incrementing counters', () async {
    await AdSafetyConfig.init(prefs,
        params: AdSafetyParams.debug.copyWith(minTimeBetweenFullscreenAds: 600000));
    final ad = await start(AdSlotType.interstitial);
    ad.shown!.onShowed!();
    expect(AdSafetyConfig.canShowFullscreenAdPeek().reason,
        isNot(contains('Throttle')),
        reason: 'the cooldown starts at the dismiss, not the shown');
    ad.shown!.onDismissed!();
    expect(prefs.getDailyAdCount(), 1);
    expect(AdSafetyConfig.canShowFullscreenAdPeek().reason, contains('Throttle'));
  });
}
