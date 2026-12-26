# T301 — Kiểm bằng build release thật: 17 test-device hash có trong RequestConfiguration

- **Loại:** Task mới (kiểm chứng)
- **Priority:** P2 · **Severity:** MEDIUM (bảo vệ tài khoản AdMob khỏi invalid traffic)
- **Status:** done (2026-12-26). APK release throwaway trên Samsung A50s (owner cho phép riêng): `0 from host config + 17 QA fleet = 17 total`, `testDevices=17`, manifest không debuggable, không Real Ad. Giới hạn: chứng minh danh sách cấu hình, không chứng minh cách SDK AdMob dùng nó trên đường truyền; fixture phải bật log verbose; APK ký debug cert.
- **Nguồn:** audit 2026-12-24 (MED-01) + review độc lập 2026-12-26

## Bối cảnh & Vấn đề

`test/qa_test_device_hashes_pinned_test.dart` khóa số lượng, SHA-256 và quét hình dạng nguồn, nhưng KHÔNG chạy build release. `audit.MD` yêu cầu bản release không hiện real ad trên thiết bị test. Hiện chưa có bằng chứng runtime từ một APK release.

- **Quyết định owner, không mở lại:** 17 hash luôn bật ở cả debug và release, không có opt-out (`CLAUDE.md`).
- Chỉ kiểm chứng; không đổi logic.

## Đề xuất giải pháp

Dựng app throwaway (applicationId riêng, không phải `com.roy.admobwrapper`), build `--release` với AdMob test IDs, đọc log/`RequestConfiguration` lúc khởi tạo để xác nhận đủ 17 hash. Không in hash thô ra báo cáo, chỉ số lượng và digest.

## Acceptance Criteria

- [ ] Có bằng chứng từ APK release: số hash hiệu lực = 17, digest khớp test pin.
- [ ] Không có real ad trên màn hình trong lượt chạy; nếu có thì DỪNG và hỏi owner.
- [ ] Không commit hash thô hay serial thiết bị vào repo hay báo cáo công khai.
- [ ] Không thêm CI (ngoài phạm vi).

## Prompt Loop Feature

```markdown
Triển khai task T301. Thiết bị mặc định: OPPO (`adb devices -l` trước; thiếu máy thì hỏi, không tự đổi). Gói throwaway cách ly, không đụng `com.roy.admobwrapper`.
Vòng lặp:
1. Đọc file task và mã `AdMobConfig.effectiveTestDeviceIds`, `admob_adapter.dart`, `ad_consent.dart`.
2. Viết unit test hoặc test tích hợp cần thiết, kiểm chứng đỏ khi bỏ hash (mutation).
3. Build release, chạy trên thiết bị, lưu log vào `audit_report/.../evidence/`.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Có đủ Unit Test + Widget Test + Integration Test cho mọi case liên quan.
 c. Smoke Test trên thiết bị thật có bằng chứng, không dính real ad (Back bằng KEYCODE_BACK, không tap creative).
 d. CHỈ KHI chạy đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file này từ `todo/` sang `done/`.
Thấy Real Ad bất kỳ lúc nào: DỪNG và hỏi owner ngay.
```
