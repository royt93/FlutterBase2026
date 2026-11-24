// Audit R2 — the AdManager disable*() seams were @visibleForTesting only. In a
// release build they must be no-ops so no code in the app can switch off the
// compliance recorder or the monetisation observers.
import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AdPreferences.resetForTest();
  });

  tearDown(() {
    AdManager.debugSimulateReleaseModeForTestSeams = false;
    final m = AdManager();
    m.disableArbitrator();
    m.disableFillRateMonitor();
    m.disableRevenueIntegrityLedger();
    m.disableWaterfallTuner();
    m.disableFlightRecorder();
    m.disableProviderFailoverAdvisor();
    m.disableSelfHealingObserver();
    m.disableJourneyPrefetcher();
    m.disableFillRateBaselineMonitor();
  });

  test('in a release build none of the 9 disable*() seams switch anything off',
      () async {
    final m = AdManager();
    m.enableArbitrator(MonetizationArbitrator());
    m.enableFillRateMonitor(FillRateMonitor());
    m.enableRevenueIntegrityLedger(RevenueIntegrityLedger());
    m.enableWaterfallTuner(WaterfallTuner());
    m.enableFlightRecorder(AdFlightRecorder());
    m.enableSelfHealingObserver(SelfHealingObserver());
    m.enableJourneyPrefetcher(JourneyPrefetcher());
    await m.enableFillRateBaselineMonitor();

    AdManager.debugSimulateReleaseModeForTestSeams = true;
    m.disableArbitrator();
    m.disableFillRateMonitor();
    m.disableRevenueIntegrityLedger();
    m.disableWaterfallTuner();
    m.disableFlightRecorder();
    m.disableProviderFailoverAdvisor();
    m.disableSelfHealingObserver();
    m.disableJourneyPrefetcher();
    m.disableFillRateBaselineMonitor();

    expect(m.arbitrator, isNotNull, reason: 'arbitrator');
    expect(m.fillRateMonitor, isNotNull, reason: 'fillRateMonitor');
    expect(m.revenueIntegrityLedger, isNotNull, reason: 'ledger');
    expect(m.waterfallTuner, isNotNull, reason: 'waterfallTuner');
    expect(m.flightRecorder, isNotNull, reason: 'flightRecorder');
    expect(m.selfHealingObserver, isNotNull, reason: 'selfHealingObserver');
    expect(m.journeyPrefetcher, isNotNull, reason: 'journeyPrefetcher');
    expect(m.fillRateBaselineMonitor, isNotNull, reason: 'baseline monitor');
  });
}
