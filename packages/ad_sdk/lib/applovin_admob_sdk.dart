/// applovin_admob_sdk — Dual-provider Flutter ad SDK with adapter pattern.
///
/// Supports Google AdMob and AppLovin MAX through a unified API surface.
/// See `README.md` for the full integration guide (English + Tiếng Việt).
library;

// Compliance report export (T23)
export 'src/compliance/ad_event_log.dart';
export 'src/compliance/ad_flight_recorder.dart';
export 'src/compliance/compliance_report.dart';
export 'src/compliance/bypass_audit_trail.dart';
export 'src/compliance/compliance_signing.dart' hide eraseComplianceSigningKey;
export 'src/compliance/consent_provenance_journal.dart';
export 'src/compliance/incident_recorder.dart';

// Configuration
export 'src/config/ad_config.dart';
export 'src/config/placement_registry.dart';
export 'src/config/remote_ad_safety_provider.dart';
export 'src/config/feature_flags.dart';
export 'src/config/compatibility_matrix.dart';
export 'src/config/ad_log_level.dart';

// Consent (manager)
export 'src/consent/ccpa_opt_out_strings.dart';
export 'src/consent/ccpa_opt_out_toggle.dart';
export 'src/consent/consent_manager.dart' hide ConsentMutationOrigin;
export 'src/consent/consent_fallback.dart';
export 'src/consent/consent_settings.dart';

// T200 — AdPreferences itself stays internal (lib/src/utils/), but the
// scope enum for AdManager().clearSdkData(...) is real public API.
export 'src/utils/ad_preferences.dart' show SdkDataErasureScope;

// Orchestrator
export 'src/core/ad_consent.dart'
    show AdConsent, ConsentSimulationResult, simulateConsentOutcome;
export 'src/core/ad_bootstrap.dart';
export 'src/core/ad_manager.dart';
export 'src/core/ad_provider_adapter.dart'
    show
        AdProviderAdapter,
        BannerErrorSelfCollapse,
        BannerListenables,
        RewardResult;
export 'src/core/ad_route_observer.dart';
export 'src/core/ad_safety_config.dart'
    show AdSafetyConfig, AdSafetyParams, AdSafetyResult, AdSafetySnapshot;
export 'src/core/ad_screen.dart';
export 'src/core/event_bus.dart';
export 'src/core/integration_self_check.dart';
export 'src/core/ump_consent.dart'
    show
        UmpConsentResult,
        requestUmpConsentFlow,
        // On-device test harnesses only — see its doc comment.
        debugFormDismissTimeoutOverride;
export 'src/core/att_consent.dart'
    show AttStatus, AttResult, requestAttIfNeeded;

// Monetization (opt-in Smart Monetization Arbitrator + fill-rate monitor)
export 'src/monetization/ad_diagnostics.dart';
export 'src/monetization/cohort_optimizer.dart';
export 'src/monetization/revenue_anomaly_detector.dart';
export 'src/monetization/fill_rate_baseline_monitor.dart';
export 'src/monetization/fill_rate_monitor.dart';
export 'src/monetization/journey_prefetcher.dart';
export 'src/monetization/digital_twin.dart';
export 'src/monetization/self_healing_observer.dart';
export 'src/monetization/waterfall_tuner.dart';
export 'src/monetization/monetization_arbitrator.dart';
export 'src/monetization/provider_failover_advisor.dart';
export 'src/monetization/revenue_integrity_ledger.dart';
// Re-export Google's UMP enums, and TemplateType (T73 — NativeAdWidget's
// templateType param), so callers don't need a direct google_mobile_ads import.
export 'package:google_mobile_ads/google_mobile_ads.dart'
    show ConsentStatus, DebugGeography, TemplateType;

// State machine
export 'src/state/ad_event.dart';
export 'src/state/ad_placement.dart';
// AdSlot/AdSlotType/AdSlotState stay public — they're the return types of
// AdProviderAdapter.appOpenSlot/interstitialSlot/rewardedSlot, so anyone
// implementing a custom adapter needs them. Backoff (T78) used to be purely
// internal, but T108's AdRetryPolicy takes one as a constructor param, so a
// host configuring a per-slot policy needs to name the type too.
export 'src/adapters/fake_adapter.dart';
export 'src/state/ad_retry_policy.dart';
export 'src/state/ad_sdk_state_snapshot.dart';
export 'src/state/ad_slot.dart';
export 'src/state/backoff.dart';

// Testing / QA
export 'src/testing/scenario_runner.dart';

// Utilities
export 'src/utils/safe_logger.dart' show SafeLogger, AdLogSink;

// VIP
export 'src/vip/signed_vip_key.dart'
    show
        SignedVipKey,
        SignedVipRedeemResult,
        VipKeyException,
        VipRedeemStatus,
        VipRevocationList,
        verifySignedCrl,
        verifySignedVipKey;
export 'src/vip/vip_dialog_strings.dart';
export 'src/vip/vip_entry.dart';
export 'src/vip/vip_manager.dart';
export 'src/vip/vip_redeem_screen.dart' show VipRedeemScreen, VipRedeemStrings;
export 'src/vip/vip_revocation_provider.dart';

// Widgets
export 'src/widget/ad_loading_dialog.dart';
export 'src/widget/ad_readiness_splash_controller.dart';
export 'src/widget/adaptive_ad_surface.dart';
// T240 — HouseAdSlot/HouseAdSlotState are shared internal implementation
// (BannerAdWidget's own house-ad rendering, reused verbatim by
// MrecAdWidget); they must stay public Dart syntax for cross-file reuse
// within lib/src/widget/ but are not part of this package's API promise.
export 'src/widget/banner_ad_widget.dart' hide HouseAdSlot, HouseAdSlotState;
export 'src/widget/debug_ad_overlay.dart';
export 'src/widget/in_feed_ad_list_view.dart'
    show InFeedAdListView, InFeedIndexCalculator;
export 'src/widget/inline_ad_controller.dart'
    show InlineAdController, InlineAdControllerStatus;
export 'src/widget/mrec_ad_widget.dart';
export 'src/widget/native_ad_widget.dart';
export 'src/widget/revenue_panel.dart';
export 'src/widget/top_toast.dart';
