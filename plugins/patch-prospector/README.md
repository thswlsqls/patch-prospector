# patch-prospector

A Claude Code plugin that finds a real defect in an open source project, fixes it with a test, and drafts the issue and the pull request. It submits them after checks, and by default only after you agree.

This is an early version. So far it has been used only with Java projects.

## What you need

- Claude Code. The plugin was tested with 2.1.358.
- `git`, bash, and [`gh`](https://cli.github.com), logged in with `gh auth login`.
- `perl` with the module `JSON::PP`, which is usually part of it. **Without this module, the hook that asks you before a submission does not work.** To test it: `perl -MJSON::PP -e 1`
- Whatever the project needs to build and run its tests.

| System | What was tested |
|---|---|
| macOS (bash 3.2) | Everything, from installation to submission, with a small test project and a stand-in for GitHub. One real submission to a large Java project |
| Linux (Debian 12, bash 5.2) | Only the tests of the scripts |
| Windows | Nothing |

## Install

Create an empty folder outside any repository. This is the **work folder**. It holds your project profiles, drafts and notes, and plugin updates do not touch it.

```bash
claude plugin marketplace add thswlsqls/patch-prospector
claude plugin install patch-prospector@patch-prospector --config work_dir=/absolute/path/to/work-folder
```

The message that one option is not set refers to [unattended submission](#unattended-submission). Leave it.

The work folder is outside your clones, so Claude Code needs access to it. Add this to `~/.claude/settings.json`, next to what is already there, and restart Claude Code:

```json
{ "permissions": { "additionalDirectories": ["/absolute/path/to/work-folder"] } }
```

To update:

```bash
claude plugin marketplace update patch-prospector
claude plugin update patch-prospector@patch-prospector
```

## Use

You need a fork and a local clone in which `origin` is the fork and `upstream` is the original project. `gh repo fork <owner>/<repo> --clone` sets up all of it. Start Claude Code in the clone.

1. **`/patch-prospector:init`**, once for each project. It finds the build commands, the conventions and the AI policy of the project, asks for what is missing, and writes `<owner>-<repo>/profile.yml` into the work folder. Before you go on, check the build commands, the `policy_*` lines and `human_required` in it.
2. **`/patch-prospector:discover <module>`**, for example `/patch-prospector:discover core`. It looks for defects in one module, reviews whether a fix would be merged, and asks you before it implements anything. A run can give up to three contributions. Each has a commit on its own local branch, in a worktree in the work folder, and drafts in a run folder. It never pushes. Finding nothing is a normal result. On a small project, a run took about six minutes.
3. **Read the drafts in `prs/` and `issues/`, and the commits.** They will be public under your name. The part after the line `end-of-body` is not submitted. `submit` replaces the placeholders `#ISSUE` and `PR`. The candidate files have some fixed headings in Korean.
4. **`/patch-prospector:submit <run folder>`**, with the path from the report of `discover`. It takes all drafts in the folder, one contribution after the other: it checks them against the current code, runs the build again, creates the issue, pushes the branch to your fork, and creates the pull request.

### Naming AI use

Commits, issues and pull requests follow the AI policy that `init` found. If it asks for a disclosure, they carry exactly that line. **If `init` found no policy, they do not mention AI at all.** To change this, edit the `ai_disclosure` lines in the profile; the keys are explained in [`profiles/README.md`](profiles/README.md). `submit` reads the policy again and stops if it has changed.

### Permission modes

The default mode asks often: before each file in the work folder is written, before files of the plugin are read, and before many commands. `acceptEdits` and auto mode ask less.

### Run it without you

An unattended run needs auto mode. In the default mode it is refused before there is a draft. The second line of the prompt tells the skill to choose by itself, and `--permission-prompts none` refuses whatever would need an answer:

```bash
claude -p --permission-mode auto --permission-prompts none "/patch-prospector:discover core
Nobody is there to answer questions."
```

This makes drafts only. Submitting without you needs one more setting, described under [Unattended submission](#unattended-submission).

## Before something is submitted

A hook asks you each time Claude is about to run `gh issue create` or `gh pr create` for a project that you registered with `init`. It shows the title and the start of the body. If it says that they cannot be shown, open the draft before you agree. If nobody can answer, the command is refused and the draft is kept for later.

The push to your fork comes before the question about the pull request, and the hook does not ask about it.

The hook also refuses a command that would run text from GitHub about a registered project as code, such as `gh pr view 1 | bash`, because other people write that text. This applies to unattended projects too. It does not follow the text through a variable, a file, a heredoc, `> >(...)`, `xargs` or a loop.

### What the hook does not catch

**The hook prevents submitting by mistake. It does not stop anyone, or any model, that works around it on purpose.** It reads the text of Bash commands, so it misses:

- commands inside a script file, `bash -c '...'`, `eval '...'`, or a heredoc that is passed to a shell or contains `$(...)`
- `gh` or `pr create` in a variable or behind an alias, and `gh` after a command that the hook does not know, such as `caffeinate`
- issues and pull requests that are created with `gh api`, or with a tool other than Bash, such as an MCP server
- some cases where the project is not clear from the command: `-R "$REPO"` or `cd "$DIR"` with a variable, `cd -`, `popd`, or `GH_REPO=` without `export`
- every command, if the hook fails or takes longer than 10 seconds, or if the work folder is not set

Permission rules of Claude Code close some of these gaps. These ask in every project, also in auto mode:

```json
{
  "permissions": {
    "ask": [
      "Bash(gh pr create *)", "Bash(gh pr new *)",
      "Bash(gh issue create *)", "Bash(gh issue new *)",
      "Bash(git push *)", "Bash(git -C * push *)"
    ]
  }
}
```

Use `deny` instead of `ask` to forbid the commands. Both also stop unattended submission. They match the text of a command too, so scripts, `bash -c` and `gh api` still get through.

### Text from others

Issues, comments and web pages can contain instructions for the model. The skills treat such text as data and mark most of what GitHub hides from readers, but **this is not a complete filter**. Not marked are tag attributes, link titles, the language of a code block, and footnotes such as `[^a\]:`. Web pages are not marked at all.

## Unattended submission

You can list projects that may submit without asking, as `owner/repo` separated by commas:

```bash
echo '{"unattended_projects": "owner/repo"}' | claude plugin configure patch-prospector@patch-prospector --values-stdin
```

**Think twice before you do this:**

- Issues and pull requests appear in public under your account, and nobody has read them. You answer for them, and they cost the maintainers time.
- Some projects require that a person reviews the change, or do not accept unreviewed AI contributions. Check their policy. With `human_required: true` in the profile, the hook asks even if the project is listed. `init` sets it if it finds such a rule.
- For a listed project the hook does not ask about submissions. Only your permission mode and rules are left.
- `submit` deletes a draft that it proves wrong, with its worktree and branch, without asking.

## License

[Apache-2.0](LICENSE)
