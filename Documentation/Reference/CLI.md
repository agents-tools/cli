# CLI Reference

See [Commands](Commands.md) or `agents <cmd> --help` for syntax and defaults.
Groups show help unless they have a default subcommand, whose options they accept.
The root reports `agents X.Y.Z` for `--version`. See [JSON schemas](JSONSchemas.md) for machine output.

## Execution and state

Project scope starts in the current directory without searching ancestors. User scope (`--scope user`) uses HOME.
`--path` selects a source search directory. Explicit project roots for inspection must exist.

| Scope | Declaration | Lock | Cache |
| --- | --- | --- | --- |
| Project | `.agent/agents.yaml` | `.agent/agents.resolved` | `.agent/cache/` |
| User | `~/.agents/agents.yaml` | `~/.agents/agents.resolved` | `~/.agents/cache/` |

Commit the project declaration and lock. Ignore `.agent/cache/`, `.agent/.agents.lock` and `.agent/agents.local.yaml`.
Each worktree's `cache/installed.json` tracks applied deployments, shared regions and preserved orphans.
After changing branches, worktrees or locks, preview installation, restore and run doctor.
Host directory overrides leave user state under HOME. Empty scopes allow inspection.
A lock or watch state without its declaration is an error.

- Updates, component imports, plugin sync and package graph changes preview first. A separate `--apply` prepares again.
  Update and component import JSON are preview-only. A preview grants no ownership.
- `install` restores immediately. Its `--dry-run` shows restorations and cleanup without taking a writer lock or running actions.
  Plugin edits and manifest migration also write by default and support dry runs.
- Reads and previews preserve journals, declarations, locks and installations. Pending recovery fails install previews.
  Mutations finish recovery first, announce it on stderr and retry the entire operation once with a fresh report.
  A second recovery or another failure stops execution. Run install in the affected scope to recover.
- Combined update holds one writer lock, prints one preparation and commits that exact plan and merged state together.
  Preparation failure changes nothing. Concurrent edits can invalidate the plan and survive.
  Failed applies distinguish unapplied changes, a commit followed by failure (inspect with doctor), and required recovery.
  Failed combined updates emit neither completions nor successful JSON. Completions follow transaction success.

### Personal declarations

In Git, the effective plan combines repository declarations, matching [user profiles](https://github.com/agents-tools/agents-core/blob/master/Documentation/Reference/Manifest.md#personal-declarations)
and the primary checkout's local overlay, even without a repository manifest.
`explain` shows both roots, manifest presence, overlay status, profile matches, ownership and provenance.
Any matching clause qualifies a profile. Predicates within a clause must all match and a matching `not` excludes it.
Remote matching uses name and normalized identity. Disabled profiles (`disableProfiles` by name or `*`) still report matches.
Compatible components share ownership. Profiles yield to repository and local declarations.
Unresolved profile conflicts and local/repository conflicts exit 1 after reporting. Warnings alone succeed.

`--pure` excludes personal inputs and diagnostics in projects and preserves existing personal deployments on install.
It has no effect in user scope. Personal ownership and pins stay in checkout state.
Local skill and plugin edits require a verified project checkout. `--local` reports the absolute overlay path,
writes there in the primary checkout and deploys separately in the current checkout.
The declaration survives deployment failure. Repository declaration and lock stay unchanged.

## Manifest

`manifest` and `manifest inspect` read existing YAML under a shared lock. They summarize sources and counts
without fetching, resolving symbolic groups or conditions, accessing secrets, inspecting native files or launching programs.
The [manifest dump](ManifestDump.md) passes through byte-for-byte. Core accepts the complete
[format](https://github.com/agents-tools/agents-core/blob/master/Documentation/Reference/Manifest.md) for inspection
and diagnoses unsupported deployment constructs separately. Missing files, invalid input and pending recovery
exit 1 with empty stdout. YAML diagnostics give path, line, UTF-8 byte column, severity, stable code and related locations.

Edits preserve unrelated bytes and comments. Semantic no-ops preserve authored formatting and unchanged updates preserve lock bytes.
Core formats changed locks. Migration validates and atomically marks host registrations and supported user extensions
as `host` and bundle expansion as `components`, preserving quoting and groups. Preview counts affected declarations.
A standalone Claude bundle requires a verified `.claude-plugin/marketplace.json` match or explicit component expansion.
Failure preserves the manifest and ownership. Repeating migration makes no further change.

## Lifecycle actions

Project reviews include administrator, user and current project sources. User reviews exclude project sources.
Listing and validation are read-only. Actions are ordered within source events with zero-based indices.
Scaffolding requires an existing manifest. Saving reviewed events checks the document digest,
and replacement requires force and the reviewed original digest. Saving grants no trust.

Trust binds the exact project declaration to its physical root. Confirm interactively or supply the reviewed digest,
root ID and revision together. Shell actions run with your access and can invoke mutable files outside the digest.
Grants persist for absent paths. Revoke by root ID or unique path.

Simulation defaults to `post-install`. Explicit execution waits for eligible reviewed actions.
Validation errors and failed or withheld explicit execution fail the command. `APM_NO_SCRIPTS=1` blocks starts.

| Package operation | Events |
| --- | --- |
| Applied `install`, package bundle import and package install or deploy | `pre-install`, `post-install` |
| Applied `update`, `skill update`, `package upgrade`, `package lock` | `pre-update`, `post-update` |
| `skill remove`, `instruction remove`, `component remove`, applied `package remove` | `pre-uninstall`, `post-uninstall` |
| Applied `instruction update` | `pre-compile` |

Lock-only operations use their command's events. Previews, inspection and exports run no actions.
Recovery may repeat preparation before submission. Each submitted review gets one attempt.
Action failures are advisory for package operations, whose outcome determines exit status.
Failed applies identify started actions. Reviews show shell or HTTPS origins and trust shows authored actions.
JSON writes and executions send review notices to stderr.

## Sources and skills

Source locations retain existing aliases or use the final path segment, prefixing parent segments then adding a number on collision.
Git defaults to the latest version tag, falling back to the default branch. Select one requirement.
`from` stops before the next major, `upToNextMinor` before the next minor, and an explicit upper bound requires a lower bound and is exclusive.
Typed suffixes start only at recognized labels, preserving SSH addresses. Use at most one of
`@branch:`, `@ref:` (branch, tag or commit), `@revision:`, `@exact:`, `@from:` or `@minor:`,
plus one `@path:` and, for skill add or source listing, one `@skill:`. Encode embedded `@` as `%40`.
Selectors and explicit options must agree and override hosted tree URL fields. Instruction and watch add also accept requirement and path selectors.

Skills accept local paths, Git URLs, shorthands, aliases and well-known HTTP sources.
Source listings ignore recipients. Identify skills by source ID and name because cache paths can change.
Without names, add selects a sole item or lists choices without writing. Names exclude `--all`,
which tracks future membership on unrestricted updates. Removal records exclusions from all-member selections.
Add commits declaration, installations and lock together. Unmanaged files, directories or links block add and install before changes.
Remove drops declarations, files and lock entries for selected recipients. Initialization refuses existing files.

Recipients accept `claude` and `gemini` as aliases and print canonical IDs. Add prefers recorded skill or source recipients,
then declaration defaults (initially Codex and Claude Code). Installed lists include missing or drifted records per recipient.
Link and copy pin verified content from committed Git trees. Personal copies also accept plain local directories.
Edit mode links live local content and rejects requirements. Claude project skills use `.claude/skills`, others `.agents/skills`.
User installs use private `skills-<agent>` lock entries and leave `~/.agents/skills` untouched.

| Agent | Default user directory | Override |
| --- | --- | --- |
| `codex` | `~/.codex/skills` | `$CODEX_HOME/skills` |
| `claude-code` | `~/.claude/skills` | `$CLAUDE_CONFIG_DIR/skills` |
| `cursor` | `~/.cursor/skills` | |
| `gemini-cli` | `~/.gemini/skills` | |
| `opencode` | `~/.config/opencode/skills` | `$XDG_CONFIG_HOME/opencode/skills` |
| `antigravity` | `~/.gemini/config/skills` | |

## Instructions

Git roots, URLs, shorthands and aliases supply committed Markdown recursively under `instructions/` or `.agents/instructions/`
within the search root. Names are relative to the container without `.md`. Local paths must be Git roots.
Source `.` reads working-tree `.agent/instructions/` by bare name and locks by hash.
Initialization creates a new file there. Front matter requires a description and optionally `paths` globs (`*`, `**`, `?`).
The first heading may have any level. Subsequent headings must be deeper.

Add appends in argument order, selecting a sole section or listing choices without mutation when names are absent.
Legacy add sets list recipients. Section `condition.agents` can narrow component recipients, including individual Antigravity assignments.
Update previews replacement recipients and saves on apply. Remove deletes named sections from files and prompts
and sets recipients for the remaining list. Qualify ambiguous names as `source-alias:name`.
Reads use recorded recipients. Lists distinguish available headings and descriptions from locked sections, targets and prompts.

### Physical targets

- Legacy files start with a generation notice and contain complete ordered sections. Project Codex, Claude Code and OpenCode
  share `AGENTS.md`. Gemini uses `GEMINI.md`. User files live in host configuration directories.
  Scoped sections identify patterns below the heading and use their existing common project directory.
  Existing Claude files receive managed imports where needed. Local links must resolve inside the project and are forbidden in user targets.
- Cursor shares project `AGENTS.md` for sections assigned to another host using that file.
  Other sections get individual `.cursor/rules/agents-*.mdc` files, always on unless scoped with a YAML `globs` list and `alwaysApply: false`.
  User rules in `~/.cursor/rules/agents-*.mdc` are always on for projects under HOME through ancestor discovery.
- Antigravity and agy read one `trigger: always_on` Markdown file per section under `.agents/rules/` or `~/.gemini/config/rules/`.
  The 24,000 UTF-8 byte limit includes expanded references and front matter. Errors identify the rule and size.
  Previews advise on the shared 20,000-token global and always-on budget.
  Memex migration requires identical source path, revision and bytes. Differences or unmanaged destinations conflict.

The first-line notice determines legacy ownership even with a lock. Install and update replace drift beneath it.
Nonblank foreign targets block mutations. Only add and applied update can take them over with `--replace` after displaying the diff.
Ordinary add prints completions only. Removal shows diffs and deletes empty targets matching locked bytes.
Edited targets losing their last section stay on disk with a notice and leave the lock.

Export maps user then project locks read-only, reporting missing, pending or unreadable state.
Placement depends on local section content. Changed own sources and cache misses can leave sections unplaced.

### ChatGPT prompts

The `chatgpt` mapping names prompts. Render emits locked sections in order followed by current optional `append` content
relative to the project root or HOME. It preserves tabs, line breaks and final newline behavior without markers or status text.
Rendering never resolves upstream. Missing prompts and prompts without locked sections fail.
Updates identify prompts to paste again when section bytes, membership, order or append path change.
Append content edits take effect at render time without triggering change reports. Clear removed prompts manually.

## Updates and restoration

Updates compare fresh resolutions with disk using declared paths, recipients and modes.
Named skill updates restrict resolution. Unrestricted updates reconcile all selections.
Instruction updates include all sections and prompts. Top-level updates combine components, including state-only changes
such as prompt repins and ordering. Kind-specific applies retain independent transactions.

Install verifies exact locked pins and hashes and restores recorded modes, recipients, packages and file-based plugins
in one static transaction. It leaves edits to own instruction sources intact until instruction update adopts them.
`--offline` requires local or cached objects and compatible remote pins. Missing content fails restoration.
Pure and offline choices persist across previews, recovery and optional vendor sync.

With a valid lock, top-level restore and applied update prune obsolete unchanged managed entries and regions
in the current checkout. Shared unrelated content survives. Modified orphans remain as `drifted-orphan` without blocking other work.
Lost membership can therefore have no deletion diff. Filtered updates preserve unrelated deployments.
A missing repository lock means prior membership is unknown and cannot authorize pruning or takeover.

### Reading changes

- Combined output shows changed items only, or `No changes.` once. Kind-specific empty results name the kind.
  Order is new, changed, repinned (pin alone moved), removed, then name with skills first on ties.
  Pins show selected versions and seven-character revisions without hashes. Absent sides use `none`.
  Both pins disappear for unpinned skills. Membership alone can change an item.
- Changed skills show all previous and prospective recipients sorted by ID, including unchanged membership,
  physical paths and mode transitions even for shared paths or missing files. Identical diffs collapse.
  Divergent copies identify recipients. Cache link moves disappear, live links, internal symlinks and mode changes remain visible.
  Successful completions group added, retained and removed recipients separately per skill and omit unchanged skills.
- Instruction diffs name the physical target and recipients. Sorted recipient changes appear even with identical bytes.
  Completions distinguish created, updated and removed files. Native changes show symbolic values, binding needs and permission changes.
- Update and watch use three-context-line unified diffs with `a/` and `b/` paths, `/dev/null` for missing sides and missing-newline markers.
  Empty file additions and removals, binary differences, link targets and directory changes get summaries.
  Skill paths start with the skill name. Modes `644` and `755` indicate absence or presence of any execute bit.
  Mode-only changes count as changes.

## Watch

Subscriptions live in `agents.yaml` and baselines in adjacent `agents.watch`. Adding or re-adding acknowledges current content
without installation. Aliases, locations and source IDs select subscriptions. Local sources require Git.
Git follows the declared or default branch regardless of version or revision constraints. Well-known sources follow the index.
Seen can acknowledge an older Git commit by resolved ID. Index sources reject revisions.
Removal drops the subscription and baseline and preserves installations, locks and component declarations.

Status and diff may fetch but leave working trees and scope state untouched. Scheduling belongs to callers.
Git counts commits reachable from head excluding those reachable from the seen revision and ignores uncommitted changes.
Index counts changed artifacts. Digest changes may have zero file differences. Only changed items show file counts.
Instruction and artifact suffixes distinguish them from skills. Filter by kind to disambiguate names.
Empty status prints `No watched sources.` and empty diff prints `up to date`.
Confirmations use normalized IDs and abbreviate Git revisions to seven characters.

## Components and import

Inspection reads committed state without recovery or bindings. Missing scopes list empty and pending transactions block inspection.
Inventory exports locked sources and recipients as CycloneDX 1.6 or SPDX 2.3. `SOURCE_DATE_EPOCH` fixes the timestamp.
Group discovery borrows sources and includes existing intent without deploying or running programs.
New locations require distinct aliases. Adding a group applies the canonical group use.

Removal selects a logical component or one authored occurrence, optionally restricted to recipients.
Resolve ambiguous names by kind, identity or occurrence. Stale selections fail and unrelated authored bytes survive.
Conflict takeover and owner-only permission changes require explicit consent and remain subject to ownership checks.

Import profiles include `codexConfigV1`, `claudeSettingsV1`, `cursorMCPV1`, `cursorPluginV1`, `claudeCommandV1`,
`geminiCommandV1`, `openCodeCommandV2`, `rulesyncSourcesV1`, `apmManifest` and `apmLock`.
Import inspects only the chosen producer document within its root, using profile-defined selection.
It reports conversion and claims without granting ownership, deploying or reading binding values.
Apply rereads inputs, captures scope and merges canonical intent transactionally. Blocking diagnostics,
unresolved bindings, alias conflicts and stale inputs prevent writes. Advisory metadata findings allow application.
Patch export records producer, base, paths, exact edits and skip reasons. Identical patches are reusable.
Conflicting files survive and produce a failing partial export.

## Host plugins

Marketplace IDs imply host mode. Bundles require explicit `host` registration or `components` expansion.
Plugin commands operate on host registrations. List and sync use effective declarations.
Listing includes unmanaged entries by default. Local Codex and Claude marketplace copies can be outdated even at equal versions.

| Host | Scope | Installation |
| --- | --- | --- |
| `gemini-cli` | user | Copy a bundle with `gemini-extension.json` into `~/.gemini/extensions/<id>/`. |
| `cursor` | user | Publish a local bundle under `~/.cursor/plugins/local/<id>/` with an ownership receipt. |
| `cursor` | project | Edit `.cursor/settings.json` for a catalog ID or a Git bundle pinned to the locked commit. |
| `antigravity` | project | Register a live workspace path for `source: "."` or a read-only copy of an external bundle under `.agents/local-plugins/`. Marketplace IDs require user scope. |
| `antigravity` | user | Use the vendor CLI for a marketplace ID or bundle. |
| `codex` | project, user | Use the vendor CLI for marketplace installation and apply scoped settings. |
| `claude-code` | project, local, user | Use the vendor CLI with a marketplace ID or matching marketplace bundle. |

Marketplace add selects one host. Bundles may target several and use a declared alias or `.` for the scope root,
with paths relative to discovery. Marketplace overrides apply to Codex and Claude.
Names default to the ID before `@` or final bundle segment. Path `.` uses the source alias. If source and path are both `.`, supply a name.
Cursor project Git IDs use this name. Catalog IDs translate `plugin@marketplace` to `marketplace/plugin`.
Claude host scope alone leaves manifest placement unchanged. User declarations require user scope.
Project declarations allow project or local. Local overlay edits require Claude local scope.

Add saves enabled intent by default then syncs just that declaration unless suppressed.
Exact matches are idempotent. Conflicts fail before saving. Sync failure leaves saved intent for retry or removal.
Removal matches top-level name before ID in the selected manifest. Partial removal keeps other hosts.
Default removal only unmanages. Disable or uninstall runs before editing. Failure or concurrent edits preserve the declaration
and report completed cleanup for retry. Project cleanup can leave user installs and global Codex cache intact.

Claude uninstall retains data but the last uninstall may clear options and secrets.
Cursor user disable removes the verified copy. On missing source or drift, manual cleanup guidance requires a matching receipt.
Unowned directories stay in place. Unmanage using the diagnostic's quoted user command, including `--` for leading hyphens.

Listings and previews run no host commands. Dry runs create no files or directories.
Refused or unverified cleanup previews fail. Applied sync reads back state and reports every result.
Install vendor sync follows static commit. Vendor failure leaves static changes committed. Retry sync in the same scope.
Offline remote steps show diagnostics and fail as unsupported on apply. Local steps may proceed.

Results prioritize installation, refresh, enablement changes, then unchanged. Any failed sync result exits 1.
Applied indicates an attempt even on failure. Sync request and planned removal fields describe intent even in previews.
Command histories include failed attempts with executable first. Settings keys are path segments.
Booleans toggle, arrays replace lists, strings set scalars or append paths, and null removes settings.
Cleanup compares observed state to the requested end state. Uninstall leaves desired enablement unspecified.

## Packages and cache

Project catalog registrations shadow user names. Relative paths resolve against the declaring scope.
Registrations select a directory, Git repository or HTTPS index. Installed roots retain their original catalog even after registration edits.
Private tokens bind to user registrations for one command. Exact index URLs select credentials across aliases.
Authorize dependency indexes separately. Trusted download redirects receive no marketplace token.

Author bundles select first-party instructions, complete skill directories, MCP servers or locked members in `author-package.json`.
Packing reviews paths, members, findings and digest. Publication requires the same reviewed inputs.
Native exports take author and description from the specification. Codex marketplaces require name and category.
Export selects component identities. Dependency edges `[CATALOG:]PACKAGE@REQUIREMENT` inherit the publishing catalog
or pin a Git repository or HTTPS index. Direct import requires self-contained archives. Install others through a catalog.
New installs default to latest. Constraints allow exact, `major:` or `minor:` (below the next boundary), or half-open `lower..<upper`.
Graph upgrades retain constraints and recipients unless replaced. Exact leaf installs without graph options may advance to latest.
Resolution compares locked, eligible and highest published releases for declared or prospective roots.
Outdated uses upgrade preferences. Dependency and reverse lookups use committed state without opening catalogs.

Every selected agent receives all root entries unless restricted by entry ID or logical member.
`[CATALOG:]PACKAGE/KIND/NAME` selects root or dependency members (`skills`, `instructions`, `mcpServer`) in the root catalog by default.
Explicit upgrade selections replace prior selections. Resolved dependencies can have no native members.
Metadata-only selection clears existing selections. Removal preserves versions and recipients needed by other roots.

Apply rechecks and commits the graph and deployments together. Install can offer conflicting instruction replacement.
Package lock resolves declared roots. Lock-only changes save pending frozen resources without touching deployments.
Supply bindings at deployment, never at lock-only preparation. Top-level restore skips catalog discovery.

`AGENTS_CACHE_DIR` selects shared downloads. Git, HTTP, deployed and digest-indexed public bundle stores are measured separately.
Clean selects disposable downloads. Prune targets aged Git revisions and bundles plus pending disposals. Zero days selects all eligible entries.
Apply rechecks inventory. Changed or busy entries can survive. Partial failure retains removals and reports actual reclaimed bytes.
Frozen deployment and recovery content stays with its scope.

## MCP and runtime bindings

Explicit registry selection overrides `MCP_REGISTRY_URL` then the public default. Bearer tokens serve registry requests.
Search and inspection leave scope unchanged. Add uses the inspected version and numbered choice (automatic when unique).
Input mappings name environment variables. Private materialization follows normal access and binding checks.

Each symbolic binding authorizes one named environment variable. Limits are 256 distinct mappings,
4,096 UTF-8 bytes per mapping and 1 MiB per requested value. Validation reads no values.
Only an actual provider request during apply or explicit testing reads them. Missing or invalid values identify only the symbol.
Resolution runs no commands and consults neither credential stores nor client configuration. Native `{env: NAME}` remains a runtime reference.

MCP test selects one exact managed occurrence or identity from a typed snapshot without refreshing sources or parsing client files.
It can launch the displayed stdio process or contact HTTP/SSE for initialization and tool discovery.
It leaves configuration and ledger intact. Discovery or a handshake without tools succeeds. Incomplete tests or cleanup fail.
Core handles timeout, redaction and owned resources. Results do not establish native client trust, permissions or authentication.

## Provider credentials

Profiles for agy, claude and codex use 1–64 lowercase ASCII letters, digits or hyphens, starting alphanumeric.
`auto`, `default`, `all` and `help` are reserved. Status and doctor inspect locally without launching providers or recovering.
App status distinguishes observed and last applied profiles and pending switches.
Claude Desktop login stays unverified. Linux combined status marks apps unsupported and explicit app queries fail.
Doctor checks authentication, storage, shared configuration, leases, aliases and macOS app metadata.
The CLI authentication check warns with the session count during shared use or a lock notice during login or removal.
An uninitialized CLI root is an error.

### CLI profiles

CLI storage defaults to `$HOME/.agents/credentials/cli` (OS home if HOME is empty or absent).
An absolute `AGENTS_CREDENTIALS_DIR` must stay physically disjoint from app storage.
It holds `profiles/<provider>/<profile>/`, `leases/`, `bin/`, `state.json`, `.cli.lock` and `usage-snapshots.json`.
Private directories use 0700 and state files 0600. Both domains keep credentials and quota outside project state.

Interactive login registers after native authentication is written. JSON redirects provider stdout to stderr.
Login and `remove --yes` require an exclusive profile lease and fail while the profile is in use.
Login and confirmed CLI removal reconcile aliases. `alias-sync-failed` leaves the profile change committed. Retry alias sync.
Removal deletes the account before its registration. It unlinks symlinks without traversing targets, preserving shared files
and saved app logins. Both domains require explicit removal confirmation.

Live execution requires a registered profile and holds a shared lease. Multiple launches and eligible quota refreshes
can share a profile. An exclusive lease blocks new launches and refreshes.
Everything after `--` belongs to the child. Other inherited variables can reach children.
Run only trusted commands. Preview leaves last use unchanged. Live execution passes through child streams including ACP.
Aliases and human execution announce selection on stderr. JSON suppresses the notice and formats launch errors only.

Human status shows `unavailable` for an unready account, `locked (mutating)` for a ready account with an exclusive lease,
`active (N)` for shared use and `available` when ready and idle. In JSON, `leaseMode` is `idle`, `shared` or `exclusive`.
`activeSessionCount` is the number of shared sessions observed at read time. `available` indicates readiness for concurrent execution.
`activeLease` indicates a lease that blocks login and removal. Both can be true during shared use.

Bash and zsh initialization add the alias directory to PATH once when HOME or the override is nonempty.
Sync creates `<provider>-<profile>` links, removes stale managed links and preserves foreign entries.
Resolve previews without launching. Bare provider commands retain native login.

#### Shared global profile configuration

Login and live launches can link eligible entries from the caller's canonical home. Authentication and session data
stay in the profile. Nested launches from an isolated home validate existing links against the recorded source home
without reconciling them.

| Provider | Shared entries | Profile-local entries |
| --- | --- | --- |
| Codex | `config.toml`, `AGENTS.md`, `skills`, `plugins`, `rules`, `prompts` and `agents` under `~/.codex/` | `auth.json`, `sessions/`, `archived_sessions/`, SQLite databases and logs under `$CODEX_HOME` |
| Claude Code | Eligible `settings.json` and `settings.local.json`, plus `CLAUDE.md`, `skills`, `plugins`, `agents`, `commands`, `hooks` and `rules` under `~/.claude/` | `.claude.json` (including user-scoped MCP stored there), `.credentials.json` and `projects/` under `$CLAUDE_CONFIG_DIR`, plus the profile's macOS Keychain slot |
| Antigravity | `~/.gemini/config`, `~/.agents/skills`, `~/.gitconfig`, `~/.gitignore_global` and `~/.ssh` | `.gemini/antigravity-cli/` (including `antigravity-oauth-token`, `conversations/`, `conversation_summaries.db` and `brain/`), `Library/` and `.config/` in the profile home |

Direct `codex` launches set private `CODEX_HOME` and enforce `cli_auth_credentials_store="file"`,
`sqlite_home="<profile>/.codex"` and `log_dir="<profile>/.codex/log"` over user overrides, including on subcommands.
A wrapper with a different executable name inherits `CODEX_HOME` without these flags.
Antigravity sets `HOME=<account>` and `GEMINI_HOME=<account>/.gemini` and puts the skills link in a private `.agents/` directory.
Sharing `.ssh` exposes the caller's SSH keys, configuration and trust state to the provider.

Claude settings must be readable JSON objects. Settings with `apiKeyHelper` are skipped. The excluded `env` keys are
`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`, `CLAUDE_CODE_USE_BEDROCK`,
`CLAUDE_CODE_USE_VERTEX`, `CLAUDE_CODE_USE_FOUNDRY`, `ANTHROPIC_FOUNDRY_API_KEY`, `AWS_BEARER_TOKEN_BEDROCK`,
`ANTHROPIC_PROFILE`, `ANTHROPIC_FEDERATION_RULE_ID` and `ANTHROPIC_ORGANIZATION_ID`.
Launch rechecks settings and removes links that become ineligible before starting. If the profile is in use, launch fails
until it is idle. Shared edits can reach running sessions. A shared `statusLine` selects its profile using `CLAUDE_CONFIG_DIR`.

The effective user must own each source. Source and resolved target parents must be outside both credential roots and
the destination profile. Shared directories must also be physically disjoint from those boundaries.
Group-writable external sources are eligible. World-writable sources are skipped, and `.ssh` and protected profile paths prohibit group writes.
Reconciliation can replace empty directories with links and preserves local files and nonempty directories.
Doctor reports `ok` for healthy shared configuration and warns about shadowing and skipped sources.
Move a shadowing entry aside while idle to share it on the next launch. Unexpected symlinks yield an error and block live admission.
Doctor and `exec --dry-run` leave files and links untouched.

### App logins on macOS

**Switching native login changes the bare CLI login too.** Close independent sessions first.
Keychain snapshots require force to overwrite. Use only non-secret masked hints.
A pending switch requires rollback, which can also undo the last switch. Restore returns to the original login.
Reload can quit and reopen the desktop app. `applied-relaunch-failed` means reopen it after a successful switch.
Deleting a snapshot preserves active login and CLI profiles. App state, `.app.lock` and usage snapshots live under
`.agents/credentials/app` in the canonical OS home regardless of HOME, XDG or CLI overrides.

## Usage

Offline reads combine persisted observations with eligible Codex and Claude CLI logs. Cached reads use only persisted data.
Join rows by domain (CLI first), provider and profile in that order. Buckets sort by ID. New registrations start independently.
Each domain owns `usage-snapshots.json`. Ingest accepts one agy or claude status-line JSON object up to 256 KiB.
Ambiguous names require a domain or exit 64.

Latest and cached are mutually exclusive. Live refresh covers eligible Antigravity and Codex CLI profiles and takes a shared lease.
Explicit app refresh or filters without eligible profiles fail. Unfiltered reads include offline rows even with no eligible profiles.
Successful refreshes persist independently. Failures can leave older observations visible and exit 1 after reporting all rows.
New eligible registrations after selection appear as `notAttempted`. Refresh errors use fixed messages.

## Doctor and source policies

Workspace doctor checks all managed kinds per project root or HOME for user scope. Explicit roots exclude user scope.
It never fetches, creates locks, writes caches or replays recovery. Agent filtering limits skill installations and governance.
Source checks and physical instruction diagnostics remain scope-wide. Checks cover uncommitted sources, duplicate sections across scopes,
links, Claude forwarding and shadowing, ancestors, Codex overrides and size limits, plugin drift and enabled plugin skill collisions.

Missing, drifted or unverified component deployments, invalid or foreign targets, invalid links or configuration,
unavailable state and overlay conflicts fail. Pending recovery and unresolved transactions fail and identify affected locations,
possibly in another scope. Resolve reported conflicts before retrying. Pending recovery skips governance.

`--ci` promotes skill `missing`, `copy-drift`, `broken-link`, instruction `missingTarget`, `drift`, `missingLock`, `ownChanged`,
and cleanup `stale-link`, `stale-broken-link`, `stale-managed-entry`, `stale-managed-region` and `drifted-orphan` warnings to errors.

Upstream availability is informational. Unmanaged broken links, overlay warnings (including unignored local state)
and governance remain advisory. User doctor flags directories and symlinks under `~/.agents/skills` including hidden and dangling entries.
Listing budgets deduplicate private and shared skill names and descriptions and estimate UTF-8 bytes.
The threshold is 8,000 bytes. Claude accepts a nonnegative `SLASH_COMMAND_TOOL_CHAR_BUDGET` override.

`AGENTS_USER_ORGANIZATION_POLICY` and `AGENTS_PROJECT_ORGANIZATION_POLICY` select absolute files, HTTPS URLs or `github:OWNER/REPO`.
Status identifies documents and digests. Blocking findings fail and advisories remain visible in CI.
Locked sources must satisfy every applicable layer including `AGENTS_ORGANIZATION_SOURCE_POLICY` and scope-local `source-policy.yaml`.
Policy set previews before saving. Violations and unreadable policies fail. CI can require an organization policy or source allowlist.

Source credential inspection uses installation selection and trusted runtime registrations, mirrors and bindings.
Archives use mirror credentials. Host inspection checks host-wide bindings only (default port 443).
These mutually exclusive modes exclude workspace options including pure. Default inspection stays offline.
SSH delegates to SSH and delegated Git remains unverified. Explicit source validation uses only the authorized identity endpoint under egress policy.
Missing remote credentials or refusal fail after reporting. Inconclusive validation with available credentials succeeds.
Reports omit credentials, response bodies and subprocess diagnostics.

## Content audit

Scope scans discover local prompts even without a lock, include scope-wide surfaces and compare admitted content to available hashes.
Discovery skips protected paths and nested repositories and admits linked skills through matching ledger entries.
Explicit file paths resolve from cwd within scope and use ownership without hash comparison.
Native scans inspect recognized decoded prompt fields only. Locations are scope-relative with physical coordinates when mappable.
Skipped targets differ from incomplete coverage. Unreadable admitted prompts, pending recovery and detected hash drift are critical.

Critical findings exit 1. Warning-only scans exit 2 normally and succeed under `--ci`. Informational findings succeed.

Strip previews deletion locations, code points and reasons without prompt text. Apply verifies identity and bytes against a fresh preview.
Only regular unshared non-executable UTF-8 text prompts qualify. All other bytes survive. Success exits 0 and refusal or failure exits 1.
Edit native settings and links manually. Keep managed sources in sync.

## Output and exit status

Success exits 0, including warnings from doctor. Operation failures and negative doctor or plugin reports exit 1.
Invalid usage exits 64. Live credential execution and aliases return child status or `128 + signal`. See [audit](#content-audit) for scan codes.

Human output uses project-relative paths within projects, then HOME abbreviation, otherwise absolute paths.
Diagnostics and recovery notices use stderr. Errors start with `Error: ` and indent continuation lines and the final remedy two spaces.
Trailing blank lines disappear and missing terminal punctuation is supplied. Git errors identify operation and source before diagnostics.
Human source text and diagnostics preserve tabs and visibly escape other controls including bidi characters.
Unknown command paths fail even with help. Validation stops at `--` and leaves leaf positionals alone.

Credentials, usage and source credential errors omit supplied arguments even with misplaced delimiters.
Account JSON failures use sanitized stderr. Reports exclude credential bytes, registration IDs, fingerprints, recovery handles
and inherited environment. Account times use ISO 8601 UTC. Completed negative reports remain on stdout.

## JSON schemas

[JSON reports](JSONSchemas.md) index the [schema files](Schemas/). CLI reports are independent of lock encodings.
Expect one newline-terminated object with sorted keys. Ignore unknown properties. Incompatible changes require a new version.
Use diagnostic kind and ID together. IDs are open-ended. Core ordering preserves section selection and doctor root input order,
with sorted instruction targets and prompt names. Optional unavailable values are omitted. Null previous recipients mean no prior lock entry.
Target byte changes, recipient changes and drift relative to the prior lock are independent.

JSON preserves full revisions, hashes and absolute filesystem paths. Section paths are source-relative and append paths scope-relative.
Target keys use project-relative paths or HOME abbreviation for user targets under HOME, otherwise absolute paths.
Watch item paths use the source search root and file paths use the item root. Only diff includes watch snapshots.
Standard base64 preserves file bytes. Missing sides mean absent entries, distinct from empty files and directories.
