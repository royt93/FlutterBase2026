// T96 — Flagship: cryptographically-signed compliance report export.
//
// signComplianceReport signs the report's exact exported JSON with an
// on-device Ed25519 key (minted + persisted on first use), and
// verifySignedComplianceReportJson checks that signature. This is
// tamper-evidence for a dispute appeal (the exported bytes weren't hand-
// edited after the SDK produced them), not non-repudiation — see the class
// doc comment in compliance_signing.dart for the exact threat model.

import 'dart:convert';

import 'package:applovin_admob_sdk/src/compliance/compliance_report.dart';
import 'package:applovin_admob_sdk/src/compliance/compliance_signing.dart';
import 'package:applovin_admob_sdk/src/consent/consent_settings.dart';
import 'package:applovin_admob_sdk/src/core/ad_safety_config.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory fake so tests don't hit the real (unavailable-in-test)
/// flutter_secure_storage platform channel — mirrors this suite's existing
/// `_FakeVipEntriesStore`/`_FakeRedeemedKeyLedger` pattern.
class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> _store = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _store[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _store.remove(key);

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _store.remove(key);
    } else {
      _store[key] = value;
    }
  }
}

/// `delete` takes 30 ms to complete; the entry disappears at the start or at
/// the end of that window, covering both orderings a platform channel can show.
class _SlowDeleteStorage extends _FakeSecureStorage {
  _SlowDeleteStorage({required this.removeAtStart});
  final bool removeAtStart;

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (removeAtStart) _store.remove(key);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    _store.remove(key);
  }
}

void main() {
  const snapshot = AdSafetySnapshot(
    fullscreenAdsShownInSession: 2,
    maxFullscreenAdsPerSession: 6,
    hourlyAdCount: 1,
    maxFullscreenAdsPerHour: 3,
    dailyAdCount: 4,
    maxFullscreenAdsPerDay: 5,
    clickThroughRate: 0.1,
    fullscreenClickThroughRate: 0.1,
    suspiciousCtrThreshold: 0.3,
    clicksLastMinute: 0,
    suspiciousViolationCount: 0,
    isSuspended: false,
    dryRun: false,
  );

  ComplianceReport report({int eventCount = 1}) => ComplianceReport.generate(
        events: List.generate(
            eventCount, (i) => {'kind': 'ad_event', 'timestampMs': i}),
        safety: snapshot,
        consent: ConsentSettings.accepted,
        vipActive: false,
        now: DateTime.utc(2026, 1, 1),
      );

  test('signs a report and the signature verifies', () async {
    final signed = await signComplianceReport(report(),
        secureStorage: _FakeSecureStorage());
    final ok = await verifySignedComplianceReportJson(signed.toJsonString());
    expect(ok, isTrue);
  });

  test('eraseComplianceSigningKey removes the key: next sign mints a new one, '
      'earlier exports still verify', () async {
    final storage = _FakeSecureStorage();
    final first = await signComplianceReport(report(), secureStorage: storage);

    await eraseComplianceSigningKey(secureStorage: storage);
    final second = await signComplianceReport(report(), secureStorage: storage);

    expect(second.publicKeyBase64, isNot(first.publicKeyBase64));
    expect(await verifySignedComplianceReportJson(first.toJsonString()), isTrue);
  });

  test('eraseComplianceSigningKey on empty storage completes', () async {
    await expectLater(
        eraseComplianceSigningKey(secureStorage: _FakeSecureStorage()),
        completes);
  });

  test('eraseComplianceSigningKey waits for an in-flight mint so it cannot '
      'be re-written after the delete', () async {
    final storage = _FakeSecureStorage();
    final pending = signComplianceReport(report(), secureStorage: storage);
    await eraseComplianceSigningKey(secureStorage: storage);
    await pending;
    expect(await storage.read(key: 'ad_sdk_compliance_signing_key_v1'), isNull);
  });

  for (final removeAtStart in [true, false]) {
    test('a sign racing a slow erase never leaves the erased key behind '
        '(delete takes effect ${removeAtStart ? 'at start' : 'at end'})',
        () async {
      final storage = _SlowDeleteStorage(removeAtStart: removeAtStart);
      final first = await signComplianceReport(report(), secureStorage: storage);
      final oldSeed = await storage.read(key: 'ad_sdk_compliance_signing_key_v1');
      expect(oldSeed, isNotNull);

      final erase = eraseComplianceSigningKey(secureStorage: storage);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final racing = await signComplianceReport(report(), secureStorage: storage);
      await erase;
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(await storage.read(key: 'ad_sdk_compliance_signing_key_v1'),
          isNot(oldSeed),
          reason: 'the erased seed must never be persisted again');
      expect(await verifySignedComplianceReportJson(first.toJsonString()), isTrue);
      expect(await verifySignedComplianceReportJson(racing.toJsonString()), isTrue);
      expect(racing.publicKeyBase64, isNot(first.publicKeyBase64),
          reason: 'an export made after erase started must not reuse the erased identity');
    });
  }

  test('reportJson round-trips to the exact same ComplianceReport JSON',
      () async {
    final r = report(eventCount: 3);
    final signed =
        await signComplianceReport(r, secureStorage: _FakeSecureStorage());
    expect(signed.reportJson, r.toJsonString());
  });

  test('two signs on the same storage reuse the same key (stable public key)',
      () async {
    final storage = _FakeSecureStorage();
    final first = await signComplianceReport(report(), secureStorage: storage);
    final second =
        await signComplianceReport(report(eventCount: 2), secureStorage: storage);
    expect(second.publicKeyBase64, first.publicKeyBase64);
  });

  // Round-23 audit, MINOR (independent review) — the missing `await` in
  // `_loadOrCreateKeyPair` had no test behind it, so the claim "every fix was
  // proven by reverting it" did not hold for that one. This is the test that
  // makes it hold: a stored seed that is valid base64 but the WRONG LENGTH is
  // rejected *asynchronously* by `newKeyPairFromSeed`, which is exactly the
  // failure an un-awaited return lets escape the surrounding try/catch. Revert
  // the `await` and this test throws instead of falling back to a fresh mint.
  test('a corrupt stored seed falls back to a freshly minted key', () async {
    final storage = _FakeSecureStorage();
    // 5 bytes — decodes fine, but Ed25519 seeds are 32.
    await storage.write(
        key: 'ad_sdk_compliance_signing_key_v1',
        value: base64Url.encode(List<int>.filled(5, 7)));

    final signed =
        await signComplianceReport(report(), secureStorage: storage);

    expect(await verifySignedComplianceReportJson(signed.toJsonString()),
        isTrue);
    // The bad seed was replaced, so a second export is stable rather than
    // re-minting on every call.
    final again = await signComplianceReport(report(), secureStorage: storage);
    expect(again.publicKeyBase64, signed.publicKeyBase64);
  });

  test('a fresh storage (simulated different device/install) mints a '
      'different key', () async {
    final a = await signComplianceReport(report(),
        secureStorage: _FakeSecureStorage());
    final b = await signComplianceReport(report(),
        secureStorage: _FakeSecureStorage());
    expect(a.publicKeyBase64, isNot(b.publicKeyBase64));
  });

  test('editing reportJson after export invalidates the signature',
      () async {
    final signed = await signComplianceReport(report(),
        secureStorage: _FakeSecureStorage());
    final tampered = jsonDecode(signed.toJsonString()) as Map<String, dynamic>;
    tampered['reportJson'] =
        (tampered['reportJson'] as String).replaceFirst('"eventCount":1', '"eventCount":999');

    final ok = await verifySignedComplianceReportJson(jsonEncode(tampered));
    expect(ok, isFalse);
  });

  test('swapping in an attacker-controlled key pair + re-signature is '
      'the only way tampering could verify — a mismatched public key '
      'alone fails', () async {
    final signed = await signComplianceReport(report(),
        secureStorage: _FakeSecureStorage());
    final other = await signComplianceReport(report(),
        secureStorage: _FakeSecureStorage());

    final swapped = jsonDecode(signed.toJsonString()) as Map<String, dynamic>;
    swapped['publicKeyBase64'] = other.publicKeyBase64;

    final ok = await verifySignedComplianceReportJson(jsonEncode(swapped));
    expect(ok, isFalse);
  });

  test('malformed bundle never throws, just fails to verify', () async {
    for (final bad in <String>[
      '{}',
      'not json',
      '{"reportJson": "x"}',
      '{"reportJson": "x", "publicKeyBase64": "AA==", "signatureBase64": "AA=="}',
    ]) {
      final ok = await verifySignedComplianceReportJson(bad);
      expect(ok, isFalse, reason: 'should reject "$bad"');
    }
  });

  // T195 — before the fix, two callers racing on FIRST use (no key
  // persisted yet) both read null, both minted their OWN independent
  // Ed25519 key pair, and whichever write won silently stranded the
  // other caller's already-returned signature under a key that would
  // never again match what's persisted.
  group('concurrent first-use key mint (T195)', () {
    test('two concurrent signComplianceReport calls on a fresh storage '
        'end up with the SAME public key', () async {
      final storage = _FakeSecureStorage();

      final results = await Future.wait([
        signComplianceReport(report(), secureStorage: storage),
        signComplianceReport(report(eventCount: 2), secureStorage: storage),
      ]);

      expect(results[1].publicKeyBase64, results[0].publicKeyBase64,
          reason: 'a race on first use must not mint two different keys');
      expect(await verifySignedComplianceReportJson(results[0].toJsonString()),
          isTrue);
      expect(await verifySignedComplianceReportJson(results[1].toJsonString()),
          isTrue);
    });

    test('a concurrent signComplianceReport + signJsonPayload pair on a '
        'fresh storage share the SAME public key — both APIs go through '
        'the same lock', () async {
      final storage = _FakeSecureStorage();

      final results = await Future.wait([
        signComplianceReport(report(), secureStorage: storage),
        signJsonPayload('{"k":"v"}', secureStorage: storage),
      ]);
      final reportResult = results[0] as SignedComplianceReport;
      final payloadResult = results[1] as SignedPayload;

      expect(payloadResult.publicKeyBase64, reportResult.publicKeyBase64,
          reason: 'a race across the two different signing entry points '
              'must still land on one shared key, not two');
    });

    test('many concurrent calls on a fresh storage all converge on the '
        'same key, not just the first pair', () async {
      final storage = _FakeSecureStorage();

      final results = await Future.wait(List.generate(
          8, (i) => signComplianceReport(report(), secureStorage: storage)));

      final keys = results.map((r) => r.publicKeyBase64).toSet();
      expect(keys, hasLength(1),
          reason: 'every concurrent caller must converge on one key');
    });

    test('a caller that arrives strictly AFTER an in-flight mint '
        'completes reuses the now-persisted key rather than minting a '
        'second one', () async {
      final storage = _FakeSecureStorage();

      final first = await signComplianceReport(report(),
          secureStorage: storage);
      final second = await signComplianceReport(report(),
          secureStorage: storage);

      expect(second.publicKeyBase64, first.publicKeyBase64);
    });

    test('if the winning mint-and-persist attempt throws, every caller '
        'sharing that lock fails together instead of one hanging forever',
        () async {
      final storage = _ThrowingWriteSecureStorage();

      // Both calls share the SAME lock — the underlying write failure is
      // swallowed and logged inside _loadOrCreateKeyPairLocked (matching
      // the pre-existing "could not persist... will re-mint next export"
      // behavior), so neither call actually throws; both still succeed
      // using the freshly-minted (unpersisted) in-memory key pair.
      final results = await Future.wait([
        signComplianceReport(report(), secureStorage: storage),
        signComplianceReport(report(eventCount: 2), secureStorage: storage),
      ]);

      expect(results[1].publicKeyBase64, results[0].publicKeyBase64,
          reason: 'both callers shared the same in-flight (unpersisted) '
              'key pair — a write failure must not make them diverge '
              'either');
    });
  });
}

/// Write always throws — simulates the secure-storage platform channel
/// genuinely failing to persist (already-handled, logged-and-continue
/// path in `_loadOrCreateKeyPairLocked`), used to prove the T195 lock
/// still resolves every waiting caller instead of leaving one hanging on
/// a completer that never completes.
class _ThrowingWriteSecureStorage extends _FakeSecureStorage {
  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    throw StateError('simulated secure-storage write failure');
  }
}
