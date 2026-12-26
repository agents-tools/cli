# Contributing

Follow the organization's
[contributing guide](https://github.com/kagome-sh/.github/blob/master/CONTRIBUTING.md)
and [maintenance change flow](https://github.com/kagome-sh/.github/blob/master/MAINTENANCE.md#change-flow).
Use a task worktree, signed Conventional Commits, and the
[development checks](README.md#development). Push and merge require maintainer
authorization.

Source builds support macOS and Linux; [Package.swift](Package.swift) defines the
minimum toolchain and macOS versions. Shared CI compiles and tests with Xcode
26.6 on `macos-26` and a pinned Swift 6.4.1 Noble container image for Linux.

Package validation is configured in [.github/swift-package.json](.github/swift-package.json)
and runs through [kagome-sh/github-workflows](https://github.com/kagome-sh/github-workflows#readme).
Keep shared callers pinned to the same full commit and run `actionlint` on every
workflow after edits. Required checks are exactly `policy / policy` and
`validate / result`. Behavior assertions belong in the package's Swift tests;
executable tests use `CLIFixture` for temporary homes and an allowlisted environment.

The demo job builds the executable and prepares the recording inputs. Render
and check the recording, terminal SVGs and social preview locally
against `kagome-sh/.github`'s DESIGN,
fonts and catalog. Follow [terminal demo maintenance](Documentation/Reference/TerminalDemo.md)
for the renderer reference and asset locations.
