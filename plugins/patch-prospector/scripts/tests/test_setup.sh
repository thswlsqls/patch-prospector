#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
setup() { run bash "$SCRIPTS/setup.sh" --work-dir "$WORK" --rules "$PLUGIN/rules.yml" --repo-dir "$CLONE" "$@"; }
# scanned <module>: record it as searched through after the first commits.
scanned() { note 5 "[$1] STATE=SATURATED last_scanned=20260201120000 | run=20260201120000"; }
NEW='2026-03-01 00:00:00'

# --- Saturation ---
new_project "$TMP/gradle" gradle
scanned :core:io
setup :core:io
is 'no new commit' SATURATED-QUIET "$(value SATURATION)"
HEAD_BEFORE="$(git -C "$CLONE" rev-parse HEAD)"
upstream_commit web/B.java 'class B { int b; }' "$NEW"
setup :core:io
is 'the checkout does not move' "$HEAD_BEFORE" "$(git -C "$CLONE" rev-parse HEAD)"
is 'new commit in another module' SATURATED-QUIET "$(value SATURATION)"
upstream_commit core/io/A.java 'class A { int a; }' "$NEW"
setup :core:io
is 'Gradle module with a new commit' SATURATED-REACTIVATED "$(value SATURATION)"
is 'Gradle address as a path' core/io "$(value MODULE_PATH)"
is 'slug' core-io "$(value MODULE_SLUG)"
setup core/io
is 'path in a Gradle project' :core:io "$(value MODULE)"
setup :web
is 'module without a record' ACTIVE "$(value SATURATION)"
setup :core:none
fails_with 'module that is not upstream' 'does not exist in upstream/main'

new_project "$TMP/path"
scanned core/io
git -C "$CLONE" checkout --quiet -b topic
upstream_commit core/io/A.java 'class A { int a; }' "$NEW"
setup core/io/
is 'new commit while another branch is checked out' SATURATED-REACTIVATED "$(value SATURATION)"
is 'the checked out branch stays' topic "$(git -C "$CLONE" symbolic-ref --short HEAD)"
is 'trailing slash' core/io "$(value MODULE)"

new_project "$TMP/broken"
scanned core/io
broken_git "$TMP/bin"
run env PATH="$TMP/bin:$PATH" bash "$SCRIPTS/setup.sh" --work-dir "$WORK" --rules "$PLUGIN/rules.yml" \
    --repo-dir "$CLONE" core/io
fails_with 'git fails while counting' 'cannot count'
[ ! -e "$(dirname "$PROFILE")/runs" ]; is 'no run folder after a failure' 0 $?
mv "$TMP/broken/example-org" "$TMP/broken/gone"
setup core/io
fails_with 'fetch fails' 'cannot fetch'

# Written before the scan, merged after it.
new_project "$TMP/merge"
scanned core/io
git -C "$SEED" checkout --quiet -b topic
commit_file "$SEED" core/io/A.java 'class A { int a; }' '2026-01-20 00:00:00'
git -C "$SEED" checkout --quiet main
GIT_COMMITTER_DATE="$NEW" git -C "$SEED" merge --quiet --no-ff -m Merge topic
git -C "$SEED" push --quiet origin main
setup core/io
is 'old commit that was merged later' SATURATED-REACTIVATED "$(value SATURATION)"

new_project "$TMP/dates"
upstream_commit core/io/A.java 'class A { int a; }' '2026-02-01 12:00:01'
note 5 '[core/io] STATE=SATURATED last_scanned=20260201120000 | run=20260201120000'
setup core/io
is 'commit one second after the scan' SATURATED-REACTIVATED "$(value SATURATION)"
for date in 20261399999999 2026020112 none; do
    note 5 "[web] STATE=SATURATED last_scanned=$date"
    setup web
    is "unreadable date $date" SATURATED-UNVERIFIED "$(value SATURATION)"
    grep -v '^- \[web\]' "$LEARNINGS" > "$TMP/l"; cp "$TMP/l" "$LEARNINGS"
done
note 5 '[web] STATE=ACTIVE last_scanned=20260301000000 note=split from [core/io]'
setup core/io
is 'another module that mentions this one' SATURATED-REACTIVATED "$(value SATURATION)"

# --- Arguments ---
new_project "$TMP/args"
RUNS="$(dirname "$PROFILE")/runs"
RUN_LIMIT=10
setup core/io --run-id;           fails_with '--run-id without a value' 'needs a value'
RUN_LIMIT=60
setup core/io --run-id '';        fails_with 'empty --run-id' '14 digits'
setup --run-id ../../20260101000000 core/io; fails_with '--run-id with ../' '14 digits'
setup --run-id ../ core/io;       fails_with '--run-id ../' '14 digits'
setup --run-id 2026010100000x core/io; fails_with '--run-id with a letter' '14 digits'
setup;                            fails_with 'no module' 'module is required'
setup core/io web;                fails_with 'two modules' 'one module per run'
setup --none core/io;             fails_with 'unknown option' 'unknown option'
[ ! -e "$RUNS" ]; is 'no folder after wrong arguments' 0 $?
setup --run-id 20260101000000 core/io
is 'given run id' "$RUNS/20260101000000" "$(value RUN_DIR)"
[ -d "$RUNS/20260101000000/candidates" ] && [ -d "$RUNS/20260101000000/prs" ]; is 'run folders' 0 $?
setup core/io; first="$(value RUN_ID)"
[[ "$first" =~ ^[0-9]{14}$ ]]; is 'generated run id' 0 $?

mv "$LEARNINGS" "$TMP/moved.md"
setup core/io; fails_with 'no learnings file' 'no learnings file'
mv "$PROFILE" "$TMP/moved.yml"
setup core/io; fails_with 'no profile' '/patch-prospector:init'

# --- Excerpt ---
new_project "$TMP/excerpt"
long="$(perl -e 'print "가나다라마바사아자차" x 60')"
for section in 1 2 3 4; do
    { for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20; do
        printf -- '- [other] s%s-n%s %s\n' "$section" "$i" "$long"; done; } > "$TMP/lines"
    awk -v head="## $section." -v add="$TMP/lines" '{ print } index($0, head) == 1 { while ((getline l < add) > 0) print l }' \
        "$LEARNINGS" > "$TMP/l"; cp "$TMP/l" "$LEARNINGS"
done
note 3 '[core/io] own-old note'
note 3 '[core/io] own-promoted [PROMOTED -> rules.yml]'
note 4 '[tag] tag-promoted [PROMOTED]'
setup core/io
EXCERPT="$(cat "$(value LEARNINGS_EXCERPT)")"
bytes="$(wc -c < "$(value LEARNINGS_EXCERPT)" | tr -d ' ')"
[ "$bytes" -le 8192 ]; is "excerpt has $bytes bytes" 0 $?
[ "$bytes" -gt 6000 ]; is "excerpt uses its room ($bytes bytes)" 0 $?
has 'old note on this module' own-old "$EXCERPT"
for section in 1 2 3 4; do has "latest line of section $section" "s$section-n20" "$EXCERPT"; done
has_no 'promoted line' promoted "$EXCERPT"
perl -MEncode -0777 -ne 'decode("UTF-8", $_, Encode::FB_CROAK)' "$(value LEARNINGS_EXCERPT)"
is 'no character is cut in half' 0 $?

# --- Earlier candidates ---
new_project "$TMP/prior"
OWN="$(dirname "$PROFILE")"
document() { mkdir -p "$(dirname "$OWN/runs/$1")"; printf '%b' "$2" > "$OWN/runs/$1"; }
document backup/20260101000000-/candidates/widget-core-io_기여_후보.md '## 기여 후보 #1\n**PR 제목**: Old fix\n'
document 20260102000000/candidates/widget-all_기여_후보.md '## 기여 후보 #1\n**변경 모듈**: `core/io`\n**PR 제목**: Named inside\n'
document 20260103000000/candidates/widget-web_기여_후보.md '## 기여 후보 #1\n**변경 모듈**: web/core/io2\n**PR 제목**: Other module\n'
note 1 '[core/io] Tried the reader | branch=fix/reader | run=20260101000000'
note 1 '[web] Tried the page | branch=fix/page | run=20260103000000'
mkdir "$OWN/learnings/_learnings-archive"
echo '- [core/io] PR=#5 status=merged run=20250101000000' > "$OWN/learnings/_learnings-archive/2025-01.md"
setup core/io
PRIOR="$(cat "$(value PRIOR_CANDIDATES)")"
has 'candidate in backup/' 'Old fix' "$PRIOR"
has 'candidate named inside the document' 'Named inside' "$PRIOR"
has 'line in the learnings' 'Tried the reader' "$PRIOR"
has 'line in the archive' 'PR=#5' "$PRIOR"
has_no 'document of another module' 'Other module' "$PRIOR"
has_no 'learnings of another module' 'Tried the page' "$PRIOR"
is 'number of documents' 2 "$(value PRIOR_CANDIDATE_DOCS)"

# --- Submission records ---
note 0 '[web] PR=#12 issue=#11 status=pending run=20260103000000 <!-- see PR=#99 -->'
note 0 '[web] PR=#7 status=closed run=20260104000000'
mkdir -p "$OWN/runs/20260103000000-" "$OWN/runs/20250101000000-" "$OWN/runs/backup/20260105000000--"
setup core/io
is 'pending pull requests' 12 "$(value PENDING_PRS)"
is 'submitted runs without a record' '20260101000000 20260105000000' "$(value LEDGER_GAPS)"
is 'number of gaps' 2 "$(value LEDGER_GAPS_COUNT)"
is 'archive not due' no "$(value ARCHIVE_DUE)"
echo 'archive_threshold_bytes: 100' >> "$PROFILE"
setup core/io
is 'archive due' yes "$(value ARCHIVE_DUE)"
is 'every output line is KEY=VALUE' '' "$(printf '%s\n' "$OUT" | grep -v '^[A-Z_]*=')"

finish
