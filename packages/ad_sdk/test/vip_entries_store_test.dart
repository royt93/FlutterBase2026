// Unit tests for VipEntriesStore — the encrypted-at-rest (flutter_secure_
// storage) replacement for the old plaintext-SharedPreferences VIP entries
// blob, including its one-time migration from the legacy checksum-prefixed
// AdPreferences value.
//
// Mirrors redeemed_key_ledger_test.dart's structure: mocktail for the secure
// storage seam, a real (mock-SharedPreferences-backed) AdPreferences for the
// legacy side since that part is cheap and already the established pattern.

import 'dart:convert';
import 'dart:io';

import 'package:applovin_admob_sdk/applovin_admob_sdk.dart' show AdProvider;
import 'package:applovin_admob_sdk/src/monetization/cohort_optimizer.dart';
import 'package:applovin_admob_sdk/src/utils/ad_preferences.dart';
import 'package:flutter/services.dart';
import 'package:applovin_admob_sdk/src/vip/_vip_entries_store.dart';
import 'package:applovin_admob_sdk/src/vip/vip_entry.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

class _MockAdPrefs extends Mock implements AdPreferences {}

const _secureKey = 'ad_sdk_vip_entries_v1';
const _legacyKey = 'ad_sdk_vip_entries';

// Mirrors AdPreferences's private FNV-1a checksum exactly (there is no public
// setter left to produce a checksum-prefixed legacy value — the real one was
// removed along with getVipEntriesRaw/setVipEntriesRaw in this migration).
int _fnv1a(String s) {
  const prime = 0x01000193;
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(s)) {
    hash = ((hash ^ byte) * prime) & 0xFFFFFFFF;
  }
  return hash;
}

String _checksumPrefixed(String value) {
  final checksum = _fnv1a('$value|ad_sdk_vip_integrity_v1').toRadixString(16);
  return '$checksum|$value';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AdPreferences prefs;

  setUp(() async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({});
    prefs = await AdPreferences.getInstance();
  });

  // V-01: with plugin default resetOnError=true, one failed decrypt deletes VIP
  // entries and makes the SDK read "no VIP" without knowing the read failed.
  //
  // Release review: on Android the plugin takes `resetOnError` from the FIRST call
  // that initialises the shared storage (same default prefs name for every SDK
  // store), and AdManager.initialize reads the safety store before the VIP store.
  // So stores that participate in the SDK's normal startup path must say
  // resetOnError: false. CohortOptimizer's public default stays unchanged.
  test('V-01: SDK secure stores set resetOnError: false', () {
    const expected = {
      'lib/src/vip/_vip_entries_store.dart': 1,
      'lib/src/core/safety_state_store.dart': 1,
      'lib/src/vip/_first_install_guard.dart': 1,
      'lib/src/vip/_redeemed_key_ledger.dart': 1,
      'lib/src/compliance/compliance_signing.dart': 3,
      'lib/src/utils/ad_preferences.dart': 1,
    };
    for (final entry in expected.entries) {
      final src = File(entry.key)
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      expect(
        'FlutterSecureStorage('.allMatches(src),
        hasLength(entry.value),
        reason: '${entry.key} constructor count changed; review V-01 coverage',
      );
      expect(
        'AndroidOptions(resetOnError: false)'.allMatches(src),
        hasLength(entry.value),
        reason: '${entry.key} must preserve encrypted values after decrypt errors',
      );
    }
  });

  test('setRaw then getRaw round-trips, writing bare JSON with no checksum',
      () async {
    final storage = _MockSecureStorage();
    String? persisted;
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => persisted);
    when(() =>
            storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((invocation) async {
      persisted = invocation.namedArguments[#value] as String;
    });
    final store = VipEntriesStore(prefs, secureStorage: storage);

    await store.setRaw('[{"key":"A"}]');

    expect(await store.getRaw(), '[{"key":"A"}]');
    verify(() => storage.write(key: _secureKey, value: '[{"key":"A"}]'))
        .called(1);
  });

  test(
      'empty secure storage + migration already run returns null, never '
      'consults the legacy key', () async {
    await prefs.markVipEntriesSecureMigrated();
    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    final store = VipEntriesStore(prefs, secureStorage: storage);

    expect(await store.getRaw(), isNull);
    verifyNever(() =>
        storage.write(key: any(named: 'key'), value: any(named: 'value')));
  });

  test(
      'checksum-valid legacy value migrates into secure storage and clears '
      'the legacy key', () async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({
      _legacyKey: _checksumPrefixed('[{"key":"LEGACY"}]'),
    });
    prefs = await AdPreferences.getInstance();
    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    when(() =>
            storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((_) async {});
    final store = VipEntriesStore(prefs, secureStorage: storage);

    expect(await store.getRaw(), '[{"key":"LEGACY"}]');
    verify(() => storage.write(key: _secureKey, value: '[{"key":"LEGACY"}]'))
        .called(1);
    expect(prefs.getLegacyVipEntriesRawChecksumValidated(), isNull,
        reason: 'legacy value must be cleared once safely migrated');
  });

  test('legacy entries migrated to secure storage are clamped to 24h',
      () async {
    final raw = VipEntry.encodeList([
      VipEntry(
        key: 'SIGNED_LEGACY',
        expiresAt: DateTime.utc(2099, 12, 31),
        grantedAt: DateTime.now().subtract(const Duration(days: 10)),
      ),
    ]);
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({_legacyKey: _checksumPrefixed(raw)});
    prefs = await AdPreferences.getInstance();
    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    when(() => storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((_) async {});
    final store = VipEntriesStore(prefs, secureStorage: storage);

    final migrated = VipEntry.decodeList(await store.getRaw()).single;
    expect(migrated.expiresAt.difference(migrated.grantedAt),
        lessThanOrEqualTo(const Duration(hours: 24)));
  });

  test(
      'tampered legacy checksum returns null, sets the migration flag, but '
      'leaves the (unusable) legacy value alone', () async {
    // Same checksum as the valid "A" payload, but a swapped-in payload — the
    // checksum no longer matches, simulating direct SharedPreferences editing.
    final valid = _checksumPrefixed('[{"key":"A"}]');
    final checksum = valid.substring(0, valid.indexOf('|'));
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({
      _legacyKey: '$checksum|[{"key":"TAMPERED"}]',
    });
    prefs = await AdPreferences.getInstance();

    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    final store = VipEntriesStore(prefs, secureStorage: storage);

    expect(await store.getRaw(), isNull);
    expect(prefs.isVipEntriesSecureMigrated(), isTrue,
        reason: 'must not re-attempt the migration on every launch');
    verifyNever(() =>
        storage.write(key: any(named: 'key'), value: any(named: 'value')));
    final rawPrefs = await SharedPreferences.getInstance();
    expect(rawPrefs.getString(_legacyKey), isNotNull,
        reason: 'nothing valid was migrated, so the legacy key is untouched');
  });

  test(
      'legacy bare JSON (pre-checksum era) is trusted once and migrated, '
      'same as a checksum-valid value', () async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({
      'ad_sdk_vip_entries': '[{"key":"OLD"}]',
    });
    prefs = await AdPreferences.getInstance();
    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    when(() =>
            storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((_) async {});
    final store = VipEntriesStore(prefs, secureStorage: storage);

    expect(await store.getRaw(), '[{"key":"OLD"}]');
    verify(() => storage.write(key: _secureKey, value: '[{"key":"OLD"}]'))
        .called(1);
    expect(prefs.getLegacyVipEntriesRawChecksumValidated(), isNull,
        reason: 'legacy value must be cleared once safely migrated');
  });

  // Review of 3.7.10 — a write that fails while reads still work left the old
  // secure copy in place, and getRaw preferred any non-null secure value over
  // the fallback just written: a refund revoke came back, or a paid redeem was
  // lost while its key was already burned in the one-time ledger.
  test('a failed secure write is not shadowed by the stale secure copy',
      () async {
    final storage = _MockSecureStorage();
    var persisted = '[{"key":"OLD"}]'; // what secure storage already holds
    var failWrites = false;
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => persisted);
    when(() =>
            storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((invocation) async {
      if (failWrites) throw Exception('keystore write failed');
      persisted = invocation.namedArguments[#value] as String;
    });
    final store = VipEntriesStore(prefs, secureStorage: storage);

    expect(await store.getRaw(), '[{"key":"OLD"}]', reason: 'precondition');

    failWrites = true;
    await store.setRaw('[{"key":"NEW"}]'); // lands in the fallback only

    expect(await store.getRaw(), '[{"key":"NEW"}]',
        reason: 'the newer write must win over the older secure copy');
  });

  // Review of 3.7.10 — a write that fails while reads still work left the old
  // secure copy in place, and getRaw preferred any non-null secure value over
  // the fallback just written: a refund revoke came back, or a paid redeem was
  // lost while its key was already burned in the one-time ledger.
  test(
    'a failed secure write is not shadowed by the stale secure copy',
    () async {
      final storage = _MockSecureStorage();
      var persisted = '[{"key":"OLD"}]'; // what secure storage already holds
      var failWrites = false;
      when(
        () => storage.read(key: any(named: 'key')),
      ).thenAnswer((_) async => persisted);
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        if (failWrites) throw Exception('keystore write failed');
        persisted = invocation.namedArguments[#value] as String;
      });
      final store = VipEntriesStore(prefs, secureStorage: storage);

      expect(await store.getRaw(), '[{"key":"OLD"}]', reason: 'precondition');

      failWrites = true;
      await store.setRaw('[{"key":"NEW"}]'); // lands in the fallback only

      expect(
        await store.getRaw(),
        '[{"key":"NEW"}]',
        reason: 'the newer write must win over the older secure copy',
      );
    },
  );

  // Review of the fix above: the newer-fallback rule must not depend on the
  // Keystore STAYING broken. A transient write failure followed by a healthy
  // probe used to hand back the stale secure copy again.
  test(
    'a fallback newer than the secure copy survives a healed Keystore',
    () async {
      final storage = _MockSecureStorage();
      String? persisted = '[{"key":"OLD"}]';
      var failWrites = false;
      String? probe;
      when(() => storage.read(key: any(named: 'key'))).thenAnswer(
        (inv) async =>
            inv.namedArguments[#key] == _secureKey ? persisted : probe,
      );
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        if (failWrites) throw Exception('transient keystore write failure');
        if (invocation.namedArguments[#key] == _secureKey) {
          persisted = invocation.namedArguments[#value] as String;
        } else {
          probe = invocation.namedArguments[#value] as String;
        }
      });
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((inv) async {
        if (inv.namedArguments[#key] == _secureKey) {
          persisted = null;
        } else {
          probe = null;
        }
      });
      final store = VipEntriesStore(prefs, secureStorage: storage);

      failWrites = true;
      await store.setRaw('[{"key":"NEW"}]'); // only the fallback has it
      failWrites = false; // the Keystore recovers before the next read

      expect(
        await store.getRaw(),
        '[{"key":"NEW"}]',
        reason:
            'the newer paid/revoked state must not be replaced by the '
            'older secure copy just because the Keystore works again',
      );
    },
  );

  // Review of T292: after the delete the secure copy is empty and the fallback
  // is present, which is exactly the M6 "planted fallback" shape. A genuine
  // newer entry must not be flagged untrusted just because we cleaned up.
  test('a fallback we wrote ourselves after a failed write is not untrusted',
      () async {
    final storage = _MockSecureStorage();
    String? persisted = '[{"key":"OLD"}]';
    String? probe;
    var failWrites = false;
    when(() => storage.read(key: any(named: 'key'))).thenAnswer((inv) async =>
        inv.namedArguments[#key] == _secureKey ? persisted : probe);
    when(() => storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((inv) async {
      if (failWrites) throw Exception('transient');
      if (inv.namedArguments[#key] == _secureKey) {
        persisted = inv.namedArguments[#value] as String;
      } else {
        probe = inv.namedArguments[#value] as String;
      }
    });
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((inv) async {
      if (inv.namedArguments[#key] == _secureKey) {
        persisted = null;
      } else {
        probe = null;
      }
    });
    final store = VipEntriesStore(prefs, secureStorage: storage);

    failWrites = true;
    await store.setRaw('[{"key":"NEW"}]');
    failWrites = false;

    expect(await store.getRaw(), '[{"key":"NEW"}]');
    expect(store.lastReadWasUntrustedFallback, isFalse,
        reason: 'our own post-failure fallback is genuine, not an M6 plant');
  });

  test('secure write fails and the fallback cannot be stored: keep the old '
      'secure copy rather than leave nothing (T292 review)', () async {
    final storage = _MockSecureStorage();
    String? persisted = '[{"key":"OLD"}]';
    var deleted = false;
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((inv) async =>
            inv.namedArguments[#key] == _secureKey ? persisted : null);
    when(() => storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenThrow(StateError('keystore write broken'));
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((_) async {
      deleted = true;
      persisted = null;
    });
    // Prefs that silently drop the fallback write, as when SharedPreferences
    // itself fails: nothing is stored, so getVipEntriesFallbackRaw() is null.
    final dead = _MockAdPrefs();
    when(() => dead.setVipEntriesFallbackRaw(any())).thenAnswer((_) async {});
    when(() => dead.getVipEntriesFallbackRaw()).thenReturn(null);
    when(() => dead.isVipEntriesSecureMigrated()).thenReturn(false);
    when(() => dead.markVipEntriesSecureMigrated()).thenAnswer((_) async {});
    when(() => dead.clearVipEntriesFallbackRaw()).thenAnswer((_) async {});
    final store2 = VipEntriesStore(dead, secureStorage: storage);
    await store2.setRaw('[{"key":"NEW"}]');
    expect(deleted, isFalse,
        reason: 'the only remaining copy must not be deleted');
    expect(persisted, '[{"key":"OLD"}]');
  });

  // Independent audit: write AND delete failed in the same outage, so the stale
  // secure copy stayed beside the newer fallback. Once the Keystore healed,
  // getRaw read the fallback as a planted forgery and returned the OLD secure
  // copy: paid stacked time lost, or a revoked/erased grant resurrected.
  test('erase() reports a failed secure delete instead of swallowing it',
      () async {
    final storage = _MockSecureStorage();
    when(() => storage.delete(key: any(named: 'key')))
        .thenAnswer((_) async => throw StateError('keystore down'));
    await expectLater(
        VipEntriesStore(prefs, secureStorage: storage).erase(), throwsStateError);
  });

  test('write+delete outage then Keystore heals: the newer fallback still wins',
      () async {
    final storage = _MockSecureStorage();
    String? persisted = '[{"key":"OLD"}]';
    String? probe;
    var broken = false;
    when(() => storage.read(key: any(named: 'key'))).thenAnswer((inv) async =>
        inv.namedArguments[#key] == _secureKey ? persisted : probe);
    when(() => storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((inv) async {
      if (broken) throw StateError('keystore down');
      if (inv.namedArguments[#key] == _secureKey) {
        persisted = inv.namedArguments[#value] as String;
      } else {
        probe = inv.namedArguments[#value] as String;
      }
    });
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((inv) async {
      if (broken) throw StateError('keystore down');
      if (inv.namedArguments[#key] == _secureKey) {
        persisted = null;
      } else {
        probe = null;
      }
    });

    broken = true;
    await VipEntriesStore(prefs, secureStorage: storage)
        .setRaw('[{"key":"NEW"}]');
    broken = false; // Keystore heals; a fresh process reads next.

    final relaunched = VipEntriesStore(prefs, secureStorage: storage);
    expect(await relaunched.getRaw(), '[{"key":"NEW"}]',
        reason: 'the stale secure copy must not shadow the newer grant');
    expect(relaunched.lastReadWasUntrustedFallback, isFalse,
        reason: 'the SDK itself recorded that this fallback is newer, so it is '
            'not the M6 forgery case; clamping it to 24h would cost a paid '
            'stacked grant almost all of its days');
  });

  test('a healthy Keystore with a fallback that is NOT newer than secure data '
      'still serves the secure copy', () async {
    final storage = _MockSecureStorage();
    final data = <String, String>{'ad_sdk_vip_entries_v1': '[{"key":"SECURE"}]'};
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((i) async => data[i.namedArguments[#key]]);
    when(() => storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((i) async =>
            data[i.namedArguments[#key] as String] = i.namedArguments[#value] as String);
    when(() => storage.delete(key: any(named: 'key')))
        .thenAnswer((i) async => data.remove(i.namedArguments[#key]));
    // Planted fallback, no failed write ever recorded by this store.
    await prefs.setVipEntriesFallbackRaw('[{"key":"FORGED","expiresAt":"2099"}]');
    final store = VipEntriesStore(prefs, secureStorage: storage);
    expect(await store.getRaw(), '[{"key":"SECURE"}]');
  });

  test('write AND delete both failing still serves the newer fallback (T292)',
      () async {
    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((inv) async => inv.namedArguments[#key] == _secureKey
            ? '[{"key":"OLD"}]'
            : null);
    when(() =>
            storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenThrow(StateError('keystore write broken'));
    when(() => storage.delete(key: any(named: 'key')))
        .thenThrow(StateError('keystore delete broken'));
    final store = VipEntriesStore(prefs, secureStorage: storage);

    await store.setRaw('[{"key":"NEW"}]');
    expect(await store.getRaw(), '[{"key":"NEW"}]');
  });

  test('secure storage read() throwing fails open to null', () async {
    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenThrow(StateError('keystore unavailable'));
    final store = VipEntriesStore(prefs, secureStorage: storage);

    expect(await store.getRaw(), isNull);
  });

  test('secure storage write() throwing during setRaw does not propagate',
      () async {
    final storage = _MockSecureStorage();
    when(() =>
            storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenThrow(StateError('keystore unavailable'));
    final store = VipEntriesStore(prefs, secureStorage: storage);

    await expectLater(store.setRaw('[{"key":"A"}]'), completes);
  });

  // T59 — a failed secure write must not be recorded as "migration done", or
  // the data is lost forever: the very next read short-circuits to "no VIP"
  // instead of retrying, even though nothing was ever actually persisted.
  test(
      'setRaw: secure write failure does NOT mark migrated, so a later '
      'successful retry can still persist the grant', () async {
    final storage = _MockSecureStorage();
    var shouldFail = true;
    String? persisted;
    when(() => storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenAnswer((invocation) async {
      if (shouldFail) throw StateError('keystore unavailable');
      persisted = invocation.namedArguments[#value] as String;
    });
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => persisted);
    final store = VipEntriesStore(prefs, secureStorage: storage);

    // Keystore broken on the device right now — the VIP grant that just
    // happened in memory (VipManager) can't be persisted this time.
    await store.setRaw('[{"key":"NEW_GRANT"}]');
    expect(prefs.isVipEntriesSecureMigrated(), isFalse,
        reason: 'the write never landed anywhere — marking migrated here '
            'would make the next getRaw() return null forever, even after '
            'Keystore recovers');

    // Keystore recovers (e.g. after a reboot) and the SDK retries the write
    // on the next VIP-relevant call.
    shouldFail = false;
    await store.setRaw('[{"key":"NEW_GRANT"}]');
    expect(await store.getRaw(), '[{"key":"NEW_GRANT"}]',
        reason: 'once the write actually succeeds, the grant must be '
            'readable back');
  });

  test(
      'getRaw migration: secure write failure does NOT mark migrated, '
      'leaving the legacy value in place for the next attempt', () async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({
      _legacyKey: _checksumPrefixed('[{"key":"LEGACY"}]'),
    });
    prefs = await AdPreferences.getInstance();
    final storage = _MockSecureStorage();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => null);
    when(() =>
            storage.write(key: any(named: 'key'), value: any(named: 'value')))
        .thenThrow(StateError('keystore unavailable'));
    final store = VipEntriesStore(prefs, secureStorage: storage);

    expect(await store.getRaw(), '[{"key":"LEGACY"}]',
        reason: 'the in-memory value returned by THIS call is still correct');
    expect(prefs.isVipEntriesSecureMigrated(), isFalse,
        reason: 'the migration write failed — marking it done here strands '
            'the still-present legacy value unreachable on every future read');
    expect(prefs.getLegacyVipEntriesRawChecksumValidated(), isNotNull,
        reason: 'legacy value must survive a failed migration attempt');
  });

  // T71 — some devices (cheap/custom ROMs) have a permanently broken
  // Keystore: `_writeSecure` fails every time, not just transiently. Before
  // this fix, T59 correctly stopped that from being recorded as "migrated",
  // but there was still nowhere else to persist the grant at all — it only
  // ever lived in memory for the current app run.
  group('fallback storage (T71)', () {
    test(
        'setRaw: secure write fails repeatedly → grant still readable via '
        'fallback storage on a later getRaw()', () async {
      final storage = _MockSecureStorage();
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => null);
      when(() => storage.write(
              key: any(named: 'key'), value: any(named: 'value')))
          .thenThrow(StateError('keystore permanently unavailable'));
      final store = VipEntriesStore(prefs, secureStorage: storage);

      await store.setRaw('[{"key":"FALLBACK_GRANT"}]');

      // A fresh store instance (simulating the next app launch) must still
      // recover the grant, purely from AdPreferences fallback — secure
      // storage never had it and never will on this device.
      final relaunched = VipEntriesStore(prefs, secureStorage: storage);
      expect(await relaunched.getRaw(), '[{"key":"FALLBACK_GRANT"}]');
    });

    test(
        'fallback data is not marked as a completed secure migration '
        '(T59 invariant preserved)', () async {
      final storage = _MockSecureStorage();
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => null);
      when(() => storage.write(
              key: any(named: 'key'), value: any(named: 'value')))
          .thenThrow(StateError('keystore unavailable'));
      final store = VipEntriesStore(prefs, secureStorage: storage);

      await store.setRaw('[{"key":"A"}]');

      expect(prefs.isVipEntriesSecureMigrated(), isFalse,
          reason: 'must stay retriable — a fallback write is not a real '
              'secure-storage migration');
    });

    test(
        'once Keystore recovers, a successful secure write clears the '
        'stale fallback copy', () async {
      final storage = _MockSecureStorage();
      var shouldFail = true;
      String? persisted;
      when(() => storage.write(
              key: any(named: 'key'), value: any(named: 'value')))
          .thenAnswer((invocation) async {
        if (shouldFail) throw StateError('keystore unavailable');
        persisted = invocation.namedArguments[#value] as String;
      });
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => persisted);
      final store = VipEntriesStore(prefs, secureStorage: storage);

      await store.setRaw('[{"key":"OLD"}]'); // Keystore broken → fallback
      expect(prefs.getVipEntriesFallbackRaw(), isNotNull);

      shouldFail = false;
      await store.setRaw('[{"key":"NEW"}]'); // Keystore recovers

      expect(prefs.getVipEntriesFallbackRaw(), isNull,
          reason: 'a successful secure write must drop the now-stale '
              'fallback copy');
      expect(await store.getRaw(), '[{"key":"NEW"}]');
    });
  });

  test(
      'V-01: AdPreferences.getInstance warms Android secure storage with '
      'resetOnError=false before CohortOptimizer runs', () async {
    AdPreferences.resetForTest();
    SharedPreferences.setMockInitialValues({});
    const ch = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final recorded = <Map<dynamic, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      final args = call.arguments as Map<dynamic, dynamic>;
      recorded.add({
        'method': call.method,
        'resetOnError': (args['options'] as Map)['resetOnError'],
      });
      if (call.method == 'containsKey') return false;
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, null));

    final fresh = await AdPreferences.getInstance();
    await CohortOptimizer(fresh).recordSession(
      provider: AdProvider.admob,
      impressions: 1,
      revenueMicros: 1,
    );

    expect(recorded, isNotEmpty);
    expect(recorded.first['resetOnError'], 'false',
        reason: 'Android plugin caches resetOnError from the very first call; '
            'CohortOptimizer uses const FlutterSecureStorage() whose default '
            'is true');
  });
}
