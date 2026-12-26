# T304 — Banner/MREC init lại khi đang ẩn do cuộn đi (K-03)

- **Loại:** Bug nghi vấn (chưa tái hiện)
- **Priority:** P3 · **Severity:** LOW–MEDIUM
- **Status:** done (2026-12-26), unreleased — tái hiện được (3 ca đỏ), đã sửa cho banner và MREC bằng cờ `_awaitingRouteResume` (cách `_lastEffectiveVisible != false` gây hồi quy: 5 test consent-withdraw/adaptive đỏ). Test: `banner_reinit_while_scrolled_away_test.dart`, `mrec_reinit_while_scrolled_away_test.dart`. Còn lại: MREC chưa load không tải lại khi cuộn về (T306). Chưa smoke thiết bị.
- **Nguồn:** review độc lập 2026-12-26 (đọc code, chưa chạy test)

## Bối cảnh & Vấn đề

`lib/src/widget/banner_ad_widget.dart` (~`:554-585`, `:711-725`, `:990-998`) và `mrec_ad_widget.dart` (~`:563-575`): banner AdMob bị `VisibilityDetector` cho cuộn đi sẽ tự hủy (`_allowed=false`, `_admobIsTop=false`). Lần host rebuild kế tiếp hoặc consent đổi, `_initBanner` chạy lại vì các guard thiếu điều kiện `_lastEffectiveVisible == false`. Hậu quả nghi ngờ: gửi request AdMob khi banner nằm ngoài màn hình (điều round 29/39 muốn chặn). Test hiện có chỉ phủ trường hợp route phủ lên (`banner_mounted_before_init_test.dart:480-520`).

## Đề xuất giải pháp

1. Viết widget test: banner trong `ListView`, cuộn khỏi màn hình, host rebuild; đếm request.
2. Nếu đỏ: thêm điều kiện ẩn vào các guard init; kiểm tra MREC.
3. Hỏi owner trước khi đổi hành vi nếu có nhiều cách sửa.

## Acceptance Criteria

- [ ] Test đỏ trên code hiện tại hoặc ghi rõ "không tái hiện".
- [ ] Nếu sửa: test đỏ→xanh, MREC được xét, `flutter analyze` sạch, `flutter test` xanh, gate `all` pass.
- [ ] Smoke trên thiết bị thật nếu đổi code.

## Prompt Loop Feature

```markdown
Triển khai task T304 theo TDD. Thiết bị mặc định OPPO (`adb devices -l` trước; thiếu thì hỏi, không tự đổi). Gói throwaway cách ly.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Đủ Unit Test + Widget Test + Integration Test cho mọi case (banner và MREC).
 c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad (Back bằng KEYCODE_BACK, không tap creative).
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```
