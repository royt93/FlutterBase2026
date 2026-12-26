# T303 — Siết hai test guard dựa trên quét nguồn

- **Loại:** Enhance (test)
- **Priority:** P3 · **Severity:** LOW
- **Status:** done (2026-12-26). QA-fleet test scans every lib file against an allowlist and joins lines; print test also covers debugPrint; both test their own scan on mutated sources. Mutations on lib (multi-line gate, new lib file, bare debugPrint) went red and were restored.
- **Nguồn:** review độc lập toàn bộ diff 2026-12-26 (finding LOW)

## Bối cảnh & Vấn đề

- `test/qa_test_device_hashes_pinned_test.dart` chỉ quét 3 file (`ad_config.dart`, `admob_adapter.dart`, `ad_consent.dart`) từng dòng. Gate nhiều dòng như `if (!kReleaseMode)\n ...kQaTestDeviceHashes`, hoặc file lib mới dùng `effectiveTestDeviceIds`, không bị phát hiện.
- `test/no_unguarded_print_test.dart` coi một `kDebugMode` trong 3 dòng trước là đủ và không bắt `debugPrint`. `SafeLogger` dùng `debugPrint` vô điều kiện (hành vi cũ, chỉ chặn theo mức log).
- Cả hai chỉ là heuristic nguồn; không thay thế T301 (release APK).

## Đề xuất giải pháp

1. Quét mọi `lib/**/*.dart` cho `kQaTestDeviceHashes`/`effectiveTestDeviceIds`, gộp dòng liên tiếp trước khi kiểm gate.
2. Mở rộng test print sang `debugPrint` ngoài `safe_logger.dart`; allowlist rõ ràng.
3. Chứng minh bằng mutation (chèn gate nhiều dòng) rằng test đỏ.

## Acceptance Criteria

- [ ] Mutation gate nhiều dòng làm test pin đỏ; khôi phục thì xanh.
- [ ] Không false positive trên code hiện có.
- [ ] Không đổi code production; không đổi golden.
- [ ] `flutter analyze` sạch; `flutter test` xanh; gate `all` pass.

## Prompt Loop Feature

```markdown
Triển khai task T303. Chỉ sửa test; không đổi logic production.
Vòng lặp: viết mutation đỏ → siết test → khôi phục nguồn → chạy lại.
End Loop Criteria (đủ cả bốn mới dừng):
 a. Audit lại toàn bộ code changes, tự chấm trên thang 10 điểm.
 b. Đủ Unit Test + Widget Test + Integration Test cho mọi case liên quan (test này là unit; ghi rõ vì sao không cần widget/integration nếu không áp dụng).
 c. Smoke Test lên thiết bị thật (OPPO mặc định) có bằng chứng, không dính real ad.
 d. CHỈ KHI đúng và điểm > 9/10 mới commit và push, đồng thời chuyển file từ `todo/` sang `done/`.
Thấy Real Ad: DỪNG và hỏi owner.
```
