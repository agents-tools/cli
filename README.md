<p align="center">
  <a href="https://github.com/kagome-sh/facet">
    <img src=".github/assets/logo/logo.png" width="160" alt="Facet logo">
  </a>
</p>

<h1 align="center">Facet</h1>

<p align="center">
  Manage agent components from declared sources, resolved to exact versions.
</p>

<p align="center">
  <a href="https://github.com/kagome-sh/facet/actions/workflows/ci.yml"><img src="https://github.com/kagome-sh/facet/actions/workflows/ci.yml/badge.svg?branch=master" alt="CI"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-6.3%2B-F05138" alt="Swift 6.3+"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/platforms-macOS%2015%2B%20%7C%20Linux-lightgrey" alt="Platforms: macOS 15+ and Linux"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
</p>

<p align="center">
  <a href="#overview">Overview</a> ·
  <a href="#quick-look">Quick look</a> ·
  <a href="#install">Install</a> ·
  <a href="#usage">Usage</a> ·
  <a href="#requirements">Requirements</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="#contributing">Contributing</a> ·
  <a href="#license">License</a>
</p>

## Overview

Declare skills, instructions, commands, subagents, MCP servers and settings once,
restore their locked content with `install`, and preview changes before applying
an update. Facet supports Codex, Claude Code, Cursor, Gemini CLI, OpenCode, and Antigravity through
[kagome-sh/kagome-core](https://github.com/kagome-sh/kagome-core).

The executable owns commands and terminal presentation. Core owns source
resolution, declarations, locks, discovery, installation, recovery, provider
credentials and usage.

## Quick look

Install a skill and two instruction sections, then apply
an upstream change:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)"
            srcset=".github/assets/terminal/terminal-dark.svg">
    <img src=".github/assets/terminal/terminal-light.svg"
         alt="Terminal session: install pdf and two instruction sections, and apply an upstream change to AGENTS.md.">
  </picture>
</p>

## Install

Install the CLI through the Kagome Homebrew tap on macOS:

```sh
brew install kagome-sh/tap/facet
facet --help
```

To build from source on macOS or Linux, place the Kagome Core and Facet checkouts side by side:

```sh
git clone https://github.com/kagome-sh/kagome-core.git
git clone https://github.com/kagome-sh/facet.git
cd facet
swift build -c release
.build/release/facet --help
```

From this checkout, use `swift run facet`.

## Usage

```sh
facet skill add https://github.com/anthropics/skills.git --all --agent codex
facet skill list
facet skill list --scope user --json
facet instruction add /path/to/rules canonical-artifacts
facet instruction init review
facet instruction add . review
facet instruction list
facet instruction update --apply
facet instruction export --json
facet instruction render chatgpt weekly | pbcopy
facet install
facet install --sync-plugins --dry-run
facet update
facet update --apply
facet skill remove pdf
facet skill init my-skill
facet doctor --root /path/to/project-a /path/to/project-b --json
facet doctor --source team
facet manifest
facet manifest --json
facet component list --json
facet component list /path/to/source --alias team --group tools --json
facet component add-group /path/to/source --alias team --group tools
facet component remove review --kind command
facet component import review.md --root /path/to/source --format claudeCommandV1
facet component import review.md --root /path/to/source --format claudeCommandV1 --apply
facet mcp test local-tools --binding token=TOOLS_TOKEN --json
facet plugin list --scope user --json
facet plugin sync --scope user
facet plugin sync --scope user --apply
facet package catalog list
facet package list
facet credentials cli login codex work
facet credentials cli list
facet credentials status codex --domain cli --json
facet usage codex --domain cli --profile work --latest
facet usage --cached --json
```

Use [provider credentials](Documentation/Reference/CLI.md#provider-credentials)
to manage isolated CLI profiles for Codex, Claude Code and Antigravity.
[kago](https://github.com/kagome-sh/kago) runs agents with those profiles.
On macOS, switching a saved app login also changes the default bare CLI login.
[Usage](Documentation/Reference/CLI.md#usage) reports work offline. The
[SwiftBar example](Examples/swiftbar-facet.10s.sh) uses cached quota for polling and requires `jq`.

Declarations live in `facet.yaml` for project scope or
`~/.config/kagome/facet.yaml` for user scope. The [manifest format](https://github.com/kagome-sh/kagome-core/blob/master/Documentation/Reference/Manifest.md)
uses a versioned YAML mapping. `facet manifest` summarizes local declarations.
Add `--json` for the manifest object and source locations.

Project scope is the default and uses the current directory. User scope is
selected with `--scope user`. Interactive `facet lifecycle trust --apply`
prompts for confirmation. Provider login can also be interactive.

Instructions are Markdown files with front matter, discovered in a source's
`instructions/` or `.agents/instructions/` directory, or from the project's own
`.agents/instructions/` as source `.`. For shared Markdown targets, a section
with `paths` goes to the nested file of the directory its patterns share, and
Claude is forwarded where needed. A file that Facet did not generate is
taken over only with `--replace`. Use `--agent antigravity` on `instruction add`
to install one Markdown rule per selected section in `.agents/rules/` (project)
or `~/.gemini/config/rules/` (user). Cursor uses `~/.cursor/rules/` for user
instructions and `.cursor/rules/` for project rules that aren't shared through
`AGENTS.md`.
`facet instruction init <name>` creates `.agents/instructions/<name>.md`, and
`facet instruction export` maps locked targets to their sections.

Named ChatGPT prompts are declared in `facet.yaml` and locked with
`facet instruction update --apply`; render emits only their locked sections
and optional custom content. Updates identify changed prompts to re-paste.
Top-level `update` previews all declared components and applies them in one
transaction. `install` restores the exact locked components in one transaction;
`doctor` audits managed deployments without recovery or writes. All three
support combined `--json` reports.

`component list` inspects current components or discovers an exported source
group. `component add-group` applies that group. `component remove` uses an exact
managed identity and optional occurrence when names are ambiguous. Producer-owned
members remain editable at their declaring source. `component import` previews an explicit
producer document and applies its canonical intent only with `--apply`.

`mcp test` explicitly starts or contacts one selected managed MCP server and
discovers its tools. Runtime bindings use repeated `--binding NAME=ENV_VAR`
mappings on apply or test commands. Values are read only when Core requests that
symbolic binding and are not included in reports. `plugin list` compares
declared `kind: plugin` entries in `mode: host` against observed Codex, Claude
Code, Antigravity, Cursor, and Gemini CLI state without running host commands.
Use `mode: components` to expand a bundle into selected members.
Plain `install` restores file-based plugins in the static transaction.
Use `install --sync-plugins` to run vendor synchronization after it commits.
`plugin sync` previews installs, refreshes, and enablement changes and applies
them only with `--apply`. See [Commands](Documentation/Reference/Commands.md)
for selection options and [JSON reports](Documentation/Reference/JSONSchemas.md) for schemas.

## Requirements

- macOS 15 or later, or Linux (source build).
- Swift 6.3 or later to build from source.
- SQLite 3 headers and library for Linux source builds (`libsqlite3-dev` on Ubuntu).
- Git for Git-backed sources.

## Documentation

The [documentation index](Documentation/README.md) links the command reference,
JSON schemas, and release checklist. Start with the
[CLI reference](Documentation/Reference/CLI.md) for behavior, state locations,
output, and exit codes. See the [changelog](CHANGELOG.md) for user-visible changes.

## Contributing

Read the organization's
[contributing guide](https://github.com/kagome-sh/.github/blob/master/CONTRIBUTING.md)
and [maintenance change flow](https://github.com/kagome-sh/.github/blob/master/MAINTENANCE.md#change-flow),
then follow the repository's [contributing guide](CONTRIBUTING.md) and
[development instructions](#development) below.

### Development

```sh
swift build
python3 - <<'PYTEST'
import os, subprocess, tempfile
with tempfile.TemporaryDirectory(prefix="facet-test-home-") as test_home:
    environment = {key: value for key, value in os.environ.items()
                   if key not in ("CODEX_HOME", "CLAUDE_CONFIG_DIR")
                   and not key.startswith(("XDG_", "GIT_"))}
    environment.update(HOME=test_home, GIT_CONFIG_NOSYSTEM="1",
                       GIT_CONFIG_GLOBAL="/dev/null")
    subprocess.run(["swift", "test"], env=environment, check=True)
PYTEST
swift build -c release
swift format lint --strict --configuration .swift-format --recursive Package.swift Sources Tests
```

Executable tests create local Git sources and isolated homes in the system
temporary directory. Every child process uses an explicit environment rather
than inheriting agent or Git configuration. Fixtures are removed after tests.

SwiftPM resolves Core from the adjacent `../kagome-core` checkout. Follow the
[release checklist](Documentation/Reference/Release.md) when preparing a release.
The CLI version is defined once in `Sources/CLI/EntryPoint.swift`.

### Continuous integration

The workflows run on branch pushes, pull requests, and manual dispatch. Source
policy also runs when a pull-request title changes. The required contexts are
declared in the organization's
[maintenance standard](https://github.com/kagome-sh/.github/blob/master/MAINTENANCE.md#activation-and-required-checks):

| Context | Validation |
| --- | --- |
| `policy / policy` | Conventional Commit subjects, PR title, and added-line policy |
| `validate / result` | Strict format lint, package tests, and demo build |

[Package configuration](.github/swift-package.json) selects Xcode 26.6 on
`macos-26` and a pinned Swift 6.4.1 Noble container image for Linux validation.
The Linux job installs the SQLite development package and runs the CLI suite
as the checkout owner.
[Package.swift](Package.swift) defines the minimum toolchain and macOS versions.
Formatting uses the default paths: `Package.swift`, `Sources`, and `Tests`.
Executable tests cover help, version, and usage errors in an isolated environment.

The shared workflow's `demo` job builds `facet` and prepares
[script.yml](.github/assets/terminal/script.yml) and the committed recording. Terminal SVGs and the committed
[social preview](.github/assets/social-preview/social-preview.png) are rendered
and checked locally against
`kagome-sh/.github`'s DESIGN, fonts and catalog. See
[terminal demo maintenance](Documentation/Reference/TerminalDemo.md).

Shared callers use the same full commit SHA from
[kagome-sh/github-workflows](https://github.com/kagome-sh/github-workflows#readme).
For workflow edits, run `actionlint` on every workflow alongside the development
checks above. Verify the required contexts on a real candidate run before
changing required-check settings. Weekly Dependabot updates cover Swift packages
and GitHub Actions.

## License

Facet is available under the [MIT License](LICENSE).
