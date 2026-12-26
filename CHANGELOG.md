# Changelog

User-visible changes are recorded here in Keep a Changelog style. Versioning
follows the [family standard](https://github.com/kagome-sh/.github/blob/master/VERSIONING.md);
publication follows the [release checklist](Documentation/Reference/Release.md).

## Unreleased

- Introduce the `facet` command, `facet.yaml`, `facet.lock` and the Kagome XDG layout.
- Show resolved Kagome paths and their configuration sources in workspace doctor.
- Manage CLI profiles with login, list, cooldown and remove. Launch agents with kago.

## 0.3.9

### Added

- Add `agents plugin add` and `agents plugin remove` to manage declarative
  `hostPlugin` entries in `agents.yaml` for marketplace and bundle plugins,
  applying directly by default with `--dry-run` previews, optional `--no-sync`
  on add and default unmanage or ownership-checked `--disable` / `--uninstall`
  cleanup on remove.
- Add JSON output kinds `plugin.add` and `plugin.remove`.

### Changed

- Update the `agents-tools/agents-core` dependency to `"0.4.0"..<"0.5.0"`.

## 0.3.8

### Changed

- The root help groups 17 commands by purpose. Migrate to `skill`,
  `instruction`, `plugin` and `component`. Use `component add-group` for
  exported groups and `component import` or `component export-patch` for
  producer documents and patches.
- Use `package` for dependencies, `package catalog` for release catalogs
  and `package bundle` for archives. The new paths include `package list`,
  `package catalog add`, `package catalog remove` and
  `package bundle export-plugin`. Source policy settings are under
  `policy source`, and cache mutations use `--apply`.
- Use `doctor --source` or `doctor --host` for source credential diagnostics.
  Credential export has been removed. Run `manifest` for a summary or
  `manifest --json` for the existing JSON contract.
- Use `credentials status [provider] [--domain cli|app]` for profile status
  and `credentials cli exec` with an explicit profile and command. Run
  `credentials cli alias sync` to reconcile links, then use an explicit alias
  such as `codex-work`. Alias inspection, shell setup and launch previews are
  under `credentials cli alias`. The CLI no longer manages cooldowns.
- Use `usage [provider] --profile <name> --latest` for live quota. Omitting
  filters refreshes all eligible CLI profiles and includes offline usage for
  the rest. A failed refresh is shown in the report and returns exit 1.
- Credential status, launch previews and usage reports move to schema version
  2. Launch previews use `alias` for the optional alias name. The bundled
  SwiftBar example reads the new status and usage reports.

### Fixed

- Credential doctor checks provider authentication directly and tolerates
  normal token rotation and unrelated runtime files.
- Source credential diagnostics and provider command parsing redact invalid
  arguments and private provider failures.

## 0.3.7

### Added

- Manage isolated CLI profiles for Antigravity, Claude Code and Codex. Launch
  commands with a named profile or automatic selection, preview the environment,
  set cooldowns and install suffixed shims.
- Save and switch macOS app logins, roll back a switch or restore the original
  login. Inspect both account domains with `credentials status` and
  `credentials doctor`.
- Read offline usage, poll saved observations with `--cached`, refresh supported
  CLI quotas and ingest status lines. Includes versioned JSON reports and a
  SwiftBar example.

### Changed

- Use the renamed `agents-tools/agents-core` package for shared behavior.

## [0.3.6] - 2026-12-11

Built on agents-tools/core 0.3.7.

### Added

- Synchronize Cursor user-scope local plugins and project-scope plugin settings.
- Generate native Cursor rules for user instructions and for project sections
  not shared through `AGENTS.md`.

### Changed

- Show outdated host plugins in list and sync output, report successful
  refreshes as `updated`, and include planned file copies and removals in
  human and JSON sync previews.
- Bump `plugins list --json` (`hostPlugins`) and `plugins sync --json`
  (`hostPluginSync`) to `schemaVersion: 2` for `drift: "content"`,
  `outcome: "updated"`, `preview.fileChanges`, and string/`null` configuration
  values. JSON consumers must accept `schemaVersion: 2` and these new values.

## [0.3.5] - 2026-12-07

Built on agents-tools/core 0.3.6.

### Changed

- Reuse verified Git exports during skill and instruction discovery and
  application, and group APFS directory flushes in state transactions while
  preserving recovery after interruption.

### Fixed

- Materialize external Antigravity project plugin bundles into
  `.agents/local-plugins/<id>` and register them via workspace-relative
  `.agents/plugins.json` entries so project-scoped plugins stay within the
  active project root.
- Clear POSIX write bits (`0o222`) on materialized Antigravity project plugin
  regular files while keeping directories owner-writable (`0o700`), and detect
  POSIX mode drift during `agents plugins sync`.

## [0.3.4] - 2026-12-05

Built on agents-tools/core 0.3.4.

### Changed

- Install user-scope skills in the private directories for Codex, Claude Code,
  Cursor, Gemini CLI, OpenCode, and Antigravity. User-scope skill commands
  never write to `~/.agents/skills`. Project-scope placement stays the same.
- `agents doctor --scope user` replaces `codex-legacy-skill-link` with
  `shared-user-skill` advisory warnings for skill directories and symlinks in
  `~/.agents/skills`, including hidden entries and dangling links. Doctor still
  checks host plugin drift, skill collisions, and per-agent listing budgets
  across the host-private directories and the shared directories each host scans.

### Upgrading from 0.3.2 or 0.3.3

Finish pending user transactions with your prior version. Set aside the old
`~/.agents/agents.resolved` and move previously managed skill entries out of
their private install directories before running
`agents update --apply --scope user`. Skills left in `~/.agents/skills` remain
discoverable as read-only, unmanaged entries.

## [0.3.3] - 2026-12-01

Built on agents-tools/core 0.3.3.

### Fixed

- Materialize only the Git files required by the resolved ledger and retire
  oversized or expired pins atomically during combined updates.
- Preserve live-edit skill paths during filtered updates such as
  `agents instructions update --scope user` without deadlocking on unrelated
  root skills.
- Store exact Git instruction and include coordinates for Antigravity rules
  while keeping offline restore support for existing self-contained locks.
- Verify locked instruction bodies, includes, and prompt inputs independently
  of deployed files during `agents doctor` audits.

## [0.3.2] - 2026-11-30

Built on agents-tools/core 0.3.2.

### Added

- List declared and observed host plugins with `agents plugins list`. Preview
  changes with `agents plugins sync` and synchronize with `--apply`.
- Doctor reports advisory host plugin drift, skill collisions, legacy Codex
  shared skill links, and skill listing budgets.

### Changed

- New user-scope Codex skill installations use `~/.codex/skills`. Use
  `agents doctor --scope user --agent codex` to identify legacy shared links.

## [0.3.1] - 2026-11-29

### Added

- Inspect available components, add exported groups and import supported native
  configuration with a preview. Review changes with `agents update` and apply
  them with `agents update --apply`.
- Inspect the complete declaration and its diagnostics with
  `agents manifest dump --json`. See the [report contract](Documentation/Reference/ManifestDump.md).
- Search the MCP registry, inspect server details and test a configured connection.
- Export and import portable configuration bundles. Publish packages to a marketplace,
  inspect dependencies and review locked deployments and upgrades.
- Inspect allowed package sources and credential availability, manage the download cache,
  audit prompt content and export local edits as patches for their producers.
- Review package lifecycle actions and manage project trust. Install selected Antigravity
  instruction rules at user or project scope.

### Changed

- Project declarations use `.agent/agents.yaml` and user declarations use
  `~/.agents/agents.yaml`. Resolved configuration uses the version 2 JSON ledger.

## [0.2.0] - 2026-10-27

Built on agents-tools/core 0.2.0.

### Added

- `agents instructions add . <names…>` and `agents instructions list .` use the
  project's own instructions in `.agent/instructions/`.
- `agents instructions export [--root <dir>…] [--json]` maps the locked targets
  of the user scope and each project to their sections, without writing.
- `agents instructions update --apply --replace` takes over target files that
  agents did not generate.
- Instruction source listings show each file's heading level, description and
  `paths`.

### Changed

- **Breaking:** instruction targets are generated in full from instructions
  files with front matter; custom content around managed blocks and conflict
  adoption are gone. `--replace` on `instructions add` now takes over files
  that agents did not generate, after printing
  `Take over <path>, which agents did not generate` and the diff. A file that
  agents did not generate also stops `install` and `remove`. Removal names an
  edited target it leaves in place, and `add` names the sections each target
  received.
- `agents.json` and `agents.resolved` are written in Prettier's default JSON
  layout; `agents instructions update --apply` rewrites files in the earlier
  layout even when their content is unchanged.
- **Breaking:** `agents instructions init <name>` creates
  `.agent/instructions/<name>.md` in the current project, with front matter.
- **Breaking:** update, instruction update and install JSON reports use
  `schemaVersion: 2`. Instruction targets drop `adoptedSections` and
  `conflicts`, add `foreign`, and report `drift` as `clean`, `drifted` or
  `missing`. Doctor's `foreignTarget` and `invalidLink` diagnostics are
  errors, and `conflict` is gone.
- `instructions list --json` no longer reports target `headingOffset`.

## [0.1.2] - 2026-10-25

Built on agents-tools/core 0.1.2.

### Added

- Skill update previews show resolved versions, executable-mode changes and
  per-agent membership, including added, removed, unchanged and changed install
  modes. Missing resolved state is identified as unrecorded membership.
- Skill update completions include available old and new versions. JSON v1
  previews add version, executable and membership metadata.

### Changed

- **Breaking**: Require macOS 15 or later, up from macOS 13. Building from source
  requires Swift 6.3 or later. Upgrade to macOS 15 or later before installing
  0.1.2; source builders must also upgrade to Swift 6.3 or later.
- `agents update` prepares one combined skill and instruction preview;
  `--apply` commits that preparation and merged state in one transaction, then
  prints completions. Failures report the confirmed apply outcome, and recovery
  retries the whole preparation.

## [0.1.1] - 2026-10-20

Built on agents-tools/core 0.1.1.

### Fixed

- Sources accept typed selectors, as in
  `agents skills add larksuite/cli@from:1.0.0@skill:lark-base`: `@branch:`,
  `@ref:`, `@revision:`, `@exact:`, `@from:`, `@minor:`, `@path:`, and
  `@skill:`.
- Adding a source whose last path component another source already uses, such
  as a second `…/skills` repository, declares it under a prefixed alias like
  `anthropics-skills` instead of failing.

## [0.1.0] - 2026-10-19

The first release of `agents`, built on agents-tools/core 0.1.0.

### Added

- Skill commands to add, list, remove, update, and initialize skills, with
  locked installation and diagnostics for project and user scopes.
- Instruction lifecycle commands, managed agent-file sections, and rendering
  of named ChatGPT prompts from locked content.
- Source subscriptions with `watch`, upstream status, file diffs, and
  acknowledgment of seen changes.
- Readable terminal reports and unified diffs alongside JSON output.

### Fixed

- Top-level updates report only changed skills, instructions, and prompts.
- Concise Git errors include actionable remedies.
- Adding or installing a skill never replaces a directory, file, or link that
  the scope's lock does not manage, such as a hand-written skill.

[0.1.2]: https://github.com/agents-tools/cli/releases/tag/0.1.2
[0.1.1]: https://github.com/agents-tools/cli/releases/tag/0.1.1
[0.1.0]: https://github.com/agents-tools/cli/releases/tag/0.1.0
