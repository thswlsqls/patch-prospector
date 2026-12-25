#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
RID=20260301120000
# learn <input> [option...]: the input goes through printf %b, so write \t for a tab.
learn() {
    printf '%b' "$1" > "$TMP/input"; shift
    run bash -c 'input="$1"; shift; exec bash "$@" < "$input"' _ "$TMP/input" "$SCRIPTS/learn.sh" \
        --profile "$PROFILE" --rules "$PLUGIN/rules.yml" --run-id "$RID" "$@"
}
section() { ( . "$SCRIPTS/common.sh"; sect "$1" "$LEARNINGS" ) | grep '^- '; }
# result <name> <status> <appended> <updated> <rejected>
result() {
    is "$1" "status $2, appended $3, updated $4, rejected $5" \
        "status $STATUS, appended $(value APPENDED), updated $(value SATURATION_UPDATED), rejected $(value REJECTED)"
}
unchanged() { cmp -s "$TMP/before" "$LEARNINGS"; is "$1: the file is unchanged" 0 $?; }

# --- Parallel runs ---
new_project "$TMP/parallel"
printf 'learnings_file: %s\n' "$LEARNINGS" >> "$PROFILE"
reported=0
for round in 1 2 3 4 5 6 7 8 9 10; do
    for process in a b c; do
        printf '4\t[%s] note %s\n' "$round$process" 1 "$round$process" 2 "$round$process" 3 "$round$process" 4 \
            "$round$process" 5 \
            | bash "$SCRIPTS/learn.sh" --profile "$PROFILE" --rules "$PLUGIN/rules.yml" --run-id "$RID" \
                > "$TMP/out.$process" 2>&1 &
    done
    wait
    reported=$((reported + $(cat "$TMP"/out.[abc] | grep -c '^APPENDED=5$')))
done
kept="$(section 4 | sort -u | grep -c 'note [1-5]$')"
is 'three processes, ten times: every note is there' 150 "$kept"
is 'three processes, ten times: every run reports its notes' 30 "$reported"
is 'nothing is left behind' _learnings.md "$(ls -A "$(dirname "$LEARNINGS")")"

# A process that is killed while it holds the lock must not block the next one.
new_project "$TMP/killed"
folder="$(dirname "$LEARNINGS")"
perl -e 'use Fcntl ":flock"; open my $d, "<", $ARGV[0] or die; flock $d, LOCK_EX or die;
    open my $f, ">", $ARGV[1] or die; close $f; sleep 60' "$folder" "$TMP/locked" &
holder=$!
while [ ! -e "$TMP/locked" ]; do sleep 0.1; done
RUN_LIMIT=2
learn '4\tblocked\n'
is 'waits while another process holds the lock' 142 "$STATUS"
{ kill -9 "$holder"; wait "$holder"; } 2>/dev/null
RUN_LIMIT=20
learn '4\tafter the kill\n'
RUN_LIMIT=60
result 'the lock ends with its process' 0 1 0 0

# --- Sections ---
new_project "$TMP/missing"
printf '# Learnings\n\n## 0. Submissions\n\n## 4. Lessons\n- old\n' > "$LEARNINGS"
cp "$LEARNINGS" "$TMP/before"
learn '3\tnote\n'
result 'section that does not exist' 1 0 0 1
has 'section that does not exist: reason' 'has no section 3' "$ERR"
unchanged 'section that does not exist'
learn 'SAT5\tcore/io\tSATURATED\n'
result 'no saturation section' 1 0 0 1
learn '3\tlost\n4\tkept\n'
result 'one of two notes has no section' 1 1 0 1
is 'the other note is saved' "$(printf -- '- old\n- kept')" "$(section 4)"

new_project "$TMP/text"
learn '4\tregex \\d+ and \\n, path C:\\new\\table, a & b, 100% $HOME `x`\n'
result 'backslashes' 0 1 0 0
is 'backslashes stay' '- regex \d+ and \n, path C:\new\table, a & b, 100% $HOME `x`' "$(section 4)"
learn '4\tno newline at the end'
is 'last line without a newline' '- no newline at the end' "$(section 4 | tail -n 1)"
learn '4\ta\\tb\r\n'
is '\t as text, CRLF' "$(printf -- '- a\\tb')" "$(section 4 | tail -n 1)"

# --- The rest of the file ---
new_project "$TMP/keep"
printf 'intro \\d\r\n\n## 1. One\n- a \\n\n\n## 2. Two\n<!-- - [web] STATE=X -->\n\n## 3. Three\n- z\n\n## 5. Five\n- \377 bad byte' \
    > "$LEARNINGS"
chmod 640 "$LEARNINGS"
learn '2\ttwo\n1\tone\n1\tuno\n5\tfive\n'
printf 'intro \\d\r\n\n## 1. One\n- a \\n\n- one\n- uno\n\n## 2. Two\n<!-- - [web] STATE=X -->\n- two\n\n## 3. Three\n- z\n\n## 5. Five\n- \377 bad byte\n- five\n' \
    > "$TMP/before"
unchanged 'notes go to the end of each section'
is 'file mode stays' -rw-r----- "$(ls -l "$LEARNINGS" | cut -c1-10)"
mv "$LEARNINGS" "$TMP/real.md"; ln -s "$TMP/real.md" "$LEARNINGS"
learn '1\tlinked\n'
[ -L "$LEARNINGS" ] && grep -q linked "$TMP/real.md"; is 'symbolic link stays' 0 $?

# --- Submission records ---
new_project "$TMP/submission"
cp "$LEARNINGS" "$TMP/before"
learn '0\t[web] PR=#1 status=pending\n'
result 'section 0 without --submission' 1 0 0 1
unchanged 'section 0 without --submission'
learn '0\t[web] PR=#1 status=pending\n4\tlesson\n' --submission
result 'section 0 with --submission' 0 2 0 0
is 'submission record' '- [web] PR=#1 status=pending' "$(section 0)"

# --- Limits and wrong input ---
new_project "$TMP/limits"
printf 'learnings_line_max_chars: 10\n' >> "$PROFILE"
cp "$LEARNINGS" "$TMP/before"
learn '4\t가나다라마바사아자\n'
result 'eleven characters with the dash' 1 0 0 1
is 'counted as oversize' 1 "$(value REJECTED_OVERSIZE)"
unchanged 'line over the limit'
learn '4\t가나다라마바사아\n'
result 'the limit counts characters, not bytes' 0 1 0 0
cp "$LEARNINGS" "$TMP/before"
learn '6\tx\n4 x\n4\t \nSAT5\tweb\tDONE\nSAT5\tweb\n'
result 'malformed lines' 1 0 0 5
unchanged 'malformed lines'
learn '\n'
fails_with 'no notes' 'no notes on stdin'
for id in 2026 --archive ../../x; do RID="$id"; learn '4\tx\n'; fails_with "--run-id $id" '14 digits'; done
RID=20260301120000
learn '4\tx\n' --run-id
fails_with '--run-id without a value' 'needs a value'
learn '4\tx\n' --submissions
fails_with 'unknown option' 'unknown argument'
unchanged 'wrong arguments'
rm "$LEARNINGS"
learn '4\tx\n'
fails_with 'no learnings file' 'no learnings file'

# --- Saturation records ---
new_project "$TMP/saturation"
note 3 '[web] STATE=ACTIVE is how a record looks'
note 5 '[web] STATE=SATURATED last_scanned=--archive note=x | run=20260101000000'
note 5 '[web/api] STATE=ACTIVE last_scanned=20260101000000'
learn 'SAT5\tweb\tACTIVE\n'
result 'existing record' 0 0 1 0
is 'only the state and the date change' "$(printf -- '%s\n' '- [web/api] STATE=ACTIVE last_scanned=20260101000000' \
    "- [web] STATE=ACTIVE last_scanned=$RID note=x | run=20260101000000")" "$(section 5 | sort)"
is 'a note that quotes a record stays' '- [web] STATE=ACTIVE is how a record looks' "$(section 3)"
learn 'SAT5\t:core:io\tSATURATED\n3\t[:core:io] note\n'
result 'new record' 0 2 0 0
is 'new record text' "- [:core:io] STATE=SATURATED last_scanned=$RID | run=$RID" "$(section 5 | tail -n 1)"

# --- Archive ---
new_project "$TMP/archive"
archive="$(dirname "$LEARNINGS")/_learnings-archive/2026-03.md"
note 0 '[web] PR=#1 status=merged run=1'
note 0 '[web] PR=#2 status=pending run=2'
note 0 '[web] PR=#3 status=closed run=3'
note 4 '[web] PR=#1 status=merged run=1'
learn '4\tx\n'
is 'small file is not archived' no "$(value ARCHIVED)"
learn '' --archive
result 'archive without notes' 0 0 0 0
is 'archive file' "$archive" "$(value ARCHIVED)"
is 'archived records' "$(printf -- '- [web] PR=#3 status=closed run=3\n- [web] PR=#1 status=merged run=1')" "$(cat "$archive")"
is 'pending record stays' '- [web] PR=#2 status=pending run=2' "$(section 0)"
has 'the same text in another section stays' 'PR=#1 status=merged' "$(section 4)"
note 0 '[web] PR=#2 status=merged run=2'
printf 'archive_threshold_bytes: 100\n' >> "$PROFILE"
learn '4\ty\n'
result 'archive over the size limit' 0 1 0 0
is 'later records are added' 3 "$(grep -c . "$archive")"
rm -r "$(dirname "$archive")"; : > "$(dirname "$archive")"
note 0 '[web] PR=#4 status=merged run=4'
learn '4\tz\n'
result 'archive fails, but the note is saved' 1 1 0 0
has 'record that was not archived stays' 'PR=#4' "$(section 0)"

finish
