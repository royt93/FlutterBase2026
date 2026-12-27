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

## Phase 2b (2026-12-27) — compileSdk 37 trial and minified-build smoke

### compileSdk 37 (scratch copy outside repo; Flutter 3.41.9, JDK 17; nothing installed into the Android SDK)
| Step | Result |
|---|---|
| Control, AGP 8.9.1, compileSdk 36 | OK (only "SDK XML version 4" warning) |
| `compileSdk = 37`, AGP 8.9.1 | FAIL `Failed to find Platform SDK with path: platforms;android-37` (installed platform is named `android-37.2`) |
| `compileSdkVersion("android-37.2")`, AGP 8.9.1 | FAIL `Unsupported value: android-37.2` — AGP 8.9.1 cannot address minor-versioned platforms |
| AGP 8.13.0 + Gradle 8.13, `compileSdk { version = release(37) { minorApiLevel = 2 } }` | app module compiles; FAIL at `:applovin_max:checkDebugAarMetadata`: plugin hardcodes `compileSdkVersion 31` (20 androidx deps need >= 34) |
| Same + `subprojects { afterEvaluate { compileSdkVersion("android-37.2") } }` override (placed before `evaluationDependsOn(":app")`) | Java/Kotlin compile passes; run ended at `:app:mergeDebugNativeLibs` with `No space left on device` → **final APK step unproven** |

Documented minimum (https://developer.android.com/build/releases/about-agp): API 37.0 needs AGP 9.1.1, 37.1 needs 9.3.1, 37.2 needs 9.4.0 (36.1 needs 8.13.0); AGP 9.x needs Gradle 9.x. So AGP 8.13 + platform 37.2 is outside the supported range. AGP 9 + Flutter 3.41.9 untested. `targetSdk 37` not built; Android 17 behaviour-change pages not fetched, so that list stays unverified.
Takeaway for 08/2027: a host needs a newer AGP/Gradle (Flutter-toolchain dependent) and an `applovin_max` workaround (its plugin Gradle script pins compileSdk 31). Not fixable inside this SDK package (pure Dart, no `android/`).

### Smoke of the minified build on TECNO (Android 14) — banner load NOT verifiable this way
- Release (R8 on) arm64 APK of the scratch copy: launches, UMP resolves (`notRequired`), AdMob initialises, Banner demo opens, `logcat -b crash` 0 FATAL, no Real Ad.
- No banner shown. Controls: (a) first-install VIP grace (24 h in release) — disabled in the copy, still no banner; (b) same build with R8 off — **also no banner**, so R8 is not the cause.
- Root cause (verbose log in copy): `_applyTestIdFootgunGuard` (`ad_manager.dart` ~3133) keeps `canRequestAds` false for the whole process in a RELEASE build that uses Google TEST ad unit IDs ("preloadBanner skipped — gate closed", "consent not granted"). By design (R45-04/R46-02). The example only has Google test IDs, so **the unmodified example cannot load ads in a release build while it uses Google test IDs**. This is an SDK guard (`_applyTestIdFootgunGuard`), not a claim that Google forbids QA with test IDs; Phase 2c later used a scratch SDK copy with the guard bypassed.
- Attempt to build a minified *profile* build (not blocked by the guard) failed in R8: `Library class android.content.res.XmlResourceParser implements program class org.xmlpull.v1.XmlPullParser` — only in the profile build type that I forced to minify in the copy; not investigated further (disk full).
- Status: "ads load after R8 shrink/obfuscate" = **CHƯA XÁC MINH**. To close: owner-approved run with real unit IDs on a registered test device, or a debug-style harness that bypasses the release guard (needs owner decision; Android guidelines in aos17.MD say keep test ads).

### Housekeeping
Throwaway app uninstalled from TECNO (`pm path` empty), `log.tag.Ads` reset, scratch `build/` dirs deleted, repo untouched. Disk is ~1.4 GB free (`~/.gradle` = 30 GB); free space before more builds.

## Phase 3 (2026-12-27) — read-only analysis, no code/build changes

### 3.1 R8 keep rules that limit shrink/obfuscate (source: `r8_evidence/configuration.txt`, release build of scratch copy)
Banned by aos17.MD (never add): `-dontobfuscate`, `-dontshrink`, `-dontoptimize`, `-keep class ** { *; }`, `-keep class kotlin.** { *; }`.

| Source (configuration.txt line) | Rule | Effect |
|---|---|---|
| `applovin-sdk-13.6.3/proguard.txt` (430) | `-keep class com.applovin.** { *; }`, `com.iab.omid.library.applovin.**`, `gms.ads.identifier.**`, `gms.appset.**`, `gms.tasks.**`, `-dontwarn com.applovin.**` | Largest: whole AppLovin package kept unrenamed (1,323 classes; 75% of `seeds.txt`) |
| `play-services-ads-25.5.0` (235), `-ads-api` (324) | `-keep public class ...ads.internal.ClientApi { <init>(); }`, `-keep class * implements MediationAdapter { public *; }`, `-keepclassmembers ... zzihc { <fields>; }`, `androidx.webkit.ProfileStore` | Narrow, needed by Google reflection/mediation |
| `user-messaging-platform-4.0.0` (557) | `-keep public class ...ump.** { public protected *; }` | Public API only, narrow |
| `webkit-1.15.0` (467), `browser`, `preference`, `window`, `work-runtime`, `fragment`, `appcompat`, `recyclerview`, `okio`, `datastore` | member/inheritance-scoped keeps | Small |
| Repo `proguard-rules.pro` (227) | only `-dontwarn com.amazon.privacypass.**` | none |

Actionable in this SDK package: **nothing**. The package is pure Dart (no `android/`, no consumer rules of its own), the heavy rule comes from the third-party AppLovin AAR, and the only legitimate lever (a host-app `-assumenosideeffects`/exclusion for AppLovin) would risk breaking MAX and is not allowed without owner approval and a device test. Host apps that use AdMob only do not pull the AppLovin keep rule (AdMob-only copy not measured; the measured copy included AppLovin). No change proposed.

### 3.2 Memory-limiter readiness
- `AdManager.didHaveMemoryPressure` (`lib/src/core/ad_manager.dart:9914-9928`) only **logs** (60 s throttle) slot states. It frees nothing and clears no image cache; no `ApplicationExitInfo`/`onTrimMemory` handling anywhere in lib.
- What the SDK holds: per-widget AdMob banner/MREC/native objects (`_bannerAdsByKey`, `_mrecAdsByKey`, `_nativeAdsByKey` in `admob_adapter.dart`, disposed with their widgets), preloaded fullscreen ads (interstitial/rewarded/app-open) kept ready, flight-recorder buffer, consent/journal data in SharedPreferences. Inline ads are already released on dispose; the main idle memory is preloaded fullscreen ads + in-RAM recorder.
- Not verified on device: real heap numbers under the Android 17 per-app memory limit (TECNO is Android 14). **CHƯA XÁC MINH.**
- Proposed minimal change (NOT applied, needs owner approval because it changes ad inventory): on memory pressure, when a fullscreen slot is `ready` and nothing is showing, dispose that preloaded ad and let the normal refill path reload it. Needs red→green tests per slot state (ready/loading/showing/cooldown) and VIP/consent gate checks. Lower-risk alternative: keep log-only and document that hosts should clear their own `imageCache`.

### 3.3 Large-screen / foldable review (lib + example)
- `MediaQuery.of(...)` in lib: `vip_redeem_screen.dart:524` (padding.top), `top_toast.dart:169` (padding.top), `banner_ad_widget.dart:198` (size.width fallback only until the widget's own constraint is measured), `mrec_ad_widget.dart:457` (size.width passed to `loadAdmobMrecIfNeeded`; whether the width affects a fixed 300x250 MREC request was not traced), and the doc comment at `banner_ad_widget.dart:170`. `MediaQuery.sizeOf` count 0. Padding reads use `.of` (rebuild on any MediaQuery change); harmless but `paddingOf`/`sizeOf` would narrow rebuilds — cosmetic.
- `LayoutBuilder` in lib: `adaptive_ad_surface.dart:115` (banner vs MREC chosen by width, so fold/unfold switches surface), `native_ad_widget.dart:789` (AppLovin custom native fallback below `kMinNativeAdAttributionSize`). Banner deliberately avoids LayoutBuilder (`banner_ad_widget.dart:173-178`, breaks VisibilityDetector) and reloads on width change after a 300 ms debounce (`_maybeCorrectAdmobWidth`, `banner_ad_widget.dart:~207`).
- No orientation lock, `SystemChrome.setPreferredOrientations` or `OrientationBuilder` in lib. Example: `SystemUiMode.edgeToEdge` (`example/lib/main.dart:101`), manifest `configChanges` includes `orientation|screenSize|smallestScreenSize|screenLayout` (`example/android/app/src/main/AndroidManifest.xml:22`) so the Activity is not recreated on fold/rotate; no `screenOrientation`/`resizeableActivity` set (default resizable on API 36+ targets).
- Known limits: bare `IndexedStack` hidden tabs (documented in README), banner/MREC in a `Row` needs bounded width (README note).
- Tests: only `test/orientation_rotation_banner_test.dart` covers resize; no foldable/split-screen/unfold test and no device with a fold available. Foldable behaviour **CHƯA XÁC MINH**.

### 3.4 Milestone status
| Milestone | Status | Evidence |
|---|---|---|
| 15/02/2027 R8 ≥25% shrink/optimize/obfuscate | Build side: R8 on, estimated shrink 61%, obfuscate 79.5% of kept (≈31% of original); DEX 26.4→7.85 MB. Play Console figures and host app: **CHƯA XÁC MINH** | Phase 2 |
| 15/02/2027 memory limiter | SDK log-only; no release path. **CHƯA XÁC MINH / not implemented** | 3.2 |
| 15/02/2027 ads still load after R8 | **CHƯA XÁC MINH** (release test-ID guard blocks smoke; R8-off control identical) | Phase 2b |
| 04/2027 foldables/large screens | code uses width-driven reloads; no device/test. **CHƯA XÁC MINH** | 3.3 |
| 04/2027 Zero-Tap Sign-In | N/A (SDK has no sign-in) | Phase 0-1 |
| 08/2027 `targetSdk 37` | Not ready: needs AGP ≥9.1.1 (docs) + `applovin_max` compileSdk 31 workaround; AGP 8.13 trial passed compile only, APK step unproven | Phase 2b |

### 3.5 Change list needing owner approval (none applied)
1. Memory-pressure release of idle preloaded fullscreen ads (tests per slot state) — optional; or document-only.
2. Optional `MediaQuery.paddingOf/sizeOf` swap (cosmetic, golden-neutral).
3. Optional foldable/resize widget test for `AdaptiveAdSurface` + banner width reload.
4. Real-ID or guard-bypassing harness to prove ad load after R8 (owner decision on test IDs).

## Phase 2c (2026-12-27) — ads load after R8 (closes the Phase 2b gap)

Forced-minify `profile` build failed in R8 (missing plugin classes; artifact of the profile build type, not a release problem). Working variant: scratch copy of the SDK (`.audit-work/aos17/sdk-copy`, outside the repo) with only the release test-ID guard check forced off, plus the scratch example app (first-install VIP grace disabled, verbose log), built as the **normal R8 release** (25.4 MB arm64, `mapping.txt` produced, same rules as Phase 2: AppLovin keep-all applies).

TECNO KJ7 (Android 14): Banner demo shows two `Test Ad` banners ("This is a 468x60 test ad"), log has `loadBanner ✅` and `banner 👁 impression` twice, `logcat -b crash` 0 FATAL, no Real Ad. Screenshot (own app only): `.audit-work/aos17/r8_evidence/smoke_banner_minified_testad.png`.

Result: **banner ads load and render after R8 shrink + obfuscate** (AdMob, test ads, Android 14). Not covered: interstitial/rewarded/app-open/native/MREC on a minified build, AppLovin path, Android 17 runtime. The guard bypass exists only in the scratch copy; the repo guard is unchanged.

## Owner-approved changes from Phase 3 (2026-12-27)
- Memory pressure: documentation only (README Known limitations); behaviour unchanged.
- Added `test/foldable_resize_ad_surfaces_test.dart` (3 widget tests, fake window 360x800 ↔ 840x800): banner reload once per settled width at the new width, resize back to same width requests nothing, `AdaptiveAdSurface` flips banner↔MREC. Mutation check: with the width-correction path and the debounce callback disabled, 2 of 3 fail. Fake window only; real foldable QA stays manual.

## Phase 4 (04/2027 foldables, state, Zero-Tap) — scan result
- Orientation/resizability: no `setPreferredOrientations`, `screenOrientation`, `resizeableActivity`, `setRequestedOrientation` or `PROPERTY_COMPAT_ALLOW_RESTRICTED_RESIZABILITY` in `lib/`, `example/lib` or the example's own `android/app/src`. Only the AppLovin AAR's `AppLovinFullscreenActivity` declares `screenOrientation="behind"` (third-party, follows the host task). **Pass.**
- State on resize: banner reload per settled width and `AdaptiveAdSurface` flip are now pinned by `foldable_resize_ad_surfaces_test.dart` (fake window). `MediaQuery.of` (4 sites; banner/MREC read width, VIP/toast read padding) and `LayoutBuilder` (2); the adaptive surface decides by width only (breakpoint 600), not width and height. Real foldable: **manual QA, CHƯA XÁC MINH**.
- Android 17 Activity-recreate/keyboard behaviour: example `MainActivity` only; **CHƯA XÁC MINH** (no Android 17 device).
- Zero-Tap Sign-In: SDK and example have no account sign-in (VIP is offline-key redemption). **N/A.**

## Phase 5 (08/2027 targetSdk 37) — scan result
- `ACCESS_LOCAL_NETWORK`: no `Socket`, `ServerSocket`, `RawDatagramSocket`, `NsdManager`, mDNS or LAN literals in SDK or example. Only network client: example `demo_crl_provider.dart` `HttpClient` to a `--dart-define` HTTPS URL (plain `http` refused unless `allowInsecureHttp`). **Not affected** (a host that talks to the LAN, such as the WiFi tester, must handle this itself).
- SMS OTP: no `RECEIVE_SMS`/`READ_SMS`/`SMS_RECEIVED`/`SmsRetriever`. **N/A.**
- Bluetooth RFCOMM: no Bluetooth code. **N/A.**
- targetSdk 37 build: see Phase 2b (needs AGP 9.x + Gradle 9.x per official table; `applovin_max` plugin pins compileSdk 31). **Not ready; final APK step unproven.**
- Small finding for owner: house-ad `Image.asset` in `banner_ad_widget.dart:1335` shows 48x48 but sets no `cacheWidth/cacheHeight`; a large host asset is decoded at full size (memory). Optional hardening, not applied.

## Phase 6 deliverable — status table (as of 2026-12-27)
| Milestone | Status | Evidence |
|---|---|---|
| 15/02/2027 R8 shrink/optimize/obfuscate >= 25% | **Measured, partly proven.** Shrink ~61%, obfuscate ~79.5% of kept classes (~31% of all), optimize not separable; estimates, not Play Console. Banner loads after R8 (TECNO, test ads). AppLovin keep-all blocks more obfuscation (host-level) | Phase 2, 2c |
| 15/02/2027 memory limiter | **Not done.** `didHaveMemoryPressure` logs only; README now says so. No `ApplicationExitInfo`, no real heap measurement | Phase 3 |
| 04/2027 foldables/state | **No blockers found; fake-window tests added.** Real foldable/Android 17 **CHƯA XÁC MINH** | Phase 4, new test |
| 04/2027 Zero-Tap | **N/A** | Phase 4 |
| 08/2027 targetSdk 37 | **Not ready** (toolchain) | Phase 2b |
| 08/2027 LAN/SMS/Bluetooth | **Not affected** in SDK/example | Phase 5 |

Files changed in the repo for aos17 (all approved): `README.md` (memory-pressure limitation), `CHANGELOG.md` (released as 3.8.0), `test/foldable_resize_ad_surfaces_test.dart` (new), this report. No `lib/` code changed. Build/test: `flutter analyze` clean, `flutter test` 3244 pass, size gate pass.

Manual QA checklist (real devices): fold/unfold with a banner and an adaptive surface on screen; keyboard after rotation on the example forms; interstitial/rewarded/app-open/native/MREC on a minified build; AppLovin path; `adb shell am memory-limiter manual 200` on an Android 17 device or emulator and check the host app's `ApplicationExitInfo` handling (host-owned).

## Release and current status (2026-12-27 update)
3.8.0 was published (tag `v3.8.0` at `a4c4329a`, SHA `e4db87600a66cfcda3e20df3fb2def81424981d5003188f672457fa6e51c755b`). This report remains a Phase 0-6 audit report, not an Android 17 certification: memory-limiter behaviour, real foldable behaviour, Android 17 runtime, and AppLovin/iOS remain **CHƯA XÁC MINH** (T308/T309). The default smoke device is now Samsung A50s (Android 11), so Android 17 behaviour still needs a suitable device.

## Update 3.8.1 to 3.8.3 (2026-12-27)
Three more PATCH releases followed 3.8.0 the same day (VIP clocks, banner/MREC/native in an unbounded-width parent). They do not change any aos17 milestone status: memory limiter, real foldables, Android 17 runtime, targetSdk 37 and AppLovin/iOS stay unverified (T308, T309). The unbounded-width fix does add a `MediaQuery.sizeOf` read to the three inline widgets' `build()`.
