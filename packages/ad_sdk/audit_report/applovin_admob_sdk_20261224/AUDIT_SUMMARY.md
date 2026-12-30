# AUDIT_SUMMARY — applovin_admob_sdk 3.7.23 → 3.7.25

Audit gốc: 2026-12-24. Cập nhật release và smoke hosted: 2026-12-26.
Phạm vi: Android + AdMob (iOS và AppLovin chỉ ghi nhận). Code audit gốc tại `6b2a4e3`; các fix T296/T297/T299 và MED-01 đã phát hành trong 3.7.24. LOW-01 và hardening journal archive đã phát hành trong 3.7.25 (`0941cc9`).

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
5. LOW-01: 3.7.24 bọc hai `print` bằng `kDebugMode`; 3.7.25 đã phát hành thay đổi `f675338` sang `SafeLogger`. Nhánh lifecycle tôn trọng mức log; dòng khởi động vẫn chỉ chạy ở debug và chạy trước `initialize()` áp dụng `AdConfig.logLevel`, nên chỉ im nếu gọi `SafeLogger.configure(level: AdLogLevel.none)` trước lần truy cập `AdManager()` đầu tiên. Test `none` tự configure sớm, không chứng minh rằng chỉ đặt `AdConfig.logLevel` sẽ tắt dòng khởi động.

## Cập nhật sau phát hành 3.7.24 (tag `v3.7.24`, pub.dev SHA `20447c41…92c3`)
- Test: **3173 pass / 0 fail** ở lần chạy cuối (3169 + 2 test LOW-01 + 2 test journal archive); release gate `all` pass; analyze sạch, size gate pass. Một lần chạy đầy đủ trước đó fail 1 test timing `connectivity_resilience_test` (jitter, Expected 1 Actual 0); chạy riêng 3 lần và chạy lại toàn bộ đều pass; không tái hiện được trong 28 lần chạy (kể cả dưới tải CPU). Biên timer thật 1000ms vs assert ở 1000ms là giả thuyết từ đọc code; sau khi nới biên test (assert ở 1100ms/1700ms), file chạy 25/25 pass (bản sửa nhỏ hơn từng fail 7/20 lần ở assert stagger; đây là bằng chứng test nhạy biên thời gian, không xác nhận nguyên nhân lần fail gốc).
- Smoke hosted 3.7.24 trên OPPO CPH1989 (gói cách ly, đã gỡ): `interstitial_ad_test` 2 shown/2 dismiss, `rewarded_interstitial_ad_test` 1 shown/1 dismiss + reward earned, FATAL 0, Google test ad. Chỉ AdMob; AppLovin/iOS chưa kiểm.
- `.pubignore` loại `audit_report/` khỏi gói pub.dev (dry-run trước đó suýt đóng gói evidence).
- Review độc lập chỉ-đọc phần code được khảo sát, không chạy test: không thấy CRITICAL/HIGH trong phạm vi đó. Hai finding đã sửa và phát hành trong 3.7.25 (`b47a3fd`): (a) không kiểm kết quả xóa live key/anchor, có thể nhân bản blob khi khởi động lại; (b) archive JSON hỏng bị ghi đè. Fix xóa anchor trước journal, kiểm kết quả `remove`, tránh lặp blob mới nhất và giữ raw archive hỏng làm một entry; 2 test sau đó đã đỏ trên code cũ và xanh trên code mới.
- Sau review (2026-12-26, chưa phát hành): (d) tái hiện bằng test (`fullscreen_throw_after_shown_throttle_test.dart` đỏ trước sửa): lượt đã native shown rồi kết thúc bằng lỗi được đếm nhưng không kích throttle; đã sửa trên `main`. (c) ban đầu ghi nhầm là không tái hiện (test chưa kiểm public key); review toàn bộ diff phát hiện lần ký chen vào erase vẫn dùng khóa cũ; test đã siết, đỏ trên code cũ, đã sửa trên `main` (`_pendingErase`). Cả hai chờ bản phát hành tiếp theo.
- Review không bao phủ toàn bộ diff/test: chưa review test pin hash QA, đường AdMob rewarded-interstitial, mọi nhánh hard-cap và phần diff bị rút gọn; không có AppLovin/iOS runtime. Điểm 92/100 giữ nguyên là điểm lịch sử của báo cáo, không phải chứng nhận độc lập toàn bộ bản 3.7.25.

## Release 3.7.25 và smoke Pixel (2026-12-26)
- Tag `v3.7.25` tại `0941cc9`, đã push. API pub.dev ghi thời điểm publish `2026-12-26T04:46:16.984356Z`.
- Archive SHA-256: `f57cdc1743243606623ecac1d91edbddc24e2df5bf2a5b22019b0a46b7da2e8a`; lockfile fixture hosted ghi đúng SHA, `source: hosted`, `version: 3.7.25`.
- Trước release: smoke code local trên Pixel 7 Pro pass interstitial (2 shown/2 dismiss), rewarded-interstitial (1 shown/1 dismiss, Coins=10) và T297/T299; mỗi test FATAL 0. Lần thử trước đó dừng vì app khác chiếm foreground, không tính là pass.
- Sau release: cả ba test trên gói hosted pass. Interstitial 2 shown/2 dismiss/2 Back; rewarded-interstitial 1 shown/1 dismiss/1 Back, `shown=true earned=true`, Coins=10; mỗi test FATAL 0. Ảnh có nhãn “Quảng cáo thử nghiệm”, không tap creative.
- T297/T299 hosted: journal hỏng được archive (1 entry), key ký tồn tại trước erase và mất sau `clearSdkData`; archive còn sau default clear, mất sau purge. Không mô phỏng lỗi `remove` hay race ký/xóa trên máy thật; hai test unit mới không bao phủ mọi bước lỗi của quá trình xóa.
- Package thử hosted đã gỡ; host không bị chạm, hai package audit cũ giữ nguyên. Pixel được owner cho phép riêng các lượt này; mặc định mọi phiên vẫn dùng OPPO.
- Evidence private: `evidence/pixel_local_3725/` và `evidence/pixel_hosted_3725/` (test log, results, screenshot và lockfile hosted; không upload logcat).
- Gate trước publish: analyzer sạch, release gate `all` pass; dry-run archive 1MB, 3 warning dependency đã biết. Full unit/widget suite gần nhất: 3173 pass; coverage 91.5% ở trên là phép đo cũ, không phải coverage của 3.7.25. Chưa kiểm AppLovin/iOS.

## Task (`doc/task/`)
Vòng này tạo T294–T300 (7 file): T294 no-change, T295 doc, T296 sửa, T297 sửa, T298 no-change, T299 sửa, T300 xác minh. Tất cả đã ở `done/`. Dọn thêm T287/T288/T289; T293 đã đóng theo trạng thái thực tế (`82014f5`). `todo/` còn T290 (chờ bằng chứng) và T87 (ngoài phạm vi).

## Liên kết
- Ma trận + cây tính năng: `FEATURE_TREE.md` (28 hàng: ỔN ĐỊNH 25, MỘT PHẦN 1, CHƯA XÁC MINH 2, LỖI 0)
- Issue: `ISSUES_AND_FIX_PLAN.md`
- Evidence: `evidence/` (bản đầy đủ trên myKeyStore `audits/applovin_admob_sdk/20261224/`)

## Trạng thái hiện tại (2026-12-27)
- 3.8.0 đã phát hành (tag `v3.8.0`, SHA `e4db87600a66cfcda3e20df3fb2def81424981d5003188f672457fa6e51c755b`). LOW-01 và D-01/R-01 mô tả trong các mục cũ nay đã được phát hành ở 3.7.25/3.7.26/3.8.0; các dòng trước chỉ giữ bối cảnh lịch sử.
- `flutter test` 3244 pass, analyzer sạch, gate `all` pass trước publish. Hosted A50s đủ 5 suite AdMob test ad, bằng chứng private ở myKeyStore `c5be132`; giới hạn: debug build, một máy Android 11.
- T290 và T307 đã đóng. `todo/` hiện có T308, T309 và T87; AppLovin/iOS, Android 17/máy gập vẫn **CHƯA XÁC MINH**.

## Review độc lập toàn bộ diff (2026-12-26)
Điểm 8,0/10, không CRITICAL/HIGH; chi tiết và các LOW còn mở ở cuối `ISSUES_AND_FIX_PLAN.md`. Điểm 92/100 ở trên là điểm lịch sử, không thay thế điểm này.

## Cập nhật 3.8.3 (2026-12-27)
3.8.1 đến 3.8.3 đã phát hành (timer VIP, badge, Row cho banner/MREC/native). Review độc lập `v3.7.28..v3.8.3`: 8,5/10, không tìm thấy regression đúng đắn mới (xem `FINAL_REPORT.md` mục 1b). Hosted 3.8.3 trên TECNO đạt 5 suite AdMob test ad; AppLovin/iOS, Android 17, máy gập vẫn CHƯA XÁC MINH.

Trên `main` (chưa phát hành): 3.8.4 chuẩn bị, sửa `AdaptiveAdSurface` trong `Row`; pub.dev vẫn 3.8.3.

Sửa chú thích 3.8.4: test cũ của lo ngại `MediaQuery` không chứng minh thiếu `MediaQuery`; kiểm bằng `RawView` thật thì ba widget inline cần `MediaQuery.fromView` nếu host tự dựng view.

3.8.4 đã phát hành (2026-12-28, SHA `ae50b86d…e62a`); hosted OPPO đạt AdaptiveAdSurface trong Row, banner, MREC, native.

3.8.5 đã phát hành (tag `v3.8.5` tại `fa1bb7d2`, SHA `9febe643…6a6a`, 2026-12-30): sửa 4 finding của review `v3.8.4..04304595` (MediaQuery trong `RawView` cho cả hai provider và resize; `minWidth`; màn VIP với quyền cấp trước giờ máy và khi mở trước lúc SDK init). Full suite 3269 pass; smoke hosted OPPO Android 11 đạt 8 test (banner, MREC, native, adaptive, redeem VIP, interstitial, rewarded, rewarded interstitial). Commit sửa sau review chưa được review lại; `RawView`, resize và hai ca VIP chỉ có widget test.
