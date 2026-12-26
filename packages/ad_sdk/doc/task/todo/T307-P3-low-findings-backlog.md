# T307 — Backlog các finding LOW còn mở sau audit 2026-12-26

- **Loại:** Backlog gom (mỗi mục độc lập, chọn từng mục)
- **Priority:** P3 · **Severity:** LOW
- **Status:** todo — còn lại: V-03 (timer, chỉ tốn pin), sửa Row ở nguồn (ShimmerView), quyết định K-02 (COPPA sai kiểu: fail-closed hay không); phần còn lại đã xử lý ở trên
- **Nguồn:** `audit_report/applovin_admob_sdk_20261224/ISSUES_AND_FIX_PLAN.md` (K-02, L-03, V-02, V-03, V-04, dedup journal)

## Các mục

1. **K-02 — ĐÃ SỬA (2026-12-26, chưa phát hành, owner chọn xử lý)** `fromJson` đọc từng trường độc lập; `consent_settings_decode_fields_test.dart` 3 ca đỏ→xanh. Mô tả gốc: **`ConsentSettings.decode` fail-open với cờ COPPA/CCPA** (`lib/src/consent/consent_settings.dart:~131-138`): blob cụt hoặc một trường sai kiểu (`"doNotSell":"true"`) làm cả blob về `unset`, mất `doNotSell` và `isAgeRestrictedUser`; `clearSdkData` lại cứu từng trường bằng `is bool`. Hướng: giữ từng cờ hợp lệ khi decode. Chạm dữ liệu pháp lý, cần owner duyệt.
2. **L-03 — ĐÃ SỬA (2026-12-27, chưa phát hành, owner chọn): `showBuySection` mặc định `false`**, golden API cập nhật một dòng, test `the buy section is hidden unless the host asks for it` đỏ→xanh, CHANGELOG `[Unreleased]` ghi rõ là đổi hành vi (cần quyết định bump MINOR/PATCH khi phát hành). Mô tả gốc: **`VipRedeemScreen.showBuySection` mặc định `true`** (`lib/src/vip/vip_redeem_screen.dart:~1308-1343`): vẽ giá USD cứng không bấm được, không dịch. Đổi mặc định là thay đổi public API ngầm: cần SemVer và owner duyệt.
3. **V-02 — KHÔNG TÁI HIỆN, không sửa code (2026-12-27).** `AdManager.showRewardedAd` gọi `onEarnedReward` ở mọi nhánh kể cả khi native ném (catch round-29, đã đối chiếu `ad_manager.dart:~8947-9144`) và không có đường nào để `showRewardedAd` tự ném trước callback từ test; thêm try/catch là xử lý tình huống không thể xảy ra. Mô tả gốc: **`showRewardedAd` không `await`, không bắt lỗi** (`vip_redeem_screen.dart:~381-387`): nếu ném trước khi gọi callback thì `_isProcessing` kẹt `true`. Chưa tái hiện (ad_manager đã có catch round-29).
4. **V-03 — hai timer chạy suốt đời màn hình** (`vip_redeem_screen.dart:~289-296`): tốn pin, không rò rỉ.
5. **V-04 — ĐÃ SỬA một phần (2026-12-27, chưa phát hành):** dưới 1 giờ hiện "1 hours left" thay vì "0 hours left", `_maskKey` giới hạn 12 dấu `*`; 2 test đỏ→xanh. Còn lại: badge dùng `DateTime.now()` lúc build nên không tự cập nhật (cosmetic, không sửa).
6. **R-01 dư chấn**: `eraseComplianceSigningKey` đã sửa trong 3.7.26; không còn mục mở.
7. **Banner/MREC trong `Row` — ĐÃ GHI README (2026-12-27): cần cha có chiều rộng giới hạn; không sửa code.** Mô tả gốc: **Banner/MREC trong `Row` ném `BoxConstraints forces an infinite width`** (có từ v3.7.26 trở về trước, không phải hồi quy): ShimmerView và khung nội dung ép chiều rộng vô hạn khi cha không giới hạn chiều rộng. `Row`/`ListView` ngang chưa được hỗ trợ. Thử `LayoutBuilder` cho khung giữ chỗ (3.7.27) không đủ vì shimmer cũng ném; cần xử lý ở nguồn (ShimmerView) hoặc ghi rõ "không hỗ trợ" trong README.
8. **L-01 trang tĩnh — ĐÃ SỬA (2026-12-27, chưa phát hành):** tái hiện được và đã sửa, test `banner_mrec_recorder_static_reload_test.dart` đỏ→xanh. Mô tả gốc: **L-01 trang tĩnh không đổi kích thước**: review 3.7.27 nghi flight recorder không ghi `bannerVisible`/`mrecVisible` sau reload khi notifier `isLoaded` bị thay và không có callback hiển thị mới. Hai test guard xanh cả trên code cũ (VisibilityDetector bắn lại khi kích thước đổi) nên chưa tái hiện; cần kịch bản mà banner không đổi kích thước giữa hai lần load.
9. **LOW-01 dòng khởi động — ĐÃ SỬA (2026-12-27, chưa phát hành):** log chuyển sau `SafeLogger.configure`. Mô tả gốc: **Chuẩn hóa `AdLogLevel.none` ở dòng khởi động** (LOW-01): dòng "singleton CREATED" chạy trước `initialize()`, chỉ im khi host gọi `SafeLogger.configure(none)` sớm.

## Acceptance Criteria

- [ ] Với mỗi mục được chọn: test đỏ trước trên code hiện tại (hoặc ghi rõ "không tái hiện").
- [ ] Mục chạm consent/public API: owner duyệt trước (AskUserQuestion), CHANGELOG, SemVer.
- [ ] `flutter analyze` sạch, `flutter test` xanh, gate `all` pass, không nâng trần size.

## Prompt Loop Feature

```markdown
Triển khai các mục được chọn của T307 theo TDD. Thiết bị mặc định TECNO KJ7 (`adb devices -l` trước; thiếu máy thì hỏi, không tự đổi). Gói throwaway cách ly.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Đủ Unit Test + Widget Test + Integration Test cho mọi case của mục đã chọn.
 c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad (KEYCODE_BACK khi focus là fixture, không tap creative).
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```
