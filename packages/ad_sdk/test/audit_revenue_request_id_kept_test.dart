// Audit — when _emit rewrites an AdRevenueEvent's placement to the show-time
// one, the copy dropped `requestId`, so the revenue-integrity ledger (which
// matches by requestId) never paired the revenue with its show and raised a
// false `revenue_integrity_missing` for every show with a real placement.
import 'dart:async';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('placement rewrite keeps requestId on the revenue event', () async {
    final m = AdManager();
    final seen = <AdRevenueEvent>[];
    final sub =
        m.events.where((e) => e is AdRevenueEvent).listen((e) => seen.add(e as AdRevenueEvent));
    addTearDown(sub.cancel);

    m.debugSetLastShownPlacement(
        AdSlotType.interstitial, const AdPlacement.custom('shop'));
    m.debugEmit(const AdRevenueEvent(
      providerTag: '[Fake]',
      type: AdSlotType.interstitial,
      placement: AdPlacement.unspecified,
      valueMicros: 1000,
      currencyCode: 'USD',
      requestId: 'req-42',
    ));
    await Future<void>.delayed(Duration.zero);

    expect(seen, hasLength(1));
    expect(seen.single.placement.id, 'shop', reason: 'rewrite still happens');
    expect(seen.single.requestId, 'req-42',
        reason: 'requestId is the ledger join key and must survive the copy');
  });
}
