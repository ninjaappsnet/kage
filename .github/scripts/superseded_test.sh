#!/usr/bin/env bash
# Tests for superseded.sh with stubbed gh / git. The gh stub applies the real
# --jq filter with jq, so the run filter itself is under test.
# Run: bash .github/scripts/superseded_test.sh  (needs jq locally)
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="$here/superseded.sh"
failures=0

run_case() {
  local name="$1" expected="$2" runs_json="$3" tags_out="$4" gh_fails="${5:-0}" git_fails="${6:-0}"
  local dir
  dir="$(mktemp -d)"
  mkdir -p "$dir/bin"
  printf 'MARKETING_VERSION = 2.0.0\nCURRENT_PROJECT_VERSION = 175\n' > "$dir/Project.xcconfig"
  printf '%s' "$runs_json" > "$dir/runs.json"
  printf '%s' "$tags_out" > "$dir/tags.txt"
  cat > "$dir/bin/gh" <<EOF
#!/usr/bin/env bash
[ "$gh_fails" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
filter=""
while [ \$# -gt 0 ]; do
  if [ "\$1" = "--jq" ]; then filter="\$2"; shift; fi
  shift
done
jq -r "\$filter" "$dir/runs.json"
EOF
  cat > "$dir/bin/git" <<EOF
#!/usr/bin/env bash
[ "$git_fails" = 1 ] && { echo "fatal: unable to access" >&2; exit 128; }
cat "$dir/tags.txt"
EOF
  chmod +x "$dir/bin/gh" "$dir/bin/git"
  : > "$dir/github_env"
  ( export PATH="$dir/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_RUN_NUMBER=10 GITHUB_SHA=aaa \
      GITHUB_ENV="$dir/github_env" SUPERSEDED_CONFIG="$dir/Project.xcconfig"
    bash "$script" > "$dir/out.txt" 2>&1 )
  local status=$?
  local got=false
  grep -qx 'SUPERSEDED=true' "$dir/github_env" && got=true
  if [ "$status" -ne 0 ] || [ "$got" != "$expected" ]; then
    echo "FAIL: $name (expected superseded=$expected, got $got, exit $status)"
    sed 's/^/    /' "$dir/out.txt"
    failures=$((failures + 1))
  else
    echo "ok: $name"
  fi
  rm -rf "$dir"
}

no_tag=""
other_tag=$'bbb\trefs/tags/v2.0.0\nccc\trefs/tags/v2.0.0^{}'
this_tag=$'ddd\trefs/tags/v2.0.0\naaa\trefs/tags/v2.0.0^{}'

run_case "a newer queued run supersedes" true \
  '[{"number":11,"status":"queued","conclusion":""},{"number":10,"status":"in_progress","conclusion":""}]' "$no_tag"
run_case "a newer finished run supersedes" true \
  '[{"number":12,"status":"completed","conclusion":"success"},{"number":10,"status":"in_progress","conclusion":""}]' "$other_tag"
run_case "no newer run: keep going" false \
  '[{"number":10,"status":"in_progress","conclusion":""},{"number":9,"status":"completed","conclusion":"success"}]' "$no_tag"
run_case "a newer cancelled or skipped run does not count" false \
  '[{"number":12,"status":"completed","conclusion":"cancelled"},{"number":11,"status":"completed","conclusion":"skipped"}]' "$no_tag"
run_case "a release commit never bows out" false \
  '[{"number":11,"status":"queued","conclusion":""}]' "$this_tag"
run_case "the release check failing keeps going" false \
  '[{"number":11,"status":"queued","conclusion":""}]' "$no_tag" 0 1
run_case "listing runs failing keeps going" false \
  '[]' "$no_tag" 1 0

if [ "$failures" -gt 0 ]; then
  echo "$failures failing"
  exit 1
fi
echo "all passed"
