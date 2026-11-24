// T293 point 6 — a device clock moved BACK after a fullscreen ad left the
// throttle and the hourly cap holding until the clock caught up again.
import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/adaptive/adaptive_frequency.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const params = AdSafetyParams(
    minTimeBetweenFullscreenAds: 60000,
    minSessionDurationBeforeAd: 0,
    maxFullscreenAdsPerHour: 2,
    maxFullscreenAdsPerSession: 99,
    maxFullscreenAdsPerDay: 99,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AdPreferences.resetForTest();
    AdSafetyConfig.resetForReinit();
    await AdSafetyConfig.init(await AdPreferences.getInstance(),
        params: params);
  });

  bool allowed() => AdSafetyConfig.canShowFullscreenAdPeek().canShow;

  test('clock moved back a day does not block fullscreen for a day', () {
    AdSafetyConfig.recordFullscreenAdShown();
    AdSafetyConfig.debugMoveClockBack(const Duration(days: 1));
    // Healed: waits one normal throttle interval from now, not a day.
    expect(allowed(), isFalse, reason: 'throttle restarts from now');
    final r = AdSafetyConfig.canShowFullscreenAdPeek();
    final secs = double.parse(
        RegExp(r'wait ([\d.]+)s').firstMatch(r.reason)!.group(1)!);
    expect(secs, lessThanOrEqualTo(60), reason: r.reason);
  });

  test('moving the clock back never LIFTS the hourly cap', () {
    AdSafetyConfig.recordFullscreenAdShown();
    AdSafetyConfig.recordFullscreenAdShown();
    AdSafetyConfig.debugMoveClockBack(const Duration(days: 1));
    expect(allowed(), isFalse);
    expect(AdSafetyConfig.canShowFullscreenAdPeek().reason,
        anyOf(contains('Hourly'), contains('Throttle')));
  });

  test('a rewound clock does not fake an ad_to_background signal with a '
      'negative gap (review)', () {
    AdaptiveFrequencySignals.reset();
    AdSafetyConfig.recordFullscreenAdShown();
    AdSafetyConfig.debugMoveClockBack(const Duration(days: 1));
    AdSafetyConfig.recordAppWentBackground();
    for (final e in AdaptiveFrequencySignals.entries) {
      expect(e.gapMs, greaterThanOrEqualTo(0), reason: '${e.kind} gap');
    }
  });

  // Audit R6: the session start also sits in the future after a rewind, which
  // made "session too young" block fullscreen for as long as the rewind.
  test('a rewound clock does not make the session look negative-aged', () async {
    SharedPreferences.setMockInitialValues({});
    AdPreferences.resetForTest();
    AdSafetyConfig.resetForReinit();
    await AdSafetyConfig.init(await AdPreferences.getInstance(),
        params: const AdSafetyParams(
          minSessionDurationBeforeAd: 60000,
          minTimeBetweenFullscreenAds: 1,
          maxFullscreenAdsPerHour: 99,
          maxFullscreenAdsPerSession: 99,
          maxFullscreenAdsPerDay: 99,
        ));
    AdSafetyConfig.debugMoveClockBack(const Duration(days: 1));
    final r = AdSafetyConfig.canShowFullscreenAdPeek();
    final secs = RegExp(r'([\d.]+)s').firstMatch(r.reason);
    // Healed: at most one session-length wait, never a day.
    if (secs != null) {
      expect(double.parse(secs.group(1)!), lessThanOrEqualTo(60),
          reason: r.reason);
    }
  });

  test('without any rewind the throttle is unchanged', () {
    AdSafetyConfig.recordFullscreenAdShown();
    expect(allowed(), isFalse);
  });
}
