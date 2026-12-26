import 'dart:async' show Completer, unawaited;
import 'dart:convert' show jsonDecode, jsonEncode, utf8;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_logger.dart';

/// T200 — how much SDK-owned data `AdManager().clearSdkData(...)` /
/// `AdPreferences.clearSdkData(...)` erases.
enum SdkDataErasureScope {
  /// Every SDK-owned key EXCEPT VIP/entitlement-related ones: safety
  /// counters, consent settings, compliance/analytics history,
  /// remote-config cache, experiment id. Never touches anything a user
  /// may have paid for.
  ///
  /// ONE exception, at EITHER scope value (audit finding D): the T202
  /// consent provenance journal survives both — see
  /// `AdPreferences.clearSdkData`'s `purgeConsentProvenanceJournal` param
  /// and `ConsentProvenanceJournal`'s class doc comment for why.
  everythingExceptEntitlements,

  /// Everything [everythingExceptEntitlements] covers, PLUS every VIP/
  /// entitlement-related key and secure-storage entry (VIP entries,
  /// migration flags, revocation cache, first-install grace, legacy GAID
  /// list, redeemed-key ledger). Requires the call's own
  /// `confirmedEntitlementErasure: true` — this deletes something a user
  /// may have paid real money for, so it is never done as a side effect
  /// of the default scope.
  allIncludingEntitlements,
}

/// Thin wrapper around `SharedPreferences` for SDK-owned persistence.
///
/// Stores:
/// - VIP GAID list (1.x legacy, kept for migration)
/// - First-init flag (one-time VIP import)
/// - Daily ad count + day stamp (anti-fraud cap)
/// - Suspicious-violation count (progressive cooldown)
/// - VIP entries (2.x — JSON list of [VipEntry])
class AdPreferences {
  AdPreferences._();

  static AdPreferences? _instance;
  SharedPreferences? _prefs;

  /// Round-30 audit (MAJOR) — concurrent first `getInstance()` callers each
  /// built their own `AdPreferences`, so per-instance write queues (e.g.
  /// `_fillRateBaselineChain`) could drop each other's writes. A completer
  /// dedupes them, like `SharedPreferences.getInstance()` itself.
  static Completer<AdPreferences>? _initCompleter;

  static Future<AdPreferences> getInstance() async {
    final existing = _instance;
    if (existing != null) return existing;
    final inFlight = _initCompleter;
    if (inFlight != null) return inFlight.future;
    final completer = Completer<AdPreferences>();
    _initCompleter = completer;
    try {
      final instance = AdPreferences._();
      instance._prefs = await SharedPreferences.getInstance();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        // Not awaited: the channel is FIFO, so this call still initialises the
        // shared storage first, and awaiting it would hang fake-async tests.
        unawaited(const FlutterSecureStorage(
          aOptions: AndroidOptions(resetOnError: false),
        ).containsKey(key: '_ad_sdk_v01').then<void>((_) {}, onError: (_) {}));
      }
      _instance = instance;
      completer.complete(instance);
      return instance;
    } catch (e, st) {
      _initCompleter = null;
      completer.completeError(e, st);
      rethrow;
    }
  }

  static AdPreferences? get instanceOrNull => _instance;

  /// Reset the cached singleton (used by test setUp so each test gets a
  /// fresh instance bound to a fresh `SharedPreferences.setMockInitialValues`).
  /// Round-72 audit follow-up (3rd independent review) — guarded, reusing
  /// [debugSimulateReleaseModeForTestSeams] below.
  @visibleForTesting
  static void resetForTest() {
    if (kReleaseMode || debugSimulateReleaseModeForTestSeams) {
      SafeLogger.e(_tag,
          'resetForTest ignored in a release build — test-only seam (round-72 audit)');
      return;
    }
    _instance = null;
    _initCompleter = null;
  }

  // ─── Legacy VIP GAID list ─────────────────────────────────────────────────

  static const String _keyListGAID = 'ad_sdk_keyListGAID';
  static const String _keyAddVIPFirstInit = 'ad_sdk_keyAddVIPFirstInitSuccess';

  List<String> getGAIDList() => _prefs?.getStringList(_keyListGAID) ?? [];

  Future<void> saveGAIDList(List<String> list) async {
    await _prefs?.setStringList(_keyListGAID, list.toSet().toList());
  }

  bool isAddVIPMemberFirstInitSuccess() =>
      _prefs?.getBool(_keyAddVIPFirstInit) ?? false;

  Future<void> addVIPMemberFirstInitSuccess() async {
    await _prefs?.setBool(_keyAddVIPFirstInit, true);
  }

  // ─── Daily ad count (anti-fraud) ──────────────────────────────────────────

  /// Uses UTC so changing device timezone cannot reset the daily cap.
  static String _todayUtc({DateTime? now}) =>
      (now ?? DateTime.now()).toUtc().toIso8601String().substring(0, 10);

  static const String _keyDailyAdCount = 'ad_sdk_daily_count';
  static const String _keyDailyDate = 'ad_sdk_daily_date';
  static const String _keySuspiciousCount = 'ad_sdk_suspicious_count';

  // Keep counters on their latest UTC day during short clock rollbacks.
  static const String _keyDailyDateHighWaterMark =
      'ad_sdk_daily_date_high_water_mark';

  String _todayUtcClamped({DateTime? now}) {
    final real = _todayUtc(now: now);
    final observed = _prefs?.getString(_keyDailyDateHighWaterMark);
    // Bound lockout from a poisoned future day while retaining short rollback protection.
    final limit = DateTime.parse('${real}T00:00:00Z').add(const Duration(days: 30))
        .toIso8601String().substring(0, 10);
    if (observed == null ||
        real.compareTo(observed) > 0 ||
        observed.compareTo(limit) > 0) {
      _prefs?.setString(_keyDailyDateHighWaterMark, real);
      return real;
    }
    return observed;
  }

  /// T165 — public wrapper so callers outside this file (e.g.
  /// `FillRateBaselineMonitor`, which excludes "today" from the baseline it
  /// compares the current session against) can compute "today" the exact
  /// same way this class's own daily counters do, instead of each
  /// maintaining its own (previously local-time, timezone-sensitive)
  /// definition of "today" that could disagree with the date keys this
  /// class actually writes.
  String todayUtcClamped({DateTime? now}) => _todayUtcClamped(now: now);

  int getDailyAdCount({DateTime? now}) {
    final today = _todayUtcClamped(now: now);
    final saved = _prefs?.getString(_keyDailyDate) ?? '';
    if (saved != today) {
      _prefs?.setString(_keyDailyDate, today);
      _prefs?.setInt(_keyDailyAdCount, 0);
      return 0;
    }
    return _prefs?.getInt(_keyDailyAdCount) ?? 0;
  }

  // Round-31 audit — a chain-based write-serializer was tried here and reverted.
  // `_prefs` is the legacy `SharedPreferences`, whose `setInt`/`setString` update
  // the in-memory cache SYNCHRONOUSLY, and `getDailyAdCount()` reads that same
  // cache, so back-to-back unawaited calls cannot interleave (the reported lost
  // update was a false positive). A chain would also defer the cache write by a
  // microtask and break every caller that reads the count right after a show.
  Future<void> incrementDailyAdCount({DateTime? now}) async {
    final today = _todayUtcClamped(now: now);
    final current = getDailyAdCount(now: now);
    await _prefs?.setInt(_keyDailyAdCount, current + 1);
    await _prefs?.setString(_keyDailyDate, today);
  }

  static const _keyFullscreenCtr = 'ad_sdk_fullscreen_ctr_v1';

  (int, int, int) getFullscreenCtrState() {
    final values = _prefs?.getStringList(_keyFullscreenCtr);
    if (values == null || values.length != 3) return (0, 0, -5);
    final impressions = int.tryParse(values[0]);
    final clicks = int.tryParse(values[1]);
    final triggeredAt = int.tryParse(values[2]);
    if (impressions == null || impressions < 0 || clicks == null || clicks < 0 ||
        triggeredAt == null || triggeredAt < -5 || triggeredAt > impressions) {
      return (0, 0, -5);
    }
    return (impressions, clicks, triggeredAt);
  }

  Future<void> setFullscreenCtrState(int impressions, int clicks, int triggeredAt) async {
    await _prefs?.setStringList(_keyFullscreenCtr,
        ['$impressions', '$clicks', '$triggeredAt']);
  }

  // ─── Per-placement daily ad count (T92) ────────────────────────────────────
  // Same day-rollover shape as the global counter above, but keyed by
  // AdPlacement.id in a single JSON blob (placements are host-defined, open-
  // ended strings — a dynamic-key-per-placement scheme would need its own
  // "list of known keys" bookkeeping for no real benefit over one blob).

  static const String _keyPlacementDailyCounts =
      'ad_sdk_placement_daily_counts';
  static const String _keyPlacementDailyDate = 'ad_sdk_placement_daily_date';

  Map<String, int> getPlacementDailyCounts({DateTime? now}) {
    final today = _todayUtcClamped(now: now);
    final saved = _prefs?.getString(_keyPlacementDailyDate) ?? '';
    if (saved != today) {
      _prefs?.setString(_keyPlacementDailyDate, today);
      _prefs?.setString(_keyPlacementDailyCounts, '{}');
      return {};
    }
    final raw = _prefs?.getString(_keyPlacementDailyCounts);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v as int));
    } catch (e) {
      SafeLogger.w(_tag, 'discarding corrupt placement daily counts: $e');
      return {};
    }
  }

  // Round-31 audit — see the reverted write-serializer comment on
  // [incrementDailyAdCount] above; the same reasoning applies here.
  Future<void> incrementPlacementDailyCount(String placementId,
      {DateTime? now}) async {
    final today = _todayUtcClamped(now: now);
    final counts = getPlacementDailyCounts(now: now); // handles rollover
    counts[placementId] = (counts[placementId] ?? 0) + 1;
    await _prefs?.setString(_keyPlacementDailyCounts, jsonEncode(counts));
    await _prefs?.setString(_keyPlacementDailyDate, today);
  }

  int getSuspiciousCount() => _prefs?.getInt(_keySuspiciousCount) ?? 0;

  Future<void> setSuspiciousCount(int value) async {
    await _prefs?.setInt(_keySuspiciousCount, value);
  }

  // ─── First-install VIP grace ──────────────────────────────────────────────

  static const String _keyFirstInstallApplied =
      'ad_sdk_first_install_grace_applied';
  static const String _keyFirstInstallAt = 'ad_sdk_first_install_at_ms';

  bool isFirstInstallGraceApplied() =>
      _prefs?.getBool(_keyFirstInstallApplied) ?? false;

  Future<void> markFirstInstallGraceApplied() async {
    await _prefs?.setBool(_keyFirstInstallApplied, true);
  }

  /// Epoch-ms of the first SDK init on this install. Set on first init,
  /// preserved across hot-restart but lost on app data clear / reinstall.
  int? getFirstInstallAtMs() => _prefs?.getInt(_keyFirstInstallAt);

  Future<void> setFirstInstallAtMsIfMissing(int epochMs) async {
    if (_prefs?.getInt(_keyFirstInstallAt) != null) return;
    await _prefs?.setInt(_keyFirstInstallAt, epochMs);
  }

  // ─── Consent settings (JSON) ──────────────────────────────────────────────

  static const String _keyConsentSettings = 'ad_sdk_consent_settings_v1';
  static const String _keyConsentFallback = 'ad_sdk_consent_fallback_v2';

  String? getConsentSettingsRaw() => _prefs?.getString(_keyConsentSettings);

  /// Throws if the write is refused, so a withdrawal is never reported saved
  /// while the old choice stays on disk.
  Future<void> setConsentSettingsRaw(String json) async {
    try {
      if (await _prefs?.setString(_keyConsentSettings, json) == false) {
        throw StateError('consent settings write failed');
      }
    } catch (error, stackTrace) {
      try {
        await _prefs?.reload();
      } catch (_) {}
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  String? getConsentFallbackRaw() => _prefs?.getString(_keyConsentFallback);

  Future<void> setConsentFallbackRaw(String json) async {
    await _prefs?.setString(_keyConsentFallback, json);
  }

  Future<void> clearConsentFallback() async {
    await _prefs?.remove(_keyConsentFallback);
  }

  static const String _keyConsentProvenanceJournal =
      'ad_sdk_consent_provenance_journal_v1';
  static const String _keyConsentProvenanceAnchorState =
      'ad_sdk_consent_provenance_anchor_state_v1';

  String? getConsentProvenanceJournalRaw() =>
      _prefs?.getString(_keyConsentProvenanceJournal);
  List<int>? getConsentProvenanceAnchorState() {
    final raw = _prefs?.getString(_keyConsentProvenanceAnchorState);
    if (raw == null) return null;
    try {
      final state = jsonDecode(raw) as List<dynamic>;
      if (state.length != 2) return [];
      return [state[0] as int, state[1] as int];
    } catch (_) {
      return [];
    }
  }
  Future<void> setConsentProvenanceAnchorState(int baseline, int cursor) =>
      _setConsentProvenanceValue(
        _keyConsentProvenanceAnchorState,
        jsonEncode([baseline, cursor]),
      );

  Future<void> _setConsentProvenanceValue(String key, String value) async {
    try {
      if (await _prefs?.setString(key, value) == false) {
        throw StateError('consent provenance write failed');
      }
    } catch (error, stackTrace) {
      try {
        await _prefs?.reload();
      } catch (_) {}
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> setConsentProvenanceJournalRaw(String json) =>
      _setConsentProvenanceValue(_keyConsentProvenanceJournal, json);

  static const String _keyConsentProvenanceCorruptArchive =
      'ad_sdk_consent_provenance_corrupt_archive_v1';

  /// Corrupt journal blobs set aside by [archiveCorruptConsentProvenanceJournal],
  /// oldest first, each `{at, raw, anchor}`.
  List<Map<String, dynamic>> getConsentProvenanceCorruptArchive() {
    final raw = _prefs?.getString(_keyConsentProvenanceCorruptArchive);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  /// Moves the unreadable journal (and its anchor state) into a capped archive
  /// (3 most recent) and clears the live keys. The archive is written first, so
  /// a failed write leaves the live blob untouched.
  Future<void> archiveCorruptConsentProvenanceJournal() async {
    final now = DateTime.now().toUtc().toIso8601String();
    final live = getConsentProvenanceJournalRaw();
    final stored = _prefs?.getString(_keyConsentProvenanceCorruptArchive);
    final archive = getConsentProvenanceCorruptArchive();
    // An unreadable archive is kept as an entry, not overwritten.
    if (stored != null && stored != '[]' && archive.isEmpty) {
      archive.add({'at': now, 'raw': stored, 'anchor': null});
    }
    // Skip only the retry of a failed clear (entry not yet `cleared`); the same
    // bytes after a clean archive are a new event.
    if (archive.isEmpty ||
        archive.last['raw'] != live ||
        archive.last['cleared'] == true) {
      archive.add({
        'at': now,
        'raw': live,
        'anchor': _prefs?.getString(_keyConsentProvenanceAnchorState),
      });
    }
    while (archive.length > 3) {
      archive.removeAt(0);
    }
    await _setConsentProvenanceValue(
        _keyConsentProvenanceCorruptArchive, jsonEncode(archive));
    // Anchor first: a half-done clear then leaves the corrupt journal in place
    // (retried next boot) rather than a stale anchor beside a fresh journal.
    if (await _prefs?.remove(_keyConsentProvenanceAnchorState) == false ||
        await _prefs?.remove(_keyConsentProvenanceJournal) == false) {
      throw StateError('could not clear the archived consent journal');
    }
    archive.last['cleared'] = true;
    try {
      await _setConsentProvenanceValue(
          _keyConsentProvenanceCorruptArchive, jsonEncode(archive));
    } catch (_) {
      // Recovery already finished; a lost marker only costs one deduplicated
      // archive entry later.
    }
  }

  Future<void> clearConsentProvenanceJournal() async {
    await _prefs?.remove(_keyConsentProvenanceJournal);
    await _prefs?.remove(_keyConsentProvenanceAnchorState);
    await _prefs?.remove(_keyConsentProvenanceCorruptArchive);
  }

  // Legacy VIP preference migration; see `getLegacyVipEntriesRawChecksumValidated`.

  static const String _keyVipEntries = 'ad_sdk_vip_entries';
  static const String _keyVipMigrated = 'ad_sdk_vip_migrated_v2';
  // Separate from `_keyVipMigrated` (1.x GAID → 2.x entries migration,
  // unrelated). Tracks whether the one-time raw-JSON-without-checksum
  // trust-and-backfill below has already happened, so a raw JSON array
  // reappearing afterwards (e.g. a rooted/jailbroken write straight to
  // SharedPreferences) is rejected instead of trusted again.
  static const String _keyVipEntriesChecksumMigrated =
      'ad_sdk_vip_entries_checksum_migrated_v1';
  // Tracks whether the legacy SharedPreferences value above has been
  // migrated into `VipEntriesStore`'s secure storage. Distinct from
  // `_keyVipEntriesChecksumMigrated` (a different, older migration).
  static const String _keyVipEntriesSecureMigrated =
      'ad_sdk_vip_entries_secure_migrated_v1';
  static const String _tag = 'AdPreferences';

  // FNV-1a — deterministic across Dart/Flutter versions (unlike
  // `String.hashCode`, which isn't spec-guaranteed stable). This is a
  // tamper-*deterrent* against casual SharedPreferences editing, not a
  // cryptographic guarantee against a rooted/jailbroken attacker. Only
  // relevant to the legacy value below — new writes go to secure storage
  // (OS-encrypted at rest) without a checksum.
  static int _fnv1a(String s) {
    const prime = 0x01000193;
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(s)) {
      hash = ((hash ^ byte) * prime) & 0xFFFFFFFF;
    }
    return hash;
  }

  static String _vipEntriesChecksum(String value) =>
      _fnv1a('$value|ad_sdk_vip_integrity_v1').toRadixString(16);

  /// One-time read of the legacy checksum-prefixed value, for
  /// `VipEntriesStore`'s migration path only. Same trust-once-bare-JSON /
  /// checksum-validation behavior as before the secure-storage move.
  String? getLegacyVipEntriesRawChecksumValidated() {
    final payload = _prefs?.getString(_keyVipEntries);
    if (payload == null) return null;
    if (payload.startsWith('[')) {
      if (_prefs?.getBool(_keyVipEntriesChecksumMigrated) ?? false) {
        SafeLogger.w(_tag,
            'VIP entries checksum mismatch — raw JSON after migration, ignoring as tampered');
        return null;
      }
      unawaited(_prefs?.setBool(_keyVipEntriesChecksumMigrated, true));
      return payload;
    }
    final sep = payload.indexOf('|');
    if (sep == -1) return null;
    final raw = payload.substring(sep + 1);
    if (payload.substring(0, sep) != _vipEntriesChecksum(raw)) {
      SafeLogger.w(
          _tag, 'VIP entries checksum mismatch — ignoring as tampered');
      return null;
    }
    return raw;
  }

  /// Remove the legacy SharedPreferences value once its content has been
  /// safely copied into secure storage.
  Future<void> clearLegacyVipEntriesRaw() async {
    await _prefs?.remove(_keyVipEntries);
  }

  bool isVipEntriesSecureMigrated() =>
      _prefs?.getBool(_keyVipEntriesSecureMigrated) ?? false;

  Future<void> markVipEntriesSecureMigrated() async {
    await _prefs?.setBool(_keyVipEntriesSecureMigrated, true);
  }

  // T71 — some Android devices (cheap/custom ROMs with a broken Keystore)
  // can't read/write flutter_secure_storage at all. Distinct key from the
  // legacy one above (that one is a one-time migration source with its own
  // "trust bare JSON once" semantics); this is an ongoing fallback landing
  // spot `VipEntriesStore` writes to whenever its secure write fails, so a
  // legitimate VIP grant isn't lost entirely on such a device. Same
  // checksum scheme as the legacy value — a light tamper deterrent, not
  // encryption (this device's Keystore is already known broken).
  static const String _keyVipEntriesFallback = 'ad_sdk_vip_entries_fallback_v1';

  Future<void> setVipEntriesFallbackRaw(String json) async {
    final checksum = _vipEntriesChecksum(json);
    await _prefs?.setString(_keyVipEntriesFallback, '$checksum|$json');
  }

  String? getVipEntriesFallbackRaw() {
    final payload = _prefs?.getString(_keyVipEntriesFallback);
    if (payload == null) return null;
    final sep = payload.indexOf('|');
    if (sep == -1) return null;
    final raw = payload.substring(sep + 1);
    if (payload.substring(0, sep) != _vipEntriesChecksum(raw)) {
      SafeLogger.w(_tag,
          'VIP entries fallback checksum mismatch — ignoring as tampered');
      return null;
    }
    return raw;
  }

  Future<void> clearVipEntriesFallbackRaw() async {
    await _prefs?.remove(_keyVipEntriesFallback);
    await _prefs?.remove(_keyVipFallbackShadowsSecure);
  }

  static const String _keyVipFallbackShadowsSecure =
      'ad_sdk_vip_fallback_shadows_secure_v1';

  /// The stored fallback is newer than a secure copy that could not be deleted.
  bool vipFallbackShadowsSecure() =>
      _prefs?.getString(_keyVipFallbackShadowsSecure) ==
      _vipEntriesChecksum(
          _prefs?.getString(_keyVipEntriesFallback)?.split('|').first ?? '');

  Future<void> markVipFallbackShadowsSecure() async {
    final payload = _prefs?.getString(_keyVipEntriesFallback);
    if (payload == null) return;
    await _prefs?.setString(_keyVipFallbackShadowsSecure,
        _vipEntriesChecksum(payload.split('|').first));
  }

  bool isVipMigrated() => _prefs?.getBool(_keyVipMigrated) ?? false;

  Future<void> markVipMigrated() async {
    await _prefs?.setBool(_keyVipMigrated, true);
  }

  // ─── Redeemed signed-key IDs (T18 — per-device one-time-use) ───────────────
  // Global one-time-use is impossible offline; this stops the SAME key being
  // redeemed repeatedly on the SAME device.
  //
  // On Android this plain list is the ONLY replay backstop (the iOS Keychain
  // ledger in `_redeemed_key_ledger.dart` has no Android counterpart). Same
  // root-access tier as the clock mark above, and deliberately no checksum
  // (M6): an unkeyed checksum salted from published source protects nothing.
  static const String _keyRedeemedVipKids = 'ad_sdk_redeemed_vip_kids';

  List<String> getRedeemedVipKeyIds() =>
      _prefs?.getStringList(_keyRedeemedVipKids) ?? const [];

  bool isVipKeyIdRedeemed(String kid) => getRedeemedVipKeyIds().contains(kid);

  Future<void> addRedeemedVipKeyId(String kid) async {
    final set = getRedeemedVipKeyIds().toSet()..add(kid);
    await _prefs?.setStringList(_keyRedeemedVipKids, set.toList());
  }

  // ─── VIP grace-period expiry nudge (one-time-per-expiry ack) ──────────────
  // Stores the `expiresAt` (millisSinceEpoch) already acknowledged, so a
  // later stack/redeem that produces a NEW expiry naturally makes the nudge
  // due again — no separate reset logic needed.

  static const String _keyVipGraceNudgeAckExpiryMs =
      'ad_sdk_vip_grace_nudge_ack_expiry_ms';

  int? getVipGraceNudgeAckExpiryMs() =>
      _prefs?.getInt(_keyVipGraceNudgeAckExpiryMs);

  Future<void> setVipGraceNudgeAckExpiryMs(int expiryMs) async {
    await _prefs?.setInt(_keyVipGraceNudgeAckExpiryMs, expiryMs);
  }

  // ─── VIP clock-rollback guard — high-water mark of the latest wall-clock
  // time [VipManager] observed. A `DateTime.now()` below it means the clock
  // was rolled back; clamping "now" to this mark stops that reviving an
  // expired VIP/trial entry.
  //
  // Plain SharedPreferences: deleting this key and rolling the clock back can
  // revive an expired entry. Needs root (accepted tier). No unkeyed checksum
  // (M6, `_vip_entries_store.dart`); secure storage is async, `_effectiveNow()`
  // is sync.
  static const String _keyVipMaxObservedClockMs =
      'ad_sdk_vip_max_observed_clock_ms';

  int? getVipMaxObservedClockMs() => _prefs?.getInt(_keyVipMaxObservedClockMs);

  Future<void> setVipMaxObservedClockMs(int millisSinceEpoch) async {
    await _prefs?.setInt(_keyVipMaxObservedClockMs, millisSinceEpoch);
  }

  // ─── Compliance event log (T23, JSON-encoded ring buffer) ─────────────────

  static const String _keyComplianceLog = 'ad_sdk_compliance_event_log_v1';

  String? getComplianceLogRaw() => _prefs?.getString(_keyComplianceLog);

  Future<void> setComplianceLogRaw(String json) async {
    await _prefs?.setString(_keyComplianceLog, json);
  }

  // T155 — bypass audit trail (T128), persisted the same way as the
  // compliance event log above so it survives a cold start, not just the
  // process that recorded it.

  static const String _keyBypassAuditTrail = 'ad_sdk_bypass_audit_trail_v1';

  String? getBypassAuditTrailRaw() => _prefs?.getString(_keyBypassAuditTrail);

  Future<void> setBypassAuditTrailRaw(String json) async {
    await _prefs?.setString(_keyBypassAuditTrail, json);
  }

  // T231 — Flight Recorder evidence bundle, persisted the same way as the
  // bypass audit trail above so it survives a cold start.

  static const String _keyFlightRecorder = 'ad_sdk_flight_recorder_v1';

  String? getFlightRecorderRaw() => _prefs?.getString(_keyFlightRecorder);

  // Erasure barrier: writes/removal of the flight key share one FIFO tail so
  // a write issued before erasure can never land after the removal; epoch +
  // depth let recorders/manager drop work that crosses or overlaps erasure.
  static int flightEpoch = 0;
  static int _flightErasures = 0;
  static bool get flightErasing => _flightErasures > 0;
  static void beginFlightErasure() {
    _flightErasures++;
    flightEpoch++;
  }

  static void endFlightErasure() {
    if (_flightErasures > 0) _flightErasures--;
  }

  Future<void> _flightTail = Future.value();

  Future<void> _flightQueue(Future<void> Function() op) {
    final run = _flightTail.then((_) => op());
    _flightTail = run.catchError((_) {});
    return run;
  }

  Future<void> setFlightRecorderRaw(String json) =>
      _flightQueue(() async => await _prefs?.setString(_keyFlightRecorder, json));

  // T137 — last `revision` a remote safety-params payload actually applied
  // successfully. Lets `AdManager` reject a stale/rolled-back payload (an
  // older revision than this) without needing to track it in memory only —
  // persisted so a stale payload can't slip back in across app restarts.
  static const String _keyRemoteSafetyRevision =
      'ad_sdk_remote_safety_revision';

  int? getRemoteSafetyRevision() => _prefs?.getInt(_keyRemoteSafetyRevision);

  Future<void> setRemoteSafetyRevision(int revision) async {
    await _prefs?.setInt(_keyRemoteSafetyRevision, revision);
  }

  // Round 62 audit fix — same rollback-guard shape as
  // [_keyRemoteSafetyRevision] above, for `SignedFeatureFlags`. Without
  // this, `AdManager._featureFlagsRevision`'s in-memory-only tracking
  // reset to null on every app restart, so a stale-but-still-validly-
  // signed, still-unexpired payload could replay indefinitely.
  static const String _keyFeatureFlagsRevision =
      'ad_sdk_feature_flags_revision';

  int? getFeatureFlagsRevision() => _prefs?.getInt(_keyFeatureFlagsRevision);

  Future<void> setFeatureFlagsRevision(int revision) async {
    await _prefs?.setInt(_keyFeatureFlagsRevision, revision);
  }

  // T136 — last time `pickSessionProvider()` actually committed a
  // session-alternate exploration (epoch ms), so the rate limit
  // (`minIntervalBetweenExplorations`) survives across app restarts, not
  // just within one process. Set only once VIP status is known to be
  // false for that session — see `AdManager._reconcileProviderExploration
  // Slot`'s doc comment for why the write is deferred rather than
  // immediate.
  static const String _keyLastProviderExplorationAtMs =
      'ad_sdk_last_provider_exploration_at_ms';

  int? getLastProviderExplorationAtMs() =>
      _prefs?.getInt(_keyLastProviderExplorationAtMs);

  Future<void> setLastProviderExplorationAtMs(int epochMs) async {
    await _prefs?.setInt(_keyLastProviderExplorationAtMs, epochMs);
  }

  // T136 (round 2) — WaterfallTuner's rolling per-(provider,format,placement)
  // samples as raw JSON, so they survive destroy()+initialize() and process
  // restarts; without it cross-session exploration could never accumulate.
  static const String _keyWaterfallTunerState = 'ad_sdk_waterfall_tuner_state';

  String? getWaterfallTunerStateRaw() =>
      _prefs?.getString(_keyWaterfallTunerState);

  Future<void> setWaterfallTunerStateRaw(String json) async {
    await _prefs?.setString(_keyWaterfallTunerState, json);
  }

  // T183 — JourneyPrefetcher's rolling time-to-show averages, persisted so
  // "how long after this signal does the user actually see the ad" survives
  // a cold start instead of re-learning from zero every process launch.
  // Mirrors WaterfallTunerState's exact persistence pattern above.
  static const String _keyJourneyPrefetcherState =
      'ad_sdk_journey_prefetcher_state_v1';

  String? getJourneyPrefetcherStateRaw() =>
      _prefs?.getString(_keyJourneyPrefetcherState);

  Future<void> setJourneyPrefetcherStateRaw(String json) async {
    await _prefs?.setString(_keyJourneyPrefetcherState, json);
  }

  // T163 — SelfHealingObserver's "already fired this recommendation" dedupe,
  // keyed to WHEN each key last fired, not a permanent set membership (see
  // `_alreadyObserved` there: a plain Set never forgot a key, so a repeat
  // "switch to AppLovin" stayed silent forever). A new pref key on purpose:
  // the old `List<String>` has no timestamps, so it is left as unread legacy
  // data — a key blocked pre-fix becomes eligible again after upgrade, and a
  // spurious re-notification beats a silent-forever tuner.
  static const String _keySelfHealingObservedAt =
      'ad_sdk_self_healing_observed_at';

  /// Key → epoch-millis it was last recommended at.
  Map<String, int> getSelfHealingObservedAt() {
    final raw = _prefs?.getString(_keySelfHealingObservedAt);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v as int));
    } catch (_) {
      return const {};
    }
  }

  Future<void> setSelfHealingObservedAt(Map<String, int> observedAt) async {
    await _prefs?.setString(_keySelfHealingObservedAt, jsonEncode(observedAt));
  }

  // T143 — ProviderFailoverAdvisor's consecutive-load-failure streak for
  // the current provider, plus which provider tag that streak belongs to
  // (so a real provider switch since the last event doesn't let a stale
  // streak from the OLD provider carry over onto the new one). Persisted
  // for the same reason as WaterfallTuner's state above: the whole point
  // is deciding the provider for the host's NEXT `initialize()` call, so
  // the streak must survive the app restart between "this session failed
  // repeatedly" and "the host reads that before starting the next one".
  static const String _keyProviderFailoverConsecutiveFailures =
      'ad_sdk_provider_failover_consecutive_failures';
  static const String _keyProviderFailoverLastProviderTag =
      'ad_sdk_provider_failover_last_provider_tag';
  // Round 51 audit fix (MAJOR) — the circuit's `open` state itself
  // (ProviderFailoverAdvisor's `_openedAt`) used to live only in RAM.
  // consecutiveFailures/lastProviderTag alone hydrate back to the
  // pre-trip streak, but with `_openedAt == null` the circuit read as
  // `closed` right after a restart, silently discarding an
  // already-tripped failover recommendation until one more real failure
  // landed. Stored as epoch millis; absent key means "never opened".
  static const String _keyProviderFailoverOpenedAtMs =
      'ad_sdk_provider_failover_opened_at_ms';

  // T146 — Privacy-safe cohort optimizer signed records
  static const String _keyCohortOptimizerRecords =
      'ad_sdk_cohort_optimizer_records_v1';
  static const String _keyCohortOptimizerClockAnchor =
      'ad_sdk_cohort_optimizer_clock_anchor_v1';

  @visibleForTesting
  static Future<void> Function()? debugBeforeCohortWrite;
  @visibleForTesting
  static bool? debugCohortRecordsWriteResult;
  @visibleForTesting
  static bool? debugCohortAnchorWriteResult;
  @visibleForTesting
  static bool? debugCohortRestoreWriteResult;

  String? getCohortOptimizerRecordsRaw() =>
      _prefs?.getString(_keyCohortOptimizerRecords);

  Future<bool> setCohortOptimizerRecordsRaw(String raw) async {
    final beforeWrite = debugBeforeCohortWrite;
    if (!kReleaseMode && !debugSimulateReleaseModeForTestSeams) {
      await beforeWrite?.call();
    }
    if (!kReleaseMode &&
        !debugSimulateReleaseModeForTestSeams &&
        debugCohortRecordsWriteResult != null) {
      return debugCohortRecordsWriteResult!;
    }
    return await _prefs?.setString(_keyCohortOptimizerRecords, raw) ?? false;
  }

  /// Restores [previousRaw] (or removes the key when null), bypassing the test
  /// write seams so rollback cannot be forced to fail by them.
  Future<bool> restoreCohortOptimizerRecordsRaw(String? previousRaw) async {
    if (!kReleaseMode &&
        !debugSimulateReleaseModeForTestSeams &&
        debugCohortRestoreWriteResult != null) {
      return debugCohortRestoreWriteResult!;
    }
    final prefs = _prefs;
    if (prefs == null) return false;
    if (previousRaw == null) {
      return prefs.remove(_keyCohortOptimizerRecords);
    }
    return prefs.setString(_keyCohortOptimizerRecords, previousRaw);
  }

  String? getCohortOptimizerClockAnchorRaw() =>
      _prefs?.getString(_keyCohortOptimizerClockAnchor);

  Future<bool> setCohortOptimizerClockAnchorRaw(String raw) async {
    if (!kReleaseMode &&
        !debugSimulateReleaseModeForTestSeams &&
        debugCohortAnchorWriteResult != null) {
      return debugCohortAnchorWriteResult!;
    }
    return await _prefs?.setString(_keyCohortOptimizerClockAnchor, raw) ??
        false;
  }

  int getProviderFailoverConsecutiveFailures() =>
      _prefs?.getInt(_keyProviderFailoverConsecutiveFailures) ?? 0;

  Future<void> setProviderFailoverConsecutiveFailures(int count) async {
    await _prefs?.setInt(_keyProviderFailoverConsecutiveFailures, count);
  }

  String? getProviderFailoverLastProviderTag() =>
      _prefs?.getString(_keyProviderFailoverLastProviderTag);

  Future<void> setProviderFailoverLastProviderTag(String? tag) async {
    if (tag == null) {
      await _prefs?.remove(_keyProviderFailoverLastProviderTag);
    } else {
      await _prefs?.setString(_keyProviderFailoverLastProviderTag, tag);
    }
  }

  DateTime? getProviderFailoverOpenedAt() {
    final ms = _prefs?.getInt(_keyProviderFailoverOpenedAtMs);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setProviderFailoverOpenedAt(DateTime? openedAt) async {
    if (openedAt == null) {
      await _prefs?.remove(_keyProviderFailoverOpenedAtMs);
    } else {
      await _prefs?.setInt(
          _keyProviderFailoverOpenedAtMs, openedAt.millisecondsSinceEpoch);
    }
  }

  /// **Dangerous** — wipes the ENTIRE shared `SharedPreferences` instance,
  /// including any key a HOST app (or a different plugin) stored in the
  /// same namespace, not just this SDK's own `ad_sdk_`-prefixed keys.
  /// Prefer [clearSdkData] (T200) for a privacy/data-erasure flow — it
  /// only ever removes keys this SDK itself owns. Kept for backward
  /// compatibility with any existing caller that genuinely wants a full
  /// wipe (e.g. a test harness resetting everything between runs).
  Future<void> clearAllData() async => _prefs?.clear();

  /// SDK-owned entitlement keys, explicitly listed so legacy GAID and
  /// first-install keys are not missed by name-based matching.
  static const Set<String> _entitlementKeys = {
    _keyListGAID,
    _keyAddVIPFirstInit,
    _keyFirstInstallApplied,
    _keyFirstInstallAt,
    _keyVipEntries,
    _keyVipMigrated,
    _keyVipEntriesChecksumMigrated,
    _keyVipEntriesSecureMigrated,
    _keyVipEntriesFallback,
    _keyVipFallbackShadowsSecure,
    _keyRedeemedVipKids,
    _keyVipGraceNudgeAckExpiryMs,
    _keyVipMaxObservedClockMs,
    _keyVipRevocationCache,
    _keyVipRevocationKey,
    _keyVipRevocationPair,
  };

  /// Clears this SDK's `ad_sdk_` keys only; host-owned preferences survive.
  /// The stored `isAgeRestrictedUser` and `doNotSell` flags are kept at every
  /// scope so a child-directed or do-not-sell user is not reset to
  /// personalised ads.
  /// Entitlements survive the default scope. Full removal requires both
  /// [SdkDataErasureScope.allIncludingEntitlements] and explicit confirmation.
  /// of silently downgrading the scope when that combination isn't met —
  /// a caller that means to erase entitlements must say so explicitly,
  /// since this permanently deletes VIP entitlements a user may have
  /// paid real money for.
  ///
  /// Only clears THIS class's SharedPreferences keys; VIP entries also live
  /// in `flutter_secure_storage`. Call `AdManager().clearSdkData(...)` for
  /// the full erasure unless you only want the SharedPreferences half.
  /// [purgeConsentProvenanceJournal] defaults `false`: the T202 consent
  /// journal survives either [scope] unless opted in (deliberate legal
  /// retention, see `ConsentProvenanceJournal`; separate from
  /// [confirmedEntitlementErasure]).
  Future<void> clearSdkData({
    SdkDataErasureScope scope =
        SdkDataErasureScope.everythingExceptEntitlements,
    bool confirmedEntitlementErasure = false,
    bool purgeConsentProvenanceJournal = false,
  }) async {
    if (scope == SdkDataErasureScope.allIncludingEntitlements &&
        !confirmedEntitlementErasure) {
      throw ArgumentError(
          'SdkDataErasureScope.allIncludingEntitlements requires '
          'confirmedEntitlementErasure: true — this permanently deletes '
          'VIP entitlements a user may have paid for.');
    }
    final prefs = _prefs;
    if (prefs == null) return;
    final includeEntitlements =
        scope == SdkDataErasureScope.allIncludingEntitlements;
    final consent = getConsentSettingsRaw();
    Map<String, dynamic>? privacyConsent;
    if (consent != null) {
      try {
        final decoded = jsonDecode(consent);
        if (decoded is Map<String, dynamic>) {
          privacyConsent = {
            if (decoded['isAgeRestrictedUser'] is bool)
              'isAgeRestrictedUser': decoded['isAgeRestrictedUser'],
            if (decoded['doNotSell'] is bool) 'doNotSell': decoded['doNotSell'],
          };
        }
      } catch (_) {}
    }
    final errors = <(Object, StackTrace)>[];
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action();
      } catch (e, st) {
        errors.add((e, st));
      }
    }

    // Unconditional + first: a queued write is not in the key cache yet.
    await attempt(() =>
        _flightQueue(() async => await prefs.remove(_keyFlightRecorder)));
    for (final key in prefs.getKeys().toList()) {
      if (!key.startsWith('ad_sdk_') || key == _keyFlightRecorder) continue;
      if (!includeEntitlements && _entitlementKeys.contains(key)) continue;
      if (!purgeConsentProvenanceJournal &&
          (key == _keyConsentProvenanceJournal ||
              key == _keyConsentProvenanceAnchorState ||
              key == _keyConsentProvenanceCorruptArchive)) {
        continue;
      }
      await attempt(() async => prefs.remove(key));
    }
    if (privacyConsent != null && privacyConsent.isNotEmpty) {
      await attempt(() async =>
          prefs.setString(_keyConsentSettings, jsonEncode(privacyConsent)));
    }
    if (errors.isNotEmpty) {
      Error.throwWithStackTrace(errors.first.$1, errors.first.$2);
    }
  }

  // T93 — a stable pseudonymous per-install id for AdManager.experimentBucket
  // to hash, independent of GAID (which is empty/all-zeros for a user who
  // opted out of ad tracking — using GAID alone there would collide every
  // opted-out user into the exact same A/B bucket).
  static const String _keyExperimentInstallId = 'ad_sdk_experiment_install_id';
  String? _experimentInstallIdCache;

  /// Side effect: persists a freshly-generated id to disk on first call
  /// (fire-and-forget, same pattern as `VipManager.expiresAt`) — same
  /// getter-with-a-write-side-effect trade-off, documented here for the
  /// same reason: cheap for normal use, avoid polling this at high frequency.
  String getOrCreateExperimentInstallId() {
    final cached = _experimentInstallIdCache;
    if (cached != null) return cached;
    final persisted = _prefs?.getString(_keyExperimentInstallId);
    if (persisted != null && persisted.isNotEmpty) {
      _experimentInstallIdCache = persisted;
      return persisted;
    }
    final fresh = _generateRandomId();
    _experimentInstallIdCache = fresh;
    unawaited(_prefs?.setString(_keyExperimentInstallId, fresh));
    return fresh;
  }

  static String _generateRandomId() {
    final rand = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Round-27 backlog B1 — exposed so `AdManager.experimentBucket` can mint
  /// an id in the same format for its pre-bootstrap fallback (see
  /// [seedExperimentInstallIdIfAbsent]).
  static String generateRandomId() => _generateRandomId();

  /// Round-27 backlog B1 — a caller that generated an id BEFORE this
  /// singleton was bootstrapped (there is no synchronous path to
  /// `SharedPreferences` on first read) hands it over here once bootstrap
  /// completes, so this device's id is stable from its very first call
  /// onward instead of a second random id winning the race on first real
  /// read. No-op if something already persisted a real id first.
  void seedExperimentInstallIdIfAbsent(String id) {
    if (_experimentInstallIdCache != null) return;
    final persisted = _prefs?.getString(_keyExperimentInstallId);
    if (persisted != null && persisted.isNotEmpty) return;
    _experimentInstallIdCache = id;
    unawaited(_prefs?.setString(_keyExperimentInstallId, id));
  }

  // ─── Fill-rate/eCPM 7-day baseline (T97) ─────────────────────────────────
  // One JSON blob keyed by ISO date ('YYYY-MM-DD') then AdSlotType.name,
  // each holding {attempts, successes, revenueMicros, revenueCount}. Pruned
  // to the last [_fillRateBaselineDays] on every read — same "one blob,
  // rolled over lazily on access" shape as the per-placement counts above,
  // just keyed by day instead of by placement.

  static const String _keyFillRateBaselineHistory =
      'ad_sdk_fill_rate_baseline_history_v1';
  static const int _fillRateBaselineDays = 7;

  /// `{date: {slotTypeName: {attempts, successes, revenueMicros,
  /// revenueCount}}}`, already pruned to the last [_fillRateBaselineDays]
  /// calendar days. Corrupt storage degrades to an empty history (no
  /// baseline to compare against, never a fabricated one).
  Map<String, Map<String, Map<String, int>>> getFillRateBaselineHistory(
      {DateTime? now}) {
    final raw = _prefs?.getString(_keyFillRateBaselineHistory);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      // Retention uses the same UTC rollback-clamped day as the counters.
      final cutoff = DateTime.parse('${_todayUtcClamped(now: now)}T00:00:00Z')
          .subtract(const Duration(days: _fillRateBaselineDays));
      final result = <String, Map<String, Map<String, int>>>{};
      decoded.forEach((date, perType) {
        // A bare 'YYYY-MM-DDZ' (no time component) is NOT valid ISO8601 and
        // silently fails to parse (verified: `DateTime.tryParse` returns
        // null for it, unlike 'YYYY-MM-DDT00:00:00Z') — every stored day
        // would otherwise look "unparseable" and get pruned as if it were
        // too old, discarding legitimate history on every read-modify-write.
        final parsed = DateTime.tryParse('${date}T00:00:00Z');
        if (parsed == null || parsed.isBefore(cutoff)) return;
        final typeMap = <String, Map<String, int>>{};
        (perType as Map<String, dynamic>).forEach((type, counts) {
          typeMap[type] = (counts as Map<String, dynamic>)
              .map((k, v) => MapEntry(k, v as int));
        });
        result[date] = typeMap;
      });
      return result;
    } catch (e) {
      SafeLogger.w(_tag, 'discarding corrupt fill-rate baseline history: $e');
      return {};
    }
  }

  /// T101 — test-only hook: when set, awaited right before the write inside
  /// [recordFillRateBaselineSample], to reproduce the real-device timing gap
  /// (genuine async platform-channel I/O) that the in-memory
  /// `SharedPreferences` mock is too fast to ever exhibit on its own.
  @visibleForTesting
  static Duration? debugFillRateWriteDelay;

  /// Round-72 audit follow-up (2nd independent review) — lets a test
  /// simulate release mode (`kReleaseMode` is a compile-time constant and
  /// can't be flipped at test time) to prove [debugFillRateWriteDelay] is
  /// actually inert in a release build. Same pattern as
  /// `AdManager.debugSimulateReleaseModeForTestSeams`.
  @visibleForTesting
  static bool debugSimulateReleaseModeForTestSeams = false;

  /// T101 — chains every [recordFillRateBaselineSample] write so the next
  /// call's read-modify-write only starts after the previous one's write has
  /// landed. Without this, two samples fired close together (e.g. a load
  /// event immediately followed by a revenue event) both read the SAME
  /// on-disk snapshot, and whichever write completes last silently discards
  /// the other's delta — same idiom as `AdEventLog._persistChain`.
  Future<void> _fillRateBaselineChain = Future.value();

  /// Adds today's [attempts]/[successes]/[revenueMicros]/[revenueCount] deltas
  /// (each defaulting to 0 — callers pass only what changed) onto today's
  /// bucket for [slotTypeName], creating it if absent.
  Future<void> recordFillRateBaselineSample({
    required String slotTypeName,
    int attempts = 0,
    int successes = 0,
    int revenueMicros = 0,
    int revenueCount = 0,
    DateTime? now,
  }) {
    final result =
        _fillRateBaselineChain.then((_) => _recordFillRateBaselineSampleNow(
              slotTypeName: slotTypeName,
              attempts: attempts,
              successes: successes,
              revenueMicros: revenueMicros,
              revenueCount: revenueCount,
              now: now,
            ));
    _fillRateBaselineChain = result.catchError((e) {
      SafeLogger.w(_tag, 'fill-rate baseline write failed: $e');
    });
    return result;
  }

  Future<void> _recordFillRateBaselineSampleNow({
    required String slotTypeName,
    required int attempts,
    required int successes,
    required int revenueMicros,
    required int revenueCount,
    DateTime? now,
  }) async {
    // T165 — UTC (via the same `_todayUtcClamped` the anti-fraud daily
    // counters use), not `DateTime.now()` (local) — a device's timezone
    // change (travel, a manual clock-settings change) used to be able to
    // split or merge a day's fill-rate samples differently than the
    // anti-fraud counters saw it, purely a reporting/alerting
    // inconsistency (this data feeds `FillRateBaselineMonitor`'s
    // regression alerts, not any cap enforcement), but still worth being
    // consistent about.
    final today = _todayUtcClamped(now: now);
    final history = getFillRateBaselineHistory(now: now); // already pruned
    final todayMap = Map<String, Map<String, int>>.from(history[today] ?? {});
    final existing = Map<String, int>.from(todayMap[slotTypeName] ??
        {'attempts': 0, 'successes': 0, 'revenueMicros': 0, 'revenueCount': 0});
    existing['attempts'] = (existing['attempts'] ?? 0) + attempts;
    existing['successes'] = (existing['successes'] ?? 0) + successes;
    existing['revenueMicros'] =
        (existing['revenueMicros'] ?? 0) + revenueMicros;
    existing['revenueCount'] = (existing['revenueCount'] ?? 0) + revenueCount;
    todayMap[slotTypeName] = existing;
    history[today] = todayMap;
    // Round-72 audit follow-up: read-site guard — @visibleForTesting alone
    // doesn't stop a release build from reading this override.
    final delay = (kReleaseMode || debugSimulateReleaseModeForTestSeams)
        ? null
        : debugFillRateWriteDelay;
    if (delay != null) await Future<void>.delayed(delay);
    await _prefs?.setString(_keyFillRateBaselineHistory, jsonEncode(history));
  }

  // ─── VIP key revocation list (CRL) cache — T95 ───────────────────────────
  // Caches the RAW signed CRL code (not the parsed plaintext) so it gets
  // re-verified against the Ed25519 public key on every read — never trust
  // unsigned cached data, even data this same SDK wrote itself.

  static const String _keyVipRevocationCache = 'ad_sdk_vip_revocation_cache_v1';

  String? getVipRevocationCacheRaw() =>
      _prefs?.getString(_keyVipRevocationCache);

  Future<void> setVipRevocationCacheRaw(String code) async {
    await _prefs?.setString(_keyVipRevocationCache, code);
  }

  // Round-7 audit, MAJOR — the Ed25519 public key the cached CRL above last
  // verified against, remembered so `VipManager.load()` can re-verify and
  // apply that CACHED CRL at startup without the host having to hand the key
  // over again. Storing it costs nothing: it is a PUBLIC key, it already ships
  // inside the app binary, and a CRL can only ever narrow an entitlement — an
  // attacker who swapped this value would just be choosing not to be revoked,
  // which deleting the cache already achieves.

  static const String _keyVipRevocationKey = 'ad_sdk_vip_revocation_pubkey_v1';

  String? getVipRevocationPublicKey() =>
      _prefs?.getString(_keyVipRevocationKey);

  Future<void> setVipRevocationPublicKey(String publicKeyBase64) async {
    await _prefs?.setString(_keyVipRevocationKey, publicKeyBase64);
  }

  // Round-25 QC round 22 (`codex`, MAJOR) — the raw CRL and the public key it
  // was verified against are ONE fact, and storing them as two keys made them
  // separable: a process death between the two writes, or two managers
  // interleaving their writes, left a CRL paired with the wrong key. Nothing
  // ever noticed — the next launch simply failed to verify the cached CRL and
  // fell open with an EMPTY revoked set, so a refunded or resold key was
  // redeemable again until some later refresh happened to succeed. One value,
  // one write: a torn write can only lose the update, never mismatch it.
  static const String _keyVipRevocationPair = 'ad_sdk_vip_revocation_v2';

  /// The cached CRL together with the key it verified under, or null when
  /// nothing usable is stored.
  ///
  /// Falls back to the pre-v2 pair of keys so an app upgrading in place keeps
  /// its cache; that pair can be mismatched, which is exactly what the read
  /// below cannot detect and the caller's signature check will.
  ({String raw, String publicKey})? getVipRevocationCache() {
    final packed = _prefs?.getString(_keyVipRevocationPair);
    if (packed != null) {
      try {
        final map = jsonDecode(packed);
        if (map is Map) {
          final raw = map['raw'];
          final key = map['key'];
          if (raw is String &&
              key is String &&
              raw.isNotEmpty &&
              key.isNotEmpty) {
            return (raw: raw, publicKey: key);
          }
        }
      } catch (e) {
        SafeLogger.w('AdPreferences', 'VIP revocation cache unreadable: $e');
      }
      // A present-but-unusable v2 value is a final answer: falling back to the
      // legacy keys here would resurrect exactly the stale pair v2 replaced.
      return null;
    }
    final raw = _prefs?.getString(_keyVipRevocationCache);
    final key = _prefs?.getString(_keyVipRevocationKey);
    if (raw == null || key == null) return null;
    return (raw: raw, publicKey: key);
  }

  Future<void> setVipRevocationCache({
    required String raw,
    required String publicKey,
  }) async {
    await _prefs?.setString(_keyVipRevocationPair,
        jsonEncode(<String, String>{'raw': raw, 'key': publicKey}));
  }
}
