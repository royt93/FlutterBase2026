// T18 — offline signed VIP keys (Ed25519).
//
// Unit: verifySignedVipKey accepts genuine keys, rejects tampered / wrong-key /
// malformed ones. Integration: VipManager.redeemSignedKey grants VIP, enforces
// per-device one-time-use, stacks distinct keys. Widget: a redeem button drives
// the VIP state. Keys are minted in-test with an ephemeral key pair, so no
// private key is committed.

import 'dart:convert';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:applovin_admob_sdk/src/vip/_redeemed_key_ledger.dart';
import 'package:applovin_admob_sdk/src/vip/_vip_entries_store.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// In-memory fake so the durable-ledger tests don't touch a real Keychain.
class _FakeRedeemedKeyLedger extends RedeemedKeyLedger {
  final Set<String> redeemed = {};

  void seed(String kid) => redeemed.add(kid);

  @override
  Future<bool> isRedeemed(String kid) async => redeemed.contains(kid);

  @override
  Future<void> markRedeemed(String kid) async => redeemed.add(kid);
}

/// In-memory fake so VIP tests don't hit the real (unavailable-in-test)
/// flutter_secure_storage platform channel.
class _FakeVipEntriesStore extends VipEntriesStore {
  _FakeVipEntriesStore(super.prefs);
  String? _raw;
  bool failWrites = false;
  @override
  Future<String?> getRaw() async => _raw;
  @override
  Future<void> setRaw(String json) async {
    if (failWrites) throw StateError('VIP entries write failed');
    _raw = json;
  }
}

class _FailingRedeemedKeyStore extends InMemorySharedPreferencesStore {
  _FailingRedeemedKeyStore() : super.empty();

  static const _ledgerKey = 'flutter.ad_sdk_redeemed_vip_kids';
  bool failWrites = true;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (failWrites && key == _ledgerKey) {
      throw StateError('redeemed key ledger write failed');
    }
    return super.setValue(valueType, key, value);
  }
}

final _ed = Ed25519();

Future<String> _pubB64(SimpleKeyPair kp) async =>
    base64Url.encode((await kp.extractPublicKey()).bytes);

// AVP2, not AVP1 — round 72 gated AVP1 behind `allowLegacyV1` (default
// false). Every test in this file that just needs "a genuine signed key"
// (not testing legacy-format acceptance specifically, which has its own
// dedicated tests below) mints AVP2 so it keeps working under the new
// default.
Future<String> _mint(SimpleKeyPair kp,
    {required int seconds, required String kid}) async {
  final farFuture = DateTime.now().add(const Duration(days: 3650));
  final payload = utf8
      .encode('$seconds|$kid|${farFuture.millisecondsSinceEpoch ~/ 1000}|');
  final sig = await _ed.sign(payload, keyPair: kp);
  return 'AVP2.${base64Url.encode(payload)}.${base64Url.encode(sig.bytes)}';
}

/// The real, now-legacy AVP1 wire format — only for the dedicated
/// `allowLegacyV1` tests below.
Future<String> _mintLegacyV1(SimpleKeyPair kp,
    {required int seconds, required String kid}) async {
  final payload = utf8.encode('$seconds|$kid');
  final sig = await _ed.sign(payload, keyPair: kp);
  return 'AVP1.${base64Url.encode(payload)}.${base64Url.encode(sig.bytes)}';
}

/// AVP2 payload = `<seconds>|<kid>|<expEpochSeconds>|<boundBundleCsv>`.
Future<String> _mintV2(SimpleKeyPair kp,
    {required int seconds,
    required String kid,
    required int expEpochSeconds,
    String boundBundle = ''}) async {
  final payload = utf8.encode('$seconds|$kid|$expEpochSeconds|$boundBundle');
  final sig = await _ed.sign(payload, keyPair: kp);
  return 'AVP2.${base64Url.encode(payload)}.${base64Url.encode(sig.bytes)}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SimpleKeyPair keyPair;
  late String pub;

  setUp(() async {
    keyPair = await _ed.newKeyPair();
    pub = await _pubB64(keyPair);
  });

  group('verifySignedVipKey', () {
    test('accepts a genuine key and decodes duration + kid', () async {
      final code = await _mint(keyPair, seconds: 3600, kid: 'abc123');
      final r = await verifySignedVipKey(code, publicKeyBase64: pub);
      expect(r.duration, const Duration(seconds: 3600));
      expect(r.keyId, 'abc123');
    });

    test('rejects a tampered payload', () async {
      final code = await _mint(keyPair, seconds: 3600, kid: 'abc123');
      final parts = code.split('.');
      // Re-encode a DIFFERENT payload (7200s) but keep the original signature.
      final forged =
          'AVP1.${base64Url.encode(utf8.encode('7200|abc123'))}.${parts[2]}';
      expect(
        () => verifySignedVipKey(forged, publicKeyBase64: pub),
        throwsA(isA<VipKeyException>()),
      );
    });

    test('rejects a key signed by a different private key', () async {
      final other = await _ed.newKeyPair();
      final code = await _mint(other, seconds: 3600, kid: 'x');
      expect(
        () => verifySignedVipKey(code, publicKeyBase64: pub),
        throwsA(isA<VipKeyException>()),
      );
    });

    test('rejects when verified against the wrong public key', () async {
      final code = await _mint(keyPair, seconds: 3600, kid: 'x');
      final otherPub = await _pubB64(await _ed.newKeyPair());
      expect(
        () => verifySignedVipKey(code, publicKeyBase64: otherPub),
        throwsA(isA<VipKeyException>()),
      );
    });

    test('rejects malformed / wrong-prefix / garbage', () async {
      for (final bad in <String>[
        'not-a-key',
        'AVP1.only-two',
        'BADP.${base64Url.encode(utf8.encode('60|k'))}.AAAA',
        '',
      ]) {
        expect(
          () => verifySignedVipKey(bad, publicKeyBase64: pub),
          throwsA(isA<VipKeyException>()),
          reason: 'should reject "$bad"',
        );
      }
    });

    test('rejects non-positive duration', () async {
      final code = await _mint(keyPair, seconds: 0, kid: 'zero');
      expect(
        () => verifySignedVipKey(code, publicKeyBase64: pub),
        throwsA(isA<VipKeyException>()),
      );
    });

    test('rejects negative duration', () async {
      final code = await _mint(keyPair, seconds: -1, kid: 'neg');
      expect(
        () => verifySignedVipKey(code, publicKeyBase64: pub),
        throwsA(isA<VipKeyException>()),
      );
    });

    test('rejects duration above the ~100-year cap', () async {
      // _maxSeconds = 100 * 365 * 24 * 60 * 60. One second past it must reject
      // — guards against a corrupt/absurd key minting a 10 000-year VIP grant.
      const overCap = 100 * 365 * 24 * 60 * 60 + 1;
      final code = await _mint(keyPair, seconds: overCap, kid: 'toolong');
      expect(
        () => verifySignedVipKey(code, publicKeyBase64: pub),
        throwsA(isA<VipKeyException>()),
      );
    });

    test('accepts duration exactly at the ~100-year cap', () async {
      const atCap = 100 * 365 * 24 * 60 * 60;
      final code = await _mint(keyPair, seconds: atCap, kid: 'atcap');
      final r = await verifySignedVipKey(code, publicKeyBase64: pub);
      expect(r.duration, const Duration(seconds: atCap));
    });

    test('rejects empty key id', () async {
      final code = await _mint(keyPair, seconds: 3600, kid: '');
      expect(
        () => verifySignedVipKey(code, publicKeyBase64: pub),
        throwsA(isA<VipKeyException>()),
      );
    });
  });

  group('legacy AVP1 gating (round 72 — allowLegacyV1)', () {
    test('AVP1 key is rejected by default', () async {
      final code = await _mintLegacyV1(keyPair, seconds: 3600, kid: 'legacy1');
      expect(
        () => verifySignedVipKey(code, publicKeyBase64: pub),
        throwsA(isA<VipKeyException>()),
      );
    });

    test('AVP1 key is accepted when allowLegacyV1: true is passed', () async {
      final code = await _mintLegacyV1(keyPair, seconds: 3600, kid: 'legacy2');
      final r = await verifySignedVipKey(code,
          publicKeyBase64: pub, allowLegacyV1: true);
      expect(r.duration, const Duration(seconds: 3600));
      expect(r.keyId, 'legacy2');
    });
  });

  group('VipManager.redeemSignedKey', () {
    late AdPreferences prefs;
    late _FakeVipEntriesStore store;

    setUp(() async {
      AdPreferences.resetForTest();
      SharedPreferences.setMockInitialValues({});
      prefs = await AdPreferences.getInstance();
      store = _FakeVipEntriesStore(prefs);
      await VipManager(prefs, vipEntriesStore: store).revokeAll();
    });

    test('valid key grants VIP', () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 7200, kid: 'grant1');
      final r = await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(r.ok, isTrue);
      expect(r.status, VipRedeemStatus.success);
      expect(mgr.isActive, isTrue);
      expect(r.entry, isNotNull);
    });

    // Round-72 audit follow-up — the two tests above the `VipManager.
    // redeemSignedKey` group only exercised `allowLegacyV1` through the
    // low-level `verifySignedVipKey`. This proves the flag also works
    // end-to-end through the manager (the path a real host actually calls),
    // both ways: rejected by manager default, granted when the caller opts
    // in.
    test('AVP1 key is rejected by the manager under the default (false)',
        () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mintLegacyV1(keyPair, seconds: 7200, kid: 'v1mgr1');
      final r = await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(r.ok, isFalse);
      expect(mgr.isActive, isFalse);
    });

    test('AVP1 key grants VIP through the manager when allowLegacyV1: true',
        () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mintLegacyV1(keyPair, seconds: 7200, kid: 'v1mgr2');
      final r = await mgr.redeemSignedKey(code,
          publicKeyBase64: pub, allowLegacyV1: true);

      expect(r.ok, isTrue);
      expect(r.status, VipRedeemStatus.success);
      expect(mgr.isActive, isTrue);
      expect(r.entry, isNotNull);
    });

    test(
        'AVP2 key past its absolute expiry is rejected even when the '
        "device's high-water clock mark, not raw DateTime.now(), is what "
        'catches it (M2)', () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // Key's absolute expiry is 5 minutes from now by the raw clock —
      // still "valid" if redeemSignedKey used DateTime.now() directly.
      final expEpochSeconds = (nowMs ~/ 1000) + 300;
      final code = await _mintV2(keyPair,
          seconds: 3600, kid: 'v2expired', expEpochSeconds: expEpochSeconds);

      // Simulate a clock previously observed 10 minutes ahead of "now" —
      // same technique as the anti-rollback tests above: seed the
      // persisted high-water mark directly rather than move the OS clock.
      await prefs.setVipMaxObservedClockMs(nowMs + 600000);

      final r = await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(r.ok, isFalse,
          reason: 'redeemSignedKey must clamp through the anti-rollback '
              'high-water mark (_effectiveNow), not the raw device clock, '
              "when checking an AVP2 key's absolute expiry");
      expect(r.status, VipRedeemStatus.invalid);
      expect(mgr.isActive, isFalse);
    });

    test('offline device is rejected before the key is even checked',
        () async {
      final mgr = VipManager(prefs,
          vipEntriesStore: store, isConnectedCheck: () => false);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 7200, kid: 'offline1');
      final r = await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(r.ok, isFalse);
      expect(r.status, VipRedeemStatus.invalid);
      expect(mgr.isActive, isFalse);

      // The key must still be redeemable once the device is back online —
      // being offline is not a "used" outcome, just a blocked attempt.
      final mgrOnline = VipManager(prefs, vipEntriesStore: store);
      await mgrOnline.load();
      addTearDown(mgrOnline.dispose);
      final retry = await mgrOnline.redeemSignedKey(code, publicKeyBase64: pub);
      expect(retry.ok, isTrue,
          reason: 'a key rejected only for being offline must still work '
              'once connectivity returns');
    });

    test('same key id cannot be redeemed twice on this device', () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 3600, kid: 'once');
      final first = await mgr.redeemSignedKey(code, publicKeyBase64: pub);
      final second = await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(first.ok, isTrue);
      expect(second.status, VipRedeemStatus.alreadyUsed);
    });

    test('retry after replay-ledger failure and restart preserves grant', () async {
      AdPreferences.resetForTest();
      SharedPreferences.setMockInitialValues({});
      final failingStore = _FailingRedeemedKeyStore();
      SharedPreferencesStorePlatform.instance = failingStore;
      prefs = await AdPreferences.getInstance();
      store = _FakeVipEntriesStore(prefs);
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 3600, kid: 'ledger-fail');
      await expectLater(
        mgr.redeemSignedKey(code, publicKeyBase64: pub, stack: true),
        throwsA(isA<StateError>()),
      );
      final firstExpiry = mgr.expiresAt!;
      expect(VipEntry.decodeList(await store.getRaw()).single.expiresAt,
          firstExpiry);
      expect((await failingStore.getAll())['flutter.ad_sdk_redeemed_vip_kids'],
          isNull);
      final sameProcessRetry = await mgr.redeemSignedKey(
        code, publicKeyBase64: pub, stack: true);
      expect(sameProcessRetry.status, VipRedeemStatus.alreadyUsed);
      expect(mgr.expiresAt, firstExpiry);
      mgr.dispose();

      failingStore.failWrites = false;
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = failingStore;
      AdPreferences.resetForTest();
      prefs = await AdPreferences.getInstance();
      final restartedManager = VipManager(
        prefs,
        vipEntriesStore: store,
      );
      await restartedManager.load();
      addTearDown(restartedManager.dispose);

      final retry = await restartedManager.redeemSignedKey(
        code,
        publicKeyBase64: pub,
        stack: true,
      );

      expect(retry.ok, isTrue);
      expect(restartedManager.expiresAt, firstExpiry);
      expect(prefs.isVipKeyIdRedeemed('ledger-fail'), isTrue);
      expect((await failingStore.getAll())['flutter.ad_sdk_redeemed_vip_kids'],
          contains('ledger-fail'));
    });

    test('retry persists a failed grant before recording redeemed key', () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);
      store.failWrites = true;
      final code = await _mint(keyPair, seconds: 3600, kid: 'grant-write-fail');

      await expectLater(
        mgr.redeemSignedKey(code, publicKeyBase64: pub, stack: true),
        throwsStateError,
      );
      final firstGrant = mgr.entries.single;
      expect(VipEntry.decodeList(await store.getRaw()), isEmpty);
      expect(prefs.isVipKeyIdRedeemed('grant-write-fail'), isFalse);
      await expectLater(
        mgr.redeemSignedKey(code, publicKeyBase64: pub, stack: true),
        throwsStateError,
      );
      expect(mgr.entries.single.expiresAt, firstGrant.expiresAt);
      expect(prefs.isVipKeyIdRedeemed('grant-write-fail'), isFalse);

      store.failWrites = false;
      final retry = await mgr.redeemSignedKey(
        code, publicKeyBase64: pub, stack: true);
      expect(retry.ok, isTrue);
      expect(mgr.entries.single.expiresAt, firstGrant.expiresAt);
      expect(VipEntry.decodeList(await store.getRaw()).single.expiresAt,
          firstGrant.expiresAt);
      expect(prefs.isVipKeyIdRedeemed('grant-write-fail'), isTrue);
    });

    test('retry preserves absorbed grant after its direct row is purged', () async {
      SharedPreferences.setMockInitialValues({});
      final backend = _FailingRedeemedKeyStore();
      SharedPreferencesStorePlatform.instance = backend;
      AdPreferences.resetForTest();
      prefs = await AdPreferences.getInstance();
      store = _FakeVipEntriesStore(prefs);
      final firstManager = VipManager(prefs, vipEntriesStore: store);
      await firstManager.load();
      addTearDown(firstManager.dispose);
      final codeA = await _mint(keyPair, seconds: 3600, kid: 'absorbed-a');
      await expectLater(
        firstManager.redeemSignedKey(codeA, publicKeyBase64: pub, stack: true),
        throwsStateError,
      );
      firstManager.dispose();

      backend.failWrites = false;
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = backend;
      AdPreferences.resetForTest();
      prefs = await AdPreferences.getInstance();
      final stackingManager = VipManager(prefs, vipEntriesStore: store);
      await stackingManager.load();
      addTearDown(stackingManager.dispose);
      final codeB = await _mint(keyPair, seconds: 3600, kid: 'absorbed-b');
      expect((await stackingManager.redeemSignedKey(
        codeB, publicKeyBase64: pub, stack: true)).ok, isTrue);
      expect(prefs.isVipKeyIdRedeemed('absorbed-a'), isFalse);
      expect(stackingManager.entries.last.stackedFrom,
          contains('SIGNED_ABSORBED-A'));
      stackingManager.dispose();

      // Move the persisted grant timeline forward without changing the OS clock.
      const elapsed = Duration(minutes: 61);
      final shifted = VipEntry.decodeList(await store.getRaw()).map((entry) {
        return VipEntry(
          key: entry.key,
          grantedAt: entry.grantedAt.subtract(elapsed),
          expiresAt: entry.expiresAt.subtract(elapsed),
          stackedFrom: entry.stackedFrom,
          stackWindows: entry.stackWindows.map((key, window) => MapEntry(
              key, window.map((ms) => ms - elapsed.inMilliseconds).toList())),
          processedRevocations: entry.processedRevocations,
        );
      }).toList();
      await store.setRaw(VipEntry.encodeList(shifted));
      final retryManager = VipManager(prefs, vipEntriesStore: store);
      await retryManager.load();
      addTearDown(retryManager.dispose);
      expect(retryManager.entries.single.key, 'SIGNED_ABSORBED-B');
      expect(retryManager.entries.single.stackedFrom,
          contains('SIGNED_ABSORBED-A'));
      final beforeRetry = retryManager.expiresAt;

      final retry = await retryManager.redeemSignedKey(
        codeA, publicKeyBase64: pub, stack: true);

      expect(retry.status, VipRedeemStatus.alreadyUsed);
      expect(retry.entry, isNull);
      expect(retryManager.expiresAt, beforeRetry);
      expect(prefs.isVipKeyIdRedeemed('absorbed-a'), isTrue);
      expect((await backend.getAll())['flutter.ad_sdk_redeemed_vip_kids'],
          contains('absorbed-a'));
      expect(VipEntry.decodeList(await store.getRaw()).single.key,
          'SIGNED_ABSORBED-B');
    });

    for (final failure in ['entries', 'ledger']) {
      test('absorbed grant retry survives $failure write failure', () async {
        SharedPreferences.setMockInitialValues({});
        final backend = _FailingRedeemedKeyStore()..failWrites = false;
        SharedPreferencesStorePlatform.instance = backend;
        AdPreferences.resetForTest();
        prefs = await AdPreferences.getInstance();
        store = _FakeVipEntriesStore(prefs);
        final now = DateTime.now();
        final expiry = now.add(const Duration(hours: 1));
        await store.setRaw(VipEntry.encodeList([
          VipEntry(key: 'SIGNED_B', grantedAt: now, expiresAt: expiry,
              stackedFrom: {'SIGNED_ABSORBED-RETRY'}),
        ]));
        final manager = VipManager(prefs, vipEntriesStore: store);
        await manager.load();
        addTearDown(manager.dispose);
        final code = await _mint(keyPair, seconds: 3600, kid: 'absorbed-retry');
        store.failWrites = failure == 'entries';
        backend.failWrites = failure == 'ledger';

        await expectLater(
          manager.redeemSignedKey(code, publicKeyBase64: pub, stack: true),
          throwsStateError,
        );
        expect(manager.expiresAt, expiry);
        expect((await backend.getAll())['flutter.ad_sdk_redeemed_vip_kids'],
            isNull);
        manager.dispose();

        store.failWrites = false;
        backend.failWrites = false;
        SharedPreferences.setMockInitialValues({});
        SharedPreferencesStorePlatform.instance = backend;
        AdPreferences.resetForTest();
        prefs = await AdPreferences.getInstance();
        final restarted = VipManager(prefs, vipEntriesStore: store);
        await restarted.load();
        addTearDown(restarted.dispose);
        final retry = await restarted.redeemSignedKey(
          code, publicKeyBase64: pub, stack: true);
        expect(retry.status, VipRedeemStatus.alreadyUsed);
        expect(restarted.expiresAt, expiry);
        expect(restarted.entries.single.key, 'SIGNED_B');
        expect((await backend.getAll())['flutter.ad_sdk_redeemed_vip_kids'],
            contains('absorbed-retry'));
      });
    }

    test('replay remains possible once failed-ledger grant evidence expires',
        () async {
      SharedPreferences.setMockInitialValues({});
      final backend = _FailingRedeemedKeyStore();
      SharedPreferencesStorePlatform.instance = backend;
      AdPreferences.resetForTest();
      prefs = await AdPreferences.getInstance();
      store = _FakeVipEntriesStore(prefs);
      final manager = VipManager(prefs, vipEntriesStore: store);
      await manager.load();
      addTearDown(manager.dispose);
      final code = await _mint(keyPair, seconds: 3600, kid: 'expired-evidence');
      await expectLater(
        manager.redeemSignedKey(code, publicKeyBase64: pub, stack: true),
        throwsStateError,
      );
      await manager.addVip(
          key: 'later-grant', duration: const Duration(hours: 1), stack: true);
      expect(manager.entries.last.stackedFrom,
          contains('SIGNED_EXPIRED-EVIDENCE'));
      manager.dispose();

      const elapsed = Duration(hours: 3);
      final expired = VipEntry.decodeList(await store.getRaw()).map((entry) =>
          VipEntry(
            key: entry.key,
            grantedAt: entry.grantedAt.subtract(elapsed),
            expiresAt: entry.expiresAt.subtract(elapsed),
            stackedFrom: entry.stackedFrom,
            stackWindows: entry.stackWindows.map((key, window) => MapEntry(
                key, window.map((ms) => ms - elapsed.inMilliseconds).toList())),
            processedRevocations: entry.processedRevocations,
          )).toList();
      await store.setRaw(VipEntry.encodeList(expired));
      backend.failWrites = false;
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = backend;
      AdPreferences.resetForTest();
      prefs = await AdPreferences.getInstance();
      final restarted = VipManager(prefs, vipEntriesStore: store);
      await restarted.load();
      addTearDown(restarted.dispose);
      expect(restarted.entries, isEmpty);
      expect(prefs.isVipKeyIdRedeemed('expired-evidence'), isFalse);

      final retry = await restarted.redeemSignedKey(
          code, publicKeyBase64: pub, stack: true);

      expect(retry.status, VipRedeemStatus.success);
      expect(restarted.isActive, isTrue);
      expect(restarted.entries.single.key, 'SIGNED_EXPIRED-EVIDENCE');
    });

    test('distinct keys stack the VIP window', () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      await mgr.redeemSignedKey(await _mint(keyPair, seconds: 3600, kid: 'a'),
          publicKeyBase64: pub);
      final afterFirst = mgr.expiresAt!;
      await mgr.redeemSignedKey(await _mint(keyPair, seconds: 3600, kid: 'b'),
          publicKeyBase64: pub, stack: true);
      final afterSecond = mgr.expiresAt!;

      expect(afterSecond.isAfter(afterFirst), isTrue,
          reason: 'second distinct key stacks onto the window');
    });

    test('concurrent double-redeem of the same key grants only once', () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 3600, kid: 'concurrent');
      // Fire both without awaiting the first (simulates a double-tap).
      final results = await Future.wait([
        mgr.redeemSignedKey(code, publicKeyBase64: pub),
        mgr.redeemSignedKey(code, publicKeyBase64: pub),
      ]);

      final successes = results.where((r) => r.ok).length;
      expect(successes, 1, reason: 'exactly one concurrent redeem may grant');
      expect(
          results.any((r) => r.status == VipRedeemStatus.alreadyUsed), isTrue,
          reason: 'the loser is rejected as already used');
    });

    test('invalid key does not grant VIP', () async {
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final r = await mgr.redeemSignedKey('garbage', publicKeyBase64: pub);
      expect(r.status, VipRedeemStatus.invalid);
      expect(mgr.isActive, isFalse);
    });

    test(
        'a fresh VipManager instance (simulated app restart) still rejects '
        'an already-redeemed key id — proves rejection reads persisted '
        'SharedPreferences, not just in-memory _signedKidsInFlight state',
        () async {
      final code = await _mint(keyPair, seconds: 3600, kid: 'restart-kid');

      // "Session 1": redeem on a first VipManager instance, then dispose it —
      // its in-memory _signedKidsInFlight set dies with it.
      final mgr1 = VipManager(prefs, vipEntriesStore: store);
      await mgr1.load();
      final first = await mgr1.redeemSignedKey(code, publicKeyBase64: pub);
      mgr1.dispose();
      expect(first.ok, isTrue);

      // "Session 2": brand-new VipManager over the SAME (persisted) store —
      // nothing carries over except what was actually written to storage.
      final mgr2 = VipManager(prefs, vipEntriesStore: store);
      await mgr2.load();
      addTearDown(mgr2.dispose);
      final second = await mgr2.redeemSignedKey(code, publicKeyBase64: pub);

      expect(second.status, VipRedeemStatus.alreadyUsed,
          reason: 'redeemed key ids must survive process restart via '
              'SharedPreferences, not just an in-memory guard');
    });
  });

  group('redeemSignedKey — durable (iOS Keychain) ledger backstop', () {
    // Simulates the scenario the plain SharedPreferences ledger cannot
    // cover: an uninstall wipes `_prefs`, but the RedeemedKeyLedger's
    // Keychain-backed store (mocked here) survives.
    late AdPreferences prefs;
    late _FakeVipEntriesStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await AdPreferences.getInstance();
      store = _FakeVipEntriesStore(prefs);
      await VipManager(prefs, vipEntriesStore: store).revokeAll();
    });

    test(
        'kid already present in the durable ledger is rejected even though '
        'the SharedPreferences ledger (this "install") has never seen it',
        () async {
      final ledger = _FakeRedeemedKeyLedger()..seed('pre-redeemed');
      final mgr =
          VipManager(prefs, redeemedKeyLedger: ledger, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 3600, kid: 'pre-redeemed');
      final r = await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(r.status, VipRedeemStatus.alreadyUsed);
      expect(mgr.isActive, isFalse);
    });

    test('successful redeem marks the kid into the durable ledger too',
        () async {
      final ledger = _FakeRedeemedKeyLedger();
      final mgr =
          VipManager(prefs, redeemedKeyLedger: ledger, vipEntriesStore: store);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 3600, kid: 'newly-redeemed');
      final r = await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(r.ok, isTrue);
      expect(ledger.redeemed, contains('newly-redeemed'));
    });
  });

  group('redeemSignedKey never logs the raw key string', () {
    late AdPreferences logPrefs;
    late _FakeVipEntriesStore logStore;
    final captured = <String>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      logPrefs = await AdPreferences.getInstance();
      logStore = _FakeVipEntriesStore(logPrefs);
      await VipManager(logPrefs, vipEntriesStore: logStore).revokeAll();
      captured.clear();
      SafeLogger.configure(
        level: AdLogLevel.verbose,
        onLog: (level, tag, message) => captured.add(message),
      );
      addTearDown(SafeLogger.resetForTest);
    });

    test('valid redeem never logs the full code, only the (non-secret) kid',
        () async {
      final mgr = VipManager(logPrefs, vipEntriesStore: logStore);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 3600, kid: 'nolog-ok');
      await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(captured, isNotEmpty);
      for (final line in captured) {
        expect(line.contains(code), isFalse,
            reason: 'log line leaked the raw signed key: $line');
      }
    });

    test('invalid/malformed key redeem never logs the raw code', () async {
      final mgr = VipManager(logPrefs, vipEntriesStore: logStore);
      await mgr.load();
      addTearDown(mgr.dispose);

      const badCode = 'AVP1.dG90YWxseS1zZWNyZXQtcGF5bG9hZA==.YmFkc2ln';
      await mgr.redeemSignedKey(badCode, publicKeyBase64: pub);

      expect(captured, isNotEmpty);
      for (final line in captured) {
        expect(line.contains(badCode), isFalse,
            reason: 'log line leaked the raw rejected key: $line');
      }
    });

    test('already-used redeem attempt never logs the raw code', () async {
      final mgr = VipManager(logPrefs, vipEntriesStore: logStore);
      await mgr.load();
      addTearDown(mgr.dispose);

      final code = await _mint(keyPair, seconds: 3600, kid: 'nolog-reuse');
      await mgr.redeemSignedKey(code, publicKeyBase64: pub);
      captured.clear();
      await mgr.redeemSignedKey(code, publicKeyBase64: pub);

      expect(captured, isNotEmpty);
      for (final line in captured) {
        expect(line.contains(code), isFalse,
            reason: 'log line leaked the raw reused key: $line');
      }
    });
  });

  group('widget: redeem button drives VIP state', () {
    testWidgets('tapping redeem with a valid key activates VIP',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await AdPreferences.getInstance();
      final store = _FakeVipEntriesStore(prefs);
      await VipManager(prefs, vipEntriesStore: store).revokeAll();
      final mgr = VipManager(prefs, vipEntriesStore: store);
      await mgr.load();

      final code = await _mint(keyPair, seconds: 3600, kid: 'widget1');
      String status = 'none';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  Text('status:$status'),
                  ElevatedButton(
                    onPressed: () async {
                      final r =
                          await mgr.redeemSignedKey(code, publicKeyBase64: pub);
                      setState(() => status = r.status.name);
                    },
                    child: const Text('Redeem'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Redeem'));
      // AVP2's real Ed25519 verify + a PackageInfo platform-channel read (for
      // the app-binding check) don't reliably complete under pumpAndSettle()
      // alone inside a testWidgets fake-async zone — same escape hatch as
      // vip_redeem_screen_test.dart uses for the same reason.
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(find.text('status:success'), findsOneWidget);
      expect(mgr.isActive, isTrue);

      // Cancel the entry-expiry Timer before the widget-binding invariant check.
      mgr.dispose();
    });
  });
}
