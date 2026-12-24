<p align="center">
  <a href="https://github.com/agents-tools/cli">
    <img src=".github/assets/logo/logo.png" width="160" alt="agents logo">
  </a>
</p>

<h1 align="center">agents</h1>

<p align="center">
  Manage agent components from declared sources, resolved to exact versions.
</p>

<p align="center">
  <a href="https://github.com/agents-tools/cli/actions/workflows/ci.yml"><img src="https://github.com/agents-tools/cli/actions/workflows/ci.yml/badge.svg?branch=master" alt="CI"></a>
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
an update. `agents` supports Codex, Claude Code, Cursor, Gemini CLI, OpenCode, and Antigravity through
[agents-tools/agents-core](https://github.com/agents-tools/agents-core).

The executable owns commands and terminal presentation. Core owns source
resolution, declarations, locks, discovery, installation, recovery, provider
credentials and usage.

## Quick look

Install a skill and two instruction sections, watch their source, then apply
an upstream change:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)"
            srcset=".github/assets/terminal/terminal-dark.svg">
    <img src=".github/assets/terminal/terminal-light.svg"
         alt="Terminal session: install pdf and two instruction sections, watch their source, and apply an upstream change to AGENTS.md.">
  </picture>
</p>

## Install

On macOS, versions 0.1.2 and later and development builds require macOS 15 or later.
Earlier releases retain their original requirements.

Install the latest release from the Homebrew tap:

```sh
brew install agents-tools/tap/agents
agents --help
```

For a development build of `master`, use:

```sh
brew install --HEAD agents-tools/tap/agents
```

See the [tap documentation](https://github.com/agents-tools/homebrew-tap#readme)
for packaging and channel details.

To build from source on macOS or Linux:

```sh
git clone https://github.com/agents-tools/cli.git
cd cli
swift build -c release
.build/release/agents --help
```

To run from this checkout, use `.build/release/agents` or `swift run agents`.

## Usage

```sh
agents skill add https://github.com/anthropics/skills.git --all --agent codex
agents skill list
agents skill list --scope user --json
agents instruction add /path/to/rules canonical-artifacts
agents instruction init review
agents instruction add . review
agents instruction list
agents instruction update --apply
agents instruction export --json
agents instruction render chatgpt weekly | pbcopy
agents watch add https://github.com/anthropics/skills.git
agents watch
agents watch diff https://github.com/anthropics/skills.git
agents watch seen https://github.com/anthropics/skills.git
agents install
agents install --sync-plugins --dry-run
agents update
agents update --apply
agents skill remove pdf
agents skill init my-skill
agents doctor --root /path/to/project-a /path/to/project-b --json
agents doctor --source team
agents manifest
agents manifest --json
agents manifest migrate --dry-run
agents component list --json
agents component list /path/to/source --alias team --group tools --json
agents component add-group /path/to/source --alias team --group tools
agents component remove review --kind command
agents component import review.md --root /path/to/source --format claudeCommandV1
agents component import review.md --root /path/to/source --format claudeCommandV1 --apply
agents mcp test local-tools --binding token=TOOLS_TOKEN --json
agents plugin list --scope user --json
agents plugin sync --scope user
agents plugin sync --scope user --apply
agents package catalog list
agents package list
agents credentials cli login codex work
agents credentials cli alias list
agents credentials cli exec codex work -- codex
agents credentials status codex --domain cli --json
agents usage codex --domain cli --profile work --latest
agents usage --cached --json
```

Use [provider credentials](Documentation/Reference/CLI.md#provider-credentials)
to run isolated CLI profiles for Codex, Claude Code and Antigravity. On macOS,
switching a saved app login also changes the default bare CLI login. App
snapshots and CLI profiles have separate lifetimes. [Usage](Documentation/Reference/CLI.md#usage)
reports work offline. The [SwiftBar example](Examples/swiftbar-agents.10s.sh)
uses cached quota for polling and requires `jq`.

Declarations live in `.agent/agents.yaml` for project scope or
`~/.agents/agents.yaml` for user scope. The [manifest format](https://github.com/agents-tools/agents-core/blob/master/Documentation/Reference/Manifest.md)
uses a versioned YAML mapping. `agents manifest` summarizes local declarations.
Add `--json` for the manifest object and source locations.

Project scope is the default and uses the current directory. User scope is
selected with `--scope user`. Interactive `agents lifecycle trust --apply`
prompts for confirmation. Provider login can also be interactive.

`watch` subscribes to sources without installing content, reports upstream
changes since the last `watch seen`, and previews file differences. Removing a
subscription with `watch remove` keeps installed skills and instructions.

Instructions are Markdown files with front matter, discovered in a source's
`instructions/` or `.agents/instructions/` directory, or in the project's own
`.agent/instructions/` as source `.`. For shared Markdown targets, a section
with `paths` goes to the nested file of the directory its patterns share, and
Claude is forwarded where needed. A file that agents did not generate is
taken over only with `--replace`. Use `--agent antigravity` on `instruction add`
to install one Markdown rule per selected section in `.agents/rules/` (project)
or `~/.gemini/config/rules/` (user). Cursor uses `~/.cursor/rules/` for user
instructions and `.cursor/rules/` for project rules that aren't shared through
`AGENTS.md`.
`agents instruction init <name>` creates `.agent/instructions/<name>.md`, and
`agents instruction export` maps locked targets to their sections.

Named ChatGPT prompts are declared in `agents.yaml` and locked with
`agents instruction update --apply`; render emits only their locked sections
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
Preview declaration changes with `agents manifest migrate --dry-run`.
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
[contributing guide](https://github.com/agents-tools/.github/blob/master/CONTRIBUTING.md)
and [maintenance change flow](https://github.com/agents-tools/.github/blob/master/MAINTENANCE.md#change-flow),
then follow the repository's [contributing guide](CONTRIBUTING.md) and
[development instructions](#development) below.

### Development

```sh
swift build
python3 - <<'PYTEST'
import os, subprocess, tempfile
with tempfile.TemporaryDirectory(prefix="agents-test-home-") as test_home:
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

Core is pinned to an exact development revision in `Package.swift` and
`Package.resolved`. To use an authorized local core worktree without changing
the package manifest:

```sh
swift package resolve
swift package edit agents-core --path /path/to/agents-core-worktree
# Run the isolated test command above.
swift package unedit agents-core
```

Keep the local edit inside your authorized development scope. Follow the
[release checklist](Documentation/Reference/Release.md) when preparing a release.
The CLI version is defined once in `Sources/CLI/EntryPoint.swift`.

### Continuous integration

The workflows run on branch pushes, pull requests, and manual dispatch. Source
policy also runs when a pull-request title changes. The required contexts are
declared in the organization's
[maintenance standard](https://github.com/agents-tools/.github/blob/master/MAINTENANCE.md#activation-and-required-checks):

| Context | Validation |
| --- | --- |
| `policy / policy` | Conventional Commit subjects, PR title, and added-line policy |
| `validate / result` | Strict format lint, package tests, release build, and terminal recording check |

[Package configuration](.github/swift-package.json) selects Xcode 26.6 on
`macos-26` and a pinned Swift 6.4.1 Noble container image for Linux validation.
The Linux job installs the SQLite development package and runs the CLI suite
as the checkout owner.
[Package.swift](Package.swift) defines the minimum toolchain and macOS versions.
Formatting uses the default paths: `Package.swift`, `Sources`, and `Tests`.
Executable tests cover help, version, and usage errors in an isolated environment.

The shared workflow's `demo` job builds `agents` and re-records
[script.yml](.github/assets/terminal/script.yml). On drift it uploads the
regenerated `recording.json` for review. Terminal SVGs and the committed
[social preview](.github/assets/social-preview/social-preview.png) are rendered
and checked locally with the github-readme-design toolchain against
`agents-tools/.github`'s DESIGN, fonts and catalog. See
[terminal demo maintenance](Documentation/Reference/TerminalDemo.md).

Shared callers use the same full commit SHA from
[agents-tools/github-workflows](https://github.com/agents-tools/github-workflows#readme).
For workflow edits, run `actionlint` on every workflow alongside the development
checks above. Verify the required contexts on a real candidate run before
changing required-check settings. Weekly Dependabot updates cover Swift packages
and GitHub Actions.

## License

agents is available under the [MIT License](LICENSE).
