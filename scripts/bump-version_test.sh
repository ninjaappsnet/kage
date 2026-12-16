#!/usr/bin/env bash
# Runs bump-version.sh in a throwaway repository with a throwaway SSH signing key.
# Usage: scripts/bump-version_test.sh [R1|R2|R3|R4|R5|R6|R7]  (no argument runs all)
set -uo pipefail

script_under_test="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/bump-version.sh"
filter="${1:-}"
failures=0
work=""

fail() {
  echo "  FAIL: $*"
  failures=$((failures + 1))
}

setup() {
  work="$(mktemp -d)"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_CONFIG_GLOBAL="$work/gitconfig"
  ssh-keygen -q -t ed25519 -N "" -C test -f "$work/key"
  printf 'test@example.com namespaces="git" %s\n' "$(cut -d' ' -f1,2 "$work/key.pub")" > "$work/allowed"
  git config --global user.name Test
  git config --global user.email test@example.com
  git config --global gpg.format ssh
  git config --global user.signingkey "$work/key.pub"
  git config --global gpg.ssh.allowedSignersFile "$work/allowed"
  git config --global init.defaultBranch main
  git init -q --bare "$work/remote.git"
  git init -q "$work/repo"
  mkdir -p "$work/repo/Configurations" "$work/repo/scripts"
  cp "$script_under_test" "$work/repo/scripts/bump-version.sh"
  printf 'MARKETING_VERSION = 2.1.0\nCURRENT_PROJECT_VERSION = 5\n' > "$work/repo/Configurations/Project.xcconfig"
  git -C "$work/repo" add -A
  git -C "$work/repo" commit -q -m init
  git -C "$work/repo" remote add origin "$work/remote.git"
  git -C "$work/repo" push -q origin main
  cd "$work/repo" || exit 1
}

teardown() {
  cd / || exit 1
  rm -rf "$work"
}

bump() {
  env "$@" bash scripts/bump-version.sh < /dev/null > "$work/out" 2>&1
}

retag() {
  env "$@" bash scripts/bump-version.sh --retag < /dev/null > "$work/out" 2>&1
}

add_commit() {
  echo "$1" >> notes.txt
  git add notes.txt
  git commit -q -m "$1"
}

tag_message() {
  git cat-file tag "$1" | sed '1,/^$/d' | sed '/^-----BEGIN [A-Z ]*SIGNATURE-----$/,$d'
}

tag_target() {
  git rev-list -n 1 "$1"
}

feature_release() {
  bump VERSION=2.2.0 TITLE="Active projects first" BODY="$(printf -- '- one\n- two')" || fail "setup bump failed: $(cat "$work/out")"
}

test_R1_retag_moves_the_tag_and_keeps_the_headline() {
  feature_release
  local before; before="$(tag_message v2.2.0)"
  add_commit later
  local target; target="$(git rev-parse HEAD)"
  git checkout -q HEAD~1
  retag VERSION=2.2.0 TARGET="$target" || fail "retag exited non-zero: $(cat "$work/out")"
  [ "$(tag_target v2.2.0)" = "$target" ] || fail "v2.2.0 does not point at the target"
  git tag -v v2.2.0 > /dev/null 2>&1 || fail "v2.2.0 is not a valid signed tag"
  [ "$(git tag -l --format='%(contents:subject)' v2.2.0)" = "## Active projects first" ] || fail "subject is $(git tag -l --format='%(contents:subject)' v2.2.0)"
  [ "$(tag_message v2.2.0)" = "$before" ] || fail "message changed: $(tag_message v2.2.0)"
  [ "$(git cat-file tag v2.2.0 | grep -c '^-----BEGIN [A-Z ]*SIGNATURE-----$')" = 1 ] || fail "tag carries more than one signature"
}

test_R1_retag_defaults_to_head() {
  feature_release
  add_commit later
  retag VERSION=2.2.0 || fail "retag exited non-zero: $(cat "$work/out")"
  [ "$(tag_target v2.2.0)" = "$(git rev-parse HEAD)" ] || fail "v2.2.0 does not point at HEAD"
}

test_R1_a_plain_patch_tag_stays_plain() {
  bump VERSION=2.1.1 || fail "setup patch bump failed: $(cat "$work/out")"
  add_commit later
  retag VERSION=2.1.1 || fail "retag exited non-zero: $(cat "$work/out")"
  [ "$(tag_target v2.1.1)" = "$(git rev-parse HEAD)" ] || fail "v2.1.1 does not point at HEAD"
  [ "$(tag_message v2.1.1)" = "v2.1.1" ] || fail "message is $(tag_message v2.1.1)"
}

test_R1_retag_defaults_to_a_detached_head() {
  feature_release
  add_commit later
  add_commit latest
  git checkout -q HEAD~1
  local head; head="$(git rev-parse HEAD)"
  retag VERSION=2.2.0 || fail "retag exited non-zero: $(cat "$work/out")"
  [ "$(tag_target v2.2.0)" = "$head" ] || fail "v2.2.0 is on $(tag_target v2.2.0), not the detached HEAD $head (main is $(git rev-parse main))"
}

test_R1_a_plain_patch_retag_moves_onto_the_target() {
  bump VERSION=2.1.1 || fail "setup patch bump failed: $(cat "$work/out")"
  add_commit later
  local target; target="$(git rev-parse HEAD)"
  add_commit latest
  retag VERSION=2.1.1 TARGET="$target" || fail "retag exited non-zero: $(cat "$work/out")"
  [ "$(tag_target v2.1.1)" = "$target" ] || fail "v2.1.1 is on $(tag_target v2.1.1), not the target $target"
}

test_R1_a_plain_patch_retag_is_signed() {
  bump VERSION=2.1.1 || fail "setup patch bump failed: $(cat "$work/out")"
  add_commit later
  retag VERSION=2.1.1 || fail "retag exited non-zero: $(cat "$work/out")"
  git tag -v v2.1.1 > /dev/null 2>&1 || fail "v2.1.1 is not a valid signed tag"
  [ "$(git cat-file tag v2.1.1 | grep -c '^-----BEGIN [A-Z ]*SIGNATURE-----$')" = 1 ] || fail "v2.1.1 does not carry exactly one signature"
}

test_R2_title_and_body_replace_the_headline() {
  feature_release
  add_commit later
  retag VERSION=2.2.0 TITLE="New title" BODY="new body" || fail "retag exited non-zero: $(cat "$work/out")"
  [ "$(tag_message v2.2.0)" = "$(printf '## New title\n\nnew body')" ] || fail "message is $(tag_message v2.2.0)"
}

test_R2_a_feature_release_without_a_headline_is_refused() {
  feature_release
  local old; old="$(tag_target v2.2.0)"
  git tag -f -s -m v2.2.0 v2.2.0 "$old" > /dev/null
  add_commit later
  if retag VERSION=2.2.0; then fail "retag of a headline-less 2.2.0 succeeded"; fi
  grep -q "headline" "$work/out" || fail "error does not mention the headline: $(cat "$work/out")"
  [ "$(tag_target v2.2.0)" = "$old" ] || fail "tag moved"
}

test_R2_a_lightweight_feature_tag_is_refused() {
  feature_release
  local old; old="$(tag_target v2.2.0)"
  git tag -d v2.2.0 > /dev/null
  git tag v2.2.0 "$old"
  add_commit later
  if retag VERSION=2.2.0; then fail "retag of a lightweight 2.2.0 succeeded"; fi
  [ "$(tag_target v2.2.0)" = "$old" ] || fail "tag moved"
}

test_R2_a_malformed_replacement_is_refused() {
  feature_release
  local old; old="$(tag_target v2.2.0)"
  add_commit later
  if retag VERSION=2.2.0 TITLE="Only a title"; then fail "retag with TITLE but no BODY succeeded"; fi
  [ "$(tag_target v2.2.0)" = "$old" ] || fail "tag moved"
  [ "$(git tag -l --format='%(contents:subject)' v2.2.0)" = "## Active projects first" ] || fail "headline changed"
}

test_R3_retag_needs_a_version() {
  feature_release
  local old; old="$(tag_target v2.2.0)"
  add_commit later
  if retag; then fail "retag without VERSION succeeded"; fi
  grep -q -- "--retag" "$work/out" || fail "error does not mention --retag: $(cat "$work/out")"
  [ "$(tag_target v2.2.0)" = "$old" ] || fail "tag moved"
}

test_R3_retag_needs_an_existing_tag() {
  feature_release
  add_commit later
  if retag VERSION=2.3.0; then fail "retag of a missing tag succeeded"; fi
  grep -q "v2.3.0" "$work/out" || fail "error does not name v2.3.0: $(cat "$work/out")"
  git rev-parse -q --verify refs/tags/v2.3.0 > /dev/null && fail "v2.3.0 was created"
}

test_R3_retag_never_creates_a_tag() {
  sed -i '' 's/^MARKETING_VERSION = .*/MARKETING_VERSION = 2.2.1/' Configurations/Project.xcconfig
  git commit -q -am "2.2.1 without a tag"
  if retag VERSION=2.2.1; then fail "retag of a missing v2.2.1 succeeded"; fi
  grep -q "no tag v2.2.1" "$work/out" || fail "error does not say the tag is missing: $(cat "$work/out")"
  git rev-parse -q --verify refs/tags/v2.2.1 > /dev/null && fail "v2.2.1 was created"
}

test_R3_retag_refuses_a_target_with_another_version() {
  feature_release
  local old; old="$(tag_target v2.2.0)"
  if retag VERSION=2.2.0 TARGET=HEAD~1; then fail "retag onto a 2.1.0 commit succeeded"; fi
  grep -q "2.1.0" "$work/out" || fail "error does not name the target's version: $(cat "$work/out")"
  [ "$(tag_target v2.2.0)" = "$old" ] || fail "tag moved"
}

test_R3_retag_refuses_a_target_of_another_patch_version() {
  bump VERSION=2.1.1 || fail "setup patch bump failed: $(cat "$work/out")"
  local tag_object; tag_object="$(git rev-parse refs/tags/v2.1.1)"
  if retag VERSION=2.1.1 TARGET=HEAD~1; then fail "retag of v2.1.1 onto a 2.1.0 commit succeeded"; fi
  grep -q "2.1.0" "$work/out" || fail "error does not name the target's version: $(cat "$work/out")"
  [ "$(git rev-parse refs/tags/v2.1.1)" = "$tag_object" ] || fail "tag changed"
}

test_R4_retag_changes_only_the_tag() {
  feature_release
  add_commit later
  local head; head="$(git rev-parse HEAD)"
  local config; config="$(cat Configurations/Project.xcconfig)"
  local remote; remote="$(git ls-remote origin)"
  retag VERSION=2.2.0 || fail "retag exited non-zero: $(cat "$work/out")"
  [ "$(git rev-parse HEAD)" = "$head" ] || fail "HEAD moved"
  [ "$(cat Configurations/Project.xcconfig)" = "$config" ] || fail "config changed"
  [ -z "$(git status --porcelain)" ] || fail "tree dirty: $(git status --porcelain)"
  [ "$(git ls-remote origin)" = "$remote" ] || fail "remote changed"
  [ "$(tail -n 1 "$work/out")" = "git push --force origin refs/tags/v2.2.0" ] || fail "last line is $(tail -n 1 "$work/out")"
}

test_R5_a_minor_bump_commits_and_tags_the_headline() {
  feature_release
  grep -qx "MARKETING_VERSION = 2.2.0" Configurations/Project.xcconfig || fail "config not bumped"
  [ "$(git log -1 --format=%s)" = "bump v2.2.0" ] || fail "no bump commit"
  [ "$(tag_target v2.2.0)" = "$(git rev-parse HEAD)" ] || fail "tag not on the bump commit"
  [ "$(tag_message v2.2.0)" = "$(printf '## Active projects first\n\n- one\n- two')" ] || fail "message is $(tag_message v2.2.0)"
}

test_R5_a_minor_bump_without_a_headline_leaves_the_tree_alone() {
  local head; head="$(git rev-parse HEAD)"
  if bump VERSION=2.2.0; then fail "headline-less minor bump succeeded"; fi
  [ "$(git rev-parse HEAD)" = "$head" ] || fail "HEAD moved"
  [ -z "$(git status --porcelain)" ] || fail "tree dirty"
  git rev-parse -q --verify refs/tags/v2.2.0 > /dev/null && fail "v2.2.0 was created"
}

test_R5_a_downgrade_is_refused() {
  local head; head="$(git rev-parse HEAD)"
  if bump VERSION=2.0.0 TITLE=t BODY=b; then fail "downgrade to 2.0.0 succeeded"; fi
  grep -q "must be greater" "$work/out" || fail "error is $(cat "$work/out")"
  [ "$(git rev-parse HEAD)" = "$head" ] || fail "HEAD moved"
}

test_R5_a_dirty_config_is_refused() {
  local head; head="$(git rev-parse HEAD)"
  echo "STRAY = 1" >> Configurations/Project.xcconfig
  if bump VERSION=2.2.0 TITLE=t BODY=b; then fail "bump with a dirty config succeeded"; fi
  grep -q "uncommitted changes" "$work/out" || fail "error is $(cat "$work/out")"
  [ "$(git rev-parse HEAD)" = "$head" ] || fail "HEAD moved"
}

test_R5_a_minor_bump_to_a_patch_number_still_needs_a_headline() {
  if bump VERSION=2.2.1; then fail "2.1.0 -> 2.2.1 without a headline succeeded"; fi
  git rev-parse -q --verify refs/tags/v2.2.1 > /dev/null && fail "v2.2.1 was created"
}

test_R5_a_patch_bump_gets_a_plain_tag() {
  bump VERSION=2.1.1 || fail "patch bump failed: $(cat "$work/out")"
  [ "$(tag_message v2.1.1)" = "v2.1.1" ] || fail "message is $(tag_message v2.1.1)"
}

body_needs_title="error: BODY was set without TITLE; pass TITLE=… too, or leave both unset."

test_R6_a_patch_retag_with_body_but_no_title_is_refused() {
  bump VERSION=2.1.1 TITLE="Fix" BODY="the fix" || fail "setup patch bump failed: $(cat "$work/out")"
  local tag_object; tag_object="$(git rev-parse refs/tags/v2.1.1)"
  git cat-file tag v2.1.1 > "$work/tag-before"
  add_commit later
  if retag VERSION=2.1.1 BODY="a new body"; then fail "retag with BODY but no TITLE succeeded"; fi
  grep -qxF -- "$body_needs_title" "$work/out" || fail "error is $(cat "$work/out")"
  [ "$(git rev-parse refs/tags/v2.1.1)" = "$tag_object" ] || fail "tag object changed"
  git cat-file tag v2.1.1 > "$work/tag-after"
  cmp -s "$work/tag-before" "$work/tag-after" || fail "tag message changed: $(tag_message v2.1.1)"
}

test_R6_a_plain_patch_retag_with_body_but_no_title_is_refused() {
  bump VERSION=2.1.1 || fail "setup patch bump failed: $(cat "$work/out")"
  local tag_object; tag_object="$(git rev-parse refs/tags/v2.1.1)"
  add_commit later
  if retag VERSION=2.1.1 BODY="a new body"; then fail "retag with BODY but no TITLE succeeded"; fi
  grep -qxF -- "$body_needs_title" "$work/out" || fail "error is $(cat "$work/out")"
  [ "$(git rev-parse refs/tags/v2.1.1)" = "$tag_object" ] || fail "tag object changed"
}

test_R7_a_patch_bump_with_body_but_no_title_is_refused() {
  local head; head="$(git rev-parse HEAD)"
  cp Configurations/Project.xcconfig "$work/config-before"
  if bump VERSION=2.1.1 BODY="the fix"; then fail "patch bump with BODY but no TITLE succeeded"; fi
  grep -qxF -- "$body_needs_title" "$work/out" || fail "error is $(cat "$work/out")"
  [ "$(git rev-parse HEAD)" = "$head" ] || fail "HEAD moved"
  git rev-parse -q --verify refs/tags/v2.1.1 > /dev/null && fail "v2.1.1 was created"
  cmp -s "$work/config-before" Configurations/Project.xcconfig || fail "config changed: $(cat Configurations/Project.xcconfig)"
  [ -z "$(git status --porcelain)" ] || fail "tree dirty: $(git status --porcelain)"
}

ran=0
for name in $(declare -F | awk '{print $3}' | grep '^test_' | sort); do
  case "$name" in test_"$filter"*) ;; *) continue ;; esac
  before=$failures
  echo "$name"
  setup
  "$name"
  teardown
  [ "$failures" -eq "$before" ] && echo "  ok"
  ran=$((ran + 1))
done

[ "$ran" -gt 0 ] || { echo "no tests match '$filter'"; exit 2; }
echo "$ran tests, $failures failures"
[ "$failures" -eq 0 ]
