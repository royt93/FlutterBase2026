# T295 — M-02 VIP signed key replay khi hết hạn toàn bộ row + provenance

- **Loại:** Hardening
- **Priority:** P2 · **Severity:** MEDIUM
- **Status:** done (2026-12-24) — documented, no code change
- **Nguồn:** audit 2026-12-24 (`audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md`)

## Bối cảnh & Vấn đề

- **Vị trí:** `lib/src/vip/vip_manager.dart`, `lib/src/vip/_redeemed_key_ledger.dart`
- Nếu ledger chưa kịp sửa mà mọi row và provenance đã hết hạn thì kid cũ redeem lại được. Đã ghi giới hạn ở 3.7.20, chưa có journal.

## Kết quả (2026-12-24)

Owner chọn chỉ tài liệu hoá. VIP offline là promotion, không phải license dùng một lần (CLAUDE.md "Owner-approved product decisions"). Giới hạn còn lại: nếu mọi row và provenance của một `kid` đã hết hạn trước khi ledger được sửa sau một lần ghi lỗi, key đó redeem lại được. Đã ghi ở CHANGELOG 3.7.20; không thêm journal.

## Đề xuất giải pháp (ban đầu)

Đánh giá ledger bền cho kid đã dùng (giữ tới `exp` của key). Cần chốt với owner: VIP offline là promotion (xem CLAUDE.md), nên có thể chỉ tài liệu hoá.

## Acceptance Criteria

- [ ] Test đỏ trước trên code cũ, xanh sau fix (revert để thấy đỏ).
- [ ] `flutter analyze` sạch; `flutter test` xanh toàn bộ.
- [ ] `./tool/release_readiness_gate.sh all` pass (gate size sát trần: không nâng trần).
- [ ] API public không đổi ngầm; nếu đổi chủ ý thì cập nhật CHANGELOG + golden.

## Prompt Loop Feature

```markdown
Triển khai task T295 theo TDD:
1. Đọc file task này và mã nguồn liên quan; xác minh vấn đề bằng test đỏ trước.
2. Sửa tối thiểu để test xanh; không refactor ngoài phạm vi.
3. End Loop Criteria (đủ cả ba mới dừng):
   - Reviewer độc lập chấm > 9/10 trên diff.
   - `flutter analyze` sạch, `flutter test` xanh, release gate `all` pass.
   - Smoke trên S24U (gói cách ly, adb Back, không real ad); nếu thấy Real Ad thì DỪNG và hỏi.
4. Chưa commit/publish khi chưa có đồng ý của owner.
```
