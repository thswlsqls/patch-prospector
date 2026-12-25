# shellcheck shell=bash
# Shared functions. Source this file; do not run it.
# Sourcing only defines functions and constants, so a hook or a zsh prompt can load it too.
#
# die ends only the subshell when it runs inside $(...). Write x="$(f)" || exit 2.

DRAFT_END='<!-- patch-prospector:end-of-body -->'

die()  { printf 'ERROR: %s\n' "$*" >&2; exit 2; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
emit() { printf '%s=%s\n' "$1" "$2"; }

# --- Settings ---------------------------------------------------------------

# conf_get <file> <key>: value of the key in one file, empty if it is missing.
# Returns 2 if the file cannot be read or the line is malformed.
conf_get() {
    [ -r "$1" ] || { printf 'ERROR: cannot read %s\n' "$1" >&2; return 2; }
    LC_ALL=C awk -v key="$2" '
        function fail(why) {
            print "ERROR: " FILENAME ": " key " " why > "/dev/stderr"
            failed = 1; exit 2
        }
        index($0, key ":") == 1 {
            if (seen++) fail("appears more than once")
            v = substr($0, length(key) + 2)
            sub(/\r$/, "", v); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
            q = substr(v, 1, 1); n = length(v)
            if (q == "\"" || q == "\047") {
                # Inner quotes belong to the value, so look for the one that ends the line.
                for (i = 2; i <= n; i++)
                    if (substr(v, i, 1) == q && substr(v, i + 1) ~ /^([ \t]+#.*)?$/) break
                if (i > n) fail("has no closing quote")
                v = substr(v, 2, i - 2)
            } else if (q == "[") {
                open = ""
                for (i = 1; i <= n; i++) {
                    c = substr(v, i, 1)
                    if (open != "") { if (c == open) open = "" }
                    else if (c == "\"" || c == "\047") open = c
                    else if (c == "#" && substr(v, i - 1, 1) ~ /[ \t]/) { v = substr(v, 1, i - 1); break }
                }
                sub(/[ \t]+$/, "", v)
            } else {
                if (q == "#") v = ""
                sub(/[ \t]+#.*$/, "", v)
            }
            value = v
        }
        END { if (failed) exit 2; print value }' "$1"
}

# conf <key> [default]: the profile value, else the common rule, else the default.
# The caller sets PROFILE_FILE and RULES_FILE from its --profile and --rules arguments.
conf() {
    local value
    value="$(conf_get "$PROFILE_FILE" "$1")" || return 2
    if [ -z "$value" ]; then value="$(conf_get "$RULES_FILE" "$1")" || return 2; fi
    printf '%s\n' "${value:-${2:-}}"
}

# --- Projects ---------------------------------------------------------------

# check_work_dir <value>: print the folder without a trailing slash, or return 2.
# An unset plugin option arrives empty or as the literal text ${user_config.work_dir}.
check_work_dir() {
    # shellcheck disable=SC2016
    case "$1" in
        '' | '${user_config.'*)
            echo 'ERROR: the work directory is not set. Run /patch-prospector:init.' >&2; return 2 ;;
        /*) ;;
        *)  printf 'ERROR: the work directory must be an absolute path: %s\n' "$1" >&2; return 2 ;;
    esac
    [ -d "$1" ] || {
        printf 'ERROR: the work directory does not exist: %s. Run /patch-prospector:init.\n' "$1" >&2; return 2; }
    printf '%s\n' "${1%/}"
}

# upstream_repo <dir>: owner/repo of the upstream remote. Returns 1 if there is none.
upstream_repo() {
    local url
    url="$(git -C "$1" remote get-url upstream 2>/dev/null)" || return 1
    url="${url%/}"; url="${url%.git}"
    url="$(printf '%s\n' "$url" | sed -n 's#^.*[/:]\([^/:]\{1,\}\)/\([^/:]\{1,\}\)$#\1/\2#p')"
    [ -n "$url" ] || return 1
    printf '%s\n' "$url"
}

# same_repo <owner/repo> <owner/repo>: GitHub names ignore case.
same_repo() {
    [ "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')" ]
}

# find_profile <work-dir> <owner/repo>: path of the registered profile.
# Returns 1 if the project is not registered, 2 if the profile is unusable.
find_profile() {
    local file="$1/${2%%/*}-${2#*/}/profile.yml" upstream
    [ -f "$file" ] || return 1
    upstream="$(conf_get "$file" upstream)" || return 2
    # a-b/c and a/b-c share a folder name, and a copied profile can name another project.
    same_repo "$upstream" "$2" || {
        printf 'ERROR: %s is for "%s", not for %s\n' "$file" "$upstream" "$2" >&2; return 2; }
    printf '%s\n' "$file"
}

# profile_location <profile> <key> <default>: a location key, or the default place next to the profile.
profile_location() {
    local value
    value="$(conf_get "$1" "$2")" || return 2
    [ -n "$value" ] || value="$(dirname "$1")/$3"
    case "$value" in
        /*) printf '%s\n' "${value%/}" ;;
        *)  printf 'ERROR: %s: %s must be an absolute path\n' "$1" "$2" >&2; return 2 ;;
    esac
}
runs_dir()       { profile_location "$1" runs_dir runs; }
worktrees_dir()  { profile_location "$1" worktrees_dir worktrees; }
learnings_file() { profile_location "$1" learnings_file learnings/_learnings.md; }

# find_template <profile> <plugin templates dir> <file name>: the project's own form wins.
find_template() {
    local own
    own="$(dirname "$1")/templates/$3"
    if [ -f "$own" ]; then printf '%s\n' "$own"
    elif [ -f "$2/$3" ]; then printf '%s\n' "$2/$3"
    else printf 'ERROR: template not found: %s\n' "$3" >&2; return 2
    fi
}

# load_project <work-dir> <repo-dir>: set the variables that print_project prints, or exit.
load_project() {
    local work repo status=0
    work="$(check_work_dir "$1")" || exit 2
    [ -n "$2" ] || die "--repo-dir is required"
    [ -d "$2" ] || die "the repository folder does not exist: $2"
    repo="$(upstream_repo "$2")" \
        || die "no usable upstream remote in $2. Add it with: git remote add upstream <url>"
    PROFILE_FILE="$(find_profile "$work" "$repo")" || status=$?
    [ "$status" -ne 1 ] || die "no profile for $repo in $work. Run /patch-prospector:init."
    [ "$status" -eq 0 ] || exit 2

    UPSTREAM="$(conf_get "$PROFILE_FILE" upstream)" || exit 2
    DEFAULT_BRANCH="$(conf_get "$PROFILE_FILE" default_branch)" || exit 2
    [ -n "$DEFAULT_BRANCH" ] || die "$PROFILE_FILE: default_branch is empty"
    REPO_DIR="$(conf_get "$PROFILE_FILE" repo_dir)" || exit 2
    [ -n "$REPO_DIR" ] || die "$PROFILE_FILE: repo_dir is empty"
    # --repo-dir may be a worktree. The clone named in the profile is the one that is used.
    repo="$(upstream_repo "$REPO_DIR")" || die "$PROFILE_FILE: repo_dir has no upstream remote: $REPO_DIR"
    same_repo "$repo" "$UPSTREAM" || die "$PROFILE_FILE: the upstream remote of repo_dir is $repo"
    RUNS_DIR="$(runs_dir "$PROFILE_FILE")" || exit 2
    WORKTREES_DIR="$(worktrees_dir "$PROFILE_FILE")" || exit 2
    LEARNINGS_FILE="$(learnings_file "$PROFILE_FILE")" || exit 2
}

# print_project <plugin templates dir>
print_project() {
    local pair path
    emit PROFILE        "$PROFILE_FILE"
    emit UPSTREAM       "$UPSTREAM"
    emit DEFAULT_BRANCH "$DEFAULT_BRANCH"
    emit REPO_DIR       "$REPO_DIR"
    emit RUNS_DIR       "$RUNS_DIR"
    emit WORKTREES_DIR  "$WORKTREES_DIR"
    emit LEARNINGS_FILE "$LEARNINGS_FILE"
    for pair in CANDIDATE:candidate PR:pr ISSUE_BUG:issue-bug-report ISSUE_FEATURE:issue-feature-request; do
        path="$(find_template "$PROFILE_FILE" "$1" "${pair#*:}_TEMPLATE.md")" || exit 2
        emit "TEMPLATE_${pair%%:*}" "$path"
    done
}

# --- Text -------------------------------------------------------------------

# sect <n> <file>: lines of section "## <n>." in the learnings file.
sect() {
    LC_ALL=C awk -v head="## $1." '
        index($0, head) == 1 { on = 1; next }
        /^## [0-9]+\./ { on = 0 }
        on' "$2"
}

# draft_title <file>, draft_body <file>: exactly what gets submitted. The check and the
# submission both use these, so the text that was checked is the text that is sent.
draft_title() { _draft_part title "$1"; }
draft_body()  { _draft_part body "$1"; }
_draft_part() {
    [ -r "$2" ] || { printf 'ERROR: cannot read %s\n' "$2" >&2; return 2; }
    LC_ALL=C awk -v part="$1" -v marker="$DRAFT_END" '
        function fail(why) { print "ERROR: " FILENAME ": " why > "/dev/stderr"; exit 2 }
        { sub(/\r$/, "") }
        !found {
            # "# " inside a code block is a shell comment, not the title.
            if (match($0, /^ ? ? ?(```|~~~)/)) {
                mark = substr($0, RLENGTH, 1)
                if (fence == "") fence = mark; else if (fence == mark) fence = ""
            } else if (fence == "" && /^# /) {
                found = 1; title = $0
                sub(/^#[ \t]+/, "", title); sub(/[ \t]+$/, "", title)
            }
            next
        }
        { line = $0; sub(/[ \t]+$/, "", line) }
        line == marker { ends++; next }
        !ends { body = body $0 "\n" }
        END {
            if (title == "") fail("no title line (\"# ...\")")
            if (ends != 1) fail("expected one end-of-body line after the title, found " ends + 0)
            if (part == "title") print title; else printf "%s", body
        }' "$2"
}

# draft_branch <file>: the "- Branch: <branch>" value from the submission notes, empty if there is none.
draft_branch() {
    [ -r "$1" ] || { printf 'ERROR: cannot read %s\n' "$1" >&2; return 2; }
    LC_ALL=C awk -v marker="$DRAFT_END" '
        { sub(/[ \t\r]+$/, "") }
        $0 == marker { notes = 1; next }
        notes && sub(/^- Branch:[ \t]*/, "")' "$1"
}

# gh_strip: make the text that GitHub hides from people visible as such, in a body on stdin. An
# instruction in hidden text reaches only the model.
# - Comments are replaced. One that is never closed hides the rest of the page, so the rest goes too.
# - Lines with other markup that GitHub hides get a mark in front and stay, because the same signs
#   are common in code: <? and <! up to the next ">", and "[label]: ..." with the lines below it.
# This does not look at the Markdown around it, such as code blocks: telling real code from a
# look-alike needs a full parser, and a wrong guess lets hidden text through. So visible lines can
# get the mark too.
gh_strip() {
    perl -0777 -pe '
        s/\r\n?/\n/g; tr/\x01//d; s/^[ \t]+$//gm;
        s/<!--.*?-->/[HTML comment removed]/gs;
        s/<!--.*\z/[unclosed HTML comment and the rest removed]\n/s;
        # \x01 at the start of a line stands for the mark.
        s{^((?:[^\n]*?<(?:[?!](?!>)|/(?![A-Za-z>]))[^>]*)+)}{$1 =~ s/^/\x01/gmr}gem;
        # Up to a blank line with no indented line after it: a footnote can have several paragraphs.
        s{^((?:[\x01 \t>*+-]|\d+[.)])*\[(?:[^\]\\]+|\\.)*\]:.*?)(?=(?<!\n)\n\n+\S|\s*\z)}{$1 =~ s/^/\x01/gmr}gems;
        s/^\x01+/[may be hidden on GitHub] /gm;
    '
}
