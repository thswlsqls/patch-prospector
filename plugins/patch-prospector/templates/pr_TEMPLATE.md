<!--
Text above the title is not submitted. Delete this comment in the draft.
- Replace every <...>. Write the title and the body in English.
- Title: follow pr_title_style and use the same text as the commit subject.
- Body: one fact per line, at most pr_max_words. Do not add sections.
- Issue link: follow issue_linkage and keep #ISSUE until the number is known.
  If there is no issue, write "No issue: <reason>" instead.
- AI disclosure: follow ai_disclosure in the profile.
- Checklist: tick only what was really done. The draft is compared with the commit.
-->
# <title>

Fixes #ISSUE.

## Changes

- <what changed and why>
- <how it matches the sibling implementation or the documentation>
- <link to a related issue, pull request or code>

## Checklist

- [ ] <item from the project's own checklist>
- [ ] Added a test that fails without this change

<!-- patch-prospector:end-of-body -->

## Submission notes

- Branch: <type/slug>
- Extra artifact: <file that still needs the pull request number, or none>

Check that the branch is not stale. No output from the second command means it is safe. Otherwise rebase first.

```bash
git -C <worktree> fetch upstream
git -C <worktree> log --oneline HEAD..upstream/<default-branch> -- <changed-files>
```
