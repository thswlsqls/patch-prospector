#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
new_project "$TMP/p"
OWN="$(dirname "$PROFILE")"
profile() { run bash "$SCRIPTS/profile.sh" --work-dir "$WORK" --repo-dir "$CLONE"; }

profile
is 'found' "$PROFILE" "$(value PROFILE)"
is 'upstream' 'example-org/widget' "$(value UPSTREAM)"
is 'default runs folder' "$OWN/runs" "$(value RUNS_DIR)"
is 'default learnings' "$LEARNINGS" "$(value LEARNINGS_FILE)"
is 'plugin template' "$PLUGIN/templates/pr_TEMPLATE.md" "$(value TEMPLATE_PR)"
[ ! -e "$OWN/runs" ]; is 'creates nothing' 0 $?

git -C "$CLONE" worktree add --quiet "$TMP/tree" -b topic
run bash "$SCRIPTS/profile.sh" --work-dir "$WORK/" --repo-dir "$TMP/tree/core"
is 'found from a worktree' "$PROFILE" "$(value PROFILE)"
is 'the clone is used, not the worktree' "$CLONE" "$(value REPO_DIR)"

mkdir "$OWN/templates"; : > "$OWN/templates/pr_TEMPLATE.md"
printf 'runs_dir: "%s/old runs/"\n' "$TMP" >> "$PROFILE"
profile
is 'project template wins' "$OWN/templates/pr_TEMPLATE.md" "$(value TEMPLATE_PR)"
is 'other templates still come from the plugin' "$PLUGIN/templates/candidate_TEMPLATE.md" "$(value TEMPLATE_CANDIDATE)"
is 'runs folder from the profile' "$TMP/old runs" "$(value RUNS_DIR)"

# shellcheck disable=SC2016
for dir in '' '${user_config.work_dir}' "$TMP/none"; do
    run bash "$SCRIPTS/profile.sh" --work-dir "$dir" --repo-dir "$CLONE"
    fails_with "work directory: '$dir'" '/patch-prospector:init'
done
run bash "$SCRIPTS/profile.sh" --work-dir work --repo-dir "$CLONE"
fails_with 'relative work directory' 'absolute'

mv "$OWN" "$WORK/example-org-other"
profile; fails_with 'no profile' '/patch-prospector:init'

# The same plugin, but it ships a profile for this project.
mkdir "$TMP/plugin"; cp -R "$PLUGIN/." "$TMP/plugin/"
mkdir -p "$TMP/plugin/profiles/example-org-widget"
cp "$WORK/example-org-other/profile.yml" "$TMP/plugin/profiles/example-org-widget/"
run bash "$TMP/plugin/scripts/profile.sh" --work-dir "$WORK" --repo-dir "$CLONE"
fails_with 'a profile in the plugin is not a registration' '/patch-prospector:init'

mv "$WORK/example-org-other" "$OWN"
sed 's#^upstream: .*#upstream: example-org/gadget#' "$PROFILE" > "$TMP/new.yml"; cp "$TMP/new.yml" "$PROFILE"
profile; fails_with 'profile of another project' 'example-org/gadget'

git -C "$CLONE" remote remove upstream
profile; fails_with 'no upstream remote' 'git remote add upstream'

finish
