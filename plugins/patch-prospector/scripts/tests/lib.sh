# shellcheck shell=bash
# Shared test helpers. A test file sources this file, calls the check functions, and ends with finish.
#
# Everything is created under $TMP, which is removed at the end.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$TESTS_DIR/../.." && pwd)"
SCRIPTS="$PLUGIN/scripts"
TMP="$(cd "$(mktemp -d)" && pwd -P)" || exit 2

# The git settings of the user must not change a result.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Tester GIT_AUTHOR_EMAIL=tester@example.invalid
export GIT_COMMITTER_NAME=Tester GIT_COMMITTER_EMAIL=tester@example.invalid

PASSED=0; FAILED=0; FINISHED=no
finish() { FINISHED=yes; }
_end() {
    rm -rf "$TMP"
    # A file that stops halfway must not look like a pass.
    [ "$FINISHED" = yes ] || { echo '  FAIL the file stopped before finish'; exit 1; }
    printf '  %s passed, %s failed\n' "$PASSED" "$FAILED"
    [ "$FAILED" -eq 0 ] && [ "$PASSED" -gt 0 ] || exit 1
}
trap _end EXIT

ok()  { PASSED=$((PASSED + 1)); }
bad() { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; shift; [ $# -eq 0 ] || printf '       %s\n' "$@"; }

# run <command...>: sets OUT, ERR and STATUS. A command that hangs is stopped after RUN_LIMIT seconds.
RUN_LIMIT=60
run() {
    STATUS=0
    OUT="$(perl -e 'alarm shift; exec @ARGV or exit 127' "$RUN_LIMIT" "$@" 2>"$TMP/.stderr" </dev/null)" || STATUS=$?
    ERR="$(cat "$TMP/.stderr")"
}
# value <KEY>: the value of a KEY=VALUE line in OUT.
value() { printf '%s\n' "$OUT" | sed -n "s/^$1=//p"; }

is()     { if [ "$2" = "$3" ]; then ok; else bad "$1" "expected: $2" "actual:   $3" "stderr:   ${ERR:-}"; fi; }
has()    { case "$3" in *"$2"*) ok ;; *) bad "$1" "missing: $2" "in: $3" ;; esac; }
has_no() { case "$3" in *"$2"*) bad "$1" "unexpected: $2" "in: $3" ;; *) ok ;; esac; }
# fails_with <name> <text>: the last run ended with status 2, printed no result, and explained why.
fails_with() {
    if [ "$STATUS" -eq 2 ] && [ -z "$OUT" ]; then has "$1" "$2" "$ERR"
    else bad "$1" "expected status 2 and no output, got status $STATUS" "output: $OUT" "stderr: $ERR"; fi
}

# commit_file <repo> <path> <text> <date>
commit_file() {
    mkdir -p "$1/$(dirname "$2")"
    printf '%s\n' "$3" > "$1/$2"
    git -C "$1" add -- "$2"
    GIT_AUTHOR_DATE="$4" GIT_COMMITTER_DATE="$4" git -C "$1" commit --quiet -m "Change $2"
}

# new_project <dir> [module_format]: a project with an upstream, a clone and a registered profile.
#   <dir>/example-org/widget.git  upstream, with the modules core/io and web
#   <dir>/seed                    clone for adding upstream commits, see upstream_commit
#   <dir>/clone                   clone of the user, on main
#   <dir>/work                    work directory
# Sets SEED, CLONE, WORK, PROFILE and LEARNINGS.
new_project() {
    local origin="$1/example-org/widget.git"
    SEED="$1/seed"; CLONE="$1/clone"; WORK="$1/work"
    PROFILE="$WORK/example-org-widget/profile.yml"
    LEARNINGS="$WORK/example-org-widget/learnings/_learnings.md"
    mkdir -p "$1/example-org" "$(dirname "$LEARNINGS")"
    git init --quiet --bare "$origin"
    git -C "$origin" symbolic-ref HEAD refs/heads/main
    git init --quiet "$SEED"
    git -C "$SEED" symbolic-ref HEAD refs/heads/main
    git -C "$SEED" remote add origin "$origin"
    commit_file "$SEED" core/io/A.java 'class A {}' '2026-01-01 00:00:00'
    commit_file "$SEED" web/B.java 'class B {}' '2026-01-02 00:00:00'
    git -C "$SEED" push --quiet origin main
    git clone --quiet --origin upstream "$origin" "$CLONE"
    cat > "$PROFILE" <<PROFILE
upstream: example-org/widget
fork_owner: tester
repo_dir: $CLONE
default_branch: main
module_format: ${2:-path}
PROFILE
    cat > "$LEARNINGS" <<'LEARNINGS'
# Learnings

## 0. Submissions

## 1. Exclusions

## 2. Calibration

## 3. Module notes

## 4. Process lessons

## 5. Saturation
LEARNINGS
}

# upstream_commit <path> <text> <date>: a new commit on upstream main that the clone does not have yet.
upstream_commit() {
    commit_file "$SEED" "$@"
    git -C "$SEED" push --quiet origin main
}

# note <section> <text>: add a line to the learnings file of the project.
note() {
    awk -v head="## $1." '{ print } index($0, head) == 1 { while ((getline line < "/dev/stdin") > 0) print line }' \
        "$LEARNINGS" > "$LEARNINGS.new" <<<"- $2" && mv "$LEARNINGS.new" "$LEARNINGS"
}

# broken_git <dir>: a git in <dir> that fails for the commands that read history.
broken_git() {
    mkdir -p "$1"
    cat > "$1/git" <<GIT
#!/usr/bin/env bash
for arg in "\$@"; do case "\$arg" in log | rev-list) echo 'fatal: simulated failure' >&2; exit 128 ;; esac; done
exec "$(command -v git)" "\$@"
GIT
    chmod +x "$1/git"
}
