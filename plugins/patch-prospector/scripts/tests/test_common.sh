#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
. "$SCRIPTS/common.sh"

# --- Settings ---
PROFILE_FILE="$TMP/profile.yml"; RULES_FILE="$TMP/rules.yml"
cat > "$PROFILE_FILE" <<'YML'
# linkage: "commented out"
linkage: "Fixes #N"
linkage_note: "Fixes #N"   # say "N" for the number
plain: value with spaces   # note
anchor: https://example.org/page#part
regex: 'a#b|"""|\.x\(\)|it's #1'
list: [core/, "**/pom.xml", "x #y"]   # note
only_comment:   # nothing here
empty:
twice: 1
twice: 2
open: "no end
YML
printf 'empty: from rules\nlinkage: from rules\nrules_only: 7\nmissing_prefix_x: 1\n' > "$RULES_FILE"

is 'quoted # stays'               'Fixes #N' "$(conf linkage)"
is 'comment after a quoted value' 'Fixes #N' "$(conf linkage_note)"
is 'comment after a plain value'  'value with spaces' "$(conf plain)"
is '# inside a word'              'https://example.org/page#part' "$(conf anchor)"
is 'only the outer quotes go'     'a#b|"""|\.x\(\)|it'\''s #1' "$(conf regex)"
is 'list with a quoted #'         '[core/, "**/pom.xml", "x #y"]' "$(conf list)"
is 'value that is only a comment' 'fallback' "$(conf only_comment fallback)"
is 'empty profile value'          'from rules' "$(conf empty)"
is 'key only in the rules'        '7' "$(conf rules_only)"
is 'missing key'                  '' "$(conf missing_prefix)"
for key in twice open; do
    conf "$key" fallback >/dev/null 2>&1; is "malformed key: $key" 2 $?
done
PROFILE_FILE="$TMP/none.yml"
conf plain >/dev/null 2>&1; is 'unreadable profile' 2 $?

RULES_FILE="$PLUGIN/rules.yml"; PROFILE_FILE="$PLUGIN/profiles/_example/profile.yml"
is 'shipped example' 'Fixes #N' "$(conf issue_linkage)"
is 'shipped rules'   '8192' "$(conf injection_max_bytes)"

# --- Hidden comments ---
strip() { printf '%b' "$1" | gh_strip; }
REMOVED='[HTML comment removed]'
is 'code block stays, its comment does not' "$(printf '```xml\n%s\n<a/>\n```\nend' "$REMOVED")" \
    "$(strip '```xml\n<!-- x -->\n<a/>\n```\nend\n')"
is 'comment over several lines'  "$(printf 'a\n%s\nb' "$REMOVED")" "$(strip 'a\n<!-- one\n\n```\ntwo -->\nb\n')"
is 'two comments on a line'      "a $REMOVED $REMOVED b" "$(strip 'a <!-- x --> <!-- y --> b\n')"
is 'comment that is never closed' "$(printf 'a\n[unclosed HTML comment and the rest removed]')" \
    "$(strip 'a\n<!-- x\n```\ny\n')"
# Each of these looks like code to a simple parser, but GitHub hides the comment.
has_no 'escaped backticks'             secret "$(strip '\\\\`<!-- secret -->\\\\`\n')"
has_no 'fence inside an HTML block'    secret "$(strip '<div>\n```\n<!-- secret -->\n```\n</div>\n')"
has_no 'fence opened behind a comment' secret "$(strip '<!-- x\n--> ```\n<!-- secret -->\n')"
has_no 'fence that ended with its list item' secret "$(strip '- ```\n  x\n\n<!-- secret -->\n')"

# --- Other text that GitHub hides ---
MARK='[may be hidden on GitHub] '
# marks <name> <text>: every line with "secret" has the mark, and no line is lost.
marks() {
    local out; out="$(strip "$2")"
    has "$1: kept" secret "$out"
    is "$1: marked" '' "$(printf '%s\n' "$out" | grep secret | grep -vF "$MARK")"
}
marks 'link definition as a comment' 'a\n\n[//]: # (secret)\n'
marks 'title of a link definition'  '[1]: https://example.org "secret"\n'
marks 'title on the next lines'     '[1]: https://example.org\n"one\nsecret"\n'
marks 'label over two lines'        '[one\nsecret]: https://example.org\n'
marks 'bracket in the label'        '[one\\] secret]: https://example.org\n'
marks 'definition in a list and a quote' '1. > - [//]: # (secret)\n'
marks 'definition after a lone CR'  'a\r\r[//]: # (secret)\r'
marks 'footnote with two paragraphs' '[^1]: x\n \n\n    secret\n'
marks 'processing instruction'      'a <?secret?> b\n'
marks 'declaration'                 'a <!X secret> b\n'
marks 'CDATA'                       'a <![CDATA[secret]]> b\n'
marks 'over a blank line'           '<!X x\n\nsecret>\n'
marks 'never closed'                '<? x\n\nsecret\n'
marks 'second one on a line'        '<?x?> <?y\nsecret?>\n'
marks 'end tag without a name'      '<div>\n</ secret>\n</div>\n'
is 'the address stays, the text after it has no mark' \
    "$(printf '%s[1]: https://example.org/a?b=1#c\n%s[2]: <https://example.org>\n\ntext' "$MARK" "$MARK")" \
    "$(strip '[1]: https://example.org/a?b=1#c\n[2]: <https://example.org>\n\ntext\n')"
plain='List<?> a; a[0]: b </b> </> x < y ! [link](https://example.org): c'
is 'plain text has no mark' "$plain" "$(printf '%s\n' "$plain" | gh_strip)"
is 'only the line with the sign has a mark' "$(printf 'a\n%sList<? extends B> b;\nc' "$MARK")" \
    "$(strip 'a\nList<? extends B> b;\nc\n')"

# --- Drafts ---
draft="$TMP/draft.md"
printf '%s\n' '<!--' 'Notes' '-->' '# Fix the reader ' '' 'Fixes #1.' '' '```sh' '# not a title' '```' \
    '' '## Changes' '- text' "$DRAFT_END" '' '- Branch: fix/reader' > "$draft"
is 'title' 'Fix the reader' "$(draft_title "$draft")"
is 'body keeps code and stops at the marker' \
    "$(printf '\nFixes #1.\n\n```sh\n# not a title\n```\n\n## Changes\n- text')" "$(draft_body "$draft")"

broken_draft() {
    printf '%b' "$2" > "$draft"
    run bash -c '. "$1"; draft_body "$2"' _ "$SCRIPTS/common.sh" "$draft"
    fails_with "$1" "$3"
}
broken_draft 'no end marker'    '# T\n\nbody\n' 'end-of-body'
broken_draft 'two end markers'  "# T\nbody\n$DRAFT_END\nx\n$DRAFT_END\n" 'end-of-body'
broken_draft 'no title'         "## Changes\nbody\n$DRAFT_END\n" 'no title'
broken_draft 'only a shell comment looks like a title' "\`\`\`\n# T\n\`\`\`\nbody\n$DRAFT_END\n" 'no title'
broken_draft 'empty title'      "#  \nbody\n$DRAFT_END\n" 'no title'
for name in pr issue-bug-report issue-feature-request; do
    run bash -c '. "$1"; draft_title "$2"' _ "$SCRIPTS/common.sh" "$PLUGIN/templates/${name}_TEMPLATE.md"
    is "shipped template: $name" '<title>' "$OUT"
done

# --- Remote addresses ---
git init --quiet "$TMP/remote"
upstream_repo "$TMP/remote" >/dev/null; is 'no upstream remote' 1 $?
git -C "$TMP/remote" remote add upstream x
for url in https://github.com/o-1/r.x https://github.com/o-1/r.x.git/ git@github.com:o-1/r.x.git \
    ssh://git@ssh.github.com:443/o-1/r.x.git; do
    git -C "$TMP/remote" remote set-url upstream "$url"
    is "$url" 'o-1/r.x' "$(upstream_repo "$TMP/remote")"
done

finish
