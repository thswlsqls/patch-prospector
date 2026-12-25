#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
. "$SCRIPTS/common.sh"
RULES="$PLUGIN/rules.yml"
lint() { run bash "$SCRIPTS/lint.sh" --rules "$RULES" --profile "$PROFILE" "$@"; }
DAY='2026-01-10 00:00:00'

# project <dir> [profile line...]: a project with the branch fix/reader, which changes A.java and adds a test.
project() {
    new_project "$1"; shift
    RUN="$(dirname "$PROFILE")/runs/20260110000000"; TREES="$(dirname "$PROFILE")/worktrees"
    mkdir -p "$RUN/candidates" "$RUN/prs" "$RUN/issues"
    printf '%s\n' 'java_version: 8' 'pr_title_max_chars: 45' 'ai_disclosure: none' "forbidden_syntax_grep: '^import .*\\*;|case null'" >> "$PROFILE"
    while [ $# -gt 0 ]; do set_key "$1"; shift; done
    branch fix/reader core/io/A.java 'class A { int a; }'
    commit_file "$TREES/fix-reader" core/io/src/test/java/ATest.java 'class ATest {}' "$DAY"
    draft prs/reader.md fix/reader <<<'Fixes #12.'
}
# set_key <key: value>: replace a line of the profile.
set_key() { grep -v "^${1%%:*}:" "$PROFILE" > "$TMP/yml"; printf '%s\n' "$1" >> "$TMP/yml"; cp "$TMP/yml" "$PROFILE"; }
# branch <name> <path> <text>: a branch from upstream with one commit, in its own worktree.
branch() {
    git -C "$CLONE" worktree add --quiet "$TREES/${1//\//-}" -b "$1" upstream/main
    commit_file "$TREES/${1//\//-}" "$2" "$3" "$DAY"
}
# message <branch> <text>: replace the message of the last commit.
message() { git -C "$TREES/${1//\//-}" commit --quiet --amend -m "$2"; }
# draft <path in the run> <branch> [title]: the body comes from stdin.
draft() { { printf '# %s\n\n' "${3:-Fix the reader}"; cat; printf '\n%s\n\n- Branch: %s\n' "$DRAFT_END" "$2"; } > "$RUN/$1"; }
# clean <name>, finds <name> <text>: the last run had no violation, or exactly one kind that contains the text.
clean() { is "$1" 'OK, status 0' "$(printf '%s\n' "$OUT" | tail -n 1), status $STATUS"; }
finds() {
    is "$1: status" 1 "$STATUS"
    has "$1" "$2" "$OUT"
    has_no "$1: no OK" OK "$OUT"
    is "$1: nothing else" '' "$(printf '%s\n' "$OUT" | grep '^VIOLATION' | grep -vF "VIOLATION ${2%%|*}|")"
}

# --- A good run -------------------------------------------------------------
project "$TMP/good"
draft prs/reader.md fix/reader <<'BODY'
Fixes #ISSUE.

## Changes

- `Reader.read()` returned null for an empty file. It now returns an empty list, like `Writer.write()`.

```java
return Collections.emptyList();
```

## Checklist

- [x] Added a test that fails without this change
- [ ] Updated the documentation
BODY
draft issues/reader.md fix/reader 'Reader returns null for an empty file' <<<'`Reader.read()` returns null.'
lint "$RUN" fix/reader
clean 'good drafts'
is 'every draft is listed' $'CHECKED=prs/reader.md\nCHECKED=issues/reader.md' "$(printf '%s\n' "$OUT" | grep '^CHECKED')"
is 'nothing was written' '' "$(git -C "$TREES/fix-reader" status --porcelain)$(git -C "$CLONE" status --porcelain)"

# --- Branch -----------------------------------------------------------------
lint "$RUN" fix/typo;  fails_with 'missing branch' 'the branch does not exist'
lint "$RUN";           fails_with 'no branch argument' 'a branch is required'
git -C "$CLONE" branch --no-track empty upstream/main
lint "$RUN" empty;     fails_with 'branch without commits' 'no commits'
broken_git "$TMP/bin"
run env PATH="$TMP/bin:$PATH" bash "$SCRIPTS/lint.sh" --rules "$RULES" --profile "$PROFILE" "$RUN" fix/reader
fails_with 'git cannot list commits' 'cannot list the commits'
sed 's/log | rev-list/diff/' "$TMP/bin/git" > "$TMP/bin/git2" && cat "$TMP/bin/git2" > "$TMP/bin/git"
run env PATH="$TMP/bin:$PATH" bash "$SCRIPTS/lint.sh" --rules "$RULES" --profile "$PROFILE" "$RUN" fix/reader
fails_with 'git cannot compare' 'cannot compare'
set_key 'default_branch: trunk'
lint "$RUN" fix/reader; fails_with 'missing upstream branch' 'upstream/trunk does not exist'

project "$TMP/title"
message fix/reader 'Fix the reader for files that have no content at all'
lint "$RUN" fix/reader; finds 'long commit subject' 'title-length|commit '
message fix/reader 'Fix éééééééééééééééééééééééééééééé'
lint "$RUN" fix/reader; clean 'the length is in characters'
draft prs/reader.md fix/reader 'Fix the reader for files that have no content at all' <<<'Text.'
lint "$RUN" fix/reader; finds 'long pull request title' 'title-length|prs/reader.md'

git -C "$CLONE" worktree move "$TREES/fix-reader" "$TREES/reader"
draft prs/reader.md fix/reader <<<'Text.'
lint "$RUN" fix/reader; finds 'worktree with another name' 'worktree-name|'

# --- Syntax -----------------------------------------------------------------
project "$TMP/syntax"
commit_file "$TREES/fix-reader" core/io/New.java $'class New {\n    case null\n}' "$DAY"
lint "$RUN" fix/reader; finds 'syntax in a new file' 'forbidden-syntax|core/io/New.java:2|    case null'

project "$TMP/added"
upstream_commit core/io/Old.java $'import java.util.*;\nclass Old {}' "$DAY"
git -C "$CLONE" fetch --quiet upstream
branch fix/old core/io/Old.java $'import java.util.*;\nclass Old { int a; }'
commit_file "$TREES/fix-old" build.gradle.kts 'case null' "$DAY"
draft prs/reader.md fix/old <<<'Text.'
lint "$RUN" fix/old; clean 'old lines and other languages do not count'
commit_file "$TREES/fix-old" core/io/Old.java $'import java.util.*;\n++ case null\nclass Old { int a; }' "$DAY"
lint "$RUN" fix/old; finds 'added line that looks like a file header' 'forbidden-syntax|core/io/Old.java:2|++ case null'
set_key 'java_version:'
lint "$RUN" fix/old; finds 'every file counts without a Java version' 'forbidden-syntax|build.gradle.kts:1'
set_key "forbidden_syntax_grep: '(case null'"
lint "$RUN" fix/old; fails_with 'broken pattern' 'forbidden_syntax_grep is not a valid regular expression'

# --- Test claims ------------------------------------------------------------
# Upstream adds a test, changes a test and removes the forbidden syntax after the branch was made.
project "$TMP/claims"
upstream_commit core/io/src/test/java/BTest.java 'class BTest {}' "$DAY"
upstream_commit core/io/B.java 'case null' "$DAY"
git -C "$CLONE" fetch --quiet upstream
branch docs/reader core/io/A.java 'class A { /* docs */ }'
upstream_commit core/io/src/test/java/BTest.java 'class BTest { int b; }' '2026-01-11 00:00:00'
upstream_commit core/io/src/test/java/CTest.java 'class CTest {}' '2026-01-11 00:00:00'
upstream_commit core/io/B.java 'class B {}' '2026-01-11 00:00:00'
git -C "$CLONE" fetch --quiet upstream
while IFS= read -r claim; do
    draft prs/reader.md docs/reader <<<"$claim"$'\n\nText.'
    lint "$RUN" docs/reader; finds "claim: $claim" 'false-test-claim|prs/reader.md'
done <<'CLAIMS'
- [x] Added a test that fails without this change
- [X] I have added unit and/or integration tests for my change
- [x] I have added corresponding unit tests for my changes.
Added `ReaderTest#emptyFile`, which returns 500 without the fix.
New `src/test/js/reader.test.js` covers the mapping.
A regression test was added.
Added `TestReader#emptyFile`.
CLAIMS
while IFS= read -r text; do
    draft prs/reader.md docs/reader <<<"$text"$'\n\nText.'
    lint "$RUN" docs/reader; clean "no claim: $text"
done <<'TEXTS'
- [ ] Added a test that fails without this change
- [X] There is automated testing or an explanation as to why this change has no tests.
- [X] I have manually run all the unit and integration tests in the module I have added/changed, and they are all green
Help pages have no automated test harness, so no test is added.
Docs only, no test added. All 120 tests passed.
No new test is added, because a new test would only repeat `ReaderTest`.
Added a null check that the existing `ReaderTest` covers.
TEXTS

# --- Text -------------------------------------------------------------------
project "$TMP/text"
printf '**Version**\n\n이 글은 검사해야 한다.\n\n%s\n\n- Branch: fix/reader\n' "$DRAFT_END" > "$RUN/issues/reader.md"
lint "$RUN" fix/reader; fails_with 'issue without a title' 'no title line'
for kind in prs issues; do
    rm -f "$RUN/issues/reader.md"; draft prs/reader.md fix/reader <<<'Text.'
    draft "$kind/reader.md" fix/reader <<<$'Text.\n\n```java\nint a;\n```\n\n코드 블록 뒤의 글.'
    lint "$RUN" fix/reader; finds "Korean after a code block in $kind" "non-english|$kind/reader.md"
done
rm "$RUN/issues/reader.md"
draft prs/reader.md fix/reader '리더 수정' <<<'Text.'
lint "$RUN" fix/reader; finds 'Korean title' 'non-english|'
draft prs/reader.md fix/reader <<<'空のファイルを読むと null を返す。'
lint "$RUN" fix/reader; finds 'text in another language' 'non-english|'
draft prs/reader.md fix/reader <<<'The help page says "不符合" where the English page says the opposite.'
lint "$RUN" fix/reader; clean 'quoted localized text'

words() { local i; for ((i = 0; i < $1; i++)); do printf 'word '; done; }
draft prs/reader.md fix/reader <<BODY
$(words 200)

## A heading does not count

- [ ] A checklist does not count

<!-- A comment
does not count -->

~~~
$(words 50)
~~~
BODY
lint "$RUN" fix/reader; clean 'words at the limit'
draft prs/reader.md fix/reader <<<$'```\ncode\n```\n'"$(words 201)"
lint "$RUN" fix/reader; finds 'words over the limit after a code block' 'pr-words|prs/reader.md|201 > 200'
for open in '```' '<!--'; do
    draft prs/reader.md fix/reader <<<"$open"$'\n'"$(words 201)"
    lint "$RUN" fix/reader; finds "an open $open hides nothing" 'pr-words|'
done
draft prs/reader.md fix/reader <<<$'## Heading\n\n```\ncode\n```'
lint "$RUN" fix/reader; finds 'no text' 'empty-body|'

# --- Placeholders -----------------------------------------------------------
draft prs/reader.md fix/reader <<<'Uses {{MODULE}}.'
lint "$RUN" fix/reader;         finds 'braces' 'placeholder|prs/reader.md'
lint --final "$RUN" fix/reader; finds 'braces with --final' 'placeholder|prs/reader.md'
for name in pr issue-bug-report issue-feature-request; do
    sed -e 's#<type/slug>#fix/reader#' -e 's/^# <title>/# Fix the reader/' "$PLUGIN/templates/${name}_TEMPLATE.md" > "$RUN/prs/reader.md"
    lint "$RUN" fix/reader; has "unfilled template: $name" 'VIOLATION placeholder|' "$OUT"
done
draft prs/reader.md fix/reader <<<'Fixes #ISSUE.'
draft issues/reader.md fix/reader <<<'Text.'
lint "$RUN" fix/reader;         clean 'open issue number'
lint --final "$RUN" fix/reader; finds 'open issue number with --final' 'issue-number|prs/reader.md'
draft prs/reader.md fix/reader <<<'Fixes #12.'
lint --final "$RUN" fix/reader; clean 'issue number with --final'

# --- Issue link -------------------------------------------------------------
project "$TMP/link"
draft prs/reader.md fix/reader <<<'Fixes #ISSUE.'
lint "$RUN" fix/reader; finds 'no issue draft' 'issue-link|prs/reader.md|#ISSUE'
draft issues/writer.md fix/writer <<<'Text.'
lint --draft "$RUN/prs/reader.md" "$RUN" fix/reader; finds 'issue draft of another branch' 'issue-link|prs/reader.md|#ISSUE'
draft issues/reader.md fix/reader <<<'Text.'
lint --draft "$RUN/prs/reader.md" "$RUN" fix/reader; clean 'issue draft of this branch'
rm "$RUN"/issues/*
draft prs/reader.md fix/reader <<<'Related to #12.'
lint "$RUN" fix/reader; clean 'no issue_linkage in the profile'
set_key 'issue_linkage: "Closes #N (issue)"'
lint "$RUN" fix/reader; finds 'other words than issue_linkage' 'issue-link|prs/reader.md|neither "Closes #N (issue)"'
draft prs/reader.md fix/reader <<<'<!-- Closes #12 (issue) -->Text.'
lint "$RUN" fix/reader; finds 'link only in a comment' 'issue-link|prs/reader.md|neither'
for text in 'closes #12 (issue)' 'No issue: typo fix'; do
    draft prs/reader.md fix/reader <<<"$text"
    lint "$RUN" fix/reader; clean "issue_linkage: $text"
done
draft issues/reader.md fix/reader <<<'Text.'
draft prs/reader.md fix/reader <<<'Closes #ISSUE (issue)'
lint "$RUN" fix/reader; clean 'issue_linkage with #ISSUE'

# --- AI disclosure ----------------------------------------------------------
LINE='Assisted-by: Claude Code'
project "$TMP/ai"
message fix/reader $'Fix the reader\n\nCo-Authored-By: Claude <noreply@example.invalid>'
lint "$RUN" fix/reader; finds 'none, mention in a commit' 'ai-mention|commit '
message fix/reader 'Fix the reader'
draft prs/reader.md fix/reader <<<'Generated with Claude Code'
lint "$RUN" fix/reader; finds 'none, mention in a draft' 'ai-mention|prs/reader.md'
draft prs/reader.md fix/reader <<<'Text.'
lint "$RUN" fix/reader; clean 'none, no mention'

set_key 'ai_disclosure: required'
lint "$RUN" fix/reader; fails_with 'required without a format' 'ai_disclosure_format is empty'
set_key "ai_disclosure_format: \"$LINE\""
lint "$RUN" fix/reader; fails_with 'required without a place' 'ai_disclosure_where'
set_key 'ai_disclosure_where: [commit]'
git -C "$TREES/fix-reader" reset --quiet --soft upstream/main
git -C "$TREES/fix-reader" commit --quiet -m 'Fix the reader'
lint "$RUN" fix/reader; finds 'required, missing' 'ai-disclosure|commit '
message fix/reader $'Fix the reader\n\n'"$LINE"
lint "$RUN" fix/reader; clean 'required, present'
message fix/reader $'Fix the reader\n\n'"$LINE"$'\nCo-Authored-By: Claude <noreply@example.invalid>'
lint "$RUN" fix/reader; finds 'required, with another mention' 'ai-mention|commit '
message fix/reader $'Fix the reader\n\n'"$LINE and more"
lint "$RUN" fix/reader
has 'required, in another form: missing' 'VIOLATION ai-disclosure|commit ' "$OUT"
has 'required, in another form: mention' 'VIOLATION ai-mention|commit ' "$OUT"
message fix/reader 'Fix the reader'
set_key 'ai_disclosure_where: ["pr-body"]'
lint "$RUN" fix/reader; finds 'required in the body, missing' 'ai-disclosure|prs/reader.md'
draft prs/reader.md fix/reader <<<"Text."$'\n\n'"$LINE"
lint "$RUN" fix/reader; clean 'required in the body, present'
set_key 'ai_disclosure: maybe'
lint "$RUN" fix/reader; fails_with 'unknown disclosure value' 'must be none or required'

# Product names and human co-authors are ordinary text. Only a disclosure of AI use counts.
set_key 'ai_disclosure: none'
draft prs/reader.md fix/reader <<<'The Anthropic model `claude-x` ignores the option that ChatGPT and Copilot accept.'
message fix/reader 'Fix the reader

Co-authored-by: A Reviewer <reviewer@example.com>'
lint "$RUN" fix/reader; clean 'product names and a human co-author'
message fix/reader 'Fix the reader

Co-Authored-By: Claude <x@example.com>'
lint "$RUN" fix/reader; finds 'an AI co-author' 'ai-mention|commit '
message fix/reader 'Fix the reader'

# --- Two drafts, and no draft -----------------------------------------------
project "$TMP/two"
branch fix/writer web/B.java 'class B { int b; }'
draft prs/writer.md fix/writer <<<'한글 {{MODULE}}. Added a test.'
lint --draft "$RUN/prs/reader.md" "$RUN" fix/reader
clean 'the other draft does not matter'
is 'only one draft is listed' 'CHECKED=prs/reader.md' "$(printf '%s\n' "$OUT" | grep '^CHECKED')"
printf 'no title\n' > "$RUN/prs/broken.md"
lint "$RUN" fix/reader --draft "$RUN/prs/reader.md"; clean 'nor does a broken one'
rm "$RUN/prs/broken.md"
lint --draft "$RUN/prs/writer.md" "$RUN" fix/writer
for check in non-english placeholder false-test-claim; do has "the draft itself: $check" "VIOLATION $check|prs/writer.md" "$OUT"; done
draft prs/writer.md fix/writer <<<'Text.'
lint "$RUN" fix/reader; finds 'draft for another branch' 'branch|prs/writer.md|the draft names the branch "fix/writer"'
lint --draft "$RUN/prs/writer.md" "$RUN" fix/reader; finds 'wrong pair' 'branch|prs/writer.md'
lint --draft "$RUN/prs/none.md" "$RUN" fix/reader; fails_with 'missing draft' 'the draft does not exist'
lint --draft "$PROFILE" "$RUN" fix/reader; fails_with 'file outside the run' 'not in prs/ or issues/'
rm "$RUN"/prs/*
draft issues/reader.md fix/reader <<<'Text.'
lint "$RUN" fix/reader; fails_with 'no pull request draft' 'no pull request draft'
rm -r "$RUN/prs"
lint "$RUN" fix/reader; fails_with 'no prs folder' 'no pull request draft'

# --- Quotes in candidate documents ------------------------------------------
project "$TMP/quotes"
printf '> "Please %s"\nhttps://github.com/example-org/widget/issues/1\n' "$(words 30)" > "$RUN/candidates/a.md"
lint "$RUN" fix/reader; finds 'long quote' 'injection-quote|candidates|1 > 0 documents: candidates/a.md'
lint --draft "$RUN/prs/reader.md" "$RUN" fix/reader; finds 'long quote with --draft' 'injection-quote|candidates'
printf '# note\n1\n' > "$RUN/../_injection-baseline.txt"
lint "$RUN" fix/reader; clean 'quotes within the baseline'
is 'baseline' 1 "$(value INJECTION_BASELINE)"

# --- Arguments --------------------------------------------------------------
run bash "$SCRIPTS/lint.sh" --profile "$PROFILE" "$RUN" fix/reader; fails_with 'no rules' '--rules is required'
run bash "$SCRIPTS/lint.sh" --rules "$RULES" "$RUN" fix/reader;     fails_with 'no profile' '--profile is required'
run bash "$SCRIPTS/lint.sh" --rules "$RULES" --profile "$TMP/none" "$RUN" fix/reader; fails_with 'missing profile' 'cannot read'
lint "$RUN" fix/reader --draft;  fails_with '--draft without a value' 'needs a value'
lint "$RUN" fix/reader --quick;  fails_with 'unknown option' 'unknown option'
lint "$RUN/none" fix/reader;     fails_with 'missing run folder' 'does not exist'
set_key 'pr_max_words: many'
lint "$RUN" fix/reader; fails_with 'limit that is not a number' 'must be a number'

finish
