# applovin_admob_sdk 3.7.23 → 3.7.25 — audit 2026-12-24

Audit gốc: `6b2a4e3` (code = `fc5dfec`, tag v3.7.23). Cập nhật 2026-12-26: 3.7.25 đã phát hành (`0941cc9`, tag `v3.7.25`), smoke hosted trên Pixel pass; xem mục cập nhật cuối file.

## Điểm sẵn sàng: 92/100 (cập nhật sau T294-T300, MED-01)

## G1 — Keystore / secret / test device
- Git: 0 file `.jks/.keystore/.pepk/google-services/.env` đang theo dõi.
- `example/android/app/build.gradle.kts` đọc keystore qua `keystore.local.properties` -> `myKeyStore/com.roy.admobwrapper/`; thiếu thì rơi về debug signing.
- `.vip-private-key` nằm trong `.gitignore`.
- `lib/`: 0 TODO/FIXME, 0 ad unit ID thật (chỉ comment ví dụ `ad_manager.dart:521`), 0 secret hard-code.
- `kQaTestDeviceHashes` giữ nguyên (quyết định của owner).
- `example` manifest `allowBackup="true"`: chủ ý (trial anti-reinstall, quyết định của owner).

## G3 — Test (raw log: `evidence/`)
- `flutter test --coverage`: 3154 pass, 0 fail, 0 skip, exit 0.
- Coverage dòng: 11786/12883 = 91.5% (`evidence/lcov.info`).
- Smoke S24U, cùng phiên, build 3.7.23: `interstitial_ad_test`, `rewarded_interstitial_ad_test` pass; hosted 3.7.23 khởi động + 4 loại fullscreen load, FATAL 0. Không thấy Real Ad.
- Chưa chạy lại smoke trong lần audit này; số trên lấy từ lần chạy trước, cùng code.

## G4 — Finding lúc audit gốc (trạng thái hiện tại ở cuối file)
| ID | Mức | Vị trí | Vấn đề | Fix |
|---|---|---|---|---|
| M-01 | MEDIUM | `AdManager` rewarded/rewarded-interstitial dismiss | Dismiss không có tín hiệu shown thì không đếm | test + đếm theo dismiss fallback, chỉ khi có reward |
| M-02 | MEDIUM | VIP signed key | Replay được nếu toàn bộ row + provenance đã hết hạn trước khi ledger sửa | ghi nhận giới hạn, cân nhắc ledger bền |
| L-01 | LOW | `JourneyPrefetcher._lastSignalAt/_lastSignalSeq` | Map không giới hạn kích thước | LRU/cap |
| L-02 | LOW | secure signing key | Không xóa khi `clearSdkData` | thêm vào erase |
| L-03 | LOW | `recordSafetyBlock` | Không có call site | xóa hoặc nối vào |
| L-04 | LOW | consent journal | Hỏng thì tắt tới khi `clear()` thủ công | thêm đường phục hồi |
| L-05 | LOW | kill process giữa ad | Chưa thử trên máy thật | smoke kill -9 trên S24U |
| T-* | — | `doc/task/todo`: T87, T287–T290, T293 | Backlog sẵn có | giữ nguyên |

Lệnh kiểm chứng: `cd packages/ad_sdk && flutter test`; `./tool/release_readiness_gate.sh all`.

## Bổ sung (vòng 2, cây tính năng — `FEATURE_TREE.md`)
| ID | Mức | Vị trí | Vấn đề | Xử lý |
|---|---|---|---|---|
| MED-01 | MEDIUM | `config/ad_config.dart:230`, tests | Không test nào khoá danh sách 17 test device hash; xoá hash vẫn xanh | ĐÃ XỬ LÝ: `test/qa_test_device_hashes_pinned_test.dart` (count + SHA-256 + không gate theo build mode), mutation đã chứng minh đỏ |
| LOW-01 | LOW | `core/ad_manager.dart:134`, `:9893` | `print` trực tiếp, bỏ qua `AdLogLevel.none`, chạy ở release | 3.7.24 (đã publish) chỉ bọc `kDebugMode`, debug vẫn bỏ qua `AdLogLevel.none`. Đã phát hành trong 3.7.25 (`f675338`): đổi sang `SafeLogger.d/.w`, test `ad_manager_creation_log_none_test.dart` đỏ→xanh. Giới hạn: dòng cold-start chạy trước `initialize()` nên chỉ im khi host gọi `SafeLogger.configure(none)` sớm; test `none` tự gọi configure trước. Nhánh lifecycle-builder-threw không có test riêng |
| LOW-02 | LOW | `applovin_adapter.dart:890` | AppLovin chỉ đăng ký GAID máy hiện tại khi `kDebugMode` | Owner chọn giữ nguyên; README ghi rõ release không đăng ký |
| LOW-03 | LOW | `test/admob_behavioral_test.dart:1069` | Tên test ghi "7 hash", danh sách có 17 | ĐÃ SỬA (tên test) |
| LOW-04 | LOW | `core/ad_manager.dart` | 511646B, sát nhưng dưới trần 512000B | Owner chọn tiếp tục rút gọn comment khi cần, không nâng trần |

## G4 chi tiết: root cause, tác động, fix, lệnh kiểm chứng
Không có CRITICAL/HIGH. Mã giữ nguyên như đã dùng trong task (M/L/LOW/MED) để không đổi tham chiếu cũ; mức độ ghi riêng ở cột 2.

| ID | Mức | Root cause | Tác động | Fix / trạng thái | Lệnh kiểm chứng |
|---|---|---|---|---|---|
| M-01 | MEDIUM (đã rút) | Nghi ngờ: dismiss không có tín hiệu shown nên không đếm. Thực tế rewarded trả `shown:true` khi có reward | Không có lỗi chứng minh được. Ghi chú: thiếu callback shown không chứng minh quảng cáo chưa hiện | No-change (T294) | `flutter test test/fullscreen_impression_count_test.dart` |
| M-02 | MEDIUM | Mã VIP offline ký Ed25519 là khuyến mãi; bản ghi redeem hết hạn thì mã dùng lại được | Mã đã hết hạn có thể kích hoạt lại sau khi mọi row và provenance đã hết hạn | Chỉ tài liệu hóa theo quyết định owner (T295) | `flutter test test/redeemed_key_ledger_test.dart test/vip_entitlement_flow_test.dart` |
| L-01 | LOW | Chỉ `_timeToShow` có trần 100; `_lastSignalAt`/`_lastSignalSeq` tăng theo khóa động như `/item/<id>` | Bộ nhớ tăng dần trong phiên dài | Trần 100, xóa mốc cũ nhất (T296, 3.7.24) | `flutter test test/journey_prefetcher_test.dart` |
| L-02 | LOW | Khóa Ed25519 ký xuất khẩu nằm trong secure storage, không nằm trong đường `clearSdkData` | Public key giữ làm định danh ổn định theo cài đặt sau khi xóa dữ liệu | `eraseComplianceSigningKey` trong `_eraseSdkData` (T297, 3.7.24) | `flutter test test/compliance_signing_test.dart test/t200_clear_sdk_data_test.dart` |
| L-03 | LOW | `AdEventLog.recordSafetyBlock` không có call site trong `lib/` | Không có. Là API public, có trong golden và test | No-change (T298) | `flutter test test/api_golden_test.dart` |
| L-04 | LOW | `load()` ném `FormatException` khi một dòng hỏng; `initialize` tắt journal cho tới khi `clear()` | Bằng chứng consent ngừng ghi đến khi xóa thủ công | Archive blob hỏng rồi tạo journal mới (T299, 3.7.24); hardening xóa/kiểm kết quả ở 3.7.25 | `flutter test test/consent_provenance_journal_test.dart test/ad_manager_consent_provenance_test.dart` |
| L-05 | LOW | Trước 3.7.23 đếm lúc dismiss, nên process bị kill giữa ad không được đếm | Cap/CTR đếm thiếu sau kill | Đếm lúc native shown (3.7.23). S24U: force-stop để lại `daily_count=1`; chưa chứng minh relaunch và không phải `kill -9` | `flutter test test/fullscreen_impression_count_test.dart` |
| MED-01 | MEDIUM | Không có test nào khóa danh sách 17 hash QA | Xóa hash vẫn xanh, QA thiết bị có thể nhận quảng cáo thật, rủi ro invalid traffic | `qa_test_device_hashes_pinned_test.dart` (count, SHA-256, quét hình dạng nguồn); không phải test release APK | `flutter test test/qa_test_device_hashes_pinned_test.dart` |
| LOW-01 | LOW | Hai `print` trực tiếp trong `ad_manager.dart` bỏ qua `AdLogLevel` và chạy ở release | Log lộ ở release; ở debug bỏ qua mức log | 3.7.24 bọc `kDebugMode`, 3.7.25 chuyển `SafeLogger`; dòng khởi động vẫn chạy trước `initialize()` | `flutter test test/ad_manager_creation_log_none_test.dart test/no_unguarded_print_test.dart` |
| LOW-02 | LOW | AppLovin chỉ đăng ký GAID máy hiện tại khi `kDebugMode` | Release không tự đăng ký thiết bị test AppLovin, phải đăng ký tay trên MAX dashboard | Owner giữ nguyên; README ghi rõ | đọc `README.md` |
| LOW-03 | LOW | Tên test ghi "7 hash" trong khi danh sách có 17 | Gây hiểu nhầm khi đọc test | Đã sửa tên test | `flutter test test/admob_behavioral_test.dart` |
| LOW-04 | LOW | `ad_manager.dart` 511646B, trần gate 512000B | Thêm code sẽ làm gate size đỏ | Rút gọn comment khi cần, không nâng trần | `./tool/release_readiness_gate.sh size` |
| D-01 | MEDIUM | `_beginFullscreenAccounting` chỉ ghi throttle khi `shown == true`; show kết thúc bằng lỗi sau native shown gọi `account(false)` | Quảng cáo đã hiện và được đếm nhưng cooldown giữa hai quảng cáo không bắt đầu, quảng cáo kế tiếp có thể hiện ngay | Điều kiện `shown \|\| counted` (`97e1b9b`). Test đỏ trước sửa. Có trên `main`, chưa phát hành | `flutter test test/fullscreen_throw_after_shown_throttle_test.dart` |
| J-01 | LOW | Archive journal hỏng không kiểm kết quả `remove` live key/anchor | Lỗi xóa làm nhân bản blob mỗi lần khởi động, đẩy bằng chứng cũ ra khỏi archive tối đa 3 | Đã sửa ở 3.7.25 (`b47a3fd`); 2 test đỏ→xanh | `flutter test test/consent_provenance_journal_test.dart` |
| J-02 | LOW | Archive JSON hỏng bị đọc thành rỗng rồi ghi đè | Mất bằng chứng hỏng cũ | Đã sửa ở 3.7.25: giữ raw archive hỏng làm một entry | như J-01 |
| R-01 | MEDIUM | `eraseComplianceSigningKey` chỉ chờ lần mint đang chạy tại lúc gọi; lần ký đến trong lúc `delete` chưa xong vẫn đọc seed cũ | Export tạo sau khi erase bắt đầu mang public key cũ, nối được với danh tính trước khi xóa | Sửa trên `main` (chưa phát hành): ký chờ erase đang chạy (`_pendingErase`). Test đỏ trước sửa (public key trùng). Ghi chú: lần đánh giá đầu của tôi ghi "không tái hiện" là SAI vì test chưa kiểm public key; review độc lập phát hiện | `flutter test test/compliance_signing_test.dart` |

## Trạng thái các issue vòng 1 (cập nhật 2026-12-24)
M-01 = T294 no-change (earn đã set shown:true) · M-02 = T295 chỉ tài liệu · L-01 = T296 đã sửa · L-02 = T297 đã sửa · L-03 = T298 no-change (public API) · L-04 = T299 đã sửa · L-05 = T300 đã xác minh bằng force-stop trên S24U, không phải `kill -9` và chưa có bằng chứng relaunch.

## Cập nhật 3.7.25 (2026-12-26)
- Đã phát hành tag `v3.7.25` tại `0941cc9`; API pub.dev xác nhận publish `2026-12-26T04:46:16.984356Z`. SHA-256 `f57cdc1743243606623ecac1d91edbddc24e2df5bf2a5b22019b0a46b7da2e8a` khớp lockfile fixture (`source: hosted`, `version: 3.7.25`).
- Archive hardening (`b47a3fd`) đã phát hành: kiểm `remove`, xóa anchor trước journal, tránh lặp blob mới nhất sau xóa lỗi, giữ raw archive hỏng làm một entry. Hai test unit đỏ trên code cũ, xanh trên code mới; không bao phủ mọi bước lỗi hay mọi race.
- Test gần nhất trước release: 3173 pass, analyzer sạch, gate `all` pass; dry-run có 3 warning dependency đã biết. Coverage 91.5% ở G3 là phép đo cũ, không phải coverage bản 3.7.25.
- Pixel 7 Pro: smoke local và smoke hosted đều pass ba test interstitial, rewarded-interstitial, T297/T299. Hosted: 2 shown/2 dismiss interstitial, 1 shown/1 dismiss rewarded-interstitial có Coins=10; mỗi test FATAL 0. Ảnh Google test ad có nhãn “Quảng cáo thử nghiệm”.
- T297/T299 hosted xác nhận archive=1, key ký mất sau erase, archive còn sau default clear và mất sau purge. Không inject lỗi `remove` trên máy thật; không kiểm AppLovin/iOS.
- Gói hosted thử đã gỡ, host và hai gói audit cũ không bị chạm. Pixel chỉ được phép riêng các lượt này, mặc định vẫn OPPO.
- Evidence private: `evidence/pixel_local_3725/` và `evidence/pixel_hosted_3725/`, không upload logcat.
- T293 đã đóng (`82014f5`), không sửa runtime thêm.
- Sau review (2026-12-26, chưa phát hành): show kết thúc bằng lỗi sau native shown không kích throttle là lỗi thật (test đỏ→xanh), đã sửa trên `main`. Race erase key (R-01) ban đầu bị ghi nhầm là không tái hiện; sau review toàn bộ diff, test kiểm public key đỏ trên code cũ và đã sửa trên `main` (chưa phát hành). T290 đã đóng no-change; `todo/` chỉ còn T87. Giới hạn LOW-01 vẫn như bảng trên. Review không bao phủ toàn bộ diff/test/runtime; điểm 92/100 là điểm lịch sử, không phải chứng nhận độc lập bản 3.7.25.

## Review độc lập toàn bộ diff v3.7.22..HEAD (2026-12-26): 8,0/10
Không CRITICAL/HIGH. Chạy 4 test đơn lẻ. Finding: R-01 (đã sửa, xem bảng). LOW còn mở, không sửa: (1) lượt show lỗi sau shown vẫn gọi `recordFullscreenDismissed`, một lỗi hiển thị ngắn có thể được tính như đóng nhanh vào chuỗi fatigue; tên `fullscreen_throw_after_shown_throttle_test.dart` ghi "throw" nhưng test gọi `onFailedToShow`, nhánh catch `account(false)` sau shown chưa có test (fake ném trước mọi callback). (2) Dedup archive journal chỉ so blob mới nhất: cùng blob hỏng lặp lại sau một lần archive thành công sẽ bị bỏ qua. (3) Test pin hash QA chỉ quét 3 file từng dòng, không bắt gate nhiều dòng hay file lib mới. (4) `no_unguarded_print_test` không bắt `debugPrint` và coi `kDebugMode` trong 3 dòng trước là đủ; `SafeLogger` dùng `debugPrint` vô điều kiện (hành vi cũ). Không review: scenario_runner, widget/banner, tầng consent ngoài `ad_consent.dart`, đường tải AppLovin MAX, iOS, VIP.

## Cập nhật 3.7.26 (2026-12-26)
- Đã phát hành `v3.7.26` (`e437bcb`), pub.dev SHA `b8fb794ebe1450f987da1d139fe361a2cb50f863199af9e8da72134beed0800c`. Gồm D-01 (throttle sau show lỗi, lỗi sau shown không tính fatigue, theo quyết định owner) và R-01 (ký chờ erase). Test: 3197 pass, analyzer sạch, gate `all` pass.
- T302 và T303 đã đóng: bốn định dạng được test cho `onFailedToShow` và `show()` ném sau shown (đỏ khi bỏ từng fix); test hash QA quét mọi file `lib/` và nối dòng; test print thêm `debugPrint`; ba mutation thật trên `lib/` đều đỏ và đã khôi phục. Vẫn là quét văn bản, không phải bằng chứng cho build release.
- Smoke local 3.7.26 trên Pixel 7 Pro: ba test pass, FATAL 0, ảnh Google test ad. T301: APK release throwaway trên Samsung A50s (owner cho phép riêng) cho `17 total` và `testDevices=17`.
- Chưa làm: smoke hosted 3.7.26; AppLovin; iOS. Còn mở mức LOW: dedup archive journal chỉ so blob mới nhất.

## Sau 3.7.26 (2026-12-26, trên `main`, chưa phát hành)
- J-03 (LOW, đã sửa): dedup archive journal chỉ so blob mới nhất nên cùng blob hỏng lặp lại sau một lần archive thành công bị bỏ qua. Entry nay có cờ `cleared`; chỉ bỏ qua retry của lần xóa lỗi (chưa `cleared`). Test đỏ→xanh. Full suite 3198 pass, gate `all` pass (rút comment VIP clock trùng ý để giữ trần size).
- Review độc lập các vùng chưa phủ (đọc code, không chạy test; AppLovin chưa xác minh runtime): điểm VIP đường redeem/chữ ký 8/10, consent 6/10 (chỉ `ad_consent.dart` và `IabStorage.read`), banner/widget 7/10 (spot-check), tải AppLovin 6/10.
  - A-01 (MEDIUM, ĐÃ SỬA trên `main`, chưa phát hành; AppLovin chưa xác minh trên máy thật): callback load-failed fullscreen của AppLovin (`applovin_adapter.dart:1240`, `:1645`, rewarded ~`:1933`) chỉ chặn sau teardown và giữa lúc show, không chặn khi slot không còn `loading`; `AdSlot.markFailed` chạy vô điều kiện. Một failure muộn sau watchdog 30 s làm `consecutiveFailures` tăng đôi và phát event thứ hai; failure cũ khi slot `ready` đẩy slot sang cooldown và bỏ ad đã tải. AdMob đã có guard `isLoading` (3.7.22). Tôi đã đối chiếu code đúng với mô tả; chưa tái hiện bằng test.
  - C-01 (LOW–MEDIUM, chưa sửa, có thể là thiết kế round-44): khi đã có `IABTCF_TCString` do UMP ghi, `setConsent(false)` qua SDK có thể không tới MAX; `IabStorage.read` trả null khi timeout/lỗi nên SDK có thể ghi đè consent UMP bằng boolean thô.
  - Không xem: `consent_manager.dart`, `consent_fallback.dart`, toggle CCPA, `_vip_entries_store`, `_first_install_guard`, `vip_redeem_screen`, phần lớn `banner_ad_widget.dart`, mrec/native/in-feed, banner/MREC/native/init của AppLovin.
- A-01 xử lý (2026-12-26): guard `!slot.isLoading` ở ba callback load-failed fullscreen của AppLovin (App Open, interstitial, rewarded), tương tự AdMob. Bốn test mới (failure sau watchdog cho ba định dạng, failure khi slot đã `ready`) đỏ trên adapter gốc (Expected 1 Actual 2; slot `ready` bị đẩy sang cooldown), xanh sau sửa. Hai test T44 cũ bắn nhiều failure từ một lần load duy nhất, không đúng mô hình production; đã sửa để mỗi failure ứng với một lần load (`beginReload`). Banner/MREC (callback ở ~`:2288`) không đổi. Full suite 3202 pass, gate `all` pass. Chỉ chạy bằng bridge giả; chưa có key AppLovin thật nên chưa xác minh runtime.
- C-01 xử lý (2026-12-26, owner chọn giữ thiết kế round-44): xác nhận bằng test rằng khi đã có TC string, `setConsent(hasUserConsent:false)` chỉ gửi `setDoNotSell` cho AppLovin, không gửi `setHasUserConsent(false)`. Test khóa hành vi (`r44_applovin_tcf_gate_test.dart`) và README ghi rõ rút consent phải qua form UMP. Không đổi code runtime. Chưa xác minh trên AppLovin thật.

## Review phần còn lại (2026-12-26, đọc code, chưa chạy test): consent 7/10, VIP 8/10, widget 7/10
Không CRITICAL/HIGH. Chưa sửa, chờ owner chọn:
- K-01 (MEDIUM, xác suất thấp, đã đối chiếu code): `setConsentSettingsRaw` và `setConsentFallbackRaw` (`ad_preferences.dart:~273-281`) không kiểm kết quả `setString`, trong khi `_setConsentProvenanceValue` có kiểm. Ghi lỗi (đầy bộ nhớ, I/O) khi bật `doNotSell` hoặc rút consent: provider nhận giá trị mới trong phiên, sau khởi động lại đọc giá trị cũ, không báo lỗi. `clearSdkData` cũng bỏ qua kết quả `remove()`. Không có test mô phỏng ghi lỗi cho consent.
- K-02 (LOW): `ConsentSettings.decode` (`consent_settings.dart:131-138`) đưa cả blob về `unset` khi một trường sai kiểu, mất `doNotSell` và `isAgeRestrictedUser`; `clearSdkData` lại cứu từng trường.
- K-03 (LOW–MEDIUM): init lại banner/MREC thiếu điều kiện "đang ẩn do cuộn đi" (`banner_ad_widget.dart:~554-585, ~990-998`, `mrec_ad_widget.dart:~563-575`); host rebuild hoặc consent đổi có thể gửi request cho banner đang ngoài màn hình.
- K-04 (LOW, đánh đổi round-49): màn hình unmount khi quảng cáo đang hiện thì `onEarnedReward`/`onDone` bị bỏ, người dùng xem hết không nhận thưởng.
- J-04 (LOW, do chính bản sửa J-03): cờ `cleared` được ghi sau khi journal live đã xóa; nếu lần ghi đó lỗi, `loadOrRecover` ném lại `FormatException` dù phục hồi xong, journal tắt trong phiên đó (khởi động lại thì ổn).
- Không xem: phần giao diện `vip_redeem_screen.dart`, khoảng 55% `native_ad_widget.dart`, phần đầu/cuối `mrec_ad_widget.dart`, `ccpa_opt_out_strings.dart`, hầu hết test.

## Xử lý sau review phần còn lại (2026-12-26, trên `main`, chưa phát hành)
- J-04 đã sửa: ghi cờ `cleared` là best-effort; test đỏ→xanh.
- K-01 đã sửa (owner duyệt "kiểm + reload + ném lỗi"): `setConsentSettingsRaw` coi kết quả `false` là lỗi, reload cache rồi ném `StateError`, như phần provenance. Test `consent_manager_write_failure_test.dart` đỏ trên lib gốc, xanh sau sửa. Giữ thiết kế sẵn có: khi ghi lỗi `set()` ném trước khi chạm provider và cơ chế reconcile khi resume xử lý khoảng hở (test `tcf_personalisation_consent_test.dart` khóa điều này); thử áp provider trước khi ném làm test đó đỏ nên đã bỏ. `setConsentFallbackRaw` giữ nguyên vì chạy ở bootstrap, ném ở đó có thể làm hỏng khởi động. `clearSdkData` vẫn bỏ qua kết quả `remove()`. Hành vi mới với host: `setConsent` có thể ném khi bộ nhớ đầy.
- K-02 giữ nguyên (LOW). K-03 và K-04 thành task: T304 (banner/MREC init lại khi ẩn), T305 (mất reward khi unmount, chờ owner).
- Full suite 3205 pass, analyzer sạch, gate `all` pass (rút hai comment để giữ trần size).

## Review nốt các vùng còn lại (2026-12-26, đọc code, chưa chạy test): VIP redeem UI 7/10, native 8/10, MREC 7/10, `ccpa_opt_out_strings` 9/10
Không CRITICAL/HIGH. Chưa sửa, chờ owner chọn:
- L-01 (LOW–MEDIUM, đã đối chiếu code): `mrec_ad_widget.dart:127` và `banner_ad_widget.dart:358` ghi `mrecVisible`/`bannerVisible` vào flight recorder khi `visibleFraction > 0`, không kiểm tra quảng cáo đã load. Native đã sửa ở T236 (`visible = fraction > 0 && isLoaded`, `native_ad_widget.dart:552`). Khi MREC/banner còn shimmer, chuỗi bằng chứng tuân thủ có thể ghi một lượt hiển thị chưa từng tồn tại nếu sau đó không có fill. Chưa có test khẳng định nhãn `mrecVisible`/`bannerVisible` của widget.
- L-02 (LOW): `native_ad_widget.dart:339` tăng `_errorRetries` trước kiểm tra timer cũ, làm backoff retry thật chậm hơn dự kiến (tối đa 8 phút).
- L-03 (LOW): `vip_redeem_screen.dart:1308-1343` `showBuySection` mặc định `true`, vẽ giá USD cứng không bấm được và không dịch; host quên tắt sẽ hiện bảng giá thứ không bán.
- L-04 (LOW, thẩm mỹ): badge thời gian còn lại dùng `DateTime.now()` lúc build, dưới 1 giờ hiện "0 giờ", `_maskKey` thay phần sau 3 ký tự bằng hàng trăm dấu `*` với key dài.
- Không xem: phần đầu `vip_redeem_screen.dart` (1-470, gồm `_onActivate`, `_onWatchAdForVip`), `shimmer_view.dart`, `inline_ad_controller.dart`, `HouseAdSlot`, hầu hết test của các widget này.

## Xử lý K-03, L-01, L-02 (2026-12-26, trên `main`, chưa phát hành)
- K-03 (đã sửa, banner và MREC theo lựa chọn của owner): banner/MREC AdMob nằm ngoài màn hình vẫn gửi thêm 1 request khi host rebuild, consent đóng/mở lại hoặc rút cá nhân hoá. Test `banner_reinit_while_scrolled_away_test.dart` và `mrec_reinit_while_scrolled_away_test.dart` đỏ khi hoàn tác, xanh sau sửa. Cách sửa đề xuất đầu (`_lastEffectiveVisible != false`) gây hồi quy thật (5 test cũ đỏ: khi consent bị rút, widget thu về 0x0 và VisibilityDetector không báo "hiện" lại, nên lần tải lại khi consent mở bị chặn); đã đổi sang cờ `_awaitingRouteResume` chỉ đặt khi một ad AdMob còn sống bị đường ẩn hủy và chỉ `didPopNext` xóa. Phát hiện ngoài phạm vi chưa sửa: MREC chưa load, không có `houseAd`, thu về 0x0 nên cuộn về không tải lại (khác banner).
- L-01 (đã sửa): banner và MREC chỉ ghi `bannerVisible`/`mrecVisible` khi ad đã load (`visibleFraction > 0 && isLoaded`), bỏ `hidden` cho widget chưa từng visible, ghi lại khi load xong nếu đang trên màn hình, như native (T236). Test `banner_mrec_flight_recorder_preload_test.dart` đỏ khi chỉ có K-03, xanh sau sửa. Tám test T231/T241 cũ mô hình hóa hành vi cũ (ghi visible khi chưa load) nên đã cập nhật để đánh dấu `isLoaded`. Dữ liệu bằng chứng tuân thủ đổi: ít nhãn visible hơn trong thời gian shimmer.
- L-02 (đã sửa): `_errorRetries` chỉ tăng sau kiểm tra timer cũ ở `native_ad_widget.dart`; test đỏ→xanh.
- L-03, L-04 giữ nguyên, chỉ ghi nhận (`showBuySection` mặc định là quyết định sản phẩm).
- Full suite 3217 pass, analyzer sạch, gate `all` pass (rút comment `applovin_bridge.dart` để hạ một block 4KB, không nâng trần). Chưa smoke thiết bị cho K-03, L-01.

## Review đầu `vip_redeem_screen` và widget phụ (2026-12-26, đọc code, chưa chạy test): vip_redeem_screen 1-470 7/10, inline_ad_controller 9/10, shimmer_view 9/10, HouseAdSlot 8/10
Không CRITICAL/HIGH. Chưa sửa, chờ owner chọn:
- V-01 (MEDIUM, xác suất thấp, đã đối chiếu code): `_onActivate` (`vip_redeem_screen.dart:323`) không kiểm `_isProcessing.value` trước khi chạy, khác `_onWatchAdForVip` (`:372`); nút Activate bị vô hiệu bằng `enabled` nhưng `onSubmitted: (_) => _onActivate()` (`:906`) gọi thẳng. Enter hai lần nhanh khi đang redeem làm hai `redeemSignedKey` chạy cùng lúc; lệnh đầu xong tắt `_isProcessing` khi lệnh sau còn chạy; lần hai trả `alreadyUsed` và hiện snackbar "đã dùng" dù lần một thành công. Không mất dữ liệu (kid claim đồng bộ). `vip_redeem_screen_test.dart` chỉ kiểm hai lần tuần tự, không kiểm Enter đúp.
- V-02 (LOW): `showRewardedAd` ở `:381-387` không `await`, không bắt lỗi; nếu ném trước khi gọi callback thì `_isProcessing` kẹt `true` (đã có catch round-29 gọi `onEarnedReward(false)` nên chưa tái hiện).
- V-03, V-04 (LOW): hai timer chạy suốt đời màn hình (chỉ tốn pin); `shimmer_view.dart:71` không kiểm `mounted` (an toàn vì observer gỡ ở dispose).
- Không xem: `vip_redeem_screen.dart` từ dòng 480 (đã review trước), test của shimmer/inline controller, phần `banner_ad_widget.dart` ngoài `HouseAdSlot`.

## Banner cuộn về và bằng chứng thiết bị (2026-12-26, trên `main`, chưa phát hành)
- Smoke TECNO KJ7 (owner chọn) cho thấy banner AdMob không houseAd KHÔNG tải lại khi cuộn khỏi rồi về, ở cả v3.7.26 và HEAD 72ccf68 (0 request khi về, widget trống); K-03 (request thừa khi ở ngoài màn hình) và T306 (MREC) đã xác nhận trên máy: v3.7.26 có 1 request thừa và MREC không tải lại, 3.7.27 không còn request thừa và MREC tải lại đúng 1 lần.
- Giả thuyết đầu (thiếu `scheduleFrame()` trong `BannerAdWidget.didPopNext`) SAI: thêm riêng dòng đó không đổi kết quả trên máy. Nguyên nhân thật: nhánh `!allowed` không houseAd trả `SizedBox.shrink()` (0x0) nên VisibilityDetector không báo hiện lại. Sửa: khung full-width 66px khi `_awaitingRouteResume && !_goneByRouteAway` (+ `scheduleFrame()`); cùng điều kiện `!_goneByRouteAway` cho MREC.
- Điều kiện `!_goneByRouteAway` cần vì bản đầu của khung giữ chỗ làm test sẵn có (dialog mở/đóng nhanh) gửi 3 request thay vì 2: khung giữ chỗ cho VisibilityDetector báo "hiện" dù chỉ có dialog phủ lên.
- Banner: bằng chứng đỏ→xanh CHỈ từ thiết bị (evidence `tecno_banner_return_20261226` và `tecno_banner_return2_20261226`). Test widget viết cho banner xanh cả trên bản gốc (viewport 800x600 vẫn báo hiện lại dù widget 0x0) nên không đưa vào repo vì không chứng minh được gì. MREC có test widget đỏ→xanh (`mrec_never_loaded_scroll_back_test.dart`). Cần đổi harness (cuộn thật bằng `tester.drag`, viewport nhỏ) nếu muốn khóa lỗi banner bằng test.
- Full suite 3221 pass, gate `all` pass.

## Phát hành 3.7.27 (2026-12-26)
- Đã phát hành `v3.7.27` (`a43d389`), pub.dev SHA-256 `e1cc7f10ac5875677cf24197a17c6b9e978f9ca0aea712411073ca9a323e76ce`. Test 3221 pass, analyzer sạch, gate `all` pass; dry-run chỉ 3 warning dependency cũ.
- Smoke TECNO KJ7 (owner chọn): local 3.7.27 pass interstitial (2 shown/2 dismiss), rewarded interstitial (1/1, reward), `t297_t299`, `banner_ad_test`, `mrec_ad_test`, FATAL 0, ảnh Test Ad; hosted 3.7.26 pass ba test; cuộn banner/MREC xác nhận trên máy (xem mục trên).
- **Chưa làm:** smoke gói hosted 3.7.27 (TECNO mất kết nối adb giữa chừng; lượt đầu chỉ ghi nhận interstitial hiện Test Ad, không có kết luận pass/fail). Banner chưa có test widget khóa lỗi cuộn về (harness xanh cả trên code cũ). AppLovin và iOS chưa xác minh.
- Fork smoke đã xóa thư mục `build/` (tái tạo được, ~11 GB) của các fixture scratch cũ trong `.audit-work` để giải phóng đĩa (còn 119 MiB); evidence log/ảnh không bị xóa.

## Hồi quy 3.7.27 và 3.7.28 (2026-12-26)
- Smoke gói hosted 3.7.27 trên TECNO pass (interstitial 2/2/18 Back, rewarded interstitial 1/1/1, `t297_t299`, banner, MREC, cuộn: banner 1 request lúc load, 0 khi ở ngoài, 1 khi về; MREC 1 request khi về), FATAL 0, ảnh Test Ad. Lưu ý chạy: game Unity cướp focus nên hai test fullscreen chạy lại một lần; `t297_t299` (không quảng cáo, không Back) chạy không cổng focus ở lần ba.
- Review độc lập `v3.7.26..v3.7.27`: **7,5/10**, không CRITICAL/HIGH. Finding đã xử lý/kết luận:
  - **R-02 (MEDIUM, hồi quy do sửa K-01 của tôi, đã sửa trong 3.7.28):** `AdManager.setDoNotSell` sau khởi tạo, reconcile US-Privacy lúc khởi động và replay consent chờ gọi `ConsentManager` không bọc; từ 3.7.27 `setConsentSettingsRaw` ném khi kết quả ghi `false`, nên ngoại lệ bay ra trước khi opt-out CCPA tới AppLovin MAX/AdMob (AppLovin chỉ nhận qua `applyConsentToProviders`). Trước 3.7.27 kết quả `false` bị bỏ qua nên opt-out vẫn được áp. Test mới `set_do_not_sell_write_failure_test.dart` đỏ (`Bad state: consent settings write failed`) rồi xanh. Sửa: `ConsentManager.setWithOriginEnforced` (log, vẫn áp provider, không ném) dùng ở ba chỗ. Lần đầu tôi chèn nhầm vị trí làm `@internal` gắn sang phương thức mới và lộ `setWithOrigin` ra API công khai; golden API bắt được, đã sửa. Dòng CHANGELOG 3.7.27 "hosts that call `setConsent` should handle the error" sai (`AdManager.setConsent` không ném); đã đính chính trong 3.7.28.
  - **L-01 còn khoảng hở khi reload (nghi, KHÔNG tái hiện):** hai test guard (banner, MREC) xanh trên code hiện tại và code cũ: khi notifier `isLoaded` bị thay, recorder vẫn ghi hidden rồi visible, vì VisibilityDetector bắn lại khi kích thước đổi. Không sửa code; chỉ giữ test làm guard. Kịch bản trang tĩnh không đổi kích thước chưa kiểm.
  - **Khung `width: double.infinity` ném trong `Row` (không phải hồi quy):** banner và MREC đặt đơn lẻ trong `Row` đã ném `BoxConstraints forces an infinite width` từ v3.7.26 (shimmer có sẵn); `Row` chưa được hỗ trợ. Tôi thử `LayoutBuilder` rồi hoàn tác vì không chứng minh được lợi ích.
- Test banner cuộn về (`banner_never_loaded_scroll_back_test.dart`): đỏ trên `72ccf68` (0 request khi về), xanh trên cây hiện tại; chỉ lộ khi banner ở ngoài màn hình từ khoảng 1 giây và VisibilityDetector dùng khoảng dò 500 ms mặc định.
- Full suite 3228 pass, gate `all` pass, golden API khớp.

## Phát hành 3.7.28 và K-02 (2026-12-26/27)
- Đã phát hành `v3.7.28` (`fe9e10f`), pub.dev SHA-256 `d58032bd27b0f8652809094304ce63a581e802b43cc9708f96ae4ba9877a121b`. Gói đồng nhất với tag (cây hiện tại chỉ hơn tag file task không nằm trong gói). Sửa R-02 (xem mục trước).
- Smoke TECNO KJ7: local 3.7.28 và hosted 3.7.28 (lock hosted, SHA khớp API) pass interstitial 2/2/18 Back, rewarded interstitial 1/1/1 Back, `t297_t299`, banner, MREC, cuộn (banner 1 request lúc load, 0 khi ở ngoài, 1 khi về; MREC 1 khi về), FATAL 0, ảnh Test Ad, không Real Ad. Game Unity cướp focus nhiều lần: test fullscreen có Back chạy lại một lần; test không có quảng cáo fullscreen và không gửi Back (`t297_t299`, banner, MREC, cuộn) được chạy không cổng focus khi bị cản liên tục.
- **K-02 đã sửa trên `main`, chưa phát hành** (owner chọn): `ConsentSettings.fromJson` đọc từng trường theo kiểu, một trường sai kiểu chỉ mất chính nó, không còn làm rơi `doNotSell`/`isAgeRestrictedUser` (trước đó blob `{"isAgeRestrictedUser":true,"doNotSell":"true"}` mất cờ COPPA). `consent_settings_decode_fields_test.dart`: 3 ca đỏ trên bản gốc, xanh sau sửa; các ca null/rỗng/không phải object/cụt vẫn về `unset`. Full suite 3234 pass, gate `all` pass.
- Task mới: T307 (backlog LOW), T308 (kế hoạch xác minh AppLovin và iOS, cần key AppLovin QA và máy iOS do owner cung cấp). AppLovin và iOS vẫn CHƯA XÁC MINH trên máy thật.

## T307 và flake `api_golden_test` (2026-12-27, trên `main`, chưa phát hành)
- **L-03 đã sửa (owner chọn):** `VipRedeemScreen.showBuySection` mặc định `false` (trước: `true`, bảng giá USD cứng không bấm được, không dịch). Đây là thay đổi hành vi của API công khai: golden đổi đúng một dòng, CHANGELOG `[Unreleased]` ghi rõ host cần `showBuySection: true` để giữ bảng. Cần quyết định bump (MINOR 3.8.0 theo chính sách SemVer của README) khi phát hành. Test mặc định ẩn đỏ→xanh.
- **V-04 đã sửa:** badge dưới 1 giờ hiện "1 hours left" (không còn "0 hours left"), mask key giới hạn 12 dấu `*`; 2 test đỏ→xanh.
- **V-02 không tái hiện, không sửa:** mọi nhánh của `showRewardedAd` đều gọi `onEarnedReward`, không có đường nào để làm nó ném trước callback từ test; thêm try/catch là xử lý tình huống không thể xảy ra.
- **Row:** banner/MREC cần cha có chiều rộng giới hạn; ghi vào README, không sửa code.
- **Flake `api_golden_test` (đính chính 2026-12-27): nguyên nhân CHƯA xác định.** Đo riêng: 5/5 pass khi máy rảnh (~18 s) và 3/3 pass khi 16 vòng lặp bận (~68 s, chậm ~3,7 lần). Tôi từng ghi nguyên nhân là hết thời gian vì test đầu chạy ~2 phút trong full suite; bằng chứng đó KHÔNG đáng tin vì 16 vòng lặp bận của chính tôi bị bỏ mồ côi chạy hơn một giờ (`kill $PIDS` trong shell con không dừng được chúng, load trung bình lên ~41), nên các lần full suite sau đó bị nhiễu, và còn gây hai lần đỏ giả ở `connectivity_refill_test` (pass 6/6 sau khi dừng vòng lặp). Lần đỏ gốc (04:17) trùng lúc một fork build Gradle. Việc nới trần timeout lên 5 phút chỉ là biện pháp phòng ngừa, không phải sửa nguyên nhân đã chứng minh.
- Full suite 3237 pass, analyzer sạch, gate `all` pass.

## Sau T307: K-02, L-03, V-04, LOW-01, L-01 trang tĩnh (2026-12-27, trên `main`, chưa phát hành)
- Review độc lập diff `v3.7.28..HEAD`: **7,5/10**, không CRITICAL/HIGH, khuyến nghị MINOR (3.8.0). Finding: (1) V-04 mới sửa hero, hàng entry vẫn "0 hours left" và test khớp nguyên chuỗi nên không thấy: **đã sửa** (`remainingHours(hoursLeft < 1 ? 1 : ...)`), test siết bằng `textContaining` đỏ→xanh; (2) K-02 làm decode dễ dãi hơn: `{"hasUserConsent":true,"hasBeenAsked":true,"isAgeRestrictedUser":1}` giữ consent và đã hỏi, COPPA thành `false` (trước: cả blob về `unset`, SDK hỏi lại); mọi bản SDK từ v2.0.0 ghi bool nên chỉ xảy ra khi dữ liệu hỏng hoặc sửa tay; owner đã chốt fail-closed: cờ COPPA có mặt nhưng không phải bool = `true`, kể cả khi xóa dữ liệu (phát hành 3.8.0); (3) "1 hours left" sai ngữ pháp tiếng Anh, và entry đã hết hạn chưa purge hiện "1" thay vì "0"; (4) L-03 chọn MINOR.
- **L-01 trang tĩnh tái hiện được** (banner `got [bannerVisible]`, MREC `got [mrecVisible]` khi widget có kích thước cố định và notifier `isLoaded` bị thay): đã sửa (đăng ký lại `_subscribeIsLoaded` sau mỗi `_initBanner`/`_initMrec`, hoãn sang khung kế vì đăng ký ngay làm test personalisation đỏ; đóng khoảng visible trước khi dispose ở hai đường reload). `banner_mrec_recorder_static_reload_test.dart` đỏ→xanh.
- **LOW-01 (dòng khởi động) đã sửa:** log "singleton CREATED" chuyển từ constructor sang ngay sau `SafeLogger.configure` trong `initialize()` (cờ `_creationLogged`); `AdConfig.logLevel = none` một mình giờ đủ để im. Test `none` đỏ→xanh. Hệ quả: dòng không còn xuất hiện nếu host chỉ chạm `AdManager()` mà chưa `initialize()`, hoặc `initialize()` ném trước điểm đó.
- Full suite 3239 pass, gate `all` pass.


## Phát hành 3.8.0 và đối chiếu trạng thái (2026-12-27)
Các mục có ghi "trên `main`, chưa phát hành" ở trên là trạng thái lịch sử tại thời điểm ghi. Hiện tại D-01 và R-01 đã phát hành trong 3.7.26; A-01, K-01, K-03/L-01 và các mục T306 trong 3.7.27; R-02 trong 3.7.28; K-02, L-03, V-04, L-01 trang tĩnh và LOW-01 trong 3.8.0 (tag `v3.8.0` tại `a4c4329a`, SHA `e4db87600a66cfcda3e20df3fb2def81424981d5003188f672457fa6e51c755b`).

K-02 owner đã chốt: cờ COPPA có mặt nhưng không phải bool đọc là `true`, kể cả khi `clearSdkData`; cờ vắng vẫn `false`. Review độc lập `v3.7.28..v3.8.0` không tìm thấy regression correctness mới đã kiểm chứng, nhưng chỉ đọc source/diff, không chạy lại test và không bao phủ mọi nhánh native.

`todo/` hiện có T307 (V-03, sửa Row ở nguồn, badge dùng `DateTime.now()` lúc build), T308 (AppLovin/iOS), T309 (Android 17/máy gập/bộ nhớ) và T87 (ngoài phạm vi). Hosted 3.8.0 trên Samsung A50s Android 11 đạt 5 suite AdMob test ad; bằng chứng sạch tại myKeyStore `c5be132`. Điểm lịch sử 92/100 và 8,0/10 không được cập nhật hoặc dùng làm chứng nhận cho 3.8.0.
