# T309 — Android 17 / Play 2027: phần còn CHƯA XÁC MINH và gia cố tùy chọn

- **Loại:** Task mới (xác minh + gia cố nhỏ, không đổi hành vi mặc định)
- **Priority:** P2 · **Severity:** MEDIUM (mốc Google Play 15/02/2027, 04/2027, 08/2027 thuộc app host; SDK chỉ cần không cản)
- **Status:** deferred theo owner (2026-12-28: "defer T309 đừng nhắc lại") — không đề xuất lại, không hỏi lại trừ khi owner tự mở; chờ máy/emulator Android 17, máy gập và quyết định mục 4
- **Nguồn:** `doc/audit/aos17.MD`; `audit_report/aos17_20261227/PHASE0_1_REPORT.md`

## Điều kiện chặn (cập nhật 2026-12-28)
- Mục 1: cần cách bỏ guard test-ID mà không đụng repo (đã làm bằng bản sao SDK ngoài repo cho banner, xem `PHASE0_1_REPORT.md` Phase 2c) hoặc ID quảng cáo thật do owner cấp; còn thiếu bằng chứng cho interstitial, rewarded, app-open, native, MREC trên bản minify.
- Mục 2: cần máy hoặc emulator Android 17 (hiện máy đều Android 11 hoặc 14) cho `adb shell am memory-limiter manual 200`.
- Mục 3: cần máy gập thật. Hiện chỉ có widget test với cửa sổ giả (`foldable_resize_ad_surfaces_test.dart`) và test `AdaptiveAdSurface` trong `Row` (đã sửa ở 3.8.4).
- Mục 4: owner chưa duyệt; mục 5: chờ toolchain Flutter hỗ trợ AGP 9.x.

## Việc cần làm
- [ ] 1. Chạy minify trên bản release cho interstitial, rewarded, app-open, native, MREC (hiện chỉ banner AdMob đã có bằng chứng). Cần cách vượt guard test-ID mà không đụng repo, hoặc ID thật do owner cấp.
- [ ] 2. Máy/emulator Android 17: `adb shell am memory-limiter manual 200`, xác nhận host ghi nhận `ApplicationExitInfo`; đo heap thật của SDK. Hiện README chỉ ghi "chưa đo".
- [ ] 3. Gập/mở trên máy gập thật: banner + `AdaptiveAdSurface`, bàn phím sau xoay.
- [ ] 4. (Cần owner duyệt) `didHaveMemoryPressure` nhả ad fullscreen preload đang rảnh; `cacheWidth/cacheHeight` cho `Image.asset` của house ad (`banner_ad_widget.dart:1335`).
- [ ] 5. targetSdk 37: chờ Flutter hỗ trợ AGP 9.x / Gradle 9.x; `applovin_max` ghim compileSdk 31 (cần override ở app host).
- [ ] Mỗi thay đổi hành vi: test cho mọi nhánh, revert để thấy đỏ.

## Prompt Loop Feature
```markdown
Triển khai task T309 từng mục, mục 4 chỉ khi owner duyệt. Thiết bị Android mặc định Samsung A50s Android 11; mục 2-3 cần máy Android 17 hoặc máy gập, thiếu thì hỏi, không tự đổi. Gói throwaway cách ly, không dùng ID quảng cáo thật trừ khi owner cấp. End Loop Criteria (đủ cả bốn mới dừng): a. Audit lại code changes và tự chấm trên thang 10 điểm. b. Đủ Unit Test + Widget Test + Integration Test cho mọi nhánh đã đổi. c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad (KEYCODE_BACK khi focus là fixture, không tap creative). d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`. Thấy Real Ad: DỪNG và hỏi owner.
```
