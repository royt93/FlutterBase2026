import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admob_behavioral_test.dart' show FakeGmaBridge;

const _config = AdConfig(
  provider: AdProvider.admob,
  admob: AdMobConfig(bannerId: 'b', interstitialId: 'i', appOpenId: 'ao'),
);
const _placement = AdPlacement.custom('throw-after-shown');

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

  test(
    'a show that fails after native shown counts once and arms the throttle',
    () async {
      await adapter.loadInterstitial();
      await manager.showInterstitial(onDoneFlow: (_) {}, placement: _placement);
      final ad = bridge.lastInter!;
      ad.shown!.onShowed!();
      expect(prefs.getDailyAdCount(), 1);
      ad.shown!.onFailedToShow!('failed after display');
      expect(prefs.getDailyAdCount(), 1);
      expect(
        AdSafetyConfig.canShowFullscreenAdPeek().reason,
        contains('Throttle'),
        reason: 'the ad was on screen, so the cooldown must start',
      );
    },
  );
}
