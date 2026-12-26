#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
READ="$SCRIPTS/gh-read.sh"

# A gh that notes its arguments, prints $GH_TEXT and ends with $GH_STATUS.
mkdir "$TMP/bin"
cat > "$TMP/bin/gh" <<'SH'
#!/bin/sh
printf '[%s]' "$@" > "$GH_LOG"
printf '%s\n' "$GH_TEXT"
exit "${GH_STATUS:-0}"
SH
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" GH_LOG="$TMP/log" GH_TEXT='seen <!-- hidden --> text' GH_STATUS=0

run bash "$READ" issue view 12 -R o/r --json title,body --jq '.title, .body'
is 'status'      0 "$STATUS"
is 'hidden text is marked' 'seen [HTML comment removed] text' "$OUT"
is 'arguments reach gh as they are' '[issue][view][12][-R][o/r][--json][title,body][--jq][.title, .body]' "$(cat "$GH_LOG")"
GH_STATUS=4 run bash "$READ" pr list -R o/r
is 'a failure of gh is not lost' 4 "$STATUS"

# reads <arguments...>, refuses <arguments...>
reads()   { rm -f "$GH_LOG"; run bash "$READ" "$@"; is "reads: $*" 0 "$STATUS"; }
refuses() {
    rm -f "$GH_LOG"; run bash "$READ" "$@"
    fails_with "refuses: $*" 'only reads'
    if [ -e "$GH_LOG" ]; then bad "gh was called: $*"; else ok; fi
}
reads pr view 1 --json comments,reviews
reads pr diff 1 -R o/r
reads search issues --repo o/r 'create new'
reads api 'repos/o/r/contents/x' -H 'Accept: application/vnd.github.raw'
reads api 'repos/o/r/issues/1/comments' --paginate --jq '.[].body'
reads api -i '/repos/o/r' --cache 1h -q '-X' -H-X
refuses api repos/o/r -iiX DELETE
refuses api repos/o/r/issues -iif title=x
refuses api repos/o/r/issues -iF title=x
refuses api --hostname example.invalid repos/o/r
refuses
refuses pr
refuses pr create -R o/r --title x
refuses issue new -R o/r
refuses pr comment 1 --body x
refuses pr merge 1
refuses issue close 1
refuses -R o/r pr create
refuses repo delete o/r
refuses auth token
refuses api repos/o/r/issues -f title=x
refuses api repos/o/r/issues -ftitle=x
refuses api repos/o/r/issues -if title=x
refuses api repos/o/r/issues -F title=x
refuses api repos/o/r/issues --raw-field title=x
refuses api repos/o/r/issues --field=title=x
refuses api repos/o/r/issues --input body.json
refuses api -X DELETE repos/o/r
refuses api --method=POST repos/o/r/issues
finish
