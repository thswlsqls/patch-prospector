# patch-prospector

A Claude Code plugin that finds a real defect in an open source project, fixes it with a test, and drafts the issue and the pull request. It submits them after checks, and by default only after you agree.

This is an early version. So far it has been used only with Java projects.

```bash
claude plugin marketplace add thswlsqls/patch-prospector
claude plugin install patch-prospector@patch-prospector --config work_dir=/absolute/path/to/work-folder
```

The work folder is an empty folder outside any repository, where the plugin keeps profiles, drafts and notes. Then start Claude Code in your clone of a project:

1. `/patch-prospector:init` registers the project.
2. `/patch-prospector:discover <module>` looks for a defect, fixes it on a local branch and writes drafts.
3. `/patch-prospector:submit <run folder>` checks the drafts again and submits them. A hook asks you before each issue and pull request.

**Read the [full documentation](plugins/patch-prospector/README.md) first.** It says what you need, which systems were tested, what the hook does not catch, and what unattended submission risks.

This repository is a plugin marketplace. The plugin is in [`plugins/patch-prospector`](plugins/patch-prospector), and changes are listed in the [changelog](CHANGELOG.md).

License: [Apache-2.0](LICENSE)
