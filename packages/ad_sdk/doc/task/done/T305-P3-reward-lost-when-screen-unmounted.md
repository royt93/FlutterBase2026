# T305 — Mất reward khi màn hình unmount lúc quảng cáo đang hiện (K-04)

- **Loại:** Quyết định sản phẩm (đánh đổi round-49)
- **Priority:** P3 · **Severity:** LOW
- **Status:** done (2026-12-26) — no-change theo quyết định owner: giữ đánh đổi round-49, ghi README mục "Closing the screen while a rewarded ad is on screen". Doc comment trong `ad_screen.dart:197` vẫn ghi "called with false" cho unmount; chỉ đúng trước khi quảng cáo hiện (chưa sửa để không đổi size lib).
- **Nguồn:** review độc lập 2026-12-26 (đọc code)

## Bối cảnh & Vấn đề

`lib/src/widget/ad_screen.dart:~324-335` (rewarded) và `showRewardedInterstitialAd`: màn hình bị unmount khi quảng cáo đang hiện thì `onEarnedReward`/`onDone` bị bỏ im lặng; người dùng xem hết vẫn không nhận thưởng. Các nhánh trước khi quảng cáo hiện vẫn gọi callback `false`, nhánh sau thì bỏ. Đây là đánh đổi round-49 (tránh gọi `setState` trên widget đã dispose), không phải lỗi đã được chứng minh.

## Đề xuất giải pháp

Hỏi owner (AskUserQuestion) giữa: giữ nguyên + README; hoặc đẩy kết quả qua callback không phụ thuộc State (an toàn với unmount). Không tự đổi.

## Acceptance Criteria

- [ ] Owner chọn hướng; ghi quyết định vào task.
- [ ] Nếu đổi: test đỏ→xanh với màn unmount giữa quảng cáo, CHANGELOG, gate `all` pass.

## Prompt Loop Feature

```markdown
Triển khai task T305 SAU KHI owner chọn hướng. Thiết bị mặc định OPPO (hỏi nếu thiếu).
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Đủ Unit Test + Widget Test + Integration Test (rewarded và rewarded interstitial).
 c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad (KEYCODE_BACK).
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```
