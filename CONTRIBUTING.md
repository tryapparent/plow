# Contributing to Plow

Read [AGENTS.md](AGENTS.md) for ownership, data boundaries, and verification. Work on a topic branch and keep changes scoped to one reviewable outcome. Put source details and verification commands beside the code they cover.

For source readers and delivery joins, use synthetic fixtures for replay, incomplete input, and ambiguous attribution. Keep the real-data reproduction local and document the command, observed result, and gaps. Review evidence before sharing it publicly.

Open a scoped pull request with the change, verification, and remaining acceptance gaps. Link an existing issue if there is one. Use `Closes` for completed issues and `Refs` for partial work. Follow the pull request through merge as described in [AGENTS.md](AGENTS.md). Deployment requires separate authorization.

## Verify locally

Run `npm ci --ignore-scripts` followed by `npm run verify` from a fresh checkout. The same command runs in the hosted workflow on pull requests and on landed main. Verification builds the pinned Bend2 policy, runs integration tests with synthetic evidence, and checks owner imports. It uses a private temporary job directory. A fresh run fetches the pinned compiler and packages once when there is no installed bundle. Use `npm run verify -- collect`, `npm run verify -- analyze`, or `npm run test:hooks` for focused feedback.

Run `bash infra/lgtm/check.sh` for the isolated Alloy, Loki, Tempo, Mimir, Grafana and Grafana MCP proof. Collection and analysis can use the independent `tooling/bend.ts` compiler bootstrap. The owner boundary checks static imports, re-exports and module loads.

GitHub Actions runs shared repository policy in `verify.yml`. Extract, Transform, Load, Dashboard, and Platform each own a workflow in `.github/workflows/`. Their checks can run and be retried independently. Extract and Transform use the existing `collect` and `analyze` suites during the migration. Dashboard and Platform invoke their new owner entry points when those scripts are present.

## Commit hook

Run these commands from each checkout or worktree:

```sh
npm ci --ignore-scripts
npm run hooks:install
```

Use Node 22.18 or later. On the first install, the setup command fetches and verifies the pinned compiler and packages into the Git common directory. It selects the tracked hooks for the current worktree. Subsequent commits compile the checked-out policies from that local bundle and compare parsed comments in the staged Git tree to the current HEAD. Rerun setup when pins change or a bundle needs repair. [Offline verification](tooling/README.md#verify-without-network-access). Existing comments may remain or be deleted. A detected rename can carry an existing comment to the new path. A copy receives no allowance.

Each commit may touch only one top-level directory. Root-level files form their own scope. Both sides of a move count, so a cross-directory migration needs separate commits. The pull request can contain commits from several scopes. Hosted verification checks the pull request or push diff for comments, source token limits, and directory width.

The directory-width guard allows at most ten immediate files and ten immediate subdirectories per affected first-party directory. It checks the staged or outgoing Git tree, including affected parent directories whose immediate entries changed. Docs and extensionless files count. Symlinks count as files and submodules count as directories. Dependency and cache trees are excluded. The root has separate slots for actual `.github` and `.githooks` directories, and GitHub's immediate `.github/workflows` directory is exempt. The push hook repeats the check against the outgoing commit.

The guard adapts [Apparent's staged directory-width policy](https://github.com/tryapparent/apparent/blob/204f0dadccc55253290e1100a1ee271bfef5a361/enablement/directory-width/check.py). The [donor MIT notice](LICENSE) covers the adaptation.

Commit, push, and hosted checks warn about new or modified non-Bend2 files. Markdown and `LICENSE` files are exempt from the warning. Implement in Bend2 wherever possible. When another language is required, record the concrete limitation beside the owning code.

The check covers Bend2, JS and TS, shell, SQL, YAML, JSON and JSONC, CSS, HTML and its supported embedded code, Markdown HTML comments, Git patterns, and several other common source formats. SQL uses the PostgreSQL parser for Load's PostgreSQL files and Dashboard fixtures. Other SQL uses SQLite syntax. The check treats recognized shebangs as executable syntax and ignores comment-like text in strings, regexes, and documentation examples. Plain text, license text, and recognized media files carry no code comment syntax. Unsupported changed formats and parse errors require a supported parser.

The source token check adapts [Apparent's source budget](https://github.com/tryapparent/apparent/blob/a5aed58a3277df859066251c11ddc827a6aa2cf1/shared/enablement/dependency-policy/guards/budgets.ts). It counts the entire staged file with `o200k_base` from pinned `js-tiktoken` 1.0.21. The limit is 4,000 tokens per file. An existing oversized file can stay the same size or shrink. An exact rename with identical content and Git mode carries that allowance. Copies and renames with edits use the 4,000-token limit. Pre-push applies the same rule from the integration base to the outgoing commit.

The cap covers Bend2, JS and TS variants, Rust, Python, Swift, shell, SQL, Dockerfiles, CSS, HTML, C-family and Metal source, files beginning with a shebang, and unrecognized `.lock` and `.lockb` files. The directory exclusions are shared with the directory-width check. Recognized dependency lockfiles are exempt by exact basename. Source in tests and fixtures counts.

Run the focused tests with `npm run test:hooks`. The hook adapts Apparent's staged snapshot and comment comparison approach. The [donor MIT notice](LICENSE) covers adapted code.

## Push hook

The same installation enables the pre-push hook. Fetch the target remote's `main` branch before feature pushes. The hook compares each outgoing ref tip with its integration base and repeats the comment check on that committed tree. It runs tests from a private snapshot of the outgoing commit, so local edits cannot affect the result.

Documentation-only changes still run the directory-width, comment, and Bend2 path checks. Collection changes run the collection and analysis suites. Analysis changes run the analysis suite. Hook changes run the hook suite. Shared changes run the full verification command. Deleting a ref sends no source to verify.

The push hook reads the installed compiler bundle and sources locked Node dependencies from the npm cache populated by setup. The tests run from the outgoing commit using the same command as local and hosted verification.
