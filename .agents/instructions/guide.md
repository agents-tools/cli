---
description: Keep the Facet CLI a command layer over core, with its own schemas, contract document and verified CI contexts.
---
# Facet Agent Guide

## Ownership

- Keep command parsing, terminal output, exit codes and JSON schemas here, and
  keep CLI schema types independent of core's encoded representations.
- Keep source resolution, declarations, locks, recovery, discovery, skill
  lifecycle, provider credentials and usage in Kagome Core.
  Use its public APIs.
- Keep behavioral contracts in `Documentation/Reference/CLI.md`. After command
  or schema changes, run `swift build` and regenerate reference tables with
  `kagome-sh/github-workflows/scripts/generate-cli-reference.py --repo . --product facet`.
  Verify with `--check`.
  The executable version lives in `Sources/CLI/EntryPoint.swift`.

## Workflows and Assets

- For workflow changes, run `actionlint` on every workflow. Verify the required
  checks on a real candidate run before changing required-check settings.
- The demo job builds the executable and prepares the recording inputs.
  Render and verify the terminal SVGs and social preview against the DESIGN,
  fonts and catalog in `kagome-sh/.github`.
