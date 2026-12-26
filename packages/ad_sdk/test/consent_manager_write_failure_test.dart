// K-01 — `AdPreferences.setConsentSettingsRaw` ignores the bool that
// SharedPreferences returns. If the write fails, the in-memory consent (and the
// providers) show the new choice, while the next launch reads the old one, so
// an opt-out is silently undone. This test records what actually happens.

import 'package:applovin_admob_sdk/src/consent/consent_manager.dart';
import 'package:applovin_admob_sdk/src/consent/consent_settings.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _FailConsentWriteStore extends InMemorySharedPreferencesStore {
  _FailConsentWriteStore() : super.empty();

  bool fail = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (fail && key == 'flutter.ad_sdk_consent_settings_v1') return false;
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _FailConsentWriteStore store;
  late SharedPreferencesStorePlatform previous;

  setUp(() async {
    messenger.setMockMethodCallHandler(
        const MethodChannel('applovin_max'), (call) async => null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/google_mobile_ads'),
        (call) async => null);
    previous = SharedPreferencesStorePlatform.instance;
    store = _FailConsentWriteStore();
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    AdPreferences.resetForTest();
    ConsentManager.resetForTest();
  });

  tearDown(() {
    SharedPreferencesStorePlatform.instance = previous;
    SharedPreferences.resetStatic();
    AdPreferences.resetForTest();
    ConsentManager.resetForTest();
    messenger.setMockMethodCallHandler(const MethodChannel('applovin_max'), null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/google_mobile_ads'), null);
  });

  test('a consent write that fails is not reported as persisted: the next '
      'launch must not read back the old, less restrictive choice without the '
      'caller being told', () async {
    var prefs = await AdPreferences.getInstance();
    final m = await ConsentManager.bootstrap(prefs: prefs);
    await m.set(
        const ConsentSettings(hasUserConsent: true, hasBeenAsked: true));

    store.fail = true;
    Object? error;
    try {
      await m.set(const ConsentSettings(
          hasUserConsent: false, hasBeenAsked: true, doNotSell: true));
    } catch (e) {
      error = e;
    }

    // "Next launch": fresh preferences cache, reads what really reached disk.
    SharedPreferences.resetStatic();
    AdPreferences.resetForTest();
    prefs = await AdPreferences.getInstance();
    final onDisk = ConsentSettings.decode(prefs.getConsentSettingsRaw());

    final stillOld = onDisk.hasUserConsent && !onDisk.doNotSell;
    expect(stillOld && error == null, isFalse,
        reason: 'the withdrawal was lost on disk and the caller saw no error');
    expect(error, isA<StateError>(),
        reason: 'the caller must be told the choice was not saved');
    expect(m.current.hasUserConsent, isFalse,
        reason: 'the SDK has recorded the withdrawal; the resume backstop '
            'reconciles the providers (same as a throwing store)');
    expect(m.current.doNotSell, isTrue);
  });
}
