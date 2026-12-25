#!/usr/bin/env bash
# Check the drafts of one run and the commits of their branch. It changes nothing.
#
#   lint.sh --rules <rules.yml> --profile <profile.yml> [--draft <file>] [--final] <run-dir> <branch>
#
#   --draft   check only this file in prs/ or issues/. Use it when the run has more than one branch.
#   --final   right before submission: the issue number must be filled in
#
# Prints the lines below, then either OK or one line per problem:
#   CHECKED=<file>       one line per checked draft
#   INJECTION_QUOTES     candidate documents of the run with a long quote next to a GitHub link
#   INJECTION_BASELINE   the number that is accepted, from _injection-baseline.txt in the runs folder
#   VIOLATION <check>|<file or commit>|<fact>
#
# Exits with 0 for OK and 1 for violations. If anything cannot be checked, it exits with 2, prints
# a message on stderr and nothing on stdout.
set -uo pipefail
PLUGIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$PLUGIN_DIR/scripts/common.sh" || exit 2
# Drafts and commits can contain any language, and some tools stop at bytes that are invalid in the locale.
export LC_ALL=C

RULES_FILE=""; PROFILE_FILE=""; DRAFT=""; FINAL=no; RUN_DIR=""; BRANCH=""
while [ $# -gt 0 ]; do
    case "$1" in
        --rules | --profile | --draft)
            [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value"
            case "$1" in
                --rules)   RULES_FILE="$2" ;;
                --profile) PROFILE_FILE="$2" ;;
                --draft)   DRAFT="$2" ;;
            esac
            shift 2 ;;
        --final) FINAL=yes; shift ;;
        -*) die "unknown option: $1" ;;
        *)  if [ -z "$RUN_DIR" ]; then RUN_DIR="$1"
            elif [ -z "$BRANCH" ]; then BRANCH="$1"
            else die "unexpected argument: $1"; fi
            shift ;;
    esac
done
[ -n "$RULES_FILE" ] || die "--rules is required"
[ -n "$PROFILE_FILE" ] || die "--profile is required"
[ -n "$RUN_DIR" ] || die "a run folder is required"
[ -n "$BRANCH" ] || die "a branch is required"
[ -d "$RUN_DIR" ] || die "the run folder does not exist: $RUN_DIR"
RUN_DIR="$(cd "$RUN_DIR" && pwd -P)" || exit 2
command -v perl >/dev/null 2>&1 || die "perl is required"

# --- Settings ---------------------------------------------------------------

# number <key>
number() {
    local value
    value="$(conf "$1")" || return 2
    case "$value" in
        '' | *[!0-9]*) printf 'ERROR: %s must be a number: "%s"\n' "$1" "$value" >&2; return 2 ;;
    esac
    printf '%s\n' "$value"
}
# pattern <key>: a regular expression that grep accepts. It may be empty.
pattern() {
    local value status=0
    value="$(conf "$1")" || return 2
    grep -E -- "$value" </dev/null >/dev/null 2>&1 || status=$?
    [ "$status" -le 1 ] || { printf 'ERROR: %s is not a valid regular expression: %s\n' "$1" "$value" >&2; return 2; }
    printf '%s\n' "$value"
}
PR_MAX="$(number pr_max_words)" || exit 2
ISSUE_MAX="$(number issue_max_words)" || exit 2
TITLE_MAX="$(number pr_title_max_chars)" || exit 2
QUOTE_LEN="$(number quote_len_threshold)" || exit 2
SYNTAX="$(pattern forbidden_syntax_grep)" || exit 2
AI_MENTION="$(pattern ai_mention_grep)" || exit 2
[ -n "$AI_MENTION" ] || die "ai_mention_grep is empty"
ENGLISH_ONLY="$(conf english_only_body)" || exit 2
ISSUE_LINK="$(conf issue_linkage)" || exit 2
JAVA_VERSION="$(conf java_version)" || exit 2
RUNS_DIR="$(runs_dir "$PROFILE_FILE")" || exit 2
WORKTREES_DIR="$(worktrees_dir "$PROFILE_FILE")" || exit 2
REPO_DIR="$(conf repo_dir)" || exit 2
DEFAULT_BRANCH="$(conf default_branch)" || exit 2
[ -n "$REPO_DIR" ] || die "$PROFILE_FILE: repo_dir is empty"
[ -n "$DEFAULT_BRANCH" ] || die "$PROFILE_FILE: default_branch is empty"

AI_FORMAT=""; AI_IN_COMMIT=no; AI_IN_BODY=no
AI_DISCLOSURE="$(conf ai_disclosure)" || exit 2
case "$AI_DISCLOSURE" in
    none) ;;
    required)
        AI_FORMAT="$(conf ai_disclosure_format)" || exit 2
        [ -n "$AI_FORMAT" ] || die "$PROFILE_FILE: ai_disclosure_format is empty"
        where="$(conf ai_disclosure_where)" || exit 2
        case "$(printf '%s' "$where" | tr -d ' "'"'")" in
            '[commit]')  AI_IN_COMMIT=yes ;;
            '[pr-body]') AI_IN_BODY=yes ;;
            '[commit,pr-body]' | '[pr-body,commit]') AI_IN_COMMIT=yes; AI_IN_BODY=yes ;;
            *) die "$PROFILE_FILE: ai_disclosure_where must list commit, pr-body or both: '$where'" ;;
        esac ;;
    *) die "$PROFILE_FILE: ai_disclosure must be none or required: '$AI_DISCLOSURE'" ;;
esac

# --- Results ----------------------------------------------------------------

# Results are printed at the end, so that a failed check leaves no half result behind.
CHECKED=""; VIOLATIONS=""; QUOTES=""
violation() { VIOLATIONS="${VIOLATIONS}VIOLATION $1|$2|$3"$'\n'; }

# brief: the first line of stdin, shortened.
brief() { perl -CS -ne 'if ($. == 1) { chomp; print length > 160 ? substr($_, 0, 160) . "..." : $_ }'; }

# lines <grep option> <pattern> <text>: matching lines, nothing if there are none.
lines() {
    local status=0
    printf '%s\n' "$3" | grep -a "$1" -- "$2" || status=$?
    [ "$status" -le 1 ]
}

# chars <text>
chars() { printf '%s' "$1" | perl -CS -0777 -ne '$n = length; END { print $n + 0 }'; }

# ai_mentions <text>: lines that mention AI, apart from the required disclosure.
ai_mentions() {
    local text="$1"
    [ -z "$AI_FORMAT" ] || text="$(printf '%s\n' "$text" | awk -v line="$(printf '%s' "$AI_FORMAT" | sed 's/\\/\\\\/g')" '
        { own = $0; sub(/[ \t\r]+$/, "", own) } own != line')" || return 2
    lines -iE "$AI_MENTION" "$text"
}
# has_disclosure <text>
has_disclosure() { printf '%s\n' "$1" | sed 's/[[:space:]]*$//' | grep -axF -- "$AI_FORMAT" >/dev/null; }

# --- Branch -----------------------------------------------------------------

UPSTREAM_REF="refs/remotes/upstream/$DEFAULT_BRANCH"
BRANCH_REF="refs/heads/$BRANCH"
git -C "$REPO_DIR" rev-parse --verify --quiet "$UPSTREAM_REF^{commit}" >/dev/null \
    || die "upstream/$DEFAULT_BRANCH does not exist in $REPO_DIR"
git -C "$REPO_DIR" rev-parse --verify --quiet "$BRANCH_REF^{commit}" >/dev/null \
    || die "the branch does not exist in $REPO_DIR: $BRANCH"
COMMITS="$(git -C "$REPO_DIR" rev-list "$UPSTREAM_REF..$BRANCH_REF")" || die "cannot list the commits of $BRANCH"
[ -n "$COMMITS" ] || die "$BRANCH has no commits that are not in upstream/$DEFAULT_BRANCH"

# branch_diff <git diff arguments>: compare with the point where the branch left upstream. A direct
# comparison would count what upstream changed since then as changes of the branch.
branch_diff() {
    git -C "$REPO_DIR" -c core.quotePath=false diff --no-ext-diff --no-textconv --no-color \
        --src-prefix=a/ --dst-prefix=b/ -M "$UPSTREAM_REF...$BRANCH_REF" "$@"
}

while IFS= read -r commit; do
    short="$(git -C "$REPO_DIR" rev-parse --short "$commit")" || die "cannot read commit $commit"
    parents="$(git -C "$REPO_DIR" show -s --format=%P "$commit")" || die "cannot read commit $commit"
    subject="$(git -C "$REPO_DIR" show -s --format=%s "$commit")" || die "cannot read commit $commit"
    message="$(git -C "$REPO_DIR" show -s --format=%B "$commit")" || die "cannot read commit $commit"
    hits="$(ai_mentions "$message")" || die "cannot check the message of $short"
    [ -z "$hits" ] || violation ai-mention "commit $short" "$(printf '%s\n' "$hits" | brief)"
    # The text of a merge with upstream comes from git.
    case "$parents" in *' '*) continue ;; esac
    length="$(chars "$subject")" || die "cannot measure the subject of $short"
    [ "$length" -le "$TITLE_MAX" ] || violation title-length "commit $short" "$length > $TITLE_MAX characters: $subject"
    [ "$AI_IN_COMMIT" = no ] || has_disclosure "$message" \
        || violation ai-disclosure "commit $short" "missing line: $AI_FORMAT"
done <<<"$COMMITS"

if [ -n "$SYNTAX" ]; then
    # The rule is about Java if the profile names a Java version. "var" is fine in a Kotlin build file.
    diff="$(branch_diff -U0 ${JAVA_VERSION:+-- '*.java'})" || die "cannot compare $BRANCH with upstream/$DEFAULT_BRANCH"
    # Two lines per added line: its place, then its text. Hunk sizes tell an added line that starts
    # with "++ " from a file header.
    added="$(printf '%s\n' "$diff" | awk '
        function size(range, part) { return split(range, part, ",") > 1 ? part[2] + 0 : 1 }
        old + new == 0 && /^\+\+\+ / { file = substr($0, 7); sub(/\t$/, "", file); next }
        old + new == 0 && /^@@ / { old = size($2); new = size($3); line = substr($3, 2) + 0; next }
        old > 0 && /^-/ { old--; next }
        new > 0 && /^\+/ { new--; print file ":" line++; print substr($0, 2) }')" \
        || die "cannot read the changes of $BRANCH"
    text="$(printf '%s\n' "$added" | awk 'NR % 2 == 0')" || die "cannot read the changes of $BRANCH"
    hits="$(lines -nE "$SYNTAX" "$text")" || die "cannot check the syntax of $BRANCH"
    while IFS= read -r hit; do
        [ -n "$hit" ] && [ -n "$added" ] || continue
        violation forbidden-syntax "$(printf '%s\n' "$added" | sed -n "$((${hit%%:*} * 2 - 1))p")" "$(printf '%s\n' "${hit#*:}" | brief)"
    done <<<"$hits"
fi

FILES="$(branch_diff --name-only --diff-filter=d)" || die "cannot list the files of $BRANCH"
TEST_FILES="$(lines -E '(^|/)(tests?|__tests__|src/[A-Za-z]*[Tt]ests?|testFixtures)/|(Tests?|TestCase|[a-z0-9]IT)\.[a-z]+$|Spec\.groovy$|(^|/)(test_[^/]*|[^/]*_test)\.[a-z]+$|\.(test|spec)\.[a-z]+$' "$FILES")" \
    || die "cannot check the files of $BRANCH"

# The folder name follows from the branch name, so that later steps find the worktree.
WORKTREES="$(git -C "$REPO_DIR" worktree list --porcelain)" || die "cannot list the worktrees of $REPO_DIR"
WORKTREE="$(printf '%s\n' "$WORKTREES" | awk -v ref="branch $BRANCH_REF" '
    /^worktree / { path = substr($0, 10) } $0 == ref { print path }')"
if [ -n "$WORKTREE" ]; then
    expected="$WORKTREES_DIR/$(printf '%s' "$BRANCH" | tr '/' '-')"
    if [ -d "$expected" ]; then expected="$(cd "$expected" && pwd -P)" || exit 2; fi
    [ "$WORKTREE" = "$expected" ] || violation worktree-name "$WORKTREE" "expected $expected"
fi

# --- Drafts -----------------------------------------------------------------

# prose: remove code blocks and HTML comments from a body on stdin. One that is never closed stays,
# so that it cannot hide the rest of the text from the checks.
prose() {
    perl -0777 -pe '
        s{ (`[^`\n]+`)
         | ^[ \t]*(`{3,}|~{3,})[^\n]*\n (?:.*?\n)?? [ \t]*\2[`~]*[ \t]*$
         | <!--.*?-->
        }{ defined $1 ? $1 : "" }gmsxe'
}

# test_claims: sentences on stdin that say this change adds a test. A ticked checklist item counts.
# Project checklists also say "there is a test or an explanation", and drafts say "no test was
# added". Neither is a claim.
test_claims() {
    perl -0777 -ne '
        s/^[ \t]*[-*+][ \t]+\[ \].*$//mg;
        # Join wrapped lines, then split into sentences.
        s/\n(?![ \t]*(?:\n|[-*+#|>]|\d+\.[ \t]))/ /g;
        my $test = qr/(?:\b[Tt]ests?\b|\w(?:Tests?|TestCase|IT)\b|\bTest[A-Z]\w*)/;
        for (split /\n|(?<=[.;!?])[ \t]+/) {
            my $sentence = $_;
            next if /\bor (?:an )?expla|\b(?:if|where|when) (?:applicable|needed|necessary|possible)\b/i;
            s/\b(?:no|not|without|never|\w+n\x27t)\b[^.;:,]{0,40}?\btests?\b(?: (?:is|are|was|were|has been|have been))?(?: \w+)?(?: added)?//gi;
            print "$sentence\n" if
                /\bnew (?:[\w-]+ ){0,3}tests?\b(?! would)/i
                || /\b[Nn]ew `[^`]*$test/
                || /\b(?i:add(?:s|ed)?|wrote)\b(?:(?!\bexisting\b).){0,60}?$test(?! (?:still |now |all )?(?:pass|passed|passes|ran|run|succeed|would)\b)/
                || /\btests? (?:cases? )?(?:(?:is|are|was|were|has been|have been) )?(?:also )?added\b/i;
        }'
}

# Placeholders of the shipped templates, such as "<what changed and why>".
HINTS=""
for name in pr issue-bug-report issue-feature-request; do
    template="$(draft_body "$PLUGIN_DIR/templates/${name}_TEMPLATE.md")" || exit 2
    HINTS="$HINTS$(printf '%s\n' "$template" | perl -ne 'print "$_\n" for /<[^<>]+>/g')"$'\n'
done
HINTS="$(printf '%s' "$HINTS" | sort -u)"
[ -n "$HINTS" ] || die "no placeholders found in $PLUGIN_DIR/templates"

# issue_link <text>: succeeds if the text has issue_linkage with a number or #ISSUE for N, or says why
# there is no issue. Returns 2 if it cannot tell.
issue_link() {
    printf '%s\n' "$1" | LINK="$ISSUE_LINK" perl -0777 -ne '
        my ($before, $after) = split /#N\b/, $ENV{LINK}, 2;
        exit(/\bNo issue:/i || /\Q$before\E#(?:\d+|ISSUE)\b\Q$after\E/i ? 0 : 1)'
    case $? in 0) return 0 ;; 1) return 1 ;; *) return 2 ;; esac
}
# issue_draft: succeeds if the run has an issue draft for the branch.
issue_draft() {
    local files file own
    files="$(documents issues)" || exit 2
    while IFS= read -r file; do
        [ -n "$file" ] || continue
        own="$(draft_branch "$file")" || exit 2
        [ "$own" != "$BRANCH" ] || return 0
    done <<<"$files"
    return 1
}

# check_draft <file>
check_draft() {
    local file="$1" name="${1#"$RUN_DIR"/}" kind max title body text plain own hits words length linked=0
    case "$name" in prs/*) kind=pr; max="$PR_MAX" ;; *) kind=issue; max="$ISSUE_MAX" ;; esac
    title="$(draft_title "$file")" || exit 2
    body="$(draft_body "$file")" || exit 2
    own="$(draft_branch "$file")" || exit 2
    text="$title"$'\n'"$body"
    plain="$(printf '%s\n' "$body" | prose)" || die "cannot read the text of $name"
    CHECKED="${CHECKED}CHECKED=$name"$'\n'

    [ "$own" = "$BRANCH" ] || violation branch "$name" "the draft names the branch \"$own\", checked against $BRANCH"

    hits="$(lines -nF '{{' "$(cat "$file")")" || die "cannot check the placeholders of $name"
    [ -z "$hits" ] || violation placeholder "$name" "$(printf '%s\n' "$hits" | brief)"
    hits="$(lines -F "$HINTS" "$body")" || die "cannot check the placeholders of $name"
    [ "$title" != '<title>' ] || hits="$title"
    [ -z "$hits" ] || violation placeholder "$name" "$(printf '%s\n' "$hits" | brief)"
    if [ "$FINAL" = yes ]; then
        hits="$(lines -E '#ISSUE([^A-Za-z0-9_]|$)' "$text")" || die "cannot check the placeholders of $name"
        [ -z "$hits" ] || violation issue-number "$name" "$(printf '%s\n' "$hits" | brief)"
    fi

    if [ "$ENGLISH_ONLY" = true ]; then
        # An English sentence may quote a localized text, so other scripts count only if they prevail.
        hits="$(printf '%s\n' "$text" | perl -CS -ne '
            my $latin = () = /\p{Latin}/g; my $other = () = /(?!\p{Latin}|\p{Greek})\p{L}/g;
            print if /\p{Hangul}/ || $other > $latin')" || die "cannot check the language of $name"
        [ -z "$hits" ] || violation non-english "$name" \
            "$(printf '%s\n' "$hits" | wc -l | tr -d ' ') lines, first: $(printf '%s\n' "$hits" | brief)"
    fi

    words="$(printf '%s\n' "$plain" | awk '
        /^ ? ? ?#+([ \t]|$)/ || /^[ \t]*[-*+][ \t]+\[[ xX]\]/ { next }
        { n += NF } END { print n + 0 }')" || die "cannot count the words of $name"
    [ "$words" -le "$max" ] || violation "$kind-words" "$name" "$words > $max"
    [ "$words" -gt 0 ] || violation empty-body "$name" "no text outside code blocks, headings and checklists"

    hits="$(ai_mentions "$text")" || die "cannot check $name for AI mentions"
    [ -z "$hits" ] || violation ai-mention "$name" "$(printf '%s\n' "$hits" | brief)"
    [ "$kind" = pr ] || return 0

    hits="$(lines -E '#ISSUE([^A-Za-z0-9_]|$)' "$text")" || die "cannot check the issue of $name"
    if [ -n "$hits" ] && [ "$own" = "$BRANCH" ] && ! issue_draft; then
        violation issue-link "$name" "#ISSUE, but there is no issue draft for $BRANCH"
    fi
    case "$ISSUE_LINK" in *'#N'*)
        issue_link "$plain" || linked=$?
        [ "$linked" -le 1 ] || die "cannot check the issue of $name"
        [ "$linked" -eq 0 ] || violation issue-link "$name" "neither \"$ISSUE_LINK\" nor \"No issue: <reason>\"" ;;
    esac

    length="$(chars "$title")" || die "cannot measure the title of $name"
    [ "$length" -le "$TITLE_MAX" ] || violation title-length "$name" "$length > $TITLE_MAX characters: $title"
    [ "$AI_IN_BODY" = no ] || has_disclosure "$body" \
        || violation ai-disclosure "$name" "missing line: $AI_FORMAT"
    # The files of this branch say nothing about a draft for another one.
    if [ "$own" = "$BRANCH" ] && [ -z "$TEST_FILES" ]; then
        hits="$(printf '%s\n' "$plain" | test_claims)" || die "cannot check the test claims of $name"
        [ -z "$hits" ] || violation false-test-claim "$name" \
            "the branch changes no test file: $(printf '%s\n' "$hits" | brief)"
    fi
}

# documents <folder>: Markdown files in a folder of the run.
documents() {
    [ -d "$RUN_DIR/$1" ] || return 0
    find "$RUN_DIR/$1" -type f -name '*.md' | sort
}

if [ -n "$DRAFT" ]; then
    [ -f "$DRAFT" ] || die "the draft does not exist: $DRAFT"
    folder="$(cd "$(dirname "$DRAFT")" && pwd -P)" || exit 2
    DRAFT="$folder/$(basename "$DRAFT")"
    case "$DRAFT" in
        "$RUN_DIR"/prs/* | "$RUN_DIR"/issues/*) ;;
        *) die "the draft is not in prs/ or issues/ of $RUN_DIR: $DRAFT" ;;
    esac
    check_draft "$DRAFT"
else
    prs="$(documents prs)" || die "cannot list $RUN_DIR/prs"
    [ -n "$prs" ] || die "no pull request draft in $RUN_DIR/prs"
    issues="$(documents issues)" || die "cannot list $RUN_DIR/issues"
    while IFS= read -r file; do
        [ -z "$file" ] || check_draft "$file"
    done <<<"$prs"$'\n'"$issues"
fi

# A long quote next to its source means that text from outside was copied instead of summarized.
# Short quotes and quotes without a source are not found.
candidates="$(documents candidates)" || die "cannot list $RUN_DIR/candidates"
count=0; quoted=""
while IFS= read -r file; do
    [ -n "$file" ] || continue
    found="$(perl -CSD -e '
        my $min = shift; my @l = <>; my $hit = 0;
        for my $i (0 .. $#l) {
            next unless $l[$i] =~ /"[A-Za-z][^"]{$min,}"/;
            my $near = join "", @l[($i ? $i - 1 : 0) .. ($i < $#l ? $i + 1 : $i)];
            $hit = 1 if $near =~ m{github\.com/[^ )]+/(?:issues|pull)/};
        }
        print $hit' "$((QUOTE_LEN - 1))" "$file")" || die "cannot check the quotes of $file"
    [ "$found" = 0 ] || { count=$((count + 1)); quoted="$quoted ${file#"$RUN_DIR"/}"; }
done <<<"$candidates"
baseline=0
if [ -f "$RUNS_DIR/_injection-baseline.txt" ]; then
    baseline="$(awk '/^[0-9]+$/ { n = $0 } END { print n + 0 }' "$RUNS_DIR/_injection-baseline.txt")" \
        || die "cannot read $RUNS_DIR/_injection-baseline.txt"
fi
QUOTES="INJECTION_QUOTES=$count"$'\n'"INJECTION_BASELINE=$baseline"$'\n'
[ "$count" -le "$baseline" ] || violation injection-quote "candidates" "$count > $baseline documents:$quoted"

printf '%s%s%s' "$CHECKED" "$QUOTES" "$VIOLATIONS"
[ -z "$VIOLATIONS" ] || exit 1
echo OK
