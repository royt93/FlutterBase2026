# T306 — MREC chưa load, không có houseAd: cuộn về không tải lại

- **Loại:** Bug nghi vấn (chưa tái hiện trên thiết bị)
- **Priority:** P3 · **Severity:** LOW
- **Status:** done (2026-12-26), unreleased — tái hiện được cả khi MREC đã load (không chỉ khi chưa load): đường ẩn do cuộn hủy MREC và vẽ 0x0 nên không bao giờ được báo hiện lại. Sửa: giữ khung full-width cao 266 khi `_awaitingRouteResume` và không có houseAd, cộng `scheduleFrame()` trong `didPopNext` (post-frame callback không tự lên lịch frame). Test `mrec_never_loaded_scroll_back_test.dart` (2 ca đỏ trên bản gốc, 1 ca đối chứng houseAd). Ca load LỖI không houseAd (thu gọn theo thiết kế T173, retry theo backoff riêng) không thuộc phạm vi. Chưa smoke thiết bị.
- **Nguồn:** fork sửa K-03, 2026-12-26 (phát hiện khi viết test MREC)

## Bối cảnh & Vấn đề

`lib/src/widget/mrec_ad_widget.dart`: khi MREC AdMob chưa load xong và `widget.houseAd == null`, widget thu về 0x0. `VisibilityDetector` không báo "hiện" lại khi cuộn về, nên không có lần tải lại. Banner thì có (ca đối chứng xanh trong `banner_reinit_while_scrolled_away_test.dart`). Fork đã bỏ ca đối chứng này khỏi `mrec_reinit_while_scrolled_away_test.dart` và ghi chú trong file.

## Đề xuất giải pháp

1. Viết lại ca đối chứng MREC: chưa load, không houseAd, cuộn khỏi rồi cuộn về; đếm request.
2. Nếu đỏ: giữ kích thước tối thiểu hoặc nguồn tín hiệu hiển thị khác 0x0 (đừng đổi hành vi consent bị rút, vì 5 test T101/adaptive đã khóa).
3. Hỏi owner nếu có nhiều cách sửa.

## Acceptance Criteria

- [ ] Test đỏ trên code hiện tại, hoặc ghi rõ "không tái hiện".
- [ ] Nếu sửa: test đỏ→xanh, các test consent-withdraw/adaptive-resize vẫn xanh, `flutter analyze` sạch, `flutter test` xanh, gate `all` pass.
- [ ] Smoke thiết bị nếu đổi code.

## Prompt Loop Feature

```markdown
Triển khai task T306 theo TDD. Thiết bị mặc định OPPO (`adb devices -l` trước; thiếu thì hỏi, không tự đổi). Gói throwaway cách ly.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Đủ Unit Test + Widget Test + Integration Test cho mọi case (MREC và banner).
 c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad (KEYCODE_BACK, không tap creative).
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```
