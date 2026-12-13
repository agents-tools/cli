# Releasing agents

Release in dependency order: **agents-tools/agents-core → agents and skill → their
Homebrew taps**. This checklist owns the `agents` executable release. Core owns
its [release policy](https://github.com/agents-tools/agents-core/blob/master/Documentation/Reference/Release.md);
the [agents tap](https://github.com/agents-tools/homebrew-tap#readme) owns formula
maintenance and publication. Tagging, releases, and tap publication require
maintainer authorization.

Each block is a single command chain that stops at the first failure; tagging
and publishing each refuse to run unless the earlier blocks set their markers.

## Prepare the Candidate

Release timing follows the family [versioning policy](https://github.com/agents-tools/.github/blob/master/VERSIONING.md),
which defers to the governing delivery workflow. Include the version change and
changelog entry in the requirement's final delivery candidate.

1. In a task worktree based on current `origin/master`, select a published core
   version. Replace the development revision pin with a
   minor-bounded range while core is `0.x`, for example:

   ```swift
   .package(url: "https://github.com/agents-tools/agents-core.git", "0.3.8"..<"0.4.0")
   ```

   Use the actual released version and the next minor version with patch zero.
   Once core is `1.x`, use `from:` to allow compatible updates up to the next
   major. Resolve dependencies and commit `Package.resolved` with the manifest.
2. Choose the CLI version under the family
   [versioning policy](https://github.com/agents-tools/.github/blob/master/VERSIONING.md).
   Update `BuildInfo.version` in `Sources/CLI/EntryPoint.swift`;
   it is compiled into the binary and works in source archives without Git.
   Tests compare output against this constant, not a duplicate version literal.
3. Move the shipped entries from [Unreleased](../../CHANGELOG.md#unreleased)
   into a versioned section, retaining Unreleased for subsequent work. Prepare
   release notes covering changes, fixes, and upgrade steps. Follow the
   organization's [maintenance change flow](https://github.com/agents-tools/.github/blob/master/MAINTENANCE.md#change-flow).

## Verify the Release Commit

The CLI builds from source on macOS and Linux; [Package.swift](../../Package.swift)
defines the minimum toolchain and macOS versions. Shared CI validates Xcode
26.6 on `macos-26` and the pinned Swift 6.4.1 Noble Linux image in
[package configuration](../../.github/swift-package.json). The local validation
commands below use macOS's Xcode tools.

Use a clean task or detached worktree at the exact merged release candidate.
Do not build in the main checkout. Fetch tags, record `release_commit`, and
confirm it equals `origin/master`. Confirm CI passed on this exact commit,
with required checks `policy / policy` and `validate / result`, including strict
format, release build, package tests, and the terminal recording check.

Run this local validation to completion independently of development CI runs;
development CI is not release validation.

```sh
unset checked_commit checked_version verified_tag &&
  git fetch origin --tags &&
  release_commit=$(git rev-parse HEAD) &&
  master_commit=$(git rev-parse origin/master) &&
  test "$release_commit" = "$master_commit" &&
  worktree_status=$(git status --porcelain) &&
  test -z "$worktree_status" &&
  rm -rf .build/release-validation &&
  swift build -c release --scratch-path .build/release-validation \
    --disable-dependency-cache --manifest-cache none &&
  env -u CODEX_HOME -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME \
    -u XDG_STATE_HOME -u XDG_CACHE_HOME swift test \
    --scratch-path .build/release-validation \
    --disable-dependency-cache --manifest-cache none &&
  xcrun swift-format lint --strict --configuration .swift-format --recursive Package.swift Sources Tests &&
  .build/release-validation/release/agents --help &&
  checked_commit=$release_commit
```

Lint must produce zero findings. Before tagging, also run a read-only smoke
check of the built release binary against realistic user host configuration
(such as `.build/release-validation/release/agents plugins list --scope user --json`
and `.build/release-validation/release/agents doctor --scope user --json`) to
verify real-scale configuration parsing without mutating host state. Set the
intended version explicitly. `agents`
uses unprefixed `X.Y.Z` tags, matching agents-tools/agents-core.

Before using the intended version, run the guard below once with a deliberately
different proposed version. Immediately confirm that
`test "$?" -ne 0 && test -z "${checked_version+x}"` succeeds, then rerun the guard
with the intended version.

```sh
unset checked_version verified_tag &&
  version=X.Y.Z &&
  tag="$version" &&
  actual=$(.build/release-validation/release/agents --version) &&
  test "$actual" = "agents $version" &&
  existing=$(git tag --list "$tag") &&
  test -z "$existing" &&
  worktree_status=$(git status --porcelain) &&
  test -z "$worktree_status" &&
  head=$(git rev-parse HEAD) &&
  test "$head" = "$release_commit" &&
  checked_version=$version
```

If the commit, manifest, resolution file, or version changes, repeat preflight.

## Publish the CLI

With the configured local signing key available, create a signed annotated tag
on the checked commit. Never move or reuse a published tag.

```sh
unset verified_tag &&
  test "${checked_commit:-}" = "$release_commit" &&
  test "${checked_version:-}" = "$version" &&
  git tag -s "$tag" "$release_commit" -m "Release $version" &&
  git verify-tag "$tag" &&
  tag_commit=$(git rev-parse "$tag^{commit}") &&
  test "$tag_commit" = "$release_commit" &&
  verified_tag=$tag
```

Set `notes_file` to the prepared release notes. Push and verify the remote
annotated tag's peeled commit before creating the GitHub release:

```sh
test "${checked_commit:-}" = "$release_commit" &&
  test "${checked_version:-}" = "$version" &&
  test "${verified_tag:-}" = "$tag" &&
  git push origin "refs/tags/$tag" &&
  remote_ref=$(git ls-remote --exit-code origin "refs/tags/$tag^{}") &&
  test "${remote_ref%%[[:space:]]*}" = "$release_commit" &&
  gh release create "$tag" --verify-tag --title "$tag" --notes-file "$notes_file"
```

`--verify-tag` checks existence, so the separate commit comparison is required.
Verify the published version, commit, and notes.

## Verify Homebrew distribution

After publishing a stable CLI release, check the [tap updater](https://github.com/agents-tools/homebrew-tap/actions/workflows/update-releases.yml).
It checks hourly and can be dispatched manually. It computes the SHA-256 of the published source archive and proposes the stable URL and checksum together. The HEAD channel continues to build from `master`.

Follow the update PR in the [Homebrew tap](https://github.com/agents-tools/homebrew-tap/pulls). The tap checks the formula, builds changed formulae from source, and tests the executable. After its checks pass, the updater merges the verified revision on a subsequent run. If a release changes build requirements or installation behavior, update the formula and its tests in the tap through a reviewed change.

Confirm that the published formula selects the intended release and its test reports the expected CLI version. Record the release commit, core pin, archive digest and tap merge with the release handoff.
