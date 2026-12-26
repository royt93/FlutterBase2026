# Báo cáo cuối audit.MD (cập nhật 2026-12-26)

Phạm vi: Android + AdMob. AppLovin và iOS: **CHƯA XÁC MINH** (không có key AppLovin thật, không chạy iOS).
Chi tiết: `AUDIT_SUMMARY.md`, `ISSUES_AND_FIX_PLAN.md`, `FEATURE_TREE.md`.

## 1. Kết luận và điểm sẵn sàng
- Điểm lịch sử **92/100** (báo cáo gốc); review độc lập toàn bộ diff v3.7.22..HEAD: **8,0/10**, không CRITICAL/HIGH.
- Đã phát hành 3.7.26 (pub.dev, SHA `b8fb794e…800c`, tag `v3.7.26`), gồm fix D-01 (throttle sau show lỗi, lỗi sau shown không tính fatigue) và R-01 (ký chờ erase). 3.7.25 trước đó: SHA `f57cdc17…2e8a`.
- **3.7.28 đã phát hành** (pub.dev `2026-12-26T16:42:57Z`, tag `v3.7.28` tại `fe9e10f`, SHA `d58032bd…121b`): sửa hồi quy R-02 của 3.7.27 (opt-out CCPA bị bỏ qua khi ghi consent bị từ chối). Smoke local và hosted 3.7.28 trên TECNO pass. Review độc lập 3.7.27: 7,5/10.
- **Trên `main`, chưa phát hành:** K-02 (`ConsentSettings.fromJson` đọc từng trường độc lập, test 3 ca đỏ→xanh).
- **3.7.27 đã phát hành** (pub.dev `2026-12-26T11:30:24Z`, tag `v3.7.27` tại `a43d389`, SHA `e1cc7f10…76ce`): A-01 (AppLovin late load failure), J-03/J-04 (journal), K-01 (ghi consent ném lỗi), K-03 và banner/MREC không tải lại khi cuộn về (T306), L-01 (flight recorder không ghi shimmer), L-02 (backoff native), V-01 (Enter đúp khi redeem VIP). Smoke bản local 3.7.27 trên TECNO KJ7 pass 5 test, smoke cuộn banner/MREC xác nhận trên máy; smoke gói hosted 3.7.27 pass trên TECNO (6 mục, cuộn banner/MREC xác nhận); **có hồi quy CCPA** (xem 3.7.28). Chi tiết ở cuối `ISSUES_AND_FIX_PLAN.md` và `CHANGELOG.md`.
- Điểm 92/100 không phải chứng nhận độc lập cho 3.7.26: chưa review toàn bộ tầng consent, widget/banner, AppLovin, VIP.

## 2. Keystore, config nhạy cảm, test device
- Keystore/config thật nằm ở kho private `royt93/myKeyStore` (đã xác nhận private); example Gradle đọc con trỏ `keystore.local.properties` (gitignored). Không để lộ giá trị trong báo cáo.
- 17 test-device hash AdMob luôn bật ở debug và release (quyết định owner); khóa bằng test (count + SHA-256 + quét mọi file `lib/`). T301 (2026-12-26): APK release throwaway trên Samsung A50s (owner cho phép riêng) ghi `0 host config + 17 QA fleet = 17 total` và `testDevices=17`; manifest không `debuggable`. Giới hạn: chứng minh danh sách cấu hình, không chứng minh cách AdMob SDK dùng nó trên đường truyền; log phải bật `verbose` ở fixture; APK ký debug cert.
- AppLovin: chỉ đăng ký GAID máy hiện tại khi `kDebugMode`; release phải đăng ký tay trên MAX dashboard (owner giữ nguyên, README đã ghi).
- Cảnh báo: smoke đã dùng Pixel 7 Pro và T301 dùng Samsung A50s do OPPO không kết nối (owner cho phép riêng từng lượt); không thấy Real Ad ở mọi lượt, ảnh đã xem.

## 3. Top issue CRITICAL/HIGH
Không có. Issue cao nhất là MEDIUM:
- R-01 ký trong lúc erase vẫn dùng khóa cũ: đã sửa, phát hành trong 3.7.26.
- D-01 show lỗi sau shown không arm throttle: đã sửa, phát hành trong 3.7.26.
- MED-01 hash QA không bị khóa bởi test: đã khóa bằng test và có bằng chứng từ một APK release thật (T301, giới hạn nêu ở mục 2).
- M-02 mã VIP offline dùng lại sau khi bản ghi hết hạn: chỉ tài liệu hóa theo quyết định owner.
- A7 adapter AppLovin: CHƯA XÁC MINH.

## 4. Thống kê test
- `flutter test`: **3239 pass, 0 fail** (lần chạy cuối, trên `3eac95d`). Một lần chạy trước đó có 1 test đỏ ở `api_golden_test` mà chạy riêng và chạy lại đều xanh; không tái hiện, nguyên nhân chưa xác định (đã nới timeout phòng ngừa). Số skip chưa tách riêng trong lần chạy này.
- Số file test trong `test/`: 258 (đếm trước các file mới của lượt này).
- Analyzer sạch; `release_readiness_gate.sh all` pass.
- Một lần chạy đầy đủ trước đây fail 1 test timing (`connectivity_resilience_test`); đã nới biên thời gian, file chạy 25/25 pass; nguyên nhân lần fail gốc chưa xác định.
- Coverage dòng 91.5% (11786/12883) là phép đo cũ trước các thay đổi sau; **không** phải coverage hiện tại.
- Smoke thiết bị thật (AdMob, test ad Google, không Real Ad): hosted 3.7.23/3.7.24 trên OPPO; local và hosted 3.7.25 trên Pixel 7 Pro; local 3.7.26 (path dependency) trên Pixel 7 Pro, ba test pass, FATAL 0; **chưa smoke hosted 3.7.26**; kill giữa ad bằng force-stop trên S24U (không phải `kill -9`, chưa kiểm relaunch). Mỗi lượt FATAL 0.
- Chưa chạy: AppLovin, iOS, hosted 3.7.26, 3.7.27 và 3.7.28 đã smoke pass trên TECNO (một số test không có quảng cáo fullscreen chạy không cổng focus vì game khác cướp focus).

## 5. Task trong `doc/task/`
- `todo/`: T307 (backlog LOW), T308 (kế hoạch xác minh AppLovin và iOS, cần key và máy) và T87 (CI iOS, ngoài phạm vi). T301–T306 đã đóng (`done/`; T304 K-03 đã sửa, T305 giữ đánh đổi round-49, T306 MREC đã sửa và xác nhận trên TECNO). Mỗi task mới có Prompt Loop Feature đủ 4 điều kiện kết thúc.
- Nhóm Idea/USP: không rã file (chưa có bằng chứng nhu cầu).
- Đã đóng trong vòng này: T294–T300, T293, T290 (đều ở `done/`).
- `inprogress/`: 3 file từ trước (AppLovin native QA, T256 age migration, iOS smoke), không đổi.

## 6. Liên kết
- Kho private: https://github.com/royt93/myKeyStore
- Báo cáo: `audits/applovin_admob_sdk/20261224/AUDIT_SUMMARY.md`, `ISSUES_AND_FIX_PLAN.md`, `FINAL_REPORT.md`, thư mục `evidence/`.
- Thư mục cấu hình theo packageName: `com.roy.admobwrapper/` (chứa dữ liệu nhạy cảm, không mô tả ở đây).
