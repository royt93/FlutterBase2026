// Audit — the daily cap budgets FULLSCREEN ads. The shared reload gate included
// `!dailyCapReached()`, so after a handful of fullscreen ads every banner/MREC
// load was skipped for the rest of the UTC day. Inline loads must only follow
// the cap-free gate (VIP / consent / network).
import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adapters/admob_adapter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:google_mobile_ads/src/ad_instance_manager.dart'
    show AdMessageCodec;

import 'admob_behavioral_test.dart' show FakeGmaBridge;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const config = AdConfig(
    provider: AdProvider.admob,
    admob: AdMobConfig(
      bannerId: 'b',
      interstitialId: 'i',
      appOpenId: 'ao',
      mrecId: 'm',
    ),
  );
  final channel = MethodChannel(
    'plugins.flutter.io/google_mobile_ads',
    StandardMethodCodec(AdMessageCodec()),
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAnchoredAdaptiveBannerAdSize') return AdSize.banner;
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('banner loads while only the fullscreen gate (canReload) is closed',
      () async {
    final bridge = FakeGmaBridge();
    final a = AdMobAdapter(bridge: bridge);
    expect(await a.initialize(config), isTrue);
    addTearDown(a.dispose);
    // What AdManager wires after the daily fullscreen cap is reached:
    a.canReload = () => false; // fullscreen gate (includes the daily cap)
    a.canLoadInline = () => true; // inline gate (no daily cap)

    await a.loadBannerIfNeeded('k', 320);

    expect(a.debugBannerListenerFor('k'), isNotNull,
        reason: 'a banner must still be requested');
  });

  test('banner is still skipped when the inline gate itself is closed',
      () async {
    final a = AdMobAdapter(bridge: FakeGmaBridge());
    expect(await a.initialize(config), isTrue);
    addTearDown(a.dispose);
    a.canReload = () => false;
    a.canLoadInline = () => false; // VIP / consent / offline

    await a.loadBannerIfNeeded('k', 320);

    expect(a.debugBannerListenerFor('k'), isNull);
  });
}
