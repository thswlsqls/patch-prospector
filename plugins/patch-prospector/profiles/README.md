# Project profiles

A profile holds what is specific to one upstream repository. The values that apply everywhere are in [`rules.yml`](../rules.yml).

The plugin reads `<work folder>/<owner>-<repo>/profile.yml`, where owner and repo come from the `upstream` remote. The folders here are only starting points to copy from, and [`_example/profile.yml`](_example/profile.yml) shows a filled-in one.

## Format

Scripts read these files line by line, so keep to this subset of YAML.

- One `key: value` per line, with no indentation, no nesting and no values that span lines.
- Lists are `[a, b]`. An item cannot contain a comma. Quote an item that starts with `*`.
- Comments go on their own line.
- Quote a value that contains `#` or a colon followed by a space. Use single quotes for a regular expression. Only the outer quotes are removed, and there is no escaping inside them.
- Each key appears once. An empty value is the same as a missing key.
- When `rules.yml` and the profile both have a key, the profile value wins. Lists are replaced, not merged.
- `{module}`, `{test}` and `{pr}` in a value are filled in at run time.

## Keys

Keys marked with * are required.

### Repository

| Key | Value |
|---|---|
| `upstream` * | `owner/repo` |
| `fork_owner` * | GitHub account that owns the fork |
| `repo_dir` * | Absolute path of the local clone |
| `default_branch` * | Branch that pull requests target |
| `module_format` * | `path` for a folder such as `core/io`, or `gradle` for an address such as `:core:io` |
| `java_version` | Highest Java version whose syntax the source may use |
| `authority_docs` | Contribution documents in the repository, most binding first |

### Build

| Key | Value |
|---|---|
| `build_format` | Fixes formatting |
| `build_lint` | Checks style |
| `build_unit_test` * | Runs one test. `{test}` is the test name |
| `build_verify` * | Has to pass before the commit |
| `build_verify_full` | Has to pass before submission. Without it, `build_verify` runs again |

### Conventions

| Key | Value |
|---|---|
| `pr_title_style` * | For example `conventional-prefix`, `module-prefix`, `bracket-module-prefix` or `imperative-sentence` |
| `pr_title_max_chars` | Overrides the common value |
| `issue_title_style` | Same choices as `pr_title_style` |
| `issue_linkage` | How a pull request refers to its issue, with `N` for the number |
| `issue_before_pr` | `true` if the issue is written before the pull request |
| `branch_naming` | `slug` or `issue-number` |
| `test_framework`, `test_class_suffix`, `test_method_prefix` | Conventions for tests |
| `comments_policy`, `line_length_max`, `license_header_required` | Conventions for code |
| `forbidden_syntax_grep` | Extended regular expression for syntax that the build or the reviewers reject |
| `extra_artifact` | `none`, or what else a change needs, such as `changelog` or `release-notes` |
| `extra_artifact_file` | File for that artifact |

### What to avoid

| Key | Value |
|---|---|
| `sensitive_areas` | Paths where a change needs extra caution |
| `spec_gate_types` | Kinds of change that need a design discussion first |
| `discussion_required_paths` | Paths that need a design discussion first |
| `reject_types` | Kinds of change that the project documents say are rejected right away |
| `excluded_paths` | Paths in the clone that are never a candidate and never committed |

### Submission

| Key | Value |
|---|---|
| `draft` * | `true` to open pull requests as drafts |
| `open_pr_cap` | Number of your open pull requests at which submission stops. Empty means no limit |
| `human_required` * | `true` to always ask a person before submitting, even if the project is listed as unattended |
| `post_submit_update` * | How to change a submitted pull request: `amend` (force-push with lease) or `new-commit` |
| `review_model` | Who has to approve, such as `one-maintainer-approval` |

### AI policy

| Key | Value |
|---|---|
| `ai_disclosure` * | `required` or `none`. With `none`, commits and bodies contain no AI mention. Use `none` if you find no policy |
| `ai_disclosure_where` | With `required`: `[commit]`, `[pr-body]` or both |
| `ai_disclosure_format` | With `required`: the exact line to add. Any other AI mention is a violation |
| `ai_disclosure_source` | With `required`: URL of the document that asks for it |
| `policy_source` * | URL of the policy, or the places you searched if there is none |
| `policy_checked` * | Date and a short summary of what the policy says |
| `policy_accepted` | Exceptions you know about and accept, with the date you decided |

Fill in the `policy_*` keys whatever `ai_disclosure` says. `submit` reads the policy again and stops only if it no longer matches the summary in `policy_checked`.

### Locations

Leave these empty to use the default place under `<work folder>/<owner>-<repo>/`.

| Key | Default |
|---|---|
| `runs_dir` | `runs/` |
| `learnings_file` | `learnings/_learnings.md` |
| `worktrees_dir` | `worktrees/` |

The learnings archive is `_learnings-archive/` next to `learnings_file`. The baseline for the quote check is `_injection-baseline.txt` in `runs_dir`.

### Project rules

Add a rule that applies only to this project as `rule_<name>: "..."`, with the reason in a comment above it.

## Templates

The plugin has one template for candidates, one for pull requests and two for issues in [`templates/`](../templates). To use the project's own form, put a file with the same name in `templates/` next to `profile.yml`. If that file exists, it is used instead.

A pull request or issue template needs two things:

- The first line that starts with `# ` is the title. The body starts on the next line.
- The line `<!-- patch-prospector:end-of-body -->` appears once. The body ends before it, and notes for submission go after it.
