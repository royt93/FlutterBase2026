// T202 — append-only, tamper-evident (SHA-256 hash chain) history of consent
// changes, kept separate from `ConsentSettings` (current state) and
// `ComplianceReport` (point-in-time snapshot). Covers: append/chain,
// verifyChain() detecting tampering, persistence round-trip, clear().

import 'dart:async';
import 'dart:convert';

import 'package:applovin_admob_sdk/src/compliance/compliance_signing.dart';
import 'package:applovin_admob_sdk/src/compliance/consent_provenance_journal.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _FailingJournalStore extends InMemorySharedPreferencesStore {
  _FailingJournalStore() : super.empty();

  static const _journalKey = 'flutter.ad_sdk_consent_provenance_journal_v1';
  static const _anchorKey = 'flutter.ad_sdk_consent_provenance_anchor_state_v1';
  bool failJournalWrite = true;
  bool returnFalseForJournalWrite = false;
  bool failCursorWrite = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (failJournalWrite && key == _journalKey) {
      throw StateError('journal write failed');
    }
    if (returnFalseForJournalWrite && key == _journalKey) {
      return Future.value(false);
    }
    if (failCursorWrite && key == _anchorKey) {
      throw StateError('anchor cursor write failed');
    }
    return super.setValue(valueType, key, value);
  }
}

class _HeldAckStore extends InMemorySharedPreferencesStore {
  _HeldAckStore() : super.empty();
  final ackStarted = Completer<void>();
  final releaseAck = Completer<void>();
  final clearStarted = Completer<void>();
  final releaseClear = Completer<void>();
  bool holdAck = false;
  bool holdBeforeCommit = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (holdAck && holdBeforeCommit &&
        key.endsWith('consent_provenance_anchor_state_v1')) {
      holdAck = false;
      ackStarted.complete();
      await releaseAck.future;
    }
    final result = await super.setValue(valueType, key, value);
    if (holdAck && key.endsWith('consent_provenance_anchor_state_v1')) {
      holdAck = false;
      ackStarted.complete();
      await releaseAck.future;
    }
    return result;
  }

  @override
  Future<bool> remove(String key) async {
    if (key.endsWith('consent_provenance_journal_v1')) {
      clearStarted.complete();
      await releaseClear.future;
    }
    return super.remove(key);
  }
}

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> _values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values[key];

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
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }
}

class _FailingArchiveStore extends InMemorySharedPreferencesStore {
  _FailingArchiveStore()
      : super.withData(
            {'flutter.ad_sdk_consent_provenance_journal_v1': '[{"bad":'});

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.ad_sdk_consent_provenance_corrupt_archive_v1') {
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

/// The first archive write succeeds, the second (the `cleared` marker) fails.
class _FailSecondArchiveWriteStore extends InMemorySharedPreferencesStore {
  _FailSecondArchiveWriteStore()
      : super.withData(
            {'flutter.ad_sdk_consent_provenance_journal_v1': '[{"bad":'});

  int _archiveWrites = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.ad_sdk_consent_provenance_corrupt_archive_v1' &&
        ++_archiveWrites == 2) {
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

class _FailingRemoveStore extends InMemorySharedPreferencesStore {
  _FailingRemoveStore()
      : super.withData(
            {'flutter.ad_sdk_consent_provenance_journal_v1': '[{"bad":'});

  bool failRemove = true;

  @override
  Future<bool> remove(String key) async {
    if (failRemove && key == 'flutter.ad_sdk_consent_provenance_journal_v1') {
      return false;
    }
    return super.remove(key);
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

  test('starts empty', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    expect(journal.entries, isEmpty);
    expect(journal.entriesPage(offset: 0), isEmpty);
  });

  test(
    'entriesPage returns an ordered immutable slice without mutation',
    () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      for (var i = 0; i < 5; i++) {
        await journal.append(
          source: 'host-$i',
          policyRevision: 'policy-v1',
          hasUserConsent: i.isEven,
          isAgeRestrictedUser: false,
          doNotSell: false,
          now: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
        );
      }
      final beforeRaw = prefs.getConsentProvenanceJournalRaw();
      final firstPage = journal.entriesPage(offset: 1, limit: 2);
      final lastPage = journal.entriesPage(offset: 4, limit: 2);

      expect(firstPage.map((entry) => entry.source), ['host-1', 'host-2']);
      expect(lastPage.map((entry) => entry.source), ['host-4']);
      expect(journal.entriesPage(offset: 10), isEmpty);
      expect(() => firstPage.clear(), throwsUnsupportedError);
      expect(prefs.getConsentProvenanceJournalRaw(), beforeRaw);
      expect(journal.entries, hasLength(5));
    },
  );

  test('entriesPage defaults to 100 entries and caps limit at 500', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    for (var i = 0; i < 501; i++) {
      await journal.append(
        source: 'host',
        policyRevision: 'policy-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
        now: DateTime.utc(2026, 1, 1).add(Duration(seconds: i)),
      );
    }

    expect(journal.entriesPage(offset: 0), hasLength(100));
    expect(journal.entriesPage(offset: 0, limit: 500), hasLength(500));
    expect(journal.entriesPage(offset: 500, limit: 500), hasLength(1));
    expect(
      journal.entriesPage(offset: 0x7fffffffffffffff, limit: 500),
      isEmpty,
    );

    final storage = _MemorySecureStorage();
    final signed = await signJsonPayload(
      journal.toPayloadJson(),
      secureStorage: storage,
    );
    final payload = jsonDecode(signed.payloadJson) as List<dynamic>;
    expect(payload, hasLength(501));
    expect(await verifySignedJsonPayload(signed.toJsonString()), isTrue);
  });

  test('entriesPage rejects invalid offsets and page sizes', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    expect(() => journal.entriesPage(offset: -1), throwsArgumentError);
    expect(() => journal.entriesPage(offset: 0, limit: 0), throwsArgumentError);
    expect(
      () => journal.entriesPage(offset: 0, limit: -1),
      throwsArgumentError,
    );
    expect(
      () => journal.entriesPage(offset: 0, limit: 501),
      throwsArgumentError,
    );
  });

  test('append records one entry with the given fields', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    final entry = await journal.append(
      source: 'ump',
      policyRevision: 'ump-v1',
      hasUserConsent: true,
      isAgeRestrictedUser: false,
      doNotSell: false,
      regionSignal: 'DE',
    );
    expect(journal.entries, [entry]);
    expect(entry.source, 'ump');
    expect(entry.policyRevision, 'ump-v1');
    expect(entry.hasUserConsent, isTrue);
    expect(entry.regionSignal, 'DE');
    expect(entry.entryHash, isNotEmpty);
  });

  test('second entry hash depends on the first entry (chained)', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    final first = await journal.append(
      source: 'host',
      policyRevision: 'ump-v1',
      hasUserConsent: false,
      isAgeRestrictedUser: false,
      doNotSell: false,
    );
    final second = await journal.append(
      source: 'host',
      policyRevision: 'ump-v1',
      hasUserConsent: true,
      isAgeRestrictedUser: false,
      doNotSell: false,
    );
    expect(second.entryHash, isNot(first.entryHash));
    expect(await journal.verifyChain(), isTrue);
  });

  test('verifyChain detects a tampered entry', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    await journal.append(
      source: 'host',
      policyRevision: 'ump-v1',
      hasUserConsent: false,
      isAgeRestrictedUser: false,
      doNotSell: false,
    );
    await journal.append(
      source: 'host',
      policyRevision: 'ump-v1',
      hasUserConsent: true,
      isAgeRestrictedUser: false,
      doNotSell: false,
    );
    expect(await journal.verifyChain(), isTrue);

    // Simulate a hand-edited entry (e.g. someone rewriting the persisted
    // JSON directly) by rebuilding a journal from tampered JSON.
    final tamperedJson = journal.entries.map((e) => e.toJson()).toList();
    tamperedJson[0]['hasUserConsent'] = true; // flip a field post-hash
    final tampered = ConsentProvenanceJournal.fromEntries(
      prefs,
      tamperedJson.map(ConsentProvenanceEntry.fromJson).toList(),
    );
    expect(await tampered.verifyChain(), isFalse);
  });

  test('persists across reload from the same AdPreferences', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    await journal.append(
      source: 'manual',
      policyRevision: 'ump-v1',
      hasUserConsent: true,
      isAgeRestrictedUser: false,
      doNotSell: true,
    );

    final reloaded = await ConsentProvenanceJournal.load(prefs);
    expect(reloaded.entries.length, 1);
    expect(reloaded.entries.single.source, 'manual');
    expect(reloaded.entries.single.doNotSell, isTrue);
    expect(await reloaded.verifyChain(), isTrue);
  });

  test('clear() wipes in-memory and persisted entries', () async {
    final journal = await ConsentProvenanceJournal.load(prefs);
    await journal.append(
      source: 'host',
      policyRevision: 'ump-v1',
      hasUserConsent: true,
      isAgeRestrictedUser: false,
      doNotSell: false,
    );
    await journal.clear();
    expect(journal.entries, isEmpty);

    final reloaded = await ConsentProvenanceJournal.load(prefs);
    expect(reloaded.entries, isEmpty);
  });

  test(
    'clearSdkData() leaves the journal alone by default, both erasure scopes',
    () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      await journal.append(
        source: 'host',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );

      await prefs.clearSdkData();
      expect(
        (await ConsentProvenanceJournal.load(prefs)).entries,
        hasLength(1),
      );

      await prefs.clearSdkData(
        scope: SdkDataErasureScope.allIncludingEntitlements,
        confirmedEntitlementErasure: true,
      );
      expect(
        (await ConsentProvenanceJournal.load(prefs)).entries,
        hasLength(1),
      );
    },
  );

  test(
    'clearSdkData(purgeConsentProvenanceJournal: true) removes it',
    () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      await journal.append(
        source: 'host',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );

      await prefs.clearSdkData(purgeConsentProvenanceJournal: true);
      expect((await ConsentProvenanceJournal.load(prefs)).entries, isEmpty);
    },
  );

  test(
    'two overlapping append() calls never corrupt the chain (audit finding A)',
    () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      // Fired without awaiting between them — both start, both read
      // `prevHash` before either finishes hashing/persisting, exactly the
      // interleaving `ConsentManager.set()`/`.reset()` can produce (neither
      // call is serialized against the other at that layer).
      final a = journal.append(
        source: 'host',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      final b = journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: false,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await Future.wait([a, b]);

      expect(journal.entries, hasLength(2));
      expect(
        await journal.verifyChain(),
        isTrue,
        reason:
            'two legitimate, un-tampered concurrent writes must never '
            'produce a chain verifyChain() flags as tampered',
      );
    },
  );

  for (final raw in ['not valid json{{{', '{}', '[1]', 'null', '']) {
    test('load rejects corrupt JSON without replacing it: $raw', () async {
      await prefs.setConsentProvenanceJournalRaw(raw);
      await expectLater(ConsentProvenanceJournal.load(prefs),
          throwsA(isA<FormatException>()));
      expect(prefs.getConsentProvenanceJournalRaw(), raw);
    });
  }

  for (final badIndex in [0, 1, 2]) {
    test('a malformed row $badIndex preserves the complete stored journal',
        () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      for (var i = 0; i < 3; i++) {
        await journal.append(source: 'entry-$i', policyRevision: 'ump-v1',
            hasUserConsent: true, isAgeRestrictedUser: false, doNotSell: false);
      }
      final rows = jsonDecode(journal.toPayloadJson()) as List;
      (rows[badIndex] as Map).remove('doNotSell');
      final corrupted = jsonEncode(rows);
      await prefs.setConsentProvenanceJournalRaw(corrupted);
      final anchorBefore = prefs.getConsentProvenanceAnchorState();

      await expectLater(ConsentProvenanceJournal.load(prefs,
          onEntryAppended: (_) {}), throwsA(isA<FormatException>()));

      expect(prefs.getConsentProvenanceJournalRaw(), corrupted);
      expect(prefs.getConsentProvenanceAnchorState(), anchorBefore);
    });
  }

  // Round 51 audit fix (MAJOR, doc correction) — verifyChain()'s own doc
  // comment used to claim it detects an entry "removed after being
  // recorded". It doesn't: dropping the tail and recomputing from what
  // remains is still a self-consistent chain. This test documents the
  // real, narrower guarantee instead of asserting a false one.
  test(
    'verifyChain() does NOT detect truncation — dropping the tail still '
    'verifies true (known limitation, not a false-positive to "fix")',
    () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: false,
        isAgeRestrictedUser: false,
        doNotSell: true,
      );
      expect(journal.entries, hasLength(2));

      final truncated = ConsentProvenanceJournal.fromEntries(prefs, [
        journal.entries.first,
      ]);
      expect(
        await truncated.verifyChain(),
        isTrue,
        reason:
            'documents the known gap — see verifyChain()\'s doc '
            'comment for the actual guarantee (local self-consistency, '
            'not tamper-proof against whoever controls this storage)',
      );
    },
  );

  group('signConsentProvenanceJournal (round 51 audit fix — MAJOR)', () {
    test('a signed export verifies via verifySignedJsonPayload', () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
        regionSignal: 'DE',
      );
      final signed = await signConsentProvenanceJournal(journal);

      expect(await verifySignedJsonPayload(signed.toJsonString()), isTrue);
    });

    test('a tampered exported payload fails verification', () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
        regionSignal: 'DE',
      );
      final signed = await signConsentProvenanceJournal(journal);

      final tampered = SignedPayload(
        payloadJson: signed.payloadJson.replaceFirst('"DE"', '"forged"'),
        publicKeyBase64: signed.publicKeyBase64,
        signatureBase64: signed.signatureBase64,
      );

      expect(await verifySignedJsonPayload(tampered.toJsonString()), isFalse);
    });
  });

  group('onEntryAppended hook (external-anchor opt-in)', () {
    test('delivers post-opt-in entries after each append', () async {
      final legacy = await ConsentProvenanceJournal.load(prefs);
      final oldEntry = await legacy.append(
        source: 'old',
        policyRevision: 'policy-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );

      final seen = <ConsentProvenanceEntry>[];
      final journal = await ConsentProvenanceJournal.load(
        prefs,
        onEntryAppended: seen.add,
      );
      final first = await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      final second = await journal.append(
        source: 'host',
        policyRevision: 'ump-v1',
        hasUserConsent: false,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(oldEntry, isNotNull);
      expect(seen, [first, second]);
    });

    test(
      'storage failure recovery replays missed entries oldest-first',
      () async {
        SharedPreferencesStorePlatform.instance = _FailingJournalStore();
        final store =
            SharedPreferencesStorePlatform.instance as _FailingJournalStore;
        AdPreferences.resetForTest();
        final recoveryPrefs = await AdPreferences.getInstance();
        final seen = <ConsentProvenanceEntry>[];
        final journal = await ConsentProvenanceJournal.load(
          recoveryPrefs,
          onEntryAppended: seen.add,
        );

        await expectLater(
          journal.append(
            source: 'first',
            policyRevision: 'policy-v1',
            hasUserConsent: true,
            isAgeRestrictedUser: false,
            doNotSell: false,
          ),
          throwsStateError,
        );
        store.failJournalWrite = false;
        final second = await journal.append(
          source: 'second',
          policyRevision: 'policy-v1',
          hasUserConsent: false,
          isAgeRestrictedUser: false,
          doNotSell: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(seen.map((entry) => entry.source), ['second']);
        expect(journal.entries, [second]);
        expect(await journal.verifyChain(), isTrue);
        final reloaded = await ConsentProvenanceJournal.load(recoveryPrefs);
        expect(reloaded.entries, [second]);
        expect(await reloaded.verifyChain(), isTrue);
      },
    );

    test(
      'acknowledgement write failure allows duplicate after reload',
      () async {
        final store = _FailingJournalStore()..failJournalWrite = false;
        SharedPreferencesStorePlatform.instance = store;
        AdPreferences.resetForTest();
        final cursorPrefs = await AdPreferences.getInstance();
        final delivered = <String>[];
        final journal = await ConsentProvenanceJournal.load(
          cursorPrefs,
          onEntryAppended: (entry) {
            delivered.add(entry.entryHash);
            store.failCursorWrite = true;
          },
        );
        final entry = await journal.append(
          source: 'ump',
          policyRevision: 'ump-v1',
          hasUserConsent: true,
          isAgeRestrictedUser: false,
          doNotSell: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(delivered, [entry.entryHash]);

        store.failCursorWrite = false;
        SharedPreferences.resetStatic();
        AdPreferences.resetForTest();
        final recoveredPrefs = await AdPreferences.getInstance();
        final recovered = <ConsentProvenanceEntry>[];
        await ConsentProvenanceJournal.load(
          recoveredPrefs,
          onEntryAppended: recovered.add,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(recovered.single.entryHash, entry.entryHash);
      },
    );

    test('ack write failure is retried on later append', () async {
      final store = _FailingJournalStore()..failJournalWrite = false;
      SharedPreferencesStorePlatform.instance = store;
      AdPreferences.resetForTest();
      final retryPrefs = await AdPreferences.getInstance();
      final seen = <String>[];
      var failFirstAck = true;
      final journal = await ConsentProvenanceJournal.load(
        retryPrefs,
        onEntryAppended: (entry) {
          seen.add(entry.source);
          if (entry.source == 'first' && failFirstAck) {
            failFirstAck = false;
            store.failCursorWrite = true;
          }
        },
      );

      await journal.append(
        source: 'first',
        policyRevision: 'policy-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      store.failCursorWrite = false;
      await journal.append(
        source: 'second',
        policyRevision: 'policy-v1',
        hasUserConsent: false,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen, ['first', 'first', 'second']);
      expect(await journal.verifyChain(), isTrue);
    });

    test(
      'failed in-flight delivery drains entries appended during callback',
      () async {
        final started = Completer<void>();
        final finish = Completer<void>();
        final seen = <String>[];
        var firstAttempt = true;
        final journal = await ConsentProvenanceJournal.load(
          prefs,
          onEntryAppended: (entry) async {
            seen.add(entry.source);
            if (entry.source == 'first' && firstAttempt) {
              firstAttempt = false;
              started.complete();
              await finish.future;
              throw StateError('temporary callback failure');
            }
          },
        );
        await journal.append(
          source: 'first',
          policyRevision: 'policy-v1',
          hasUserConsent: true,
          isAgeRestrictedUser: false,
          doNotSell: false,
        );
        await started.future;
        await journal.append(
          source: 'second',
          policyRevision: 'policy-v1',
          hasUserConsent: false,
          isAgeRestrictedUser: false,
          doNotSell: false,
        );
        finish.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(seen, ['first', 'first', 'second']);
      },
    );

    test('false journal write rolls back cache and entry', () async {
      final store = _FailingJournalStore()
        ..failJournalWrite = false
        ..returnFalseForJournalWrite = true;
      SharedPreferencesStorePlatform.instance = store;
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();
      final journal = await ConsentProvenanceJournal.load(prefs);

      await expectLater(
        journal.append(
          source: 'notPersisted',
          policyRevision: 'policy-v1',
          hasUserConsent: true,
          isAgeRestrictedUser: false,
          doNotSell: false,
        ),
        throwsStateError,
      );

      expect(journal.entries, isEmpty);
      expect(prefs.getConsentProvenanceJournalRaw(), isNull);
      expect((await ConsentProvenanceJournal.load(prefs)).entries, isEmpty);
    });

    test('baseline write failure does not hide later entries', () async {
      final store = _FailingJournalStore()..failJournalWrite = false;
      SharedPreferencesStorePlatform.instance = store;
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();
      final initial = await ConsentProvenanceJournal.load(prefs);
      await initial.append(
        source: 'preOptIn',
        policyRevision: 'policy-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );

      store.failCursorWrite = true;
      final firstLoad = await ConsentProvenanceJournal.load(
        prefs,
        onEntryAppended: (_) {},
      );
      expect(
        firstLoad.append(
          source: 'firstAfterOptIn',
          policyRevision: 'policy-v1',
          hasUserConsent: false,
          isAgeRestrictedUser: false,
          doNotSell: false,
        ),
        throwsStateError,
      );
      store.failCursorWrite = false;

      final seen = <ConsentProvenanceEntry>[];
      final recovered = await ConsentProvenanceJournal.load(
        prefs,
        onEntryAppended: seen.add,
      );
      await recovered.append(
        source: 'retryAfterBaseline',
        policyRevision: 'policy-v1',
        hasUserConsent: false,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen.map((entry) => entry.source), ['retryAfterBaseline']);
    });

    test(
      'clear prevents in-flight delivery from restoring anchor cursor',
      () async {
        final started = Completer<void>();
        final finish = Completer<void>();
        final journal = await ConsentProvenanceJournal.load(
          prefs,
          onEntryAppended: (_) async {
            started.complete();
            await finish.future;
          },
        );
        await journal.append(
          source: 'ump',
          policyRevision: 'ump-v1',
          hasUserConsent: true,
          isAgeRestrictedUser: false,
          doNotSell: false,
        );
        await started.future;
        await journal.clear();
        finish.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(prefs.getConsentProvenanceJournalRaw(), isNull);
        expect(prefs.getConsentProvenanceAnchorState(), [0, 0]);

        final postClearPrefs = prefs;
        final seen = <ConsentProvenanceEntry>[];
        final recovered = await ConsentProvenanceJournal.load(
          postClearPrefs,
          onEntryAppended: (entry) async {
            seen.add(entry);
            throw StateError('host anchor offline');
          },
        );
        final entry = await recovered.append(
          source: 'afterClear',
          policyRevision: 'ump-v1',
          hasUserConsent: false,
          isAgeRestrictedUser: false,
          doNotSell: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(seen, [entry]);
        final afterRestart = <ConsentProvenanceEntry>[];
        await ConsentProvenanceJournal.load(
          postClearPrefs,
          onEntryAppended: afterRestart.add,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(afterRestart, [entry]);
      },
    );

    test('clear during an ACK write does not skip the first new entry', () async {
      final store = _HeldAckStore();
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = store;
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();
      final seen = <String>[];
      final journal = await ConsentProvenanceJournal.load(prefs,
          onEntryAppended: (entry) => seen.add(entry.source));
      store.holdAck = true;
      await journal.append(source: 'pre', policyRevision: 'v1',
          hasUserConsent: true, isAgeRestrictedUser: false, doNotSell: false);
      await store.ackStarted.future;
      final clearing = journal.clear();
      await store.clearStarted.future;
      store.releaseAck.complete();
      await Future<void>.delayed(Duration.zero);
      store.releaseClear.complete();
      await clearing;
      await journal.append(source: 'first-post', policyRevision: 'v1',
          hasUserConsent: true, isAgeRestrictedUser: false, doNotSell: false);
      await journal.append(source: 'second-post', policyRevision: 'v1',
          hasUserConsent: false, isAgeRestrictedUser: false, doNotSell: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen, ['pre', 'first-post', 'second-post']);
    });

    test('clear waits for an old durable ACK before resetting anchor', () async {
      final store = _HeldAckStore()..holdBeforeCommit = true;
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = store;
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();
      final journal = await ConsentProvenanceJournal.load(prefs,
          onEntryAppended: (_) {});
      store.holdAck = true;
      await journal.append(source: 'pre', policyRevision: 'v1',
          hasUserConsent: true, isAgeRestrictedUser: false, doNotSell: false);
      await store.ackStarted.future;
      var clearDone = false;
      final clearing = journal.clear().then((_) => clearDone = true);
      await store.clearStarted.future;
      store.releaseClear.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final completedBeforeAck = clearDone;
      store.releaseAck.complete();
      await clearing;
      await Future<void>.delayed(Duration.zero);
      expect(completedBeforeAck, isFalse);
      expect((await store.getAll())[
          'flutter.ad_sdk_consent_provenance_anchor_state_v1'], '[0,0]');
    });

    test('failed host callback after clear is replayed on reload', () async {
      var hostOffline = false;
      final journal = await ConsentProvenanceJournal.load(prefs,
          onEntryAppended: (_) {
        if (hostOffline) throw StateError('host offline');
      });
      await journal.append(source: 'pre', policyRevision: 'v1',
          hasUserConsent: true, isAgeRestrictedUser: false, doNotSell: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await journal.clear();
      hostOffline = true;
      final post = await journal.append(source: 'post-purge', policyRevision: 'v1',
          hasUserConsent: false, isAgeRestrictedUser: false, doNotSell: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final seen = <ConsentProvenanceEntry>[];
      await ConsentProvenanceJournal.load(prefs, onEntryAppended: seen.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen, [post]);
    });

    test('clear anchor write failure blocks append until reset persists', () async {
      final store = _FailingJournalStore()..failJournalWrite = false;
      SharedPreferencesStorePlatform.instance = store;
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();
      final seen = <ConsentProvenanceEntry>[];
      final journal = await ConsentProvenanceJournal.load(prefs,
          onEntryAppended: seen.add);
      final old = await journal.append(source: 'pre', policyRevision: 'v1',
          hasUserConsent: true, isAgeRestrictedUser: false, doNotSell: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen, [old]);
      store.failCursorWrite = true;
      await expectLater(journal.clear(), throwsStateError);
      expect(journal.entries, isEmpty);
      await expectLater(journal.append(source: 'must-not-persist',
          policyRevision: 'v1', hasUserConsent: true,
          isAgeRestrictedUser: false, doNotSell: false), throwsStateError);
      expect(prefs.getConsentProvenanceJournalRaw(), isNull);
      expect(seen, [old]);
      store.failCursorWrite = false;
      await journal.clear();
      final post = await journal.append(source: 'post', policyRevision: 'v1',
          hasUserConsent: true, isAgeRestrictedUser: false, doNotSell: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen, [old, post]);
      expect(prefs.getConsentProvenanceAnchorState(), [0, 1]);
    });

    test('clear waits for an append already hashing', () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      final append = journal.append(
        source: 'duringClear',
        policyRevision: 'policy-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      final clear = journal.clear();
      await append;
      await clear;

      expect(journal.entries, isEmpty);
      expect(prefs.getConsentProvenanceJournalRaw(), isNull);
    });

    test('malformed anchor state replays retained entries', () async {
      final store = _FailingJournalStore()..failJournalWrite = false;
      SharedPreferencesStorePlatform.instance = store;
      AdPreferences.resetForTest();
      final malformedPrefs = await AdPreferences.getInstance();
      final journal = await ConsentProvenanceJournal.load(malformedPrefs);
      final retained = await journal.append(
        source: 'preOptIn',
        policyRevision: 'policy-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await SharedPreferences.getInstance().then(
        (shared) => shared.setString(
          'ad_sdk_consent_provenance_anchor_state_v1',
          'bad',
        ),
      );

      final seen = <ConsentProvenanceEntry>[];
      await ConsentProvenanceJournal.load(
        malformedPrefs,
        onEntryAppended: seen.add,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen, [retained]);
    });

    test('out-of-range anchor cursor replays retained entries', () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      final retained = await journal.append(
        source: 'preOptIn',
        policyRevision: 'policy-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await prefs.setConsentProvenanceAnchorState(0, 99);
      final seen = <ConsentProvenanceEntry>[];
      final recovered = await ConsentProvenanceJournal.load(
        prefs,
        onEntryAppended: seen.add,
      );
      await recovered.append(
        source: 'afterCorruption',
        policyRevision: 'policy-v1',
        hasUserConsent: false,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen.map((entry) => entry.entryHash), [
        retained.entryHash,
        recovered.entries.last.entryHash,
      ]);
    });

    test('failed delivery is retried after journal reload', () async {
      final journal = await ConsentProvenanceJournal.load(
        prefs,
        onEntryAppended: (_) => throw StateError('anchor unavailable'),
      );
      final entry = await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final seen = <ConsentProvenanceEntry>[];
      final recovered = await ConsentProvenanceJournal.load(
        prefs,
        onEntryAppended: seen.add,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(seen, [entry]);
      expect(await recovered.verifyChain(), isTrue);
    });

    test('a throwing callback does not fail the append', () async {
      final journal = await ConsentProvenanceJournal.load(
        prefs,
        onEntryAppended: (_) => throw StateError('host callback exploded'),
      );

      final entry = await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );

      expect(entry.source, 'ump');
      expect(journal.entries, [entry]);
    });

    test(
      'an async-throwing callback does not escape as an unhandled error',
      () async {
        final journal = await ConsentProvenanceJournal.load(
          prefs,
          onEntryAppended: (_) async {
            await Future<void>.delayed(Duration.zero);
            throw StateError('async host callback exploded');
          },
        );

        final entry = await journal.append(
          source: 'ump',
          policyRevision: 'ump-v1',
          hasUserConsent: true,
          isAgeRestrictedUser: false,
          doNotSell: false,
        );

        // Give the callback's Future a chance to reject. If it escapes as an
        // unhandled zone error, flutter_test's own zone fails this test even
        // though every assertion below passes.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(journal.entries, [entry]);
      },
    );

    test('omitting it is a no-op, same as before this hook existed', () async {
      final journal = await ConsentProvenanceJournal.load(prefs);
      final entry = await journal.append(
        source: 'ump',
        policyRevision: 'ump-v1',
        hasUserConsent: true,
        isAgeRestrictedUser: false,
        doNotSell: false,
      );
      expect(journal.entries, [entry]);
    });
  });

  group('loadOrRecover', () {
    test('corrupt blob is archived and a fresh journal appends', () async {
      SharedPreferences.setMockInitialValues(
          {'ad_sdk_consent_provenance_journal_v1': '[{"bad":'});
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();

      final journal = await ConsentProvenanceJournal.loadOrRecover(prefs);

      expect(journal.entries, isEmpty);
      expect(prefs.getConsentProvenanceCorruptArchive().single['raw'],
          '[{"bad":');
    });

    test('archive write failure rethrows FormatException, blob untouched',
        () async {
      final previous = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = _FailingArchiveStore();
      SharedPreferences.resetStatic();
      AdPreferences.resetForTest();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
        AdPreferences.resetForTest();
      });
      final prefs = await AdPreferences.getInstance();

      await expectLater(ConsentProvenanceJournal.loadOrRecover(prefs),
          throwsFormatException);
      expect(prefs.getConsentProvenanceJournalRaw(), '[{"bad":');
    });

    test('failed clear of the live journal is retried without duplicating',
        () async {
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _FailingRemoveStore();
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      AdPreferences.resetForTest();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
        AdPreferences.resetForTest();
      });
      var prefs = await AdPreferences.getInstance();

      // Each boot re-reads the store: SharedPreferences drops its cache entry
      // before the store call, so only a fresh process sees the real disk.
      for (var boot = 0; boot < 4; boot++) {
        await expectLater(ConsentProvenanceJournal.loadOrRecover(prefs),
            throwsFormatException);
        SharedPreferences.resetStatic();
        AdPreferences.resetForTest();
        prefs = await AdPreferences.getInstance();
      }
      final archive = prefs.getConsentProvenanceCorruptArchive();
      expect(archive, hasLength(1));
      expect(archive.single['raw'], '[{"bad":');
      expect(prefs.getConsentProvenanceJournalRaw(), '[{"bad":');

      store.failRemove = false;
      final journal = await ConsentProvenanceJournal.loadOrRecover(prefs);
      expect(journal.entries, isEmpty);
      expect(prefs.getConsentProvenanceCorruptArchive(), hasLength(1));
      expect(prefs.getConsentProvenanceJournalRaw(), isNull);
    });

    test('the same corrupt blob returning after a clean archive is archived again',
        () async {
      SharedPreferences.setMockInitialValues({
        'ad_sdk_consent_provenance_journal_v1': '[{"bad":',
      });
      AdPreferences.resetForTest();
      var prefs = await AdPreferences.getInstance();
      await ConsentProvenanceJournal.loadOrRecover(prefs);
      expect(prefs.getConsentProvenanceCorruptArchive(), hasLength(1));
      expect(prefs.getConsentProvenanceJournalRaw(), isNull);

      // Same bytes appear again (e.g. restored from a backup).
      SharedPreferences.setMockInitialValues({
        'ad_sdk_consent_provenance_journal_v1': '[{"bad":',
        'ad_sdk_consent_provenance_corrupt_archive_v1':
            jsonEncode(prefs.getConsentProvenanceCorruptArchive()),
      });
      AdPreferences.resetForTest();
      prefs = await AdPreferences.getInstance();
      await ConsentProvenanceJournal.loadOrRecover(prefs);
      expect(prefs.getConsentProvenanceCorruptArchive(), hasLength(2),
          reason: 'a second corruption event must not be dropped as a duplicate');
      expect(prefs.getConsentProvenanceJournalRaw(), isNull);
    });

    test('a failed `cleared` marker write does not undo a finished recovery',
        () async {
      final previous = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = _FailSecondArchiveWriteStore();
      SharedPreferences.resetStatic();
      AdPreferences.resetForTest();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = previous;
        SharedPreferences.resetStatic();
        AdPreferences.resetForTest();
      });
      final prefs = await AdPreferences.getInstance();

      final journal = await ConsentProvenanceJournal.loadOrRecover(prefs);
      expect(journal.entries, isEmpty,
          reason: 'the journal was archived and cleared, so it must start fresh');
      expect(prefs.getConsentProvenanceJournalRaw(), isNull);
      expect(prefs.getConsentProvenanceCorruptArchive(), hasLength(1));
    });

    test('an unreadable archive is kept as an entry, not overwritten',
        () async {
      SharedPreferences.setMockInitialValues({
        'ad_sdk_consent_provenance_journal_v1': '[{"bad":',
        'ad_sdk_consent_provenance_corrupt_archive_v1': 'not-json',
      });
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();

      await ConsentProvenanceJournal.loadOrRecover(prefs);
      final raws = prefs
          .getConsentProvenanceCorruptArchive()
          .map((e) => e['raw'])
          .toList();
      expect(raws, ['not-json', '[{"bad":']);
    });

    test('a healthy journal is loaded as-is, nothing archived', () async {
      SharedPreferences.setMockInitialValues({});
      AdPreferences.resetForTest();
      final prefs = await AdPreferences.getInstance();
      final journal = await ConsentProvenanceJournal.loadOrRecover(prefs);
      expect(journal.entries, isEmpty);
      expect(prefs.getConsentProvenanceCorruptArchive(), isEmpty);
    });
  });
}
