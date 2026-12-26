# Changelog

## 0.3.4

- The hook refuses to run `gh` output as code whenever the command names a registered project in any form, and looks for a shell anywhere after `env`, `sudo`, `timeout`, `nice` and `nohup`.

## 0.3.3

- An option value or an API address no longer hides the project from this check.

## 0.3.2

- Security: `gh-read.sh api` takes only options that read. In 0.3.1, a form such as `-iiX DELETE` got through.
- The hook also refuses text that goes to a shell through `{ ...; }`, `tee >(...)` or a wrapper with option values, and finds the project in the address of an issue or a pull request.

## 0.3.1

- Security: the skills and agents read issues, pull requests and comments through one script, `gh-read.sh`, which only reads. Before, agents sometimes wrote a command that would have run such text in the shell. In the cases that we found, Claude Code refused the command.
- The hook refuses a command that runs text from GitHub about a registered project as code, for example `gh pr view 1 | bash`. It does not follow variables, files or loops.
- The hook also sees `gh` after `nice` and `rtk`.
- A search on GitHub that fails is no longer taken for a search without results.

## 0.3.0

The first public version.

- `/patch-prospector:init` registers a project: it finds the build commands, conventions and AI policy and writes a profile.
- `/patch-prospector:discover` finds a defect in one module, reviews whether a fix would be merged, implements it with a test on a local branch, and drafts the issue and the pull request.
- `/patch-prospector:submit` checks the drafts against the current code, runs the build, pushes to the fork, and creates the issue and the pull request.
- A hook asks before an issue or a pull request is created for a registered project. Projects can be allowed to submit unattended.
- Profiles, drafts and notes stay in a work folder that updates do not touch.
- A ready-made profile for `jenkinsci/jenkins`, which `init` fills in for your account and computer.
