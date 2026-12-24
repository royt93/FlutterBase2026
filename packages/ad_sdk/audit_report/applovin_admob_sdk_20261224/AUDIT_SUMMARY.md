# AUDIT_SUMMARY — applovin_admob_sdk 3.7.23 → 3.7.24 (2026-12-24)

Phạm vi: Android + AdMob (iOS và AppLovin chỉ ghi nhận). Code audit tại `6b2a4e3`, kèm fix T296/T297/T299 + test MED-01; đã phát hành 3.7.24 (xem mục cập nhật cuối phần Top issue).

## Điểm sẵn sàng: 92/100
Trừ điểm: AppLovin chưa xác minh trên máy thật (không có key thật), iOS ngoài phạm vi, `ad_manager.dart` sát trần gate size.

## Test
- `flutter test --coverage`: lần đầu 3154 pass / 0 fail / 0 skip; sau T296/T297/T299/MED-01: **3168 pass / 0 fail**, `flutter analyze` sạch, release gate `all` pass.
- Coverage dòng: 91.5% (11786/12883), `evidence/lcov.info`.
- Smoke thiết bị (AdMob test ads, gói cách ly, không thấy real ad):
  - S24U: `interstitial_ad_test`, `rewarded_interstitial_ad_test` pass; hosted 3.7.23 khởi động + load 4 loại; kill giữa ad vẫn giữ counter (T300).
  - OPPO CPH1989: hosted 3.7.23 `interstitial_ad_test` (2 shown/2 dismiss) và `rewarded_interstitial_ad_test` (1 shown, reward earned) pass, FATAL 0; T297/T299 trên máy pass.

## Keystore / cấu hình nhạy cảm / test device
- Git không theo dõi `.jks/.keystore/.pepk/google-services/.env`; `keystore.local.properties`, `key.properties`, `.vip-private-key` nằm trong `.gitignore`.
- Gradle example đọc keystore qua `keystore.local.properties` → `myKeyStore/com.roy.admobwrapper/`, thiếu thì dùng debug signing.
- Cấu hình nhạy cảm gom ở `myKeyStore/com.roy.admobwrapper/` (repo PRIVATE).
- 17 test device hash AdMob luôn có trong request ở debug và release; từ nay được ghim bởi `test/qa_test_device_hashes_pinned_test.dart` (mutation chứng minh).
- Cảnh báo: AppLovin chỉ đăng ký GAID máy hiện tại khi `kDebugMode` (LOW-02, owner chọn giữ nguyên, README đã ghi).

## Top issue (không có CRITICAL/HIGH)
1. MED-01 test device hash không được khoá bởi test: ĐÃ XỬ LÝ.
2. M-02/T295 VIP replay khi mọi row và provenance hết hạn: chỉ tài liệu hoá (VIP offline là promotion).
3. A7 adapter AppLovin CHƯA XÁC MINH trên máy thật.
4. LOW-04 `ad_manager.dart` sát trần size gate (rút gọn comment khi cần).
5. LOW-01 `print` trực tiếp bỏ qua `AdLogLevel.none`: 3.7.24 chỉ bọc `kDebugMode` (release hết rò); `f675338` trên `main` (chưa publish) chuyển sang `SafeLogger`, nhánh lifecycle tôn trọng `none`; dòng khởi động trong constructor vẫn in ở debug khi host chỉ đặt `AdConfig.logLevel` (configure chạy ở `initialize()`, sau constructor), chỉ im khi host gọi `SafeLogger.configure(none)` trước lần truy cập `AdManager()` đầu tiên (review độc lập, đã đối chiếu dòng 3984).

## Cập nhật sau phát hành 3.7.24 (tag `v3.7.24`, pub.dev SHA `20447c41…92c3`)
- Test: **3173 pass / 0 fail** ở lần chạy cuối (3169 + 2 test LOW-01 + 2 test journal archive); release gate `all` pass; analyze sạch, size gate pass. Một lần chạy đầy đủ trước đó fail 1 test timing `connectivity_resilience_test` (jitter, Expected 1 Actual 0); chạy riêng 3 lần và chạy lại toàn bộ đều pass; không tái hiện được trong 28 lần chạy (kể cả dưới tải CPU). Biên timer thật 1000ms vs assert ở 1000ms là giả thuyết từ đọc code; sau khi nới biên test (assert ở 1100ms/1700ms), file chạy 25/25 pass (trước khi nới biên thử một bản sửa nhỏ hơn: 7/20 đỏ, tức biên timer là có thật).
- Smoke hosted 3.7.24 trên OPPO CPH1989 (gói cách ly, đã gỡ): `interstitial_ad_test` 2 shown/2 dismiss, `rewarded_interstitial_ad_test` 1 shown/1 dismiss + reward earned, FATAL 0, Google test ad. Chỉ AdMob; AppLovin/iOS chưa kiểm.
- `.pubignore` loại `audit_report/` khỏi gói pub.dev (dry-run trước đó suýt đóng gói evidence).
- Review độc lập (đọc code, không chạy test) diff 3.7.23→HEAD: không CRITICAL/HIGH. Đã sửa trên `main` sau review (chưa publish): (a) và (b) — xóa anchor trước journal, kiểm kết quả `remove`, không nhân bản blob đã archive, giữ archive hỏng làm một entry; 2 test đỏ→xanh. Còn mở: (c) và (d). Gốc review: (a) `archiveCorruptConsentProvenanceJournal` không kiểm kết quả `remove` live key/anchor, lỗi sau khi archive đã ghi có thể nhân bản blob mỗi lần khởi động; (b) archive JSON hỏng bị ghi đè âm thầm; (c) `eraseComplianceSigningKey` chưa chặn race ký mới giữa await và delete; (d) lượt show ném lỗi sau native shown được đếm nhưng không kích throttle (chưa chắc là lỗi). Không review: test pin hash QA, đường AdMob rewarded-interstitial, AppLovin/iOS.
- Điểm 92/100 giữ nguyên; review trên chưa được tái hiện bằng test nên chưa đổi điểm.

## Task (`doc/task/`)
Vòng này tạo T294–T300 (7 file): T294 no-change, T295 doc, T296 sửa, T297 sửa, T298 no-change, T299 sửa, T300 xác minh. Tất cả đã ở `done/`. Dọn thêm T287/T288/T289 sang `done/`. `todo/` còn T290, T293, T87 (backlog cũ).

## Liên kết
- Ma trận + cây tính năng: `FEATURE_TREE.md` (28 hàng: ỔN ĐỊNH 25, MỘT PHẦN 1, CHƯA XÁC MINH 2, LỖI 0)
- Issue: `ISSUES_AND_FIX_PLAN.md`
- Evidence: `evidence/` (bản đầy đủ trên myKeyStore `audits/applovin_admob_sdk/20261224/`)
