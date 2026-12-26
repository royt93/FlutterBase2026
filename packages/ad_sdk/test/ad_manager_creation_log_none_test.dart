import 'dart:async';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/core/ad_provider_adapter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The cold-start line used to be printed by the constructor, before initialize()
// applied AdConfig.logLevel, so a host that only set the level in its config
// still saw it. It now comes after the logger is configured. The line is logged
// once per process, so each case lives in its own file.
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

  test('AdConfig.logLevel none alone silences the cold-start line', () async {
    AdManager.debugAdapterFactory = (config) => _FailingAdapter();
    final lines = await _initializeCapturing(AdLogLevel.none);
    expect(_created(lines), 0);
  });
}
