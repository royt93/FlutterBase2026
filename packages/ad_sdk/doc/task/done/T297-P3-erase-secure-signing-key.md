# T297 — L-02 Khoá ký trong secure storage không bị xoá khi `clearSdkData`

- **Loại:** Hardening
- **Priority:** P3 · **Severity:** LOW
- **Status:** done (2026-12-24), unreleased
- **Nguồn:** audit 2026-12-24 (`audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md`)

## Bối cảnh & Vấn đề

- **Vị trí:** `lib/src/core/ad_manager.dart` (`clearSdkData`, `eraseSafetyStateForFullErasure`), `flutter_secure_storage`
- Xoá dữ liệu GDPR/erasure còn sót khoá ký. Kiểm tra khoá đó có định danh người dùng không trước khi sửa.

## Kết quả (2026-12-24)

Khoá là Ed25519 ngẫu nhiên theo máy, nhưng public key đi kèm mọi export nên là định danh ổn định theo cài đặt. `clearSdkData` (mọi scope) nay xoá khoá qua `eraseComplianceSigningKey` (`@internal`, chờ mint đang chạy). Export cũ vẫn verify được. Tests: `test/compliance_signing_test.dart`, `test/t200_clear_sdk_data_test.dart`.

## Đề xuất giải pháp (ban đầu)

Nếu khoá thuộc SDK: xoá trong erase, test erase đầy đủ. Nếu không định danh: ghi tài liệu, đóng no-change.

## Acceptance Criteria

- [ ] Test đỏ trước trên code cũ, xanh sau fix (revert để thấy đỏ).
- [ ] `flutter analyze` sạch; `flutter test` xanh toàn bộ.
- [ ] `./tool/release_readiness_gate.sh all` pass (gate size sát trần: không nâng trần).
- [ ] API public không đổi ngầm; nếu đổi chủ ý thì cập nhật CHANGELOG + golden.

## Prompt Loop Feature

```markdown
Triển khai task T297 theo TDD:
1. Đọc file task này và mã nguồn liên quan; xác minh vấn đề bằng test đỏ trước.
2. Sửa tối thiểu để test xanh; không refactor ngoài phạm vi.
3. End Loop Criteria (đủ cả ba mới dừng):
   - Reviewer độc lập chấm > 9/10 trên diff.
   - `flutter analyze` sạch, `flutter test` xanh, release gate `all` pass.
   - Smoke trên S24U (gói cách ly, adb Back, không real ad); nếu thấy Real Ad thì DỪNG và hỏi.
4. Chưa commit/publish khi chưa có đồng ý của owner.
```
