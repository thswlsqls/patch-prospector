<!--
Text above the title is not submitted. Delete this comment in the draft.
The sections are those of .github/PULL_REQUEST_TEMPLATE.md in jenkinsci/jenkins, as of 2026-12-24.
- Replace every {{...}}. Write the title and the body in English. Do not delete a section, use N/A.
- Title: an imperative sentence without a period, the same text as the commit subject.
- Body: at most pr_max_words. The checklists and headings do not count.
- Issue link: keep #ISSUE until the number is known. For a typo fix, write "No issue: typo fix" instead.
- Testing done: what was really run, with the names of the new tests and the number of passed tests, and what was not run.
  Without an automated test, say why and which scenario was checked by hand.
- Screenshots: see rule_screenshots in the profile. Without a visible change, write N/A and the reason.
- Changelog entry: one imperative sentence for users, without the issue number.
- Changelog category: see rule_changelog in the profile.
- Upgrade guidelines: N/A unless users have to do something during the upgrade.
- Submitter checklist: tick only what was really done. Leave the maintainer checklist empty.
- Desired reviewers: leave @mention as it is.
-->
# {{TITLE}}

Fixes #ISSUE

{{WHAT_CHANGED_AND_WHY}}

### Testing done

{{WHAT_WAS_RUN_AND_THE_RESULT}}

### Screenshots (UI changes only)

{{N/A_AND_THE_REASON_OR_NOTHING_IF_THERE_ARE_SCREENSHOTS}}

#### Before

#### After

### Proposed changelog entries

- {{CHANGELOG_ENTRY}}

### Proposed changelog category

/label {{CATEGORY}}

### Proposed upgrade guidelines

N/A

### Submitter checklist

- [ ] The issue, if it exists, is well-described.
- [ ] The changelog entries and upgrade guidelines are appropriate for the audience affected by the change (users or developers, depending on the change) and are in the imperative mood (see [examples](https://github.com/jenkins-infra/jenkins.io/blob/master/content/_data/changelogs/weekly.yml)). Fill in the **Proposed upgrade guidelines** section only if there are breaking changes or changes that may require extra steps from users during upgrade.
- [ ] There is automated testing or an explanation as to why this change has no tests.
- [ ] New public classes, fields, and methods are annotated with `@Restricted` or have `@since TODO` Javadocs, as appropriate.
- [ ] New deprecations are annotated with `@Deprecated(since = "TODO")` or `@Deprecated(forRemoval = true, since = "TODO")`, if applicable.
- [ ] UI changes do not introduce regressions when enforcing the current default rules of [Content Security Policy Plugin](https://plugins.jenkins.io/csp/). In particular, new or substantially changed JavaScript is not defined inline and does not call `eval` to ease future introduction of Content Security Policy (CSP) directives (see [documentation](https://www.jenkins.io/doc/developer/security/csp/)).
- [ ] For dependency updates, there are links to external changelogs and, if possible, full differentials.
- [ ] For new APIs and extension points, there is a link to at least one consumer.

### Desired reviewers

@mention

### Maintainer checklist

Before the changes are marked as `ready-for-merge`:

- [ ] There is at least one approval for the pull request and no outstanding requests for change.
- [ ] Conversations in the pull request are over, or it is explicit that a reviewer is not blocking the change.
- [ ] Changelog entries in the pull request title and/or **Proposed changelog entries** are accurate, human-readable, and in the imperative mood.
- [ ] Proper changelog labels are set so that the changelog can be generated automatically.
- [ ] If the change needs additional upgrade steps from users, the `upgrade-guide-needed` label is set and there is a **Proposed upgrade guidelines** section in the pull request title (see [example](https://github.com/jenkinsci/jenkins/pull/4387)).
- [ ] If it would make sense to backport the change to LTS, be a _Bug_ or _Improvement_, and either the issue or pull request must be labeled as `lts-candidate` to be considered.

<!-- patch-prospector:end-of-body -->

## Submission notes

- Branch: {{BRANCH}}
- Screenshots: {{PATHS_OR_NONE}}

Check that the branch is not stale. No output from the second command means it is safe. Otherwise rebase first.

```bash
git -C {{WORKTREE}} fetch upstream
git -C {{WORKTREE}} log --oneline HEAD..upstream/master -- {{CHANGED_FILES}}
```
