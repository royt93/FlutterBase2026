import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _FailOneRemoveStore extends InMemorySharedPreferencesStore {
  // ignore: use_super_parameters
  _FailOneRemoveStore(Map<String, Object> values) : super.withData(values);
  final removed = <String>[];
  @override
  Future<bool> remove(String key) async {
    if (key == 'flutter.ad_sdk_daily_count') {
      throw StateError('injected remove failure');
    }
    removed.add(key);
    return super.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('clearSdkData tries remaining keys after one remove throws', () async {
    AdPreferences.resetForTest();
    final store = _FailOneRemoveStore({
      'flutter.ad_sdk_daily_count': 5,
      'flutter.ad_sdk_event_log': 'old',
      'host_key': 'keep',
    });
    SharedPreferencesStorePlatform.instance = store;
    final prefs = await AdPreferences.getInstance();

    await expectLater(prefs.clearSdkData(), throwsA(isA<StateError>()));

    expect(store.removed, contains('flutter.ad_sdk_event_log'));
    expect(store.removed, contains('flutter.ad_sdk_flight_recorder_v1'));
    expect((await store.getAll()).containsKey('flutter.ad_sdk_event_log'), isFalse);
    expect((await store.getAllWithPrefix(''))['host_key'], 'keep');
  });
}
