# T300 — L-05 Kill process giữa ad chưa thử trên máy thật

- **Loại:** Bug-verification
- **Priority:** P2 · **Severity:** LOW
- **Status:** done (2026-12-24), S24U SM-S928B, isolated pkg `com.roy.admobwrapper.audit20261214local`, SDK path = repo at `6b2a4e3` (code of 3.7.23).
- **Nguồn:** audit 2026-12-24 (`audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md`)

## Bối cảnh & Vấn đề

- **Vị trí:** `example/integration_test/` (không có test), S24U
- 3.7.23 đếm lúc shown; chưa chứng minh trên máy thật rằng kill giữa ad vẫn giữ counter đã persist.

## Kết quả (2026-12-24)

Test tạm ngoài repo (`.audit-work/local-3720/app/integration_test/kill_mid_ad_test.dart` + `kill_mid_ad_s24u.py`): show interstitial AdMob test, chờ native shown, xác nhận `AdActivity` đang hiện (dumpsys), rồi `am force-stop`. Đọc `FlutterSharedPreferences.xml` ngay sau kill:
- `flutter.ad_sdk_daily_count` = 1
- `flutter.ad_sdk_fullscreen_ctr_v1` = ["1","0","-5"] (1 impression)
- `flutter.ad_sdk_daily_date` = 2026-12-24

Kết luận: kill giữa ad vẫn giữ counter đã đếm lúc shown (3.7.23). Chưa kiểm: AppLovin, và relaunch sau kill đọc lại đúng (chỉ đọc file prefs).

## Đề xuất giải pháp (đã thực hiện, không đổi code)

Smoke: show interstitial, `adb shell am force-stop <pkg isolate>`, mở lại, đọc counter. Dùng gói cách ly, không đụng host app.

## Acceptance Criteria

- [ ] Test đỏ trước trên code cũ, xanh sau fix (revert để thấy đỏ).
- [ ] `flutter analyze` sạch; `flutter test` xanh toàn bộ.
- [ ] `./tool/release_readiness_gate.sh all` pass (gate size sát trần: không nâng trần).
- [ ] API public không đổi ngầm; nếu đổi chủ ý thì cập nhật CHANGELOG + golden.

## Prompt Loop Feature

```markdown
Triển khai task T300 theo TDD:
1. Đọc file task này và mã nguồn liên quan; xác minh vấn đề bằng test đỏ trước.
2. Sửa tối thiểu để test xanh; không refactor ngoài phạm vi.
3. End Loop Criteria (đủ cả ba mới dừng):
   - Reviewer độc lập chấm > 9/10 trên diff.
   - `flutter analyze` sạch, `flutter test` xanh, release gate `all` pass.
   - Smoke trên S24U (gói cách ly, adb Back, không real ad); nếu thấy Real Ad thì DỪNG và hỏi.
4. Chưa commit/publish khi chưa có đồng ý của owner.
```
