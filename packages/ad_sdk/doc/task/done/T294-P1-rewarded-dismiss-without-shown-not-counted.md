# T294 — M-01 Rewarded dismiss không có tín hiệu shown thì không đếm

- **Loại:** Hardening
- **Priority:** P1 · **Severity:** MEDIUM
- **Status:** no-change (2026-12-24); premise refuted by reading the adapters, finding M-01 withdrawn.
- **Nguồn:** audit 2026-12-24 (`audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md`)

## Bối cảnh & Vấn đề

- **Vị trí:** `lib/src/core/ad_manager.dart` (`showRewardedAd`, `showRewardedInterstitialAd`, `_beginFullscreenAccounting`)
- Rewarded/rewarded-interstitial dismiss mà native không báo shown thì không vào cap/CTR. Hậu quả: cap hằng ngày lệch thấp, CTR sai.

## Disposition (2026-12-24)

No-change. Rewarded paths already cover the case:
- Reward earned: both adapters send `RewardResult(earned: true, shown: true)` (`admob_adapter.dart` ~1782, ~2070; `applovin_adapter.dart` ~2093), so count happens even when `onShowed` is lost.
- Dismiss without reward: `shown` = `slot.displayConfirmed` (set on native shown). If native never reported shown, no ad was displayed, so not counting is correct.
Reopen only with a device log showing an ad on screen with no shown callback and no reward.

## Đề xuất giải pháp (superseded)

Nếu có reward earned mà thiếu shown, đếm fallback một lần ở dismiss (guard `counted`). Không đổi hành vi khi không có reward.

## Acceptance Criteria

- [ ] Test đỏ trước trên code cũ, xanh sau fix (revert để thấy đỏ).
- [ ] `flutter analyze` sạch; `flutter test` xanh toàn bộ.
- [ ] `./tool/release_readiness_gate.sh all` pass (gate size sát trần: không nâng trần).
- [ ] API public không đổi ngầm; nếu đổi chủ ý thì cập nhật CHANGELOG + golden.

## Prompt Loop Feature

```markdown
Triển khai task T294 theo TDD:
1. Đọc file task này và mã nguồn liên quan; xác minh vấn đề bằng test đỏ trước.
2. Sửa tối thiểu để test xanh; không refactor ngoài phạm vi.
3. End Loop Criteria (đủ cả ba mới dừng):
   - Reviewer độc lập chấm > 9/10 trên diff.
   - `flutter analyze` sạch, `flutter test` xanh, release gate `all` pass.
   - Smoke trên S24U (gói cách ly, adb Back, không real ad); nếu thấy Real Ad thì DỪNG và hỏi.
4. Chưa commit/publish khi chưa có đồng ý của owner.
```
