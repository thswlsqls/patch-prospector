# Changelog

## 0.3.0

The first public version.

- `/patch-prospector:init` registers a project: it finds the build commands, conventions and AI policy and writes a profile.
- `/patch-prospector:discover` finds a defect in one module, reviews whether a fix would be merged, implements it with a test on a local branch, and drafts the issue and the pull request.
- `/patch-prospector:submit` checks the drafts against the current code, runs the build, pushes to the fork, and creates the issue and the pull request.
- A hook asks before an issue or a pull request is created for a registered project. Projects can be allowed to submit unattended.
- Profiles, drafts and notes stay in a work folder that updates do not touch.
- A ready-made profile for `jenkinsci/jenkins`, which `init` fills in for your account and computer.
