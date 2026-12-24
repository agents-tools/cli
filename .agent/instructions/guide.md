---
description: Keep the agents CLI a command layer over core, with its own schemas, contract document and verified CI contexts.
---
# cli Agent Guide

## Ownership

- Keep command parsing, terminal output, exit codes and JSON schemas here, and
  keep CLI schema types independent of core's encoded representations.
- Keep source resolution, declarations, locks, recovery, discovery, skill
  lifecycle, provider credentials and usage in agents-tools/agents-core.
  Use its public APIs.
- Keep behavioral contracts in `Documentation/Reference/CLI.md`. After command
  or schema changes, run `swift build` and `python3 Scripts/generate-cli-reference.py`.
  Verify with `python3 Scripts/generate-cli-reference.py --check`.
  The executable version lives in `Sources/CLI/EntryPoint.swift`.

## Workflows and Assets

- For workflow changes, run `actionlint` on every workflow. Verify the required
  checks on a real candidate run before changing required-check settings.
- The demo job re-records `recording.json` and uploads it on drift. Render and
  check terminal SVGs and the social preview locally with the
  github-readme-design toolchain against `agents-tools/.github`'s DESIGN, fonts
  and catalog.
