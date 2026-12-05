# Verification and offline hooks

`npm run hooks:install` verifies the pinned Bend2 compiler and package sources, installs them under `plow-bend` in Git’s common directory, and selects the tracked hooks for the current worktree. Run it once after installing the npm dependencies. A fresh install fetches the inputs named in [the shared compiler bootstrap](../bend/compiler.ts). Worktrees share the verified bundle and each worktree selects its own hooks. Run the installer again when the source pins change or the installed files need repair.

The hooks verify the SHA-256 digests of their compiler and package sources on each use, then build one module from the checked-out Bend2 policies in disposable scratch space. The path and directory-width checks use the same staged or outgoing Git tree. Push reuses this module for the checks, verification plan, and snapshot admission across its outgoing refs. This removes repeated compiler startup and bundle preparation while keeping each outgoing tree's checks and owner verification separate. The pre-push hook passes the verified bundle to the outgoing commit’s test snapshot. That snapshot installs its locked Node parser dependencies from the npm cache. Git still uses the configured remote transport for the push itself.

The installer and verification can also read a complete local bundle through the absolute path in `PLOW_BEND_BUNDLE`. The same pinned digests apply. In a fresh CI checkout, `npm run verify` provisions those inputs once and shares them across its integration tests. Generated modules and the installed bundle stay outside the tracked tree.

Integration tests can launch their own collectors and Bend2 compilers. To leave room for those subprocesses, the verification runner limits concurrent tests to half the admitted T3 build workers or half the available CPU count on CI, rounded down with a minimum of one.

## Commit hook

Each commit may touch only one top-level directory. Root-level files form their own scope. Both sides of a move count, so a cross-directory migration needs separate commits. The pull request can contain commits from several scopes. Hosted verification checks the pull request or push diff for source token limits and directory width and warns about non-Bend2 paths.

The directory-width guard allows at most ten immediate files and ten immediate subdirectories per affected first-party directory. It checks the staged or outgoing Git tree, including affected parent directories whose immediate entries changed. Docs and extensionless files count. Symlinks count as files and submodules count as directories. Dependency and cache trees are excluded. The root has separate slots for actual `.github` and `.githooks` directories, and GitHub's immediate `.github/workflows` directory is exempt. The push hook repeats the check against the outgoing commit.

The guard adapts [Apparent's staged directory-width policy](https://github.com/tryapparent/apparent/blob/204f0dadccc55253290e1100a1ee271bfef5a361/enablement/directory-width/check.py).

Commit, push, and hosted checks warn about new or modified non-Bend2 files. Markdown and `LICENSE` files are exempt from the warning. Implement in Bend2 wherever possible. When another language is required, record the concrete limitation beside the owning code.

The source token check adapts [Apparent's source budget](https://github.com/tryapparent/apparent/blob/a5aed58a3277df859066251c11ddc827a6aa2cf1/shared/enablement/dependency-policy/guards/budgets.ts). It counts the entire staged file with `o200k_base` from pinned `js-tiktoken` 1.0.21. The limit is 4,000 tokens per file. An existing oversized file can stay the same size or shrink. An exact rename with identical content and Git mode carries that allowance. Copies and renames with edits use the 4,000-token limit. Pre-push applies the same rule from the integration base to the outgoing commit.

The cap covers Bend2, JS and TS variants, Rust, Python, Swift, shell, SQL, Dockerfiles, CSS, HTML, C-family and Metal source, files beginning with a shebang, and unrecognized `.lock` and `.lockb` files. The directory exclusions are shared with the directory-width check. Recognized dependency lockfiles are exempt by exact basename. Source in tests and fixtures counts.

Run the focused tests with `npm run test:hooks`.

## Push hook

Run `t3-build -- bash platform/enablement/git/transport/push.sh` on Clanker for a guarded push. Pass the same remote, refspec and lease options as `git push`. The command supplies SSH keepalives before Git opens its connection and preserves explicit Git SSH overrides. Git runs the tracked pre-push hook normally. The standard Git push command also remains available.

Git calls the tracked entry points in `.githooks/`. Platform owns the shared repository checks and the outgoing snapshot verifier here. Fetch the target remote's `main` branch before feature pushes. The hook compares each outgoing ref tip with its integration base and runs the shared checks on that committed tree. It runs tests from a private snapshot of the outgoing commit, so local edits cannot affect the result. The host reads committed blob IDs in bounded `git cat-file` batches to avoid launching Git for every snapshot file. It checks each response against the requested object and writes the original bytes with the Bend2-approved mode. Large blobs use individual reads to preserve the per-file buffer allowance.

Documentation-only changes run the directory-width and Bend2 path checks. For other changes, the planner selects each changed path's owner and any stream whose `enablement/verification.json` declares that path under `inputs`. Changes to a stream's reusable workflow select that stream. Each input is repository-relative. Use an exact path, a directory prefix ending in `/`, or one `*` within a path segment. For example, `transform/*.bend` covers top-level Bend files in Transform. Renames and deletions include the old path. Deleting a ref sends no source to verify.

The planner reads both compared Git trees and matches inputs from either side. Removing an input and changing its file in the same diff still verifies the former consumer. For older refs without declarations, the planner uses declarations from the other compared tree or the current commit. A tree with declarations must have one for every stream. Uncommitted edits have no effect on routing.

The push hook reads the installed compiler bundle and sources required locked Node dependencies from the npm cache populated by setup. It calls the selected owners' `enablement/verify.sh --push` entry points from the outgoing commit. This mode runs the Node integration suites, validates Compose configuration, or checks the Public archive, depending on the owner. The Public verifier receives the outgoing commit explicitly. Run `node platform/enablement/git/snapshot.ts --plan BASE HEAD` with two Git object IDs to inspect the selection.

## Policy and host interfaces

GitHub Actions runs the shared repository gate in `repository-policy.yml`. It calls `bash platform/enablement/git/check.sh --plan BASE HEAD` to validate the two revisions and produce the owner workflow plan using one compiled policy module. A validation failure exits before emitting a plan. The `analyze` selector also routes to Transform. Dashboard CI runs its seeded PostgreSQL and Grafana proof on Dashboard source and direct Grafana image input changes. Platform CI runs the protected Viewer, collector health and Thread Details proofs against the assembled stack using Dashboard's fixtures and assertions. Changes to Alloy, the legacy Loki or Tempo config, or Load's deployment Compose route those checks through Platform.

Compare the commits before and after a representative change with `node platform/enablement/git/snapshot.ts --plan BASE HEAD`. A README edit returns `[]`, an Extract GitHub reader change returns `["extract"]`, and a Transform runtime module change returns `["transform","platform"]`. A change to a Public asset bundled in Grafana, such as `public/assets/field.jpg`, returns `["dashboard","platform","public"]`.

- [Rules](./policy/rules.bend) handles Git object IDs, verification input matching, and snapshot entry admission. [Paths](./policy/paths.bend) computes the staged commit's top-level scopes, identifies non-Bend paths for warnings, and applies source token coverage and allowances. The [path host](./check-bend-paths.ts) reads the Git diff and blobs and passes tokenizer counts to Bend2.
- [Directory width](./policy/width.bend) limits affected directories from the committed or staged tree.
- The hook and snapshot hosts read raw Git records and detect index changes, materialize immutable blobs, invoke external programs, and present diagnostics. [Verification](verification/verification.bend) selects suites, test files, and owner import permissions. [The verification host](verification/verify.ts) builds the policy, walks directories, and runs the Node integration tests.

The import verifier rejects direct imports of Restate, supported database drivers, and syntax parser packages from Transform host files. Platform owns runtime coordination, Load owns PostgreSQL writes, and Extract decodes external syntax before the data reaches Transform. Run `node platform/enablement/git/verification/check-boundaries.ts` to check imports without running the integration suites.

## Bend2 packages

The registry parser uses [bend-kit-json 0.7.3.0](https://hub.bend-lang.org/package/0x419ec39802735c4664960ab4b9d962e5.json). The bootstrap pins the full SHA-256 of each imported file and the content hashes behind the codec’s named Bytes and F64 imports. The [Bend Kit source and license](https://github.com/paymog/bend-kit) and [BendHub package guide](https://hub.bend-lang.org/guide) document how the upstream packages are distributed. Trace IDs also use the pure [Element SHA-256 implementation](https://hub.bend-lang.org/0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend). Its pinned Apache-2.0 license and the licenses supplied by the JSON package inputs are part of the local bundle.

[Bend Kit HTTP](https://github.com/paymog/bend-kit/tree/main/http) uses Wire’s native C or Bun FFI effects. [Element TLS](https://github.com/jonasporto/element-bend-libs/tree/main/packages/element-tls13) provides a pure Bend TLS state machine with networking supplied separately. The [SQLite binding](https://github.com/subtleGradient/bend-over/tree/main/packages/sqlite) provides native file-backed transactions and a separate Wasm lane. Plow’s current Node runtime uses established HTTPS and SQLite adapters for those interfaces. Tree-sitter supplies JS and Bash syntax facts to the collectors and checks import boundaries in JS and TS. The pinned [File and Process interfaces](https://github.com/bendlang/bend/blob/9c586f094f4fc88bef440dc8b4d77a2f92c257cc/bend2/base.bend#L220-L399) support standalone Bend I/O. The Node adapters preserve raw Git pathname bytes and support file metadata and nonblocking open for rollout admission.

## Verify without network access

Populate the npm cache and run `npm run hooks:install` first. On Linux, run the actual commit, local push, and verification fixtures with connections denied.

```sh
strace -f -qq -e trace=connect -e inject=connect:error=ENETUNREACH npm run test:hooks
```

The suite exercises a successful installed commit and local push, missing and damaged compiler data, comments in committed and pushed source, an overwide outgoing tree, source token boundaries and inherited allowances, and verification of the outgoing commit while the working tree has an unstaged failing test. The outgoing verifier also checks the bytes and mode of a committed binary file.
