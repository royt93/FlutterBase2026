#!/usr/bin/env bash
set -euo pipefail

stage="${1:-all}"
repo_root="$(git rev-parse --show-toplevel)"
package_dir="$repo_root/packages/ad_sdk"

_require_rg() {
  # Audit fix (post-T213) — every stage below that shells out to `rg`
  # used to let a missing binary through unnoticed. `api_check`'s bare
  # `rg -q ...` calls failed loudly under `set -e` (a confusing raw
  # "command not found", but at least a failure) — `secret_scan` was the
  # real bug: its `rg` call sat inside an `if (...)`, where `set -e` does
  # not apply, so `rg`'s exit 127 (not found) was indistinguishable from
  # "grep found nothing" and the stage reported PASSED with no scan
  # having run at all. Confirmed live on a real machine with no `rg`
  # installed: `secret_scan` printed "release gate: secret passed".
  # Checked explicitly, with a clear diagnostic, before either stage
  # touches `rg` at all.
  if ! command -v rg >/dev/null 2>&1; then
    echo 'release gate: rg (ripgrep) is required but is not installed —' \
      'install it before running this gate' >&2
    return 1
  fi
}

secret_scan() {
  _require_rg
  local files rc
  # rg exit: 0 = match (secret), 1 = no match (clean), >=2 = error. An error
  # must fail the gate, never read as "clean".
  files=$(cd "$repo_root" && git ls-files 'packages/ad_sdk/lib/**')
  _scan_secret "$files" \
    '(?i)(private[_ -]?key|vip[_ -]?(key|token|code))['"'"'"]?\s*[:=]\s*['"'"'"]?[A-Za-z0-9._-]{20,}' \
    'production source' || return 1
  # Also: long opaque keys (AppLovin SDK keys are 86 chars) and AdMob IDs that
  # are not Google's published test IDs, in example/, tool/ and the README.
  files=$(cd "$repo_root" && git ls-files 'packages/ad_sdk/example/lib/**' \
    'packages/ad_sdk/example/android/**' 'packages/ad_sdk/tool/**' 'packages/ad_sdk/README.md')
  # Excluded on purpose: README rule lines (only dashes) and the published demo
  # VIP codes (`AVP1.<payload>.<sig>`, signed by a demo-only key).
  _scan_secret "$files" '(?<!AVP1\.)(?<![A-Za-z0-9_.=-])(?!-{80})[A-Za-z0-9_-]{80,}(?<!-)(?![A-Za-z0-9_-])' 'a long opaque key in example/tool/README' || return 1
  _scan_secret "$files" 'ca-app-pub-(?!3940256099942544)[0-9]{16}' 'a non-test AdMob ID in example/tool/README' || return 1
}

# $1 files (newline list), $2 pcre2 pattern, $3 what to report.
_scan_secret() {
  local rc=0
  # Nothing to scan (e.g. a checkout without example/): clean, not an error.
  [ -n "$1" ] || return 0
  (cd "$repo_root" && printf '%s\n' "$1" | xargs -r rg -n --pcre2 "$2" >/dev/null) || rc=$?
  case $rc in
    0) echo "release gate: possible secret found: $3" >&2; return 1 ;;
    1) return 0 ;;
    *) echo "release gate: secret scan failed to run (rg exit $rc)" >&2; return 1 ;;
  esac
}

api_check() {
  _require_rg
  test -f "$package_dir/lib/applovin_admob_sdk.dart"
  rg -q "export 'src/core/ad_manager.dart';" "$package_dir/lib/applovin_admob_sdk.dart"
  rg -q "export 'src/consent/consent_fallback.dart';" "$package_dir/lib/applovin_admob_sdk.dart"
}

size_check() {
  local kb
  # Tracked files only: untracked junk (.DS_Store) must not move the gate.
  kb=$(cd "$repo_root" && git ls-files -z 'packages/ad_sdk/lib' |
    xargs -0 -r du -k | awk '{s+=$1} END{print s+0}') ||
    { echo 'release gate: could not measure lib size (a tracked file is unreadable or missing)' >&2; return 1; }
  test "$kb" -gt 0 || { echo 'release gate: no tracked files with content under lib' >&2; return 1; }
  test "$kb" -le 2048 || { echo "release gate: lib is ${kb}KB (>2048KB)" >&2; return 1; }
}

dependency_check() {
  test -f "$package_dir/pubspec.lock"
  (cd "$package_dir" && flutter pub deps --style=compact >/dev/null)
}

case "$stage" in
  secret) secret_scan ;;
  api) api_check ;;
  size) size_check ;;
  dependency) dependency_check ;;
  all) secret_scan; api_check; size_check; dependency_check ;;
  *) echo "usage: $0 {secret|api|size|dependency|all}" >&2; exit 2 ;;
esac
echo "release gate: $stage passed"
