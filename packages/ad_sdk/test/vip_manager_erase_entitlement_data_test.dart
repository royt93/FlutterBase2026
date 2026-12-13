// T200 — VipManager.eraseAllEntitlementData() (live-instance path) and
// VipManager.eraseSecureEntitlementStorage() (static, no-live-instance
// path), both feeding AdManager().clearSdkData(scope:
// SdkDataErasureScope.allIncludingEntitlements, ...).

import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:applovin_admob_sdk/src/vip/_redeemed_key_ledger.dart';
import 'package:applovin_admob_sdk/src/vip/_vip_entries_store.dart';
import 'package:applovin_admob_sdk/src/vip/vip_manager.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSecure extends Mock implements FlutterSecureStorage {}

class _FakeVipEntriesStore extends VipEntriesStore {
  _FakeVipEntriesStore(super.prefs);
  String? raw;
  int eraseCalls = 0;

  @override
  Future<String?> getRaw() async => raw;
  @override
  Future<void> setRaw(String json) async => raw = json;
  @override
  Future<void> erase() async {
    eraseCalls++;
    raw = null;
  }
}

class _FakeRedeemedKeyLedger extends RedeemedKeyLedger {
  int eraseCalls = 0;
  bool _redeemed = false;

  @override
  Future<bool> isRedeemed(String kid) async => _redeemed;
  @override
  Future<void> markRedeemed(String kid) async => _redeemed = true;
  @override
  Future<void> erase() async {
    eraseCalls++;
    _redeemed = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AdPreferences prefs;

  setUp(() async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({});
    prefs = await AdPreferences.getInstance();
  });

  group('VipManager.eraseAllEntitlementData (live instance, T200)', () {
    test('clears active VIP entries (in-memory + persisted) AND the '
        'redeemed-key ledger', () async {
      final entriesStore = _FakeVipEntriesStore(prefs);
      final ledger = _FakeRedeemedKeyLedger();
      final mgr = VipManager(prefs,
          vipEntriesStore: entriesStore, redeemedKeyLedger: ledger);
      addTearDown(mgr.dispose);
      await mgr.load();

      await mgr.addVip(key: 'test_key', duration: const Duration(days: 30));
      await ledger.markRedeemed('some-kid');
      expect(mgr.isActive, isTrue);
      expect(await ledger.isRedeemed('some-kid'), isTrue);

      await mgr.eraseAllEntitlementData();

      expect(mgr.isActive, isFalse,
          reason: 'the live reactive state must reflect the erasure '
              'immediately, not just on next reload');
      expect(ledger.eraseCalls, 1,
          reason: 'the redeemed-key ledger must actually be erased too — '
              'a genuine "erase everything" request, not just revoke');
      expect(await ledger.isRedeemed('some-kid'), isFalse,
          reason: 'a previously-redeemed key must be redeemable again '
              'after a full entitlement erasure');
    });
  });

  group('VipManager.eraseSecureEntitlementStorage (static, no live '
      'instance, T200)', () {
    test('erases a fresh VipEntriesStore and RedeemedKeyLedger without '
        'needing a live VipManager', () async {
      // Simulates AdManager().clearSdkData() being called before
      // initialize() ever ran — no live VipManager instance exists. With no
      // plugin registered the delete fails, and that must now be reported.
      await expectLater(VipManager.eraseSecureEntitlementStorage(prefs),
          throwsA(isA<MissingPluginException>()));
    });
  });

  group('a failed Keystore delete is reported, not swallowed', () {
    test('RedeemedKeyLedger.erase throws when the secure delete fails',
        () async {
      final secure = _MockSecure();
      when(() => secure.delete(key: any(named: 'key')))
          .thenAnswer((_) async => throw StateError('keystore down'));
      await expectLater(
          RedeemedKeyLedger(secureStorage: secure).erase(), throwsStateError);
    });

    test('eraseAllEntitlementData still erases the ledger, then throws if the '
        'entries delete failed', () async {
      final entriesStore = _ThrowingEraseEntriesStore(prefs);
      final ledger = _FakeRedeemedKeyLedger();
      final mgr = VipManager(prefs,
          vipEntriesStore: entriesStore, redeemedKeyLedger: ledger);
      addTearDown(mgr.dispose);
      await mgr.load();

      await expectLater(mgr.eraseAllEntitlementData(), throwsStateError);
      expect(ledger.eraseCalls, 1,
          reason: 'one store failing must not skip the other');
    });
  });

  // Review 2026-12-13: write+delete outage, then the Keystore heals. The newer
  // stacked grant must survive a restart with its paid days, not be clamped to
  // 24 h as if it were a forged fallback.
  test('stacked grant survives write+delete outage then heal + restart',
      () async {
    await prefs.setVipMaxObservedClockMs(DateTime.now().millisecondsSinceEpoch);
    final data = <String, String>{};
    var broken = false;
    final st = _MockSecure();
    when(() => st.read(key: any(named: 'key')))
        .thenAnswer((i) async => data[i.namedArguments[#key]]);
    when(() => st.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((i) async {
      if (broken) throw StateError('down');
      data[i.namedArguments[#key] as String] = i.namedArguments[#value] as String;
    });
    when(() => st.delete(key: any(named: 'key'))).thenAnswer((i) async {
      if (broken) throw StateError('down');
      data.remove(i.namedArguments[#key]);
    });
    final m1 = VipManager(prefs,
        vipEntriesStore: VipEntriesStore(prefs, secureStorage: st));
    await m1.load();
    await m1.addVip(key: 'A', duration: const Duration(days: 30));
    broken = true;
    await m1.addVip(key: 'B', duration: const Duration(days: 60), stack: true);
    m1.dispose();
    broken = false;

    final m2 = VipManager(prefs,
        vipEntriesStore: VipEntriesStore(prefs, secureStorage: st));
    addTearDown(m2.dispose);
    await m2.load();
    expect(m2.expiresAt!.difference(DateTime.now()).inDays, greaterThan(80),
        reason: 'was clamped to ~23 h');
  });
}

class _ThrowingEraseEntriesStore extends _FakeVipEntriesStore {
  _ThrowingEraseEntriesStore(super.prefs);
  @override
  Future<void> erase() async => throw StateError('keystore down');
}
