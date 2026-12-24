# applovin_admob_sdk 3.7.23 — audit 2026-12-24

Commit audited: `6b2a4e3` (code = `fc5dfec`, tag v3.7.23, live on pub.dev).

## Điểm sẵn sàng: 90/100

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
- Smoke S24U (R5CX613VZBR), cùng phiên, build 3.7.23: `interstitial_ad_test`, `rewarded_interstitial_ad_test` pass; hosted 3.7.23 khởi động + 4 loại fullscreen load, FATAL 0. Không thấy Real Ad.
- Chưa chạy lại smoke trong lần audit này; số trên lấy từ lần chạy trước, cùng code.

## G4 — Issue còn mở (không có CRITICAL/HIGH)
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
