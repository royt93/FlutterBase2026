# T302 — Test nhánh `catch` sau native shown và làm rõ fatigue khi show lỗi

- **Loại:** Bug (độ phủ test) / làm rõ hành vi
- **Priority:** P3 · **Severity:** LOW
- **Status:** done (2026-12-26), unreleased. Owner chose to exclude a failure after shown from the fatigue streak. Tests cover all four formats for onFailedToShow and for show() throwing after shown, red without `|| counted` and without the duration fix.
- **Nguồn:** review độc lập toàn bộ diff 2026-12-26 (finding LOW)

## Bối cảnh & Vấn đề

- `lib/src/core/ad_manager.dart` `_beginFullscreenAccounting` (`shown || counted`): show kết thúc bằng lỗi sau native shown được đếm và arm throttle (đã sửa trên `main`, `97e1b9b`).
- `test/fullscreen_throw_after_shown_throttle_test.dart` tên có chữ "throw" nhưng gọi `onFailedToShow`; nhánh `catch` gọi `account(false, ...)` sau shown CHƯA có test, vì `FakeGmaFullscreenAd.throwOnShow` ném trước mọi callback.
- Câu hỏi hành vi cần owner quyết: một lỗi hiển thị vài trăm ms sau shown hiện cũng được tính là "đóng nhanh" vào chuỗi fatigue (`recordFullscreenDismissed`). Có thể đúng (ad đã hiện) hoặc cần loại khỏi fatigue.

## Đề xuất giải pháp

1. Thêm fake gọi `onShowed` rồi ném từ `show()` để chạm nhánh catch cho cả bốn định dạng.
2. Đổi tên test cho đúng ("fails").
3. Hỏi owner bằng `AskUserQuestion` về fatigue trước khi đổi hành vi. Không tự đổi.

## Acceptance Criteria

- [ ] Test chạm nhánh catch sau shown; đỏ khi bỏ `|| counted`.
- [ ] Nếu đổi hành vi fatigue: đã có owner đồng ý, test đỏ→xanh, CHANGELOG.
- [ ] `flutter analyze` sạch; `flutter test` xanh; gate `all` pass; không nâng trần size.

## Prompt Loop Feature

```markdown
Triển khai task T302 theo TDD, thiết bị mặc định OPPO (hỏi nếu thiếu).
Vòng lặp: test đỏ trước → sửa tối thiểu → chạy lại.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Bổ sung đầy đủ Unit Test + Widget Test + Integration Test cho mọi case (bốn định dạng fullscreen).
 c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad.
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```
