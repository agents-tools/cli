# Documentation

This directory indexes repository-native documentation for `kagome-sh/facet`.

## Areas

- [Architecture](Architecture/README.md): current truth for package structure
  and documentation placement
- [Proposals](Proposals/README.md): design-in-progress and open alternatives
- [Decisions](Decisions/README.md): accepted decisions and rationale
- [Migrations](Migrations/README.md): transition and cutover records
- [Archive](Archive/README.md): retired or superseded material kept for record
- [CLI behavior](Reference/CLI.md) covers scope, state, host rules and exit status.
- [Commands](Reference/Commands.md) lists arguments and defaults from executable help.
- [JSON reports](Reference/JSONSchemas.md) indexes the [machine-readable schemas](Reference/Schemas/).
- [Manifest dump](Reference/ManifestDump.md): producer-owned YAML manifest JSON contract
  exposed by `facet manifest --json`.
- [SwiftBar example](../Examples/swiftbar-facet.10s.sh) for cached usage and
  provider status.
- [Release checklist](Reference/Release.md): prepare and verify release commits,
  publish signed tags, and validate the Homebrew formula.
- [Terminal demo maintenance](Reference/TerminalDemo.md): review CI recording
  drift and locally render and check terminal SVGs and the social preview.
- [Logo](../.github/assets/logo/): rendered from the Facet icon in
  [kagome-sh/.github](https://github.com/kagome-sh/.github/blob/master/DESIGN.md).
- [README terminal assets](../.github/assets/terminal/): the scripted session,
  generated recording, and light/dark SVGs.
- [Social preview](../.github/assets/social-preview/social-preview.png): the
  catalog-driven repository card rendered and checked locally.

The required CI checks are `policy / policy` and `validate / result`. The demo
job builds the executable and prepares the recording inputs. Local asset rendering uses `kagome-sh/.github`'s DESIGN,
fonts and catalog.

The package manifest owns target and dependency configuration. Shared lifecycle
architecture is documented in
[core](https://github.com/kagome-sh/kagome-core/tree/master/Documentation/Architecture).
Its [command proposal](https://github.com/kagome-sh/kagome-core/blob/master/Documentation/Proposals/AgentInstructions.md)
describes the broader command design; the CLI reference describes the implemented
surface in this repository.
