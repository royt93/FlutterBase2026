// A consent write that the store refuses (returns false) must not stop a CCPA
// "do not sell" opt-out from reaching the providers (round-18 principle, also
// pinned for setConsent): the host gets no error, MAX/AdMob get the opt-out.

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _RefusingStore extends InMemorySharedPreferencesStore {
  _RefusingStore() : super.empty();
  bool refuse = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (refuse && key == 'flutter.ad_sdk_consent_settings_v1') return false;
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const alChannel = MethodChannel('applovin_max');
  const gmaChannel = MethodChannel('plugins.flutter.io/google_mobile_ads');
  const config = AdConfig(
    provider: AdProvider.admob,
    admob: AdMobConfig(bannerId: 'b', interstitialId: 'i', appOpenId: 'a'),
  );

  late _RefusingStore store;
  late SharedPreferencesStorePlatform previous;
  late List<String> alCalls;

  setUp(() async {
    alCalls = [];
    messenger.setMockMethodCallHandler(alChannel, (call) async {
      alCalls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(gmaChannel, (call) async => null);
    previous = SharedPreferencesStorePlatform.instance;
    store = _RefusingStore();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    AdPreferences.resetForTest();
    ConsentManager.resetForTest();
  });

  tearDown(() {
    AdManager().debugConsentManager = null;
    AdManager().debugConfig = null;
    SharedPreferencesStorePlatform.instance = previous;
    SharedPreferences.resetStatic();
    AdPreferences.resetForTest();
    ConsentManager.resetForTest();
    messenger.setMockMethodCallHandler(alChannel, null);
    messenger.setMockMethodCallHandler(gmaChannel, null);
  });

  test('setDoNotSell(true) with a refused write still reaches the providers '
      'and does not throw', () async {
    final mgr = await ConsentManager.bootstrap(
      prefs: await AdPreferences.getInstance(),
    );
    AdManager()
      ..debugConsentManager = mgr
      ..debugConfig = config;

    store.refuse = true;
    alCalls.clear();
    await AdManager().setDoNotSell(true);

    expect(
      mgr.current.doNotSell,
      isTrue,
      reason: 'the opt-out is recorded in memory',
    );
    expect(
      alCalls,
      contains('setDoNotSell'),
      reason:
          'the opt-out must reach AppLovin MAX even though the write '
          'was refused',
    );
  });
}
