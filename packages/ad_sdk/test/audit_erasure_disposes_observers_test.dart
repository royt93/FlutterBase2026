import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (call) async => null);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            null);
    await AdManager().destroy();
  });

  test('clearSdkData disposes RAM observers before clearing their persisted data',
      () async {
    final manager = AdManager();
    final prefs = await AdPreferences.getInstance();
    manager.enableWaterfallTuner(WaterfallTuner());
    manager.enableJourneyPrefetcher(JourneyPrefetcher());
    manager.enableSelfHealingObserver(SelfHealingObserver());
    await Future.wait([
      manager.waterfallTuner!.ready,
      manager.journeyPrefetcher!.ready,
      manager.selfHealingObserver!.ready,
    ]);

    await manager.clearSdkData();

    expect(manager.waterfallTuner, isNull);
    expect(manager.journeyPrefetcher, isNull);
    expect(manager.selfHealingObserver, isNull);
    expect(prefs.getWaterfallTunerStateRaw(), isNull);
    expect(prefs.getJourneyPrefetcherStateRaw(), isNull);
  });
}
