# T299 — L-04 Journal consent hỏng thì tắt tới khi `clear()` thủ công

- **Loại:** Enhancement
- **Priority:** P3 · **Severity:** LOW
- **Status:** todo
- **Nguồn:** audit 2026-12-24 (`audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md`)

## Bối cảnh & Vấn đề

- **Vị trí:** `lib/src/compliance/consent_provenance_journal.dart`, `AdManager.initialize`
- Journal hỏng: SDK chạy không có journal mãi (blob giữ nguyên), mất bằng chứng consent mới.

## Đề xuất giải pháp

Thêm đường phục hồi có chủ đích (archive blob hỏng rồi tạo journal mới) + test; cần owner chọn có archive hay không.

## Acceptance Criteria

- [ ] Test đỏ trước trên code cũ, xanh sau fix (revert để thấy đỏ).
- [ ] `flutter analyze` sạch; `flutter test` xanh toàn bộ.
- [ ] `./tool/release_readiness_gate.sh all` pass (gate size sát trần: không nâng trần).
- [ ] API public không đổi ngầm; nếu đổi chủ ý thì cập nhật CHANGELOG + golden.

## Prompt Loop Feature

```markdown
Triển khai task T299 theo TDD:
1. Đọc file task này và mã nguồn liên quan; xác minh vấn đề bằng test đỏ trước.
2. Sửa tối thiểu để test xanh; không refactor ngoài phạm vi.
3. End Loop Criteria (đủ cả ba mới dừng):
   - Reviewer độc lập chấm > 9/10 trên diff.
   - `flutter analyze` sạch, `flutter test` xanh, release gate `all` pass.
   - Smoke trên S24U (gói cách ly, adb Back, không real ad); nếu thấy Real Ad thì DỪNG và hỏi.
4. Chưa commit/publish khi chưa có đồng ý của owner.
```
