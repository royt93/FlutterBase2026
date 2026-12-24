# T296 — L-01 JourneyPrefetcher `_lastSignalAt/_lastSignalSeq` không giới hạn

- **Loại:** Hardening
- **Priority:** P3 · **Severity:** LOW
- **Status:** done (2026-12-24), unreleased
- **Nguồn:** audit 2026-12-24 (`audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md`)

## Bối cảnh & Vấn đề

- **Vị trí:** `lib/src/monetization/` (JourneyPrefetcher)
- Map tăng theo số key tín hiệu, không cap. Rò bộ nhớ chậm trong phiên rất dài.

## Kết quả (2026-12-24)

`_lastSignalAt/_lastSignalSeq` (notifySignal) cap 100, evict oldest; lặp key thì thành mới nhất. Test đỏ trên code cũ (101), xanh sau fix (`test/journey_prefetcher_test.dart`). `_timeToShow` đã có cap từ trước.

## Đề xuất giải pháp (ban đầu)

Cap kích thước (LRU hoặc xoá cũ nhất) + test biên.

## Acceptance Criteria

- [ ] Test đỏ trước trên code cũ, xanh sau fix (revert để thấy đỏ).
- [ ] `flutter analyze` sạch; `flutter test` xanh toàn bộ.
- [ ] `./tool/release_readiness_gate.sh all` pass (gate size sát trần: không nâng trần).
- [ ] API public không đổi ngầm; nếu đổi chủ ý thì cập nhật CHANGELOG + golden.

## Prompt Loop Feature

```markdown
Triển khai task T296 theo TDD:
1. Đọc file task này và mã nguồn liên quan; xác minh vấn đề bằng test đỏ trước.
2. Sửa tối thiểu để test xanh; không refactor ngoài phạm vi.
3. End Loop Criteria (đủ cả ba mới dừng):
   - Reviewer độc lập chấm > 9/10 trên diff.
   - `flutter analyze` sạch, `flutter test` xanh, release gate `all` pass.
   - Smoke trên S24U (gói cách ly, adb Back, không real ad); nếu thấy Real Ad thì DỪNG và hỏi.
4. Chưa commit/publish khi chưa có đồng ý của owner.
```
