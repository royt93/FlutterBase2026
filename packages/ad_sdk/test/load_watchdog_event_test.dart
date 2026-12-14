// A fullscreen load that never answers is failed by the 30s load watchdog,
// which used to emit no AdLoadEvent: observers (fill-rate, failover advisor)
// only ever saw a slow failure through the late native callback, which the
// adapter now ignores so the load is not counted twice. The watchdog itself
// must therefore emit exactly one failure event.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admob_behavioral_test.dart' show FakeGmaBridge;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const config = AdConfig(
    provider: AdProvider.admob,
    admob: AdMobConfig(
      bannerId: 'b',
      interstitialId: 'i',
      appOpenId: 'ao',
      rewardedId: 'r',
      rewardedInterstitialId: 'ri',
    ),
  );

  tearDown(() {
    AdManager().debugResetGuardState();
    AdManager().debugSetAdapter(null);
  });

  for (final format in AdSlotType.values.where((t) => const {
        AdSlotType.interstitial,
        AdSlotType.appOpen,
        AdSlotType.rewarded,
        AdSlotType.rewardedInterstitial,
      }.contains(t))) {
    test('${format.name}: watchdog emits one failure event, late failure none',
        () async {
      final bridge = FakeGmaBridge()
        ..failNextLoad = true
        ..deferNextFailure = true;
      final adapter = AdMobAdapter(bridge: bridge);
      expect(await adapter.initialize(config), isTrue);
      addTearDown(adapter.dispose);
      final manager = AdManager();
      manager.debugResetGuardState();
      manager.debugSetAdapter(adapter);
      manager.debugCanRequestAds = true;
      final events = <AdLoadEvent>[];
      final sub = manager.events
          .where((e) => e is AdLoadEvent && e.type == format)
          .cast<AdLoadEvent>()
          .listen(events.add);
      addTearDown(sub.cancel);

      const watchdog = Duration(milliseconds: 40);
      switch (format) {
        case AdSlotType.interstitial:
          await manager.loadInterstitial(watchdog: watchdog);
        case AdSlotType.appOpen:
          await manager.loadAppOpenAd(watchdog: watchdog);
        case AdSlotType.rewarded:
          await manager.loadRewardedAd(watchdog: watchdog);
        default:
          await manager.loadRewardedInterstitialAd(watchdog: watchdog);
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(events.where((e) => !e.success), hasLength(1),
          reason: 'the watchdog must report the failed load exactly once');

      final late = switch (format) {
        AdSlotType.interstitial => bridge.pendingInterOnFailed,
        AdSlotType.appOpen => bridge.pendingAppOpenOnFailed,
        AdSlotType.rewarded => bridge.pendingRewardedOnFailed,
        _ => bridge.pendingRewardedInterstitialOnFailed,
      };
      expect(late, isNotNull);
      late!(3, 'no fill');
      await Future<void>.delayed(Duration.zero);

      expect(events.where((e) => !e.success), hasLength(1),
          reason: 'the late native failure must not be a second record');
    });
  }
}
