#!/usr/bin/env bash
# Prepare one run for one module.
#
#   setup.sh --work-dir <dir> --rules <rules.yml> --repo-dir <dir> [--run-id <yyyyMMddHHmmss>] <module>
#
# Prints the lines of profile.sh, then:
#   RUN_ID, RUN_DIR     the new run folder, with candidates/ and prs/
#   MODULE              module name to use in the learnings file
#   MODULE_PATH         the same module as a path in the repository
#   MODULE_SLUG         the same module as a part of a file name
#   LEARNINGS_EXCERPT   file with recent learnings, at most injection_max_bytes
#   PRIOR_CANDIDATES    file with everything already recorded about this module
#   PRIOR_CANDIDATE_DOCS  number of run documents listed in that file
#   SATURATION          ACTIVE                 not marked as searched through
#                       SATURATED-QUIET        searched through, no new commit upstream since then
#                       SATURATED-REACTIVATED  searched through, but there are new commits
#                       SATURATED-UNVERIFIED   the date of the last scan is unreadable
#                       UNKNOWN                no saturation registry
#   PENDING_PRS         pull request numbers recorded as pending
#   LEDGER_GAPS_COUNT   submitted runs without a submission record
#   LEDGER_GAPS         the latest five of them
#   ARCHIVE_DUE         yes if there are finished submissions to move to the archive
#
# Exits with 2 and a message on stderr if anything cannot be checked. It leaves no run folder then.
set -uo pipefail
PLUGIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$PLUGIN_DIR/scripts/common.sh" || exit 2
# Learnings mix languages, and some awk versions stop at bytes that are invalid in the locale.
export LC_ALL=C

WORK_DIR=""; RULES_FILE=""; REPO_ARG=""; RUN_ID=""; MODULE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --work-dir | --rules | --repo-dir | --run-id)
            [ $# -ge 2 ] || die "$1 needs a value"
            case "$1" in
                --work-dir) WORK_DIR="$2" ;;
                --rules)    RULES_FILE="$2" ;;
                --repo-dir) REPO_ARG="$2" ;;
                --run-id)
                    [[ "$2" =~ ^[0-9]{14}$ ]] || die "--run-id must be 14 digits (yyyyMMddHHmmss): '$2'"
                    RUN_ID="$2" ;;
            esac
            shift 2 ;;
        -*) die "unknown option: $1" ;;
        *)  [ -z "$MODULE" ] || die "one module per run, got '$MODULE' and '$1'"
            MODULE="$1"; shift ;;
    esac
done

load_project "$WORK_DIR" "$REPO_ARG"
[ -n "$RULES_FILE" ] || die "--rules is required"
[ -n "$MODULE" ] || die "a module is required"
command -v perl >/dev/null 2>&1 || die "perl is required"
[ -f "$LEARNINGS_FILE" ] || die "no learnings file: $LEARNINGS_FILE. Run /patch-prospector:init."
ARCHIVE_DIR="$(dirname "$LEARNINGS_FILE")/_learnings-archive"

# number <key> <default>
number() {
    local value
    value="$(conf "$1" "$2")" || return 2
    case "$value" in *[!0-9]*) printf 'ERROR: %s must be a number: %s\n' "$1" "$value" >&2; return 2 ;; esac
    printf '%s\n' "$value"
}
TAIL_LINES="$(number injection_tail_lines 15)" || exit 2
MAX_BYTES="$(number injection_max_bytes 8192)" || exit 2
LINE_MAX="$(number learnings_line_max_chars 500)" || exit 2
ARCHIVE_BYTES="$(number archive_threshold_bytes 153600)" || exit 2
MODULE_FORMAT="$(conf module_format)" || exit 2
REGISTRY="$(conf saturation_registry)" || exit 2
POLL="$(conf poll_pending_on_setup)" || exit 2

# --- Module -----------------------------------------------------------------

case "$MODULE_FORMAT" in
    gradle)
        MODULE=":$(printf '%s' "$MODULE" | tr '/' ':' | sed -e 's/^:*//' -e 's/:*$//')"
        MODULE_PATH="$(printf '%s' "${MODULE#:}" | tr ':' '/')" ;;
    path)
        MODULE="$(printf '%s' "$MODULE" | sed -e 's#^\./##' -e 's#/*$##')"
        MODULE_PATH="$MODULE" ;;
    *)  die "$PROFILE_FILE: module_format must be path or gradle: '$MODULE_FORMAT'" ;;
esac
[ -n "$MODULE_PATH" ] || die "a module is required"
MODULE_SLUG="$(printf '%s' "$MODULE_PATH" | tr '/: ' '---')"

# Older records name the same module in different ways.
LABELS=("$MODULE" "$MODULE_PATH" "${MODULE#:}" "$MODULE_SLUG")
# A last part such as "core" fits many modules. One with a hyphen is specific enough.
case "${MODULE_PATH##*/}" in *-*) LABELS+=("${MODULE_PATH##*/}") ;; esac

# --- Upstream ---------------------------------------------------------------

# Taken before the fetch, so that a commit that lands in between counts as new next time.
STARTED="$(date +%Y%m%d%H%M%S)"
REF="refs/remotes/upstream/$DEFAULT_BRANCH"
# Without a fetch, "no new commits" only means that the local copy is old.
git -C "$REPO_DIR" fetch --quiet upstream "+refs/heads/$DEFAULT_BRANCH:$REF" >&2 \
    || die "cannot fetch $DEFAULT_BRANCH from upstream in $REPO_DIR"
# A wrong path is not an error for git log. It just finds no commits.
git -C "$REPO_DIR" cat-file -e "$REF:$MODULE_PATH" 2>/dev/null \
    || die "$MODULE_PATH does not exist in upstream/$DEFAULT_BRANCH (module $MODULE)"

# --- Saturation -------------------------------------------------------------

# new_commits <yyyyMMddHHmmss>: commits on the module that reached upstream after that time.
# It compares with the mainline commit of that time. Filtering commits by date would miss a pull
# request that was written before the scan and merged after it.
new_commits() {
    local when base
    when="$(printf '%s' "$1" | sed 's/^\(....\)\(..\)\(..\)\(..\)\(..\)\(..\)$/\1-\2-\3 \4:\5:\6/')"
    base="$(git -C "$REPO_DIR" rev-list -1 --first-parent --before="$when" "$REF")" || return 2
    git -C "$REPO_DIR" rev-list --count "$REF" ${base:+"^$base"} -- "$MODULE_PATH"
}

SATURATION=UNKNOWN
if [ "$REGISTRY" = true ]; then
    if grep -q '^## 5\.' "$LEARNINGS_FILE"; then
        # If the module is listed under two names, the latest scan counts.
        RECORD="$(sect 5 "$LEARNINGS_FILE" | awk '
            BEGIN { for (i = 1; i < ARGC; i++) label[i] = "- [" ARGV[i] "]"; n = ARGC; ARGC = 1 }
            { for (i = 1; i < n; i++) if (index($0, label[i]) == 1) {
                  at = match($0, /last_scanned=[0-9]+/) ? substr($0, RSTART + 13, RLENGTH - 13) : ""
                  if (at "" >= best "") { best = at; line = $0 }
                  break
              } }
            END { print line }' "$MODULE" "$MODULE_PATH" "${MODULE#:}")" || die "cannot read $LEARNINGS_FILE"
        case "$RECORD" in
            *STATE=SATURATED*)
                LAST="$(printf '%s\n' "$RECORD" | sed -n 's/.*last_scanned=\([0-9]\{14\}\)\([^0-9].*\)\{0,1\}$/\1/p')"
                # git accepts an impossible date and silently picks another one.
                VALID='^[0-9]{4}(0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])([01][0-9]|2[0-3])[0-5][0-9][0-5][0-9]$'
                if [[ "$LAST" =~ $VALID ]]; then
                    COMMITS="$(new_commits "$LAST")" || die "git cannot count the new commits on $MODULE_PATH"
                    [ -n "$COMMITS" ] || die "git cannot count the new commits on $MODULE_PATH"
                    if [ "$COMMITS" -eq 0 ]; then SATURATION=SATURATED-QUIET
                    else SATURATION=SATURATED-REACTIVATED; fi
                else
                    SATURATION=SATURATED-UNVERIFIED
                fi ;;
            *)  SATURATION=ACTIVE ;;
        esac
    else
        warn "saturation_registry is true, but $LEARNINGS_FILE has no section 5"
    fi
fi

# --- Submission records -----------------------------------------------------

SUBMISSIONS="$(sect 0 "$LEARNINGS_FILE" | grep '^- ')"
PENDING_PRS=""
if [ "$POLL" = true ]; then
    PENDING_PRS="$(printf '%s\n' "$SUBMISSIONS" | grep -F 'status=pending' \
        | sed -n 's/^[^#]*PR=#\([0-9]\{1,\}\).*/\1/p' | sort -un | tr '\n' ' ')"
fi

# A trailing "-" on a run folder means that it was submitted.
GAPS="$({
    { printf '%s\n' "$SUBMISSIONS"; cat "$ARCHIVE_DIR"/*.md 2>/dev/null; } \
        | grep -o 'run=[0-9]*' | sed 's/^run=/recorded /'
    for dir in "$RUNS_DIR"/[0-9]*- "$RUNS_DIR"/backup/[0-9]*-; do
        [ -d "$dir" ] && printf 'submitted %s\n' "$(basename "$dir" | tr -d '-')"
    done
} | awk '$1 == "recorded" { seen[$2] = 1; next } !($2 in seen) { print $2 }' | sort -u)"
GAPS_COUNT="$(printf '%s' "$GAPS" | grep -c .)"

ARCHIVE_DUE=no
if [ "$(wc -c < "$LEARNINGS_FILE")" -gt "$ARCHIVE_BYTES" ] \
    && printf '%s\n' "$SUBMISSIONS" | grep -Eq 'status=(merged|closed)'; then ARCHIVE_DUE=yes; fi

# --- Run folder -------------------------------------------------------------

PROJECT="$(print_project "$PLUGIN_DIR/templates")" || exit 2
mkdir -p "$RUNS_DIR" "$WORKTREES_DIR" || die "cannot create $RUNS_DIR or $WORKTREES_DIR"
if [ -n "$RUN_ID" ]; then
    mkdir -p "$RUNS_DIR/$RUN_ID" || die "cannot create $RUNS_DIR/$RUN_ID"
else
    # Two runs that start in the same second must not share a folder.
    RUN_ID="$STARTED"
    while ! mkdir "$RUNS_DIR/$RUN_ID" 2>/dev/null; do
        [ -d "$RUNS_DIR/$RUN_ID" ] || die "cannot create $RUNS_DIR/$RUN_ID"
        sleep 1
        RUN_ID="$(date +%Y%m%d%H%M%S)"
    done
fi
RUN_DIR="$RUNS_DIR/$RUN_ID"
mkdir -p "$RUN_DIR/candidates" "$RUN_DIR/prs" || die "cannot create folders in $RUN_DIR"

# --- Excerpt ----------------------------------------------------------------

EXCERPT="$RUN_DIR/.learnings-excerpt-$MODULE_SLUG.md"
perl - "$LEARNINGS_FILE" "$MAX_BYTES" "$TAIL_LINES" "$LINE_MAX" "${LABELS[@]}" > "$EXCERPT" <<'PERL' \
    || die "cannot write the learnings excerpt"
use strict; use warnings;
use Encode qw(decode encode);
my ($file, $max, $tail, $line_max, @labels) = @ARGV;
my $cut = ' ...(truncated)';
my %name = (1 => 'Exclusions', 2 => 'Calibration', 3 => 'Module notes', 4 => 'Process lessons', 5 => 'Saturation');
my (%lines, $section);
open my $in, '<:raw', $file or die "$file: $!\n";
while (my $line = <$in>) {
    $line =~ s/\r?\n\z//;
    if ($line =~ /^## (\d+)\./) { $section = $1; next }
    next unless defined $section && $line =~ /^- /;
    # Promoted lessons are already in the rules. The mark often carries a note: [PROMOTED -> ...].
    next if index($line, '[PROMOTED') >= 0;
    my $own = grep { index($line, "[$_]") >= 0 } @labels;
    push @{ $lines{ $own ? 0 : $section } }, $line if $own || $name{$section};
}
sub shorten {
    my ($bytes, $limit) = @_;
    my $text = decode('UTF-8', $bytes);
    return encode('UTF-8', $text) if length($text) <= $limit;
    return encode('UTF-8', substr($text, 0, $limit - length $cut)) . $cut;
}
my @parts;
for my $n (0 .. 5) {
    my @all = @{ $lines{$n} || [] } or next;
    my @recent = map { shorten($_, $line_max) } @all > $tail ? @all[-$tail .. -1] : @all;
    my $need = 0; $need += 1 + length for @recent;
    push @parts, { title => $n ? "$n. $name{$n}" : 'This module', total => scalar @all, lines => \@recent, need => $need };
}
sub heading { sprintf "\n## %s (%d of %d lines)\n", $_[0]{title}, $_[1], $_[0]{total} }
my $head = "Recent learnings, shortened. Search $file for more; do not read all of it.\n";
my $left = $max - length $head;
$left -= length heading($_, $_->{total}) for @parts;
die "injection_max_bytes is too small: $max\n" if $left < 0;
# What was learned about this module matters most, so it can take up to half.
my @others = grep { $_->{title} ne 'This module' } @parts;
for my $own (grep { $_->{title} eq 'This module' } @parts) {
    my $half = @others ? int($left / 2) : $left;
    $own->{share} = $own->{need} < $half ? $own->{need} : $half;
    $left -= $own->{share};
}
# Sections that need little give their share to the others.
my $open = @others;
$_->{share} = $_->{need} < $left / $open ? $_->{need} : int($left / $open), $left -= $_->{share}, $open--
    for sort { $a->{need} <=> $b->{need} } @others;
print $head;
for my $part (@parts) {
    my ($room, @shown) = $part->{share};
    for my $line (reverse @{ $part->{lines} }) {
        if (1 + length $line > $room) {
            # Show at least the start of the latest line.
            last if @shown || $room < 80;
            my $text = decode('UTF-8', $line);
            chop $text while 1 + length(encode('UTF-8', $text)) + length($cut) > $room;
            $line = encode('UTF-8', $text) . $cut;
        }
        $room -= 1 + length $line;
        unshift @shown, $line;
    }
    print heading($part, scalar @shown), map { "$_\n" } @shown;
}
PERL

# --- Earlier candidates -----------------------------------------------------

# The excerpt drops old lines, so what was already tried is looked up in the full records.
PRIOR="$RUN_DIR/.prior-candidates-$MODULE_SLUG.md"
prior_learnings() {
    local file
    for file in "$ARCHIVE_DIR"/*.md; do
        [ -f "$file" ] && awk '{ print FILENAME ":" FNR ": " $0 }' "$file"
    done
    awk '/^## [0-9]+\./ { on = /^## [012]\./ } on { print FILENAME ":" FNR ": " $0 }' "$LEARNINGS_FILE"
}
{
    printf 'Earlier work on %s. Open the file for details.\n\n## Learnings\n' "$MODULE"
    prior_learnings | perl -e '
        use Encode qw(decode encode);
        while (my $line = <STDIN>) {
            chomp $line;
            next unless $line =~ /^\S.*?:\d+: - / && grep { index($line, "[$_]") >= 0 } @ARGV;
            my $text = decode("UTF-8", $line);
            $text = substr($text, 0, 400) . " ...(truncated)" if length $text > 400;
            print encode("UTF-8", $text), "\n";
        }' "${LABELS[@]}" || die "cannot search the learnings"
    printf '\n## Run documents\n'
    find "$RUNS_DIR" -type f -path '*/candidates/*.md' ! -path "$RUN_DIR/*" | sort | perl -e '
        # The Korean labels are fixed parts of the candidate template.
        while (my $path = <STDIN>) {
            chomp $path;
            open my $in, "<", $path or die "$path: $!\n";
            my @text = <$in>;
            my ($name) = $path =~ m{([^/]+)\z};
            my $hit = grep { $name =~ /(?:^|[-_])\Q$_\E[_.]/ } @ARGV;
            $hit ||= grep {
                my $label = $_;
                grep { /^\*\*변경 모듈\*\*/ && m{(?<![\w:/.-])\Q$label\E(?![\w:/-])} } @text;
            } @ARGV;
            next unless $hit;
            print "\n$path\n";
            for (@text) {
                next unless /^## (?:기여 후보|제외된 후보)/ || /^\*\*PR 제목/;
                chomp; print "  $_\n";
            }
        }' "${LABELS[@]}" || die "cannot search the run documents"
} > "$PRIOR" || exit 2
PRIOR_DOCS="$(awk '/^## Run documents$/ { on = 1; next } on && /^\// { n++ } END { print n + 0 }' "$PRIOR")"

printf '%s\n' "$PROJECT"
emit RUN_ID               "$RUN_ID"
emit RUN_DIR              "$RUN_DIR"
emit MODULE               "$MODULE"
emit MODULE_PATH          "$MODULE_PATH"
emit MODULE_SLUG          "$MODULE_SLUG"
emit LEARNINGS_EXCERPT    "$EXCERPT"
emit PRIOR_CANDIDATES     "$PRIOR"
emit PRIOR_CANDIDATE_DOCS "$PRIOR_DOCS"
emit SATURATION           "$SATURATION"
emit PENDING_PRS          "${PENDING_PRS% }"
emit LEDGER_GAPS_COUNT    "$GAPS_COUNT"
emit LEDGER_GAPS          "$(printf '%s' "$GAPS" | tail -n 5 | tr '\n' ' ' | sed 's/ *$//')"
emit ARCHIVE_DUE          "$ARCHIVE_DUE"
