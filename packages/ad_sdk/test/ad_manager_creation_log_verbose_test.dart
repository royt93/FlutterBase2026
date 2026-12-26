import 'dart:async';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/core/ad_provider_adapter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Positive control for ad_manager_creation_log_none_test.dart: with logging on,
// the cold-start line appears exactly once, after initialize(), and a second
// initialize() does not repeat it.
class _FailingAdapter implements AdProviderAdapter {
  @override
  final AdSlot appOpenSlot = AdSlot(type: AdSlotType.appOpen);
  @override
  final AdSlot interstitialSlot = AdSlot(type: AdSlotType.interstitial);
  @override
  final AdSlot rewardedSlot = AdSlot(type: AdSlotType.rewarded);

  @override
  AdEventSink? eventSink;

  @override
  bool Function() canReload = () => true;

  @override
  Future<bool> initialize(
    AdConfig config, {
    String deviceGaid = '',
    bool isAgeRestrictedUser = false,
    AdConsent? consent,
  }) async => false;

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AdConfig _config(AdLogLevel level) => AdConfig(
  provider: AdProvider.admob,
  logLevel: level,
  admob: const AdMobConfig(
    bannerId: 'b',
    interstitialId: 'i',
    appOpenId: 'ao',
    rewardedId: 'r',
  ),
);

/// Runs `AdManager().initialize()` and returns every debugPrint/print line.
Future<List<String>> _initializeCapturing(AdLogLevel level) async {
  final lines = <String>[];
  final oldDebugPrint = debugPrint;
  debugPrint = (String? m, {int? wrapWidth}) => lines.add(m ?? '');
  try {
    await runZoned(
      () => AdManager().initialize(
        config: _config(level),
        onComplete: (success, gaid) {},
      ),
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => lines.add(line),
      ),
    );
  } finally {
    debugPrint = oldDebugPrint;
  }
  return lines;
}

int _created(List<String> lines) =>
    lines.where((l) => l.contains('singleton CREATED')).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() async {
    AdManager.debugAdapterFactory = null;
    AdManager().debugSetAdapter(null);
    await AdManager().destroy();
    SafeLogger.configure(level: AdLogLevel.verbose);
  });

  test(
    'verbose logs the cold-start line once, not again on a re-initialize',
    () async {
      AdManager.debugAdapterFactory = (config) => _FailingAdapter();
      final first = await _initializeCapturing(AdLogLevel.verbose);
      expect(_created(first), 1);

      // A real host re-initialises after destroy(); the flag is per process.
      await AdManager().destroy();
      final second = await _initializeCapturing(AdLogLevel.verbose);
      expect(
        _created(second),
        0,
        reason: 'only the first initialize() logs it',
      );
    },
  );
}
