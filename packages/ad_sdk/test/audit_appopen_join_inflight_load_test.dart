// Audit A-01 — a callback-less App Open load (the post-init preload) was not
// registered as in-flight, so a splash that asked for a callback a moment later
// started a second adapter call that answered `false` (slot already loading),
// and the splash skipped an App Open that was about to load.
import 'dart:async';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SlowAppOpenAdapter implements AdProviderAdapter {
  @override
  final AdSlot appOpenSlot = AdSlot(type: AdSlotType.appOpen);
  @override
  final AdSlot interstitialSlot = AdSlot(type: AdSlotType.interstitial);
  @override
  final AdSlot rewardedSlot = AdSlot(type: AdSlotType.rewarded);
  @override
  final AdSlot rewardedInterstitialSlot =
      AdSlot(type: AdSlotType.rewardedInterstitial);

  @override
  String get tag => '[Slow]';

  int loadAppOpenCalls = 0;
  bool returnBeforeNativeCallback = false;
  bool disposed = false;
  void Function(bool loaded)? nativeCallback;
  final gate = Completer<void>();

  @override
  Future<void> loadAppOpen({void Function(bool loaded)? onAdLoaded}) async {
    loadAppOpenCalls++;
    // Mirrors the real adapters: a second call while loading answers false.
    if (!appOpenSlot.beginLoad()) {
      onAdLoaded?.call(false);
      return;
    }
    appOpenSlot.pendingCallback = onAdLoaded;
    if (returnBeforeNativeCallback) {
      nativeCallback = (loaded) {
        if (loaded) {
          appOpenSlot.markReady();
        } else {
          appOpenSlot.markFailed();
        }
      };
      return;
    }
    await gate.future;
    if (!disposed) appOpenSlot.markReady();
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    appOpenSlot.reset();
    appOpenSlot.dispose();
    interstitialSlot.dispose();
    rewardedSlot.dispose();
    rewardedInterstitialSlot.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _SlowAppOpenAdapter adapter;

  setUp(() async {
    await AdManager().destroy();
    SharedPreferences.setMockInitialValues({});
    final prefs = await AdPreferences.getInstance();
    await AdSafetyConfig.init(prefs, params: AdSafetyParams.debug);
    AdSafetyConfig.resetForReinit();
    adapter = _SlowAppOpenAdapter();
    AdManager().debugSetAdapter(adapter);
    AdManager().debugCanRequestAds = true;
    AdManager().debugVipManager = null;
  });

  tearDown(() async {
    await AdManager().destroy();
  });

  test('callback-less load remains joinable until native callback arrives',
      () async {
    adapter.returnBeforeNativeCallback = true;
    final preload = AdManager().loadAppOpenAd();
    await Future<void>.delayed(Duration.zero);
    expect(adapter.loadAppOpenCalls, 1);

    bool? result;
    final splash = AdManager().loadAppOpenAd(onAdLoaded: (r) => result = r);
    await Future<void>.delayed(Duration.zero);
    expect(adapter.loadAppOpenCalls, 1,
        reason: 'splash joins the still-loading native request');

    adapter.nativeCallback?.call(true);
    await Future.wait([preload, splash]);

    expect(result, isTrue);
  });

  test('native failure settles joined callbacks and permits a new load',
      () async {
    adapter.returnBeforeNativeCallback = true;
    await AdManager().loadAppOpenAd();
    bool? result;
    await AdManager().loadAppOpenAd(onAdLoaded: (r) => result = r);
    adapter.nativeCallback!(false);
    expect(result, isFalse);
    adapter.appOpenSlot.lastErrorAt =
        DateTime.now().subtract(const Duration(days: 1));
    await AdManager().loadAppOpenAd();
    expect(adapter.loadAppOpenCalls, 2);
    adapter.nativeCallback!(true);
  });

  test('watchdog settles joined callbacks and permits a new load', () async {
    adapter.returnBeforeNativeCallback = true;
    await AdManager().loadAppOpenAd();
    bool? result;
    await AdManager().loadAppOpenAd(onAdLoaded: (r) => result = r);
    adapter.appOpenSlot.debugFireLoadWatchdogNow();
    expect(result, isFalse);
    expect(adapter.appOpenSlot.isCooldown, isTrue);
    adapter.appOpenSlot.lastErrorAt =
        DateTime.now().subtract(const Duration(days: 1));
    await AdManager().loadAppOpenAd();
    expect(adapter.loadAppOpenCalls, 2);
    adapter.nativeCallback!(true);
  });

  test('destroy settles joined callbacks before replacing the adapter',
      () async {
    adapter.returnBeforeNativeCallback = true;
    await AdManager().loadAppOpenAd();
    bool? result;
    await AdManager().loadAppOpenAd(onAdLoaded: (r) => result = r);
    await AdManager().destroy();
    expect(result, isFalse);
    final replacement = _SlowAppOpenAdapter()
      ..returnBeforeNativeCallback = true;
    AdManager().debugSetAdapter(replacement);
    AdManager().debugCanRequestAds = true;
    await AdManager().loadAppOpenAd();
    expect(replacement.loadAppOpenCalls, 1);
    replacement.nativeCallback!(true);
  });

  test('old bridge completion cannot drain replacement session callbacks',
      () async {
    final old = adapter;
    final preload = AdManager().loadAppOpenAd();
    await Future<void>.delayed(Duration.zero);
    expect(old.appOpenSlot.isLoading, isTrue);
    await AdManager().destroy();

    final replacement = _SlowAppOpenAdapter()
      ..returnBeforeNativeCallback = true;
    AdManager().debugSetAdapter(replacement);
    AdManager().debugCanRequestAds = true;
    final results = <bool>[];
    await AdManager().loadAppOpenAd(onAdLoaded: results.add);
    expect(replacement.appOpenSlot.isLoading, isTrue);

    old.gate.complete();
    await preload;
    await Future<void>.delayed(Duration.zero);
    expect(results, isEmpty,
        reason: 'old false result must not consume the new callback');
    replacement.nativeCallback!(true);
    expect(results, [true]);
  });

  test('a callback load joins a callback-less load already in flight',
      () async {
    final preload = AdManager().loadAppOpenAd(); // post-init preload
    await Future<void>.delayed(Duration.zero);

    bool? result;
    final splash = AdManager().loadAppOpenAd(onAdLoaded: (r) => result = r);
    await Future<void>.delayed(Duration.zero);

    adapter.gate.complete();
    await Future.wait([preload, splash]);

    expect(result, isTrue,
        reason: 'the splash must see the load it joined, not a false');
    expect(adapter.loadAppOpenCalls, 1,
        reason: 'one native load, not a second doomed call');
  });
}
