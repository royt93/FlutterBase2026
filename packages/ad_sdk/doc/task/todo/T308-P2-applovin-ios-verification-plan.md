# T308 — Kế hoạch xác minh AppLovin và iOS trên máy thật (hiện CHƯA XÁC MINH)

- **Loại:** Task mới (xác minh, không đổi code)
- **Priority:** P2 · **Severity:** MEDIUM (rủi ro chưa kiểm, không phải lỗi đã biết)
- **Status:** todo — cần key AppLovin QA thật và một thiết bị iOS, owner cung cấp
- **Nguồn:** `audit.MD` quy tắc 3 (không có bằng chứng runtime thì phải ghi CHƯA XÁC MINH); `FINAL_REPORT.md`

## Bối cảnh

Toàn bộ smoke của đợt audit 2026-12-24/26 chỉ chạy Android + AdMob. AppLovin MAX và iOS chưa có bằng chứng runtime. Các sửa phát hành trong 3.7.24 đến 3.7.28 chạm AppLovin (A-01 guard `!isLoading` ở ba callback load-failed, hook native shown, `setDoNotSell`/consent) chỉ được kiểm bằng bridge giả. Task đang mở liên quan: `inprogress/R76-AppLovin-native-refresh-QA-checklist.md`, `inprogress/T256-iOS-smoke-checklist.md`.

## Điều kiện chặn (cập nhật 2026-12-28)
- **Owner cần cung cấp:** key và ad unit AppLovin MAX QA (chỉ qua `--dart-define`, không commit), đăng ký GAID máy test trên MAX dashboard, và một thiết bị iOS (hoặc xác nhận chỉ dùng Simulator, vốn không present được form UMP).
- Máy Android: A50s Android 11 (mặc định) hoặc OPPO CPH1989 Android 11 (owner chọn riêng ngày 2026-12-28); TECNO KJ7 Android 14 đã dùng bốn lượt ngoại lệ.
- Chưa có gì được xác minh từ 3.8.0 đến 3.8.4 cho AppLovin hoặc iOS; mọi smoke của các bản đó chỉ là AdMob test ad, debug build.

## Phạm vi cần xác minh (checklist)

1. AppLovin Android: khởi tạo, load/show interstitial, rewarded, App Open, banner, MREC, native với test unit của MAX; đếm shown/dismiss; late load-failed sau watchdog không đếm đôi (A-01); không Real Ad (đăng ký GAID máy test trên MAX dashboard trước, vì release không tự đăng ký, xem LOW-02).
2. Consent AppLovin: có và không có TC string, rút consent qua UMP (C-01: khi có TC string SDK chỉ gửi `setDoNotSell`), `setDoNotSell`.
3. iOS: ATT, UMP, AdMob và AppLovin cơ bản, pinning-wall (`tool/check_pinning_wall.sh --with-builds`), simulator không chạy được consent (xem memory) nên cần máy thật.
4. Bằng chứng: log lọc, ảnh, `results.json`, không đưa key/GAID/serial vào báo cáo.

## Acceptance Criteria

- [ ] Owner cung cấp AppLovin QA SDK key và ad unit (qua `--dart-define`, không commit) và thiết bị iOS.
- [ ] Mỗi mục checklist có bằng chứng hoặc được ghi rõ vẫn CHƯA XÁC MINH.
- [ ] Không có Real Ad; thấy Real Ad thì DỪNG và hỏi.
- [ ] Không đổi code trừ khi phát hiện lỗi; nếu có thì TDD và hỏi owner.

## Prompt Loop Feature

```markdown
Triển khai task T308 SAU KHI owner cung cấp key AppLovin QA và thiết bị iOS. Thiết bị Android mặc định Samsung A50s Android 11 (`adb devices -l` trước; thiếu máy thì hỏi, không tự đổi; có thể cần `adb kill-server && adb start-server`). Gói throwaway cách ly; tuyệt đối không đưa key/GAID vào repo hay báo cáo.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes (nếu có) và tự chấm trên thang 10 điểm.
 b. Đủ Unit Test + Widget Test + Integration Test cho mọi case phát hiện.
 c. Smoke Test lên thiết bị thật có bằng chứng, không dính real ad (KEYCODE_BACK khi focus là fixture, không tap creative; iOS đóng bằng nút của OS).
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```
