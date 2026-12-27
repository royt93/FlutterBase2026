# T307 — Backlog các finding LOW còn mở sau audit 2026-12-26

- **Loại:** Backlog gom (mỗi mục độc lập, chọn từng mục)
- **Priority:** P3 · **Severity:** LOW
- **Status:** done (2026-12-27) — K-02, L-03, V-03, V-04, L-01, LOW-01 và Row (banner, MREC, native) đã phát hành trong 3.8.0 đến 3.8.3; V-02 không tái hiện; còn lại duy nhất một điểm cosmetic có chủ ý: badge của hàng entry tính theo lúc dựng và làm mới mỗi 30 s
- **Nguồn:** `audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md` (K-02, L-03, V-02, V-03, V-04, dedup journal)

## Các mục

1. **K-02 — ĐÃ SỬA VÀ PHÁT HÀNH 3.8.0 (owner chọn xử lý; COPPA sai kiểu nhưng hiện diện = true)** `fromJson` đọc từng trường độc lập; `consent_settings_decode_fields_test.dart` 3 ca đỏ→xanh. Mô tả gốc: **`ConsentSettings.decode` fail-open với cờ COPPA/CCPA** (`lib/src/consent/consent_settings.dart:~131-138`): blob cụt hoặc một trường sai kiểu (`"doNotSell":"true"`) làm cả blob về `unset`, mất `doNotSell` và `isAgeRestrictedUser`; `clearSdkData` lại cứu từng trường bằng `is bool`. Hướng: giữ từng cờ hợp lệ khi decode. Chạm dữ liệu pháp lý, cần owner duyệt.
2. **L-03 — ĐÃ SỬA VÀ PHÁT HÀNH 3.8.0 (MINOR, owner chọn): `showBuySection` mặc định `false`**, golden API cập nhật một dòng, test `the buy section is hidden unless the host asks for it` đỏ→xanh, CHANGELOG 3.8.0 ghi rõ là đổi hành vi. Mô tả gốc: **`VipRedeemScreen.showBuySection` mặc định `true`** (`lib/src/vip/vip_redeem_screen.dart:~1308-1343`): vẽ giá USD cứng không bấm được, không dịch. Đổi mặc định là thay đổi public API ngầm: cần SemVer và owner duyệt.
3. **V-02 — KHÔNG TÁI HIỆN, không sửa code (2026-12-27).** `AdManager.showRewardedAd` gọi `onEarnedReward` ở mọi nhánh kể cả khi native ném (catch round-29, đã đối chiếu `ad_manager.dart:~8947-9144`) và không có đường nào để `showRewardedAd` tự ném trước callback từ test; thêm try/catch là xử lý tình huống không thể xảy ra. Mô tả gốc: **`showRewardedAd` không `await`, không bắt lỗi** (`vip_redeem_screen.dart:~381-387`): nếu ném trước khi gọi callback thì `_isProcessing` kẹt `true`. Chưa tái hiện (ad_manager đã có catch round-29).
4. **V-03 — ĐÃ SỬA (2026-12-27, chưa phát hành):** hai timer chỉ chạy khi có entry VIP đang active (`_syncTimers`); 2 test đỏ trên code cũ, xanh sau sửa. Mô tả gốc: hai timer chạy suốt đời màn hình (`vip_redeem_screen.dart:~289-296`): tốn pin, không rò rỉ.
5. **V-04 — ĐÃ SỬA một phần và phát hành 3.8.0:** dưới 1 giờ hiện "1 hours left" thay vì "0 hours left", `_maskKey` giới hạn 12 dấu `*`; 2 test đỏ→xanh. Badge hero nay đọc đồng hồ 1 s (`ValueListenableBuilder` trên `_now`, test đỏ→xanh, chưa phát hành); hàng entry vẫn tính theo `entry.remaining` lúc build và làm mới mỗi 30 s.
6. **R-01 dư chấn**: `eraseComplianceSigningKey` đã sửa trong 3.7.26; không còn mục mở.
7. **Banner/MREC trong `Row` — ĐÃ GHI README (2026-12-27): cần cha có chiều rộng giới hạn; không sửa code.** Mô tả gốc: **Banner/MREC trong `Row` ném `BoxConstraints forces an infinite width`** (có từ v3.7.26 trở về trước, không phải hồi quy): ShimmerView và khung nội dung ép chiều rộng vô hạn khi cha không giới hạn chiều rộng. `Row`/`ListView` ngang chưa được hỗ trợ. Thử `LayoutBuilder` cho khung giữ chỗ (3.7.27) không đủ vì shimmer cũng ném; cần xử lý ở nguồn (ShimmerView) hoặc ghi rõ "không hỗ trợ" trong README. **ĐÃ SỬA (2026-12-27, chưa phát hành, owner chọn):** `BoundedWidth` (trong `inline_ad_controller.dart`, `@internal`) dùng chiều rộng màn hình khi cha không giới hạn; 2 test Row đỏ→xanh; README cập nhật.
8. **L-01 trang tĩnh — ĐÃ SỬA VÀ PHÁT HÀNH 3.8.0:** tái hiện được và đã sửa, test `banner_mrec_recorder_static_reload_test.dart` đỏ→xanh. Mô tả gốc: **L-01 trang tĩnh không đổi kích thước**: review 3.7.27 nghi flight recorder không ghi `bannerVisible`/`mrecVisible` sau reload khi notifier `isLoaded` bị thay và không có callback hiển thị mới. Hai test guard xanh cả trên code cũ (VisibilityDetector bắn lại khi kích thước đổi) nên chưa tái hiện; cần kịch bản mà banner không đổi kích thước giữa hai lần load.
9. **LOW-01 dòng khởi động — ĐÃ SỬA VÀ PHÁT HÀNH 3.8.0:** log chuyển sau `SafeLogger.configure`. Mô tả gốc: **Chuẩn hóa `AdLogLevel.none` ở dòng khởi động** (LOW-01): dòng "singleton CREATED" chạy trước `initialize()`, chỉ im khi host gọi `SafeLogger.configure(none)` sớm.

## Acceptance Criteria

- [ ] Với mỗi mục được chọn: test đỏ trước trên code hiện tại (hoặc ghi rõ "không tái hiện").
- [ ] Mục chạm consent/public API: owner duyệt trước (AskUserQuestion), CHANGELOG, SemVer.
- [ ] `flutter analyze` sạch, `flutter test` xanh, gate `all` pass, không nâng trần size.

## Prompt Loop Feature

```markdown
Triển khai các mục được chọn của T307 theo TDD. Thiết bị mặc định Samsung A50s Android 11 (`adb devices -l` trước; thiếu máy thì hỏi, không tự đổi; có thể cần `adb kill-server && adb start-server`). Gói throwaway cách ly.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Đủ Unit Test + Widget Test + Integration Test cho mọi case của mục đã chọn.
 c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad (KEYCODE_BACK khi focus là fixture, không tap creative).
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```


## Review 3.8.0..3.8.1 (2026-12-27)
- F1 (countdown/badge dùng `_now` cũ trong 1 giây đầu sau khi timer khởi động lại): ĐÃ SỬA trong 3.8.2 (chưa phát hành), test đỏ→xanh.
- F2 (màn mở trước khi `AdManager().vip` có thì không tự cập nhật): ĐÃ KIỂM VÀ BÁC BỎ. Khi `vip == null`, `build` trả về trang tĩnh "SDK not ready" và không có listener nào, nên timer 30 s cũ cũng không làm trang này đổi. Chỉ ghim bằng test rằng trang đó không chạy timer.
- `NativeAdWidget` trong `Row`: ĐÃ TÁI HIỆN (test đỏ: `BoxConstraints forces an infinite width`) và ĐÃ SỬA bằng `BoundedWidth` (2026-12-27, chưa phát hành).
