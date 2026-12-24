# T298 — L-03 `recordSafetyBlock` không có call site

- **Loại:** Enhancement
- **Priority:** P3 · **Severity:** LOW
- **Status:** no-change (2026-12-24)
- **Nguồn:** audit 2026-12-24 (`audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md`)

## Bối cảnh & Vấn đề

- **Vị trí:** `lib/src/core/ad_safety_config.dart`
- Hàm có thể là code chết hoặc thiếu chỗ gọi (đếm lần bị chặn).

## Kết quả (2026-12-24)

No-change. `recordSafetyBlock` là method public của `AdEventLog` (có trong `test/goldens/public_api_surface.txt`, có test). Không có caller trong `lib` nhưng host được gọi; xoá là breaking, cần deprecate ≥ 1 MINOR theo chính sách API.

## Đề xuất giải pháp (ban đầu)

grep call site; nếu không dùng và không trong public API golden thì xoá, ngược lại nối vào nơi chặn.

## Acceptance Criteria

- [ ] Test đỏ trước trên code cũ, xanh sau fix (revert để thấy đỏ).
- [ ] `flutter analyze` sạch; `flutter test` xanh toàn bộ.
- [ ] `./tool/release_readiness_gate.sh all` pass (gate size sát trần: không nâng trần).
- [ ] API public không đổi ngầm; nếu đổi chủ ý thì cập nhật CHANGELOG + golden.

## Prompt Loop Feature

```markdown
Triển khai task T298 theo TDD:
1. Đọc file task này và mã nguồn liên quan; xác minh vấn đề bằng test đỏ trước.
2. Sửa tối thiểu để test xanh; không refactor ngoài phạm vi.
3. End Loop Criteria (đủ cả ba mới dừng):
   - Reviewer độc lập chấm > 9/10 trên diff.
   - `flutter analyze` sạch, `flutter test` xanh, release gate `all` pass.
   - Smoke trên S24U (gói cách ly, adb Back, không real ad); nếu thấy Real Ad thì DỪNG và hỏi.
4. Chưa commit/publish khi chưa có đồng ý của owner.
```
