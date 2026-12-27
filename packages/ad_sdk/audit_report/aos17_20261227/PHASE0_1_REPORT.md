# aos17.MD — Giai đoạn 0 và 1 (2026-12-27). Chỉ đọc, chưa sửa gì.

Mọi số liệu dưới đây lấy từ file thật hoặc lệnh thật trong phiên này. Mục nào chưa có bằng chứng ghi **CHƯA XÁC MINH**, không suy đoán.

## Giai đoạn 0 — Nhận diện dự án

| Mục | Giá trị | Bằng chứng |
|---|---|---|
| Nhánh | **B (Flutter)**, nhưng package gốc là **Dart thuần, không có `android/`**. Mã Android chỉ nằm ở `example/android` | `ls packages/ad_sdk` (không có `android/`) |
| Flutter | 3.41.9 stable (revision `00b0c91f06`, 2026-04-29) | `flutter --version` |
| `compileSdk` | **36** (`flutter.compileSdkVersion`) | `FlutterExtension.kt:23`, `example/android/app/build.gradle.kts` |
| `targetSdk` | **36** (`flutter.targetSdkVersion`); manifest hợp nhất ghi 36 | `FlutterExtension.kt:34`, merged manifest |
| `minSdk` | **24** | `build.gradle.kts`, merged manifest |
| AGP / Gradle / Kotlin | **8.9.1 / 8.12 / 2.3.0**, Java 11, NDK 28.2.13676358 | `settings.gradle.kts`, `gradle-wrapper.properties` |
| R8 | Flutter Gradle plugin bật `isMinifyEnabled = true` + `isShrinkResources = true` cho release; `proguard-android-optimize.txt` | `FlutterPlugin.kt:264-267`, `build.gradle.kts` |
| Rule R8 của app | Chỉ một dòng: `-dontwarn com.amazon.privacypass.**`. Không có rule nguy hiểm | `example/android/app/proguard-rules.pro` |
| Loại app | **App thường, không phải game** (demo SDK quảng cáo, `applicationId = com.roy.admobwrapper`) | `build.gradle.kts` |
| Android SDK trên máy | Platform `android-37.2` có; **build-tools chỉ có 35 và 36**; không có emulator, system image, AVD | `ls ~/Library/Android/sdk` |
| Thiết bị | TECNO KJ7 chạy **Android 14 (API 34)**. Không có thiết bị Android 17 | `adb shell getprop` |

**Điểm quan trọng về phạm vi.** `CLAUDE.md` ghi app thật (`AdmobApplovinWrapper`, một app kiểm tra WiFi) nằm ở **repo riêng**. Ba mốc Google Play (R8/DEX, màn hình gập, `targetSdk 37`) áp cho **app đã publish**, nên phần lớn hành động ở bước sau thuộc repo đó. Repo này chỉ có SDK (Dart) và app `example/` dùng chung `applicationId` với app thật.

## Giai đoạn 1 — Ma trận rủi ro

### Nhóm 1: hiệu lực với mọi app trên Android 17 (không cần nâng `targetSdk`)

| Mục | Hiện trạng | Trạng thái |
|---|---|---|
| Memory Limiter theo RAM | SDK chỉ **log** khi có memory pressure (`ad_manager.dart:9914`), không giải phóng gì. Không có `ApplicationExitInfo`, `MemoryLimiter`, `onTrimMemory` ở đâu (lib, example, Kotlin). Không xóa `imageCache` khi app xuống nền | **CHƯA XÁC MINH** (không có Android 17) |
| Hoãn WebOTP | Không có mã OTP/đăng nhập | N/A |
| Bàn phím không tự mở lại sau xoay | `MainActivity` có `configChanges` đủ (orientation, screenSize, ...) và `adjustResize`; `VipRedeemScreen` có `TextField` | Cần QA tay |
| Hạn chế app nền phát âm thanh | SDK không phát âm thanh riêng; video quảng cáo do AdMob/AppLovin | **CHƯA XÁC MINH** |

### Nhóm 2: chỉ hiệu lực khi `targetSdk = 37`

| Mục | Hiện trạng | Trạng thái |
|---|---|---|
| `ACCESS_LOCAL_NETWORK` | Merged manifest (12 quyền) không có. `lib/` không có socket/LAN/`NsdManager`; không dùng `http`/`dio`. 11 plugin Android quét không thấy. **Nhưng host app là app kiểm tra WiFi** (repo khác) nên rủi ro thật nằm ở đó | Repo này: sạch. Host: **CHƯA XÁC MINH** |
| SMS OTP bị hoãn | Không có quyền SMS, không có mã SMS (manifest, lib, 11 plugin) | N/A |
| Khóa hướng màn hình ≥ 600dp | App và SDK không khóa hướng (`setPreferredOrientations` không có; chỉ `setEnabledSystemUIMode`). `AppLovinFullscreenActivity` khai `screenOrientation="behind"` (theo activity phía sau, không phải khóa cứng) | Sạch |
| Sửa `static final` bằng reflection | 11 plugin quét: `google_mobile_ads` chỉ `method.setAccessible(true)` (method); `webview_flutter_android` `DisplayListenerProxy` đọc trường **instance** `mGlobal`, `mDisplayListeners`. Không thấy ghi `static final`. **AAR native của AdMob/AppLovin chưa quét** | Chưa thấy vi phạm; AAR **CHƯA XÁC MINH** |
| Bluetooth RFCOMM | Không có | N/A |

### Ba mốc Google Play

| Mốc | Nội dung | Trạng thái | Lý do |
|---|---|---|---|
| **15/02/2027** (còn khoảng 7 tuần) | R8 ≥ 25% (shrink, optimize, obfuscate) và DEX | **CHƯA XÁC MINH** | Không còn artefact R8 nào: `example/build` chỉ có bản debug/profile; một build release từng chạy ở T301 (APK 61,7 MB, fixture scratch) nhưng thư mục build đã bị xóa để giải phóng đĩa và log không ghi thống kê R8, nên không có `mapping.txt`, `configuration.txt`, `r8.json` để đo. DEX bản profile (chưa minify) = 8,6 + 8,4 + 7,4 + 2,0 ≈ **26,4 MB** (4 file), vượt ngưỡng 10 MB của app thường, nên quy tắc nhiều khả năng áp dụng |
| **15/02/2027** | Bộ nhớ, `ApplicationExitInfo`, nhả cache khi nền | **Chưa đạt** (chưa có xử lý) | Nêu ở nhóm 1 |
| **04/2027** | Màn hình gập, giữ state, Zero-Tap Sign-In | Zero-Tap: **N/A** (không có đăng nhập). Gập: SDK không khóa hướng; widget banner dùng `_layoutWidth` rồi mới `MediaQuery.of(...).size.width` (`banner_ad_widget.dart:198`, `mrec_ad_widget.dart:457`); `MediaQuery.sizeOf` = 0 chỗ, `LayoutBuilder` = 2 chỗ | Cần QA tay trên màn hình lớn; không có thiết bị |
| **08/2027** | `targetSdk 37` | **Chưa sẵn sàng** | Xem các điểm bên dưới |

### Điểm cần lưu ý cho `compileSdk 37` và `targetSdk 37`

1. `compileSdk` và `targetSdk` đều lấy từ Flutter 3.41.9 (= 36). Muốn 37 phải **override trong `build.gradle.kts`** hoặc nâng Flutter. Flutter hiện cũ khoảng 8 tháng.
2. **AGP 8.9.1** là bản cũ so với API 37.2; `build-tools` 37 chưa cài. Bản AGP tối thiểu cho API 37: **chưa có bằng chứng**, phải thử build.
3. Plugin **`applovin_max 4.6.4`** có script Gradle riêng ghi `compileSdk = 31`, `minSdk = 16`, AGP `7.1.2` (cổ nhất trong 11 plugin; `google_mobile_ads` và `flutter_secure_storage` đã là 36). Chưa biết Flutter có ghi đè `compileSdk` của plugin hay không: **cần build để xác minh**.
4. Dependency pin cứng (`google_mobile_ads`, `applovin_max`, `wakelock_plus`, ...) theo `CLAUDE.md`: không được nới. Mọi nâng cấp phải qua `tool/check_pinning_wall.sh --with-builds`.

### Các rủi ro khác thấy được

- `FOREGROUND_SERVICE` và `WAKE_LOCK` có trong manifest hợp nhất (WorkManager `SystemForegroundService` không khai `foregroundServiceType`; `wakelock_plus`). Liên quan "bẫy Foreground Service" của giai đoạn 3: app **không** tự chạy foreground service, nhưng cần xác nhận WorkManager của AdMob không giữ tiến trình sống ở nền.
- 27 activity trong manifest hợp nhất (nhiều `MaxDebugger*Activity` của AppLovin): không liên quan Android 17 nhưng làm manifest lớn.
- Không có môi trường Android 17: mọi mục "kiểm chứng trên thiết bị" của giai đoạn 3 đến 6 (`adb shell am memory-limiter manual 200`, gập/mở, recreate) **hiện không thể chạy**.

## Cần bạn quyết định trước khi sang giai đoạn 2

1. **Phạm vi:** chỉ repo này (SDK + `example`) hay cả repo host `AdmobApplovinWrapper` (cần đường dẫn)?
2. **Giai đoạn 2** cần build release `example` để đo R8/DEX: ổ đĩa còn khoảng 6,4 GB, build release có thể tốn vài GB.
3. **Thử `compileSdk 37`** (rủi ro thấp, làm trước): có thể phải nâng AGP/Gradle.
4. **Môi trường Android 17:** cần máy thật hoặc tải emulator + system image (nhiều GB, đĩa đang chật).

## Phase 2 (R8/DEX measurement, 2026-12-27) — measure only, no repo change

Method: copy of `example` outside the repo (`.audit-work/aos17/r8-app`), real keystore removed, throwaway applicationId, no rule edited. Repo unchanged (verified `git status`).

| Item | Result |
|---|---|
| Build | `flutter build appbundle --release` and `apk --release --split-per-abi` exit 0, AGP 8.9.1, Gradle 8.12, task `minifyReleaseWithR8` ran |
| Size | AAB 52.25 MB; APK arm64 24.08, v7a 21.45, x86_64 25.62 MB |
| DEX | arm64: 1 file `classes.dex` 7.85 MB (profile unminified: 4 files, ~26.4 MB) → ~70% smaller, under 10 MB |
| Shrink (estimate from `usage.txt`/`mapping.txt`) | ~21,246 original classes, 13,063 removed ≈ 61% |
| Obfuscate (estimate) | 6,506 of 8,183 kept classes renamed ≈ 79.5%; ≈ 31% of all original classes |
| Optimize | not separable; no number |
| Dangerous rules | none of `-dontobfuscate/-dontshrink/-dontoptimize` (0 hits). `-keep class com.applovin.** { *; }` (configuration.txt:455, from `applovin-sdk-13.6.3/proguard.txt`) keeps 1,323 classes un-renamed; 19,251 of 25,650 `seeds.txt` lines (75%) are AppLovin |
| Repo rules | `proguard-rules.pro` only `-dontwarn com.amazon.privacypass.**` |

Conclusions:
- R8 is on and effective. The AppLovin keep-all rule is third-party, not fixable in this SDK; host apps using AppLovin inherit it. Do not "fix" with extra keep or disable rules.
- Numbers are estimates by formula, not Play Console values. 15/02/2027 milestone stays **CHƯA XÁC MINH** until Play Console reports it for the host app.
- Smoke of minified build on TECNO (Android 14): app launches, menu and Banner demo screen open, `logcat -b crash` 0 FATAL twice, no Real Ad. **Banner load on minified build NOT verified** (first screenshot showed no banner; TECNO dropped off adb twice and a USB dialog took focus, so run stopped). Needs a rerun.
- Cleanup: throwaway app uninstalled, copy's `build/` deleted. Evidence (mapping/configuration/seeds/usage + 2 own screenshots) in `.audit-work/aos17/r8_evidence/` (outside repo, mapping.txt 47 MB).
