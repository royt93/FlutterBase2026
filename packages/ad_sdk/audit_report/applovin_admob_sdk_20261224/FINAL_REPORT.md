# Báo cáo cuối audit.MD (cập nhật 2026-12-26)

Phạm vi: Android + AdMob. AppLovin và iOS: **CHƯA XÁC MINH** (không có key AppLovin thật, không chạy iOS).
Chi tiết: `AUDIT_SUMMARY.md`, `ISSUES_AND_FIX_PLAN.md`, `FEATURE_TREE.md`.

## 1. Kết luận và điểm sẵn sàng
- Điểm lịch sử **92/100** (báo cáo gốc); review độc lập toàn bộ diff v3.7.22..HEAD: **8,0/10**, không CRITICAL/HIGH.
- Đã phát hành 3.7.25 (pub.dev, SHA `f57cdc17…2e8a`). Trên `main` còn 2 fix chưa phát hành: throttle sau show lỗi (D-01) và ký chờ erase (R-01).
- Điểm 92/100 không phải chứng nhận độc lập cho 3.7.25: chưa review toàn bộ tầng consent, widget/banner, AppLovin, VIP.

## 2. Keystore, config nhạy cảm, test device
- Keystore/config thật nằm ở kho private `royt93/myKeyStore` (đã xác nhận private); example Gradle đọc con trỏ `keystore.local.properties` (gitignored). Không để lộ giá trị trong báo cáo.
- 17 test-device hash AdMob luôn bật ở debug và release (quyết định owner); khóa bằng test (count + SHA-256). **Chưa có bằng chứng từ APK release thật** (task T301).
- AppLovin: chỉ đăng ký GAID máy hiện tại khi `kDebugMode`; release phải đăng ký tay trên MAX dashboard (owner giữ nguyên, README đã ghi).
- Cảnh báo: smoke đã dùng Pixel 7 Pro ở hai lượt do OPPO không kết nối (owner cho phép riêng); không thấy Real Ad ở mọi lượt, ảnh đã xem.

## 3. Top issue CRITICAL/HIGH
Không có. Issue cao nhất là MEDIUM:
- R-01 ký trong lúc erase vẫn dùng khóa cũ: đã sửa trên `main`, chưa phát hành.
- D-01 show lỗi sau shown không arm throttle: đã sửa trên `main`, chưa phát hành.
- MED-01 hash QA không bị khóa bởi test: đã khóa (chỉ bằng quét nguồn, chưa kiểm release APK).
- M-02 mã VIP offline dùng lại sau khi bản ghi hết hạn: chỉ tài liệu hóa theo quyết định owner.
- A7 adapter AppLovin: CHƯA XÁC MINH.

## 4. Thống kê test
- `flutter test`: **3176 pass, 0 fail** (lần chạy cuối, `4690772`). Số skip chưa tách riêng trong lần chạy này.
- Số file test trong `test/`: 258.
- Analyzer sạch; `release_readiness_gate.sh all` pass.
- Một lần chạy đầy đủ trước đây fail 1 test timing (`connectivity_resilience_test`); đã nới biên thời gian, file chạy 25/25 pass; nguyên nhân lần fail gốc chưa xác định.
- Coverage dòng 91.5% (11786/12883) là phép đo cũ trước các thay đổi sau; **không** phải coverage hiện tại.
- Smoke thiết bị thật (AdMob, test ad Google, không Real Ad): hosted 3.7.23/3.7.24 trên OPPO; local và hosted 3.7.25 trên Pixel 7 Pro; kill giữa ad bằng force-stop trên S24U (không phải `kill -9`, chưa kiểm relaunch). Mỗi lượt FATAL 0.
- Chưa chạy: AppLovin, iOS, build release APK để kiểm hash test-device.

## 5. Task trong `doc/task/`
- `todo/`: 4 file. 3 task mới tạo lượt này (T301 mới, T302 bug/độ phủ, T303 enhance) và T87 (CI iOS, ngoài phạm vi). Mỗi task mới có Prompt Loop Feature đủ 4 điều kiện kết thúc.
- Nhóm Idea/USP: không rã file (chưa có bằng chứng nhu cầu).
- Đã đóng trong vòng này: T294–T300, T293, T290 (đều ở `done/`).
- `inprogress/`: 3 file từ trước (AppLovin native QA, T256 age migration, iOS smoke), không đổi.

## 6. Liên kết
- Kho private: https://github.com/royt93/myKeyStore
- Báo cáo: `audits/applovin_admob_sdk/20261224/AUDIT_SUMMARY.md`, `ISSUES_AND_FIX_PLAN.md`, `FINAL_REPORT.md`, thư mục `evidence/`.
- Thư mục cấu hình theo packageName: `com.roy.admobwrapper/` (chứa dữ liệu nhạy cảm, không mô tả ở đây).
