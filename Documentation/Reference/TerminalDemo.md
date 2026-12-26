# Terminal Demo

Edit [script.yml](../../.github/assets/terminal/script.yml) to change the
README session's fixture, commands, or expectations. The generated
[recording](../../.github/assets/terminal/recording.json) and
[light](../../.github/assets/terminal/terminal-light.svg) and
[dark](../../.github/assets/terminal/terminal-dark.svg) SVGs live beside it.

## Recording validation

[CI](../../.github/workflows/ci.yml) calls the shared Swift package workflow
with [package configuration](../../.github/swift-package.json). Its `demo`
option selects the `facet` product and uses the default script path,
`.github/assets/terminal/script.yml`.

The `demo` job builds the release executable and prepares the script and
recording inputs. Required checks are `policy / policy` and `validate / result`.

## Local rendering and checks

Record the script with the built `facet` executable, then render and check
the recording, light and dark SVGs, and social preview. Run from a task
worktree and keep temporary inputs under ignored `.build/`.

Render and check terminal SVGs and the
[social preview](../../.github/assets/social-preview/social-preview.png) locally
against [kagome-sh/.github](https://github.com/kagome-sh/.github)'s
`DESIGN.md`, `.github/design/fonts`, and `profile/catalog.json`. The catalog
entry is `facet`; its light-page icon is this checkout's
`.github/assets/logo/logo.png`. Terminal SVGs outline text in Google Sans Code.

Review both terminal appearances and the social preview. Commit accepted
recording and rendered asset changes with their script or design inputs.
