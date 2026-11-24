// Audit R1 — resetSession() clears the invalid-traffic pause and the violation
// count but only carried @visibleForTesting; a host calling it in a release
// build could lift an active pause. It must be a no-op in release.
import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AdPreferences.resetForTest();
    AdSafetyConfig.resetForReinit();
    await AdSafetyConfig.init(await AdPreferences.getInstance(),
        params: AdSafetyParams.debug);
  });
  tearDown(() => AdSafetyConfig.debugSimulateReleaseModeForTestSeams = false);

  void trip() {
    for (var i = 0; i <= AdSafetyParams.debug.maxClicksPerMinute; i++) {
      AdSafetyConfig.recordAdClick();
    }
  }

  test('resetSession() in a release build does not lift the pause', () {
    trip();
    expect(AdSafetyConfig.isInvalidTrafficPauseActive, isTrue);
    AdSafetyConfig.debugSimulateReleaseModeForTestSeams = true;
    AdSafetyConfig.resetSession();
    expect(AdSafetyConfig.isInvalidTrafficPauseActive, isTrue);
  });

  test('resetForReinit() (destroy/initialize) still resets in release', () {
    trip();
    AdSafetyConfig.debugSimulateReleaseModeForTestSeams = true;
    AdSafetyConfig.resetForReinit();
    expect(AdSafetyConfig.isInvalidTrafficPauseActive, isFalse);
  });
}
