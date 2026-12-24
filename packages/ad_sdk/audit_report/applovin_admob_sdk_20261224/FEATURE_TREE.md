# FEATURE_TREE — applovin_admob_sdk 3.7.23 (code tại `6b2a4e3`+), audit 2026-12-24

Phạm vi: Android + AdMob. iOS và AppLovin chỉ ghi nhận, không xác minh trên máy. Nguồn: đọc code + test/lcov (`evidence/lcov.info`, 91.5% dòng, chụp trước T296/T297/T299). Không in hash hay key.
Quy ước dòng: `file:a-b`. Số dòng lấy từ code hiện tại, có thể lệch vài dòng sau mỗi commit.

## 1. Cây tính năng + ma trận (Giai đoạn 2 + 4)

Cột: TT = trạng thái (ỔN ĐỊNH | MỘT PHẦN | LỖI | CHƯA XÁC MINH), RR = mức rủi ro, ÔĐ = đánh giá ổn định (Có/Không).

### A. Tính năng chính

| # | Tính năng (file:dòng) | TT | RR | ÔĐ + lý do | Cần làm thêm | Bằng chứng |
|---|---|---|---|---|---|---|
| A1 | `AdManager` init/destroy/gating VIP-consent-cap-offline (`lib/src/core/ad_manager.dart:3820-4400` initialize, `:7413` destroy, `:1654-1760` clearSdkData) | ỔN ĐỊNH | LOW | Có. Cov 92.4%; 3165 test xanh; erase/destroy có test lifecycle | File 10359 dòng, 511.8KB sát trần gate 512000B (xem LOW-04) | `test/ad_manager_core_test.dart`, `test/t200_clear_sdk_data_test.dart`, `test/ad_manager_consent_provenance_test.dart` |
| A2 | Load/show 4 loại fullscreen: appOpen `:8056-8357`, interstitial `:8536-8752`, rewarded `:8799-9290`, rewardedInterstitial `:9290-9560` | ỔN ĐỊNH | LOW | Có. Watchdog 30s phát 1 event; T294 xác nhận rewarded có reward luôn `shown:true` | Không | `test/load_watchdog_event_test.dart`, `test/interstitial_rewarded_watchdog_test.dart`, `test/fullscreen_impression_count_test.dart` |
| A3 | Đếm per-show (`_beginFullscreenAccounting` `ad_manager.dart:3032-3060`; hook `onFullscreenShown` ở 2 adapter) | ỔN ĐỊNH | LOW | Có. Kill giữa ad trên S24U vẫn giữ counter (T300); throttle tính lúc dismiss | Chưa thử AppLovin trên máy | `test/fullscreen_impression_count_test.dart` (19 test), `test/applovin_adapter_test.dart`; log T300 trong `doc/task/done/T300-*.md` |
| A4 | Lifecycle + App Open resume + refill (`didChangeAppLifecycleState` `:9647`, `showAppOpenAdOnResume` `:8357`, `_retryRefillAds` `:10192`) | ỔN ĐỊNH | LOW | Có. Chặn khi dialog/VIP/splash; guard resume đã smoke TECNO | Không | `test/audit_appopen_join_inflight_load_test.dart`, `example/integration_test/appopen_real_resume_guards_test.dart` (có file) |
| A5 | `AdSlot` state machine (`lib/src/state/ad_slot.dart:50-483`) | ỔN ĐỊNH | LOW | Có | Không | `test/ad_slot_test.dart` |
| A6 | Adapter AdMob (`lib/src/adapters/admob_adapter.dart:501` init, `:981` appOpen, `:1337` interstitial, `:1600` rewarded, `:1900` RI) | ỔN ĐỊNH | LOW | Có. Cov 87.7%; late callback/double failure đã vá; chạy thật trên S24U/OPPO/TECNO | Không | `test/admob_behavioral_test.dart`, `test/admob_late_callback_test.dart` |
| A7 | Adapter AppLovin MAX (`lib/src/adapters/applovin_adapter.dart:778` init, `:1424`, `:1796`, `:2118`, `:2196`) | CHƯA XÁC MINH | MEDIUM | Không thể kết luận: không có SDK key thật trong repo, CI chỉ chạy AdMob, chưa smoke máy thật. Cov 83.0% bằng bridge giả | Smoke với key thật khi AppLovin vào phạm vi; xem LOW-02 | `test/applovin_adapter_test.dart`, `test/applovin_watchdog_test.dart`, `test/applovin_bridge_test.dart` |
| A8 | Bridge sang native (`adapters/gma_bridge.dart:60-140`, `adapters/applovin_bridge.dart:1-114`, `inline_ad_instance_registry.dart`) | ỔN ĐỊNH | LOW | Có | Không | `test/applovin_bridge_test.dart`; qua `admob_behavioral_test.dart` |
| A9 | Consent: UMP (`core/ump_consent.dart:1-577`), `ConsentManager` (`consent/consent_manager.dart:26-642`), áp consent cho provider (`core/ad_consent.dart:78-268`), IAB (`core/iab_storage.dart`) | ỔN ĐỊNH | LOW | Có trên Android. Cov 85.5% (UMP), 97.7% (manager). Form UMP không chạy được trên iOS Simulator | iOS chưa xác minh | `test/ump_consent_test.dart`, `test/consent_manager_persist_race_test.dart`, `test/ad_consent_test.dart`, `test/iab_storage_canary_test.dart` |
| A10 | ATT iOS (`core/att_consent.dart:1-318`) | CHƯA XÁC MINH | LOW | Ngoài phạm vi (iOS) | Khi iOS vào phạm vi | `test/att_consent_test.dart` (chỉ unit) |
| A11 | Safety layer: cap session/giờ/ngày, throttle, CTR, cooldown (`core/ad_safety_config.dart:316-1542`; `canShowFullscreenAd :599`, `recordFullscreenCounted :1018`, `eraseSafetyStateForFullErasure :1532`) | ỔN ĐỊNH | LOW | Có. Cov 96.3%; CTR bền qua restart (3.7.21) | Không | `test/ad_safety_config_test.dart`, `test/ad_safety_ctr_fullscreen_only_test.dart`, `test/safety_state_persistence_test.dart` |
| A12 | Lưu trữ cục bộ (`utils/ad_preferences.dart:1-1207`, `core/safety_state_store.dart`) | ỔN ĐỊNH | LOW | Có. Cov 95.5%; erase theo `ad_sdk_` prefix, giữ entitlement/journal có chủ ý | Không | `test/ad_preferences_test.dart`, `test/t200_clear_sdk_data_test.dart` |
| A13 | VIP: stack, ký Ed25519 offline, CRL, replay ledger (`vip/vip_manager.dart:483 load, :969 addVip, :1275 redeemSignedKey, :1520 refreshRevocationList, :1844 eraseAllEntitlementData`; `vip/signed_vip_key.dart`; `vip/_redeemed_key_ledger.dart`; `vip/_vip_entries_store.dart`; `vip/_first_install_guard.dart`) | ỔN ĐỊNH | LOW | Có. Cov 93.1%. Biên replay khi mọi row+provenance hết hạn đã ghi tài liệu (T295); Android anti-bypass yếu hơn iOS (owner chấp nhận) | Không | `test/signed_vip_key_test.dart`, `test/signed_vip_key_v2_test.dart`, `test/vip_entries_store_test.dart`, `test/redeemed_key_ledger_test.dart`, `test/vip_crl_dispose_rollback_test.dart` |
| A14 | Compliance/export: report, ký, journal consent, event log, bypass trail, incident, flight recorder (`compliance/compliance_report.dart`, `compliance_signing.dart:63-275`, `consent_provenance_journal.dart:129-415`, `ad_event_log.dart`, `bypass_audit_trail.dart`, `incident_recorder.dart`, `ad_flight_recorder.dart:1-688`) | ỔN ĐỊNH | LOW | Có. Journal hỏng nay được archive (T299, chạy trên OPPO); khoá ký bị xoá khi erase (T297) | Không | `test/compliance_signing_test.dart`, `test/consent_provenance_journal_test.dart`, `test/compliance_report_test.dart`, `test/dispute_kit_test.dart`, `test/ad_flight_recorder_test.dart`, `test/incident_recorder_test.dart` |
| A15 | Monetization observers (opt-in): arbitrator `:79`, waterfall tuner `:66`, journey prefetcher `:36-391`, cohort optimizer `:61`, failover advisor `:44`, fill-rate monitors, revenue ledger/anomaly, digital twin, self-healing (`lib/src/monetization/*.dart`) | ỔN ĐỊNH | LOW | Có ở mức unit (cov 77.6% `ad_diagnostics` thấp nhất, còn lại >90%); chưa có bằng chứng giá trị thật trên máy | Không bắt buộc | `test/monetization_arbitrator_test.dart`, `test/waterfall_tuner_test.dart`, `test/journey_prefetcher_test.dart`, `test/revenue_integrity_ledger_test.dart`, `test/provider_failover_advisor_test.dart`, `test/cohort_optimizer_test.dart` |
| A16 | Widget inline: `BannerAdWidget` `widget/banner_ad_widget.dart:66-1491`, `MrecAdWidget :33`, `NativeAdWidget :100`, `InFeedAdListView :71` | ỔN ĐỊNH | LOW | Có. Giới hạn đã tài liệu: `IndexedStack` trần không theo dõi được tab ẩn | Không | `test/banner_ad_widget_test.dart`, `test/mrec_ad_widget_test.dart`, `test/native_ad_widget_test.dart`, `test/in_feed_ad_list_view_test.dart` |
| A17 | `AdScreen`/`AdScreenRouteLogger`/`AdRouteObserver` (`core/ad_screen.dart:28-479`, `core/ad_route_observer.dart:116-212`) | ỔN ĐỊNH | LOW | Có | Không | `test/ad_screen_test.dart`, `test/ad_route_observer_test.dart` |
| A18 | Bảo vệ test device AdMob (`config/ad_config.dart:230` list 17 hash, `:305-309 effectiveTestDeviceIds`, gửi ở `admob_adapter.dart:521-522`, `core/ad_consent.dart:206-216`) | ỔN ĐỊNH | LOW | Code đúng: gộp vô điều kiện, không gate debug/release, mọi đường `updateRequestConfiguration` đều gửi lại. MED-01 đã xử lý: `test/qa_test_device_hashes_pinned_test.dart` ghim số lượng + SHA-256 danh sách và chặn gate bằng kDebugMode/kReleaseMode (mutation: xoá 1 hash và gate kDebugMode đều làm test đỏ) | Khi owner thêm/bớt máy QA phải cập nhật pin | `test/qa_test_device_hashes_pinned_test.dart`, `test/admob_behavioral_test.dart:1067-1100`, `test/r73_set_do_not_sell_keeps_admob_request_config_test.dart:121,151`, `test/ad_consent_test.dart:339`, `test/consent_manager_test.dart:443` |
| A19 | Bảo vệ test device AppLovin (`applovin_adapter.dart:890-897`) | MỘT PHẦN | LOW | Chỉ đăng ký GAID của máy hiện tại và chỉ khi `kDebugMode`; build release trên máy QA KHÔNG được bảo vệ (README:2584 ghi rõ). Hash AdMob không dùng được cho MAX | Cần quyết định (LOW-02) | `test/applovin_adapter_test.dart:510-526` |

### B. Tính năng phụ

| # | Tính năng (file:dòng) | TT | RR | ÔĐ + lý do | Cần làm thêm | Bằng chứng |
|---|---|---|---|---|---|---|
| B1 | Wake lock theo phiên (`ad_manager.dart:2039-2075`, `config/ad_config.dart:665`) | ỔN ĐỊNH | LOW | Có; đã verify bằng `dumpsys window` ở bản trước | Không | `test/wake_lock_test.dart` |
| B2 | Crash guard (`core/ad_crash_guard.dart:1-158`) | ỔN ĐỊNH | LOW | Có | Không | `test/ad_crash_guard_test.dart`, `test/ad_crash_guard_owner_test.dart` |
| B3 | Bootstrap/Splash/Loading dialog (`core/ad_bootstrap.dart:1-163`, `widget/ad_readiness_splash_controller.dart`, `widget/ad_loading_dialog.dart`) | ỔN ĐỊNH | LOW | Có. `ad_bootstrap` cov 70.8% là file thấp nhất trong luồng chính | Thêm test nhánh lỗi nếu muốn | `test/ad_bootstrap_test.dart`, `test/ad_readiness_splash_controller_test.dart`, `test/ad_loading_dialog_test.dart` |
| B4 | VIP UI (`vip/vip_redeem_screen.dart:1-1528`, `vip/vip_dialog.dart`) | ỔN ĐỊNH | LOW | Có. Cov 88.5% | Không | `test/vip_redeem_screen_test.dart` |
| B5 | Debug overlay, doctor, toast, revenue panel (`widget/debug_ad_overlay.dart`, `top_toast.dart`, `revenue_panel.dart`) | ỔN ĐỊNH | LOW | Có; chỉ debug | Không | `test/debug_ad_overlay_test.dart`, `test/top_toast_test.dart` |
| B6 | Config + safety từ xa (`config/ad_config.dart`, `config/remote_ad_safety_provider.dart:44`, `config/placement_registry.dart:83`, `config/compatibility_matrix.dart`) | ỔN ĐỊNH | LOW | Có. `placement_registry.dart` chỉ 3 dòng đo được, cov 33% (nhỏ, vô hại) | Không | `test/remote_ad_safety_provider_test.dart`, `test/placement_registry_test.dart`, `test/compatibility_matrix_test.dart` |
| B7 | Helper test/seam (`adapters/fake_adapter.dart`, `testing/scenario_runner.dart:73`, seam `debug*` có guard release) | ỔN ĐỊNH | LOW | Có. Seam bị chặn ở release; `scenario_runner` cov 56.6% (công cụ test, không chạy ở production) | Không | `test/scenario_runner_test.dart`, `test/ad_manager_debug_seam_release_guard_test.dart`, `test/adapter_debug_seam_release_guard_test.dart`, `test/vip_manager_debug_seam_release_guard_test.dart` |
| B8 | Public API golden + release gate (`tool/api_surface.dart`, `tool/release_readiness_gate.sh`) | ỔN ĐỊNH | LOW | Có; gate `all` pass | Không | `test/api_golden_test.dart`, `test/release_readiness_gate_test.dart` |
| B9 | App ví dụ + integration (`example/lib/main.dart`, 158 file `example/integration_test/*_test.dart`, `t257_profile_frame_benchmark.dart`) | ỔN ĐỊNH | LOW | Có; không phải template production | Không | `example/integration_test/README.md`; kết quả máy thật trong `doc/task/done/T300-*.md` |

Đã chạy lại 10 file rủi ro nhất (`admob_behavioral`, `r73_set_do_not_sell_keeps_admob_request_config`, `ad_consent`, `api_golden`, `vip_manager_debug_seam_release_guard`, `signed_vip_key`, `ad_safety_ctr_fullscreen_only`, `fullscreen_impression_count`, `applovin_adapter`, `consent_provenance_journal`): 401 test, 0 fail.

## 2. Tổng kết ma trận

28 hàng (A1-A19, B1-B9).

| TT | Số hàng |
|---|---|
| ỔN ĐỊNH | 24 (A1-A6, A8, A9, A11-A17, B1-B9) |
| MỘT PHẦN | 2 (A18, A19) |
| CHƯA XÁC MINH | 2 (A7, A10) |
| LỖI | 0 |

| RR | Số hàng |
|---|---|
| CRITICAL / HIGH | 0 |
| MEDIUM | 2 (A7, A18) |
| LOW | 26 |

## 3. Code chết, TODO, mock, dependency, Google Play

- TODO/FIXME/HACK/XXX trong `lib/` và `example/lib/`: 0.
- Code chết: không có file `lib/src/**` nào không được tham chiếu. 2 field `_config` đánh dấu `// ignore: unused_field` (`adapters/admob_adapter.dart:106`, `adapters/applovin_adapter.dart:208`): được gán nhưng không đọc. Vô hại, có thể xoá.
- `AdEventLog.recordSafetyBlock` (`compliance/ad_event_log.dart:98`) không có call site trong `lib/` nhưng là API public có golden, đã đóng no-change (T298).
- `@Deprecated`: `core/ad_consent.dart:113,118`, `core/ad_manager.dart:9603,9618` ("Removed in 3.0" nhưng vẫn còn), `utils/safe_logger.dart:44,51`. Xoá chỉ được ở bản MAJOR theo chính sách API.
- `// ignore: deprecated_member_use`: `widget/mrec_ad_widget.dart:346`, `widget/in_feed_ad_list_view.dart:204`, `widget/banner_ad_widget.dart:635`, `adapters/admob_adapter.dart:2178`.
- `print` không qua `SafeLogger`: `core/ad_manager.dart:134`, `:9893` (xem LOW-01).
- Mock/dữ liệu giả trong `lib/` ngoài `fake_adapter.dart` và `testing/`: không có.
- Dependency (13 khai báo, đối chiếu `import package:` trong `lib/`): tất cả được import ≥1 file, trừ `wakelock_plus_platform_interface: 1.3.0` (0 import). Cố ý: ghim transitive của `wakelock_plus` để không phá sàn Dart (`pubspec.yaml:140-146`, theo CLAUDE.md). Không dư.
- `dart pub publish --dry-run`: 3 warning cũ đã chấp nhận (`shared_preferences_android` thiếu cận trên, `wakelock_plus`, `wakelock_plus_platform_interface` ghim chặt).
- Google Play (app ví dụ, `example/android/app/src/main/AndroidManifest.xml`; package SDK không có thư mục `android/` riêng):
  - Quyền: `INTERNET`, `ACCESS_NETWORK_STATE`, `com.google.android.gms.permission.AD_ID` (dòng 3-6). Không quyền nguy hiểm.
  - `allowBackup="true"` + `fullBackupOnly` + `dataExtractionRules` (dòng 12-15): có chủ ý (chống cài lại để lách trial, owner đã chốt).
  - `<profileable android:shell="true" />` (dòng ~16): tồn tại trong manifest chính của app ví dụ, nghĩa là bản release của example cũng profileable. Không ảnh hưởng SDK; host app không nên chép dòng này.
  - `minSdk = 24`, `targetSdk = flutter.targetSdkVersion` (`example/android/app/build.gradle.kts:54-55`, theo Flutter); có `proguard-rules.pro` (5 dòng).
  - App ID AdMob là ID test công khai của Google (dòng ~47), đúng cho app demo.
  - Data Safety: SDK đọc GAID, lưu consent và trạng thái cap. Host app phải khai báo trong Play Console. CHƯA XÁC MINH (nằm ngoài package).

## 4. Bảo vệ test device (Giai đoạn 1, mục 4)

- `kQaTestDeviceHashes` tại `lib/src/config/ad_config.dart:230`: 17 phần tử. Chú thích phía trên (`:215-229`) ghi rõ "DELIBERATE PRODUCT FEATURE — do NOT gate behind release check".
- Gộp: `effectiveTestDeviceIds => {...testDeviceIds, ...kQaTestDeviceHashes}` (`ad_config.dart:305-309`). Không có `kDebugMode`/`kReleaseMode` trong `ad_config.dart` ở đoạn này (chỉ ở `FirstInstallVipGrace.auto`, `:55`, không liên quan).
- Mọi đường gọi `updateRequestConfiguration` đều truyền danh sách đã gộp: `adapters/admob_adapter.dart:521-522` (init), `core/ad_consent.dart:206-216` (đổi consent, `RequestConfiguration` thay cả cấu hình nên phải gửi lại), `adapters/gma_bridge.dart:130-141` (bridge thật). Đường `setDoNotSell` đã sửa ở round 73 (`ad_manager.dart:6008-6012`). Không có đường nào gửi danh sách rỗng.
- `admob_adapter.dart:533-535` ghi log số lượng "QA fleet (always on)".
- Ghi nhận: AdMob = bật ở cả debug và release. AppLovin = chỉ debug (xem A19, LOW-02).
- Test khoá: `test/admob_behavioral_test.dart:1067-1100`, `test/r73_..._test.dart:121,151`, `test/ad_consent_test.dart:339`, `test/consent_manager_test.dart:443`. Điểm yếu: tất cả lặp `for (final hash in kQaTestDeviceHashes)`, nếu danh sách bị làm rỗng hoặc rút ngắn thì test vẫn xanh. Chỉ `example/integration_test/t220_owner_decisions_device_test.dart:51-52` đòi `length >= 17` và nó không chạy trong `flutter test`. Test chạy ở debug nên cũng không bắt được việc ai đó gate bằng `kDebugMode`.

## 5. Issue mới

### [MED-01] Không có unit test khoá danh sách test device và việc nó luôn bật ở release
- Vị trí: `test/admob_behavioral_test.dart:1069-1075`, `test/r73_set_do_not_sell_keeps_admob_request_config_test.dart:121`, `test/ad_consent_test.dart:339`, `test/consent_manager_test.dart:443`; nguồn `lib/src/config/ad_config.dart:230,305-309`.
- Nguyên nhân gốc: các assert đi qua chính danh sách làm đầu vào (vòng lặp vacuous); không test nào kiểm kích thước, định dạng hay việc thiếu gate release.
- Tác động: một commit lỡ xoá/rút ngắn danh sách, hoặc thêm `kDebugMode ? ... : []`, vẫn qua toàn bộ suite; máy QA sẽ nhận quảng cáo thật ở release và có nguy cơ invalid traffic. Đây là rủi ro audit.MD gọi là "CỰC KỲ QUAN TRỌNG". Hiện code đúng, chưa có lỗi thực.
- Kế hoạch fix (chỉ thêm test, không đổi lib): trong `test/admob_behavioral_test.dart`, thêm test `expect(kQaTestDeviceHashes.length, greaterThanOrEqualTo(17))`, mỗi phần tử khớp `^[0-9A-F]{32}$`, không trùng; và một test đọc nguồn `lib/src/config/ad_config.dart` (đoạn `effectiveTestDeviceIds`), `lib/src/adapters/admob_adapter.dart`, `lib/src/core/ad_consent.dart` kiểm không chứa `kDebugMode`/`kReleaseMode`/`isRelease` quanh `testDeviceIds`, theo mẫu test V-01 trong `test/vip_entries_store_test.dart:59-80`. Đổi tên test `:1069` ("7 known" → "known").
- Kiểm chứng: `flutter test test/admob_behavioral_test.dart`; làm đỏ bằng cách tạm đặt `kQaTestDeviceHashes = []` rồi chạy lại, test mới phải đỏ.

### [LOW-01] `print` bỏ qua cấp log và `SafeLogger`, chạy ở release
- Vị trí: `lib/src/core/ad_manager.dart:134` (khi singleton được tạo), `:9893` (lifecycle log lỗi).
- Nguyên nhân: dùng `print` trực tiếp vì logger chưa cấu hình tại thời điểm đó; không qua `_shouldLog`, không qua `_redact`, bỏ qua `AdLogLevel.none` và `onLog`.
- Tác động: host đặt `AdLogLevel.none` vẫn thấy 1 dòng `roy93~ ... CREATED` kèm timestamp trong logcat ở release. Không chứa PII.
- Fix: bọc bằng `if (kDebugMode)`, hoặc đổi sang `debugPrint`. Chú ý gate size của `ad_manager.dart` (đang sát trần), thay đổi nhỏ nên ổn.
- Kiểm chứng: test hiện chưa ghim dòng này (`grep -rn "singleton CREATED" test` rỗng); thêm test bắt `debugPrint`/zone `print` khi `AdLogLevel.none`.

### [LOW-02] Máy QA chạy bản release AppLovin không được bảo vệ
- Vị trí: `lib/src/adapters/applovin_adapter.dart:890-897` (`kDebugMode && deviceGaid.isNotEmpty`), README:2584.
- Nguyên nhân: MAX test mode cần GAID thô; package chỉ chứa hash AdMob (không dùng được cho MAX), nên chỉ đăng ký GAID của chính máy đang chạy và chỉ ở debug.
- Tác động: khi provider là AppLovin, tester bấm quảng cáo ở bản release có thể sinh click thật. AdMob không bị ảnh hưởng. AppLovin đang nằm ngoài phạm vi vòng này.
- Fix (cần quyết định, xem dưới): (a) giữ nguyên, bắt buộc đăng ký test device trên dashboard MAX (đã ghi trong README); (b) thêm `AppLovinConfig.testDeviceGaids` cho host tự cấp, gộp vào `setTestDeviceAdvertisingIds` ở cả release. Không đổi API trước khi owner chọn.
- Kiểm chứng: `flutter test test/applovin_adapter_test.dart` (mở rộng test `:510-526`).

### [LOW-03] Tên test nói sai số lượng
- Vị trí: `test/admob_behavioral_test.dart:1069` ("the 7 known QA hashes") trong khi danh sách có 17.
- Tác động: gây hiểu nhầm khi đọc; không ảnh hưởng hành vi. Gộp với MED-01.

### [LOW-04] `ad_manager.dart` 10359 dòng / 511.8KB sát trần gate
- Vị trí: `lib/src/core/ad_manager.dart`; gate `tool/release_readiness_gate.sh size` đo trần 512000 byte/file.
- Nguyên nhân: toàn bộ điều phối nằm trong một lớp; mỗi lần thêm hành vi phải xoá comment cũ cho vừa gate (đã xảy ra nhiều lần).
- Tác động: chi phí bảo trì, không phải lỗi chạy. Cảnh báo: bản vá kế tiếp ≥ ~250 byte sẽ làm gate đỏ.
- Fix: tách phần ít đụng (vd. nhóm khởi tạo hoặc erase) sang file riêng bằng `part`/mixin; chỉ làm khi owner đồng ý vì diff lớn và đụng mọi seam test.
- Kiểm chứng: `./tool/release_readiness_gate.sh size`, `flutter test`.

## 6. Cần owner quyết định

1. MED-01: duyệt thêm test khoá hash (chỉ đụng `test/`). Đề xuất: làm.
2. LOW-02: AppLovin giữ nguyên (chỉ tài liệu) hay thêm danh sách GAID do host cấp (đổi API public).
3. LOW-04: có tách `ad_manager.dart` hay tiếp tục trim comment.
