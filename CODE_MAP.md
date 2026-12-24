# Code map

## Areas

- `.claude-plugin/marketplace.json` is the local marketplace that lists `./plugins/review-changes`; open it for the marketplace version.
- `plugins/review-changes/` is the plugin the engine loads (what `--plugin-dir` and the marketplace point at).
- `plugins/review-changes/.claude-plugin/plugin.json` holds the plugin's name, version, and its `types` contract path.
- `plugins/review-changes/agents/analyzer.md` declares the agent type `review-changes:analyzer` (tools Read, Grep, Glob, Bash; model sonnet); open it to change how the analyzer groups files, writes summaries, notes, and "look closely" spots, which tools it has, or what it may run in its shell.
- `plugins/review-changes/hooks/` is the engine-side hooks module: the `/review-changes` command, the band above the prompt, the Rex pane, and the analyzer hand-off; it never reads a diff and imports nothing from `collector/`.
- `plugins/review-changes/hooks/register.tsx` exports `register`: it registers the `/review-changes` command, draws the band with the **Review in pane**, **Open pane**, and **Hide** buttons and the "Reviewing <label>: <phase>…" progress line, holds the `candidate`, `run`, `pane`, and `isHidden` atoms, reads `REX_BLOCK`, `REX_SESSION`, and `REX_BIN_DIR` into `parseHookEnvironment`, and hides the analyzer's answer from the model with `withoutAnalyzerAnswer` from `plugins/review-changes/hooks/run.ts`.
- `plugins/review-changes/hooks/run.ts` runs a review: `startReview` and `startReviewWithToast` collect through the collector's `collect` command, open the pane, spawn `ANALYZER_AGENT`, wait up to `ANSWER_TIMEOUT_MILLISECONDS`, and `ingest` the answer; `openPane`, `refreshCandidate`, and `resetRun` back the band buttons; `ANALYZER_FINISHED_NOTIFICATION` is the fixed one-line message the model gets.
- `plugins/review-changes/hooks/run.ts` parses the collector's `collect` stdout in `parseCollectResult` into `CollectedReview`, so a change to `CollectResult` in `collector/src/contract.ts` has to follow here.
- `plugins/review-changes/hooks/bun.ts` finds bun with `resolveBun` and `bunCandidates`, builds the collector's argv with `appArguments`, and holds `BUN_MISSING_MESSAGE`.
- `plugins/review-changes/hooks/rex.ts` builds the rex open, focus, inspect, and close argv (`reviewBlockArguments`, `focusArguments`, `inspectArguments`, `closeArguments`), turns the Rex environment into a `RexLocation` with `parseHookEnvironment`, checks the pane with `isBlockAlive`, and sets the pane's `PANE_LABEL`, `PANE_RATIO_PERCENT` width, and `REVIEW_BLOCK_FLAVOR`.
- `plugins/review-changes/hooks/types.ts` holds the hooks' string enums `ReviewPhase`, `SessionMessageRole`, and `PaneOutcome`.
- `plugins/review-changes/hooks/__test__/` holds the hook tests, run by `claude plugin test plugins/review-changes`, with the fake engine in `plugins/review-changes/hooks/__test__/fakeWorld.ts`.
- `plugins/review-changes/types/index.d.ts` declares the plugin's `PluginState` contract (`ReviewChangesCandidate`, `ReviewChangesRun`, `ReviewChangesPhase`, `ReviewChangesPane`); a change here follows into the atoms in `plugins/review-changes/hooks/register.tsx` and the state readers in `plugins/review-changes/hooks/run.ts`.
- `plugins/review-changes/assets/` holds the committed build output of the collector.
- `collector/` is the collector's source (the CLI that turns a target into a saved review and stores the analyzer's answer), built with bun and never loaded by the engine.
- `collector/src/collect/` turns a target into a patch file on disk: hardened git runner, pull request fetch, session retention.
- `collector/src/collect/collect.ts` is the `collect` command: `collect` and `parseCollectInput` write the session directory, the seed groups, and the analyzer prompt (small or large tier), and `modelLabelOf` makes the generic label the model is told.
- `collector/src/collect/resolveTarget.ts` exports `resolveTarget`, which turns a parsed `TargetRequest` into base and head objects and the diff to run.
- `collector/src/collect/diffCommand.ts` runs `git diff` to a file with `diffToFile` and `PATCH_DIFF_FLAGS`, and sets the limits `MAXIMUM_CHANGED_ENTRIES` (the 50,000-file refusal) and `MAXIMUM_PATCH_BYTES`.
- `collector/src/collect/worktree.ts` exports `diffWorktreeToFile`, the uncommitted-changes (`--worktree`) diff including untracked files.
- `collector/src/collect/pullRequest.ts` fetches a pull request through `gh` with `collectPullRequestToFile` and `fetchIntoQuarantine`.
- `collector/src/collect/commandRunner.ts` holds `HARDENED_GIT_ENVIRONMENT`, `createCommandRunner`, and `runCommandToFile`, the only way the collector runs git and gh.
- `collector/src/collect/retention.ts` keeps the five most recent sessions with `pruneSessions` and clears stale scratch entries with `pruneTemporaryEntries`.
- `collector/src/analysis/` holds seed groups, the manifest, the large-diff prompt, and answer ingest.
- `collector/src/analysis/seedGroups.ts` exports `seedGroups`, the grouping by directory the pane shows before the analyzer finishes; `FileClass` in `collector/src/analysis/types.ts` sorts files into code, tests, docs, assets, and generated.
- `collector/src/analysis/manifest.ts` exports `buildManifest`, the file list with status letters the analyzer is given.
- `collector/src/analysis/largePrompt.ts` exports `buildLargeAnalyzerPrompt` and its limits (`LARGE_PROMPT_BYTE_LIMIT`, `MAXIMUM_PROMPT_READS`), the prompt tier for diffs too big to inline; `collector/src/analysis/seedSummaries.ts` feeds it `summarizeSeeds`.
- `collector/src/analysis/ingest.ts` is the `ingest` command: `ingestAnalysis` and `analyzeAnswer` turn the analyzer's answer into `<git-common-dir>/review-changes/sessions/<slug>/analysis.json`, and `plainReason` cleans a failure reason.
- `collector/src/analysis/sessionAnalysis.ts` reads and validates `<git-common-dir>/review-changes/sessions/<slug>/analysis.json` (`ANALYSIS_FILE_NAME`, `parseSessionAnalysis`).
- `collector/src/patch/` holds the patch reader and the file and hunk scan.
- `collector/src/patch/scanIndex.ts` scans `<git-common-dir>/review-changes/sessions/<slug>/patch.diff` once into a `FileTable` with `scanPatch`, reads one file's hunks with `scanFileHunks`, and decodes quoted git paths with `unquoteGitPathBytes`.
- `collector/src/patch/fileTable.ts` holds `FileTable`, `HunkTable`, and `FileTableBuilder`, the compact per-file and per-hunk tables the collector reads.
- `collector/src/patch/patchReader.ts` exports `PatchReader`, the open file handle and byte length of `<git-common-dir>/review-changes/sessions/<slug>/patch.diff`.
- `collector/src/session/readSession.ts` reads a saved review's `review.json`: `readSession`, `parseReviewSession`, `UnsupportedSchemaError`.
- `collector/src/review/` holds the target grammar, repository lookups, patch parsing, the analyzer prompt and answer normalizer, and shared review types.
- `collector/src/review/target.ts` parses the `/review-changes` argument (`#53`, `--worktree`, `A...B`, `A..B`, a branch or rev) with `parseTargetArgument` into a `TargetRequest`, or throws `TargetError`.
- `collector/src/review/git.ts` holds the git `Runner`, `openRepository`, `findDefaultBranch`, `countCommitsAhead`, and `findReviewCandidate`, which decides whether the band shows changes worth reviewing.
- `collector/src/review/analysis.ts` builds the small-tier analyzer prompt with `buildAnalyzerPrompt` and `selectUserRequests`, normalizes the answer with `extractJsonText` and `normalizeAnalysis` (files left out go to "Uncategorized"), and marks generated files with `isGeneratedPath`.
- `collector/src/review/payload.ts` declares the review's shapes: `ReviewTarget`, `ReviewFile`, `ReviewGroup`, `ReviewAnalysis`, `ReviewFileNote`, `ReviewLineNote`, `ReviewVisual`.
- `collector/src/review/types.ts` holds the review enums: `ReviewCategory`, `ReviewTargetKind`, `TargetRequestKind`, `ReviewFileStatus`, `ReviewLineSide`.
- `collector/src/review/patch.ts` (`buildReviewFiles`) and `collector/src/review/counts.ts` (`plural`, `countOf`) turn a patch into `ReviewFile` entries and count labels.
- `plugins/review-changes/rex/review_changes_block/init.lua` is the review pane, the Rex block `dev.review-changes.review` (option `session`, a session directory): the group and folder tree, the diff of the selected file, the analyzer's notes, the reviewed marks (`load_reviewed`, `save_reviewed`), the filter and search, the help page, the loading state, the keys in `MOTIONS`, the colours in `S`, and `clean`, which every drawn string passes through; the user's Rex config loads it (Brian's is `rex/init.lua` in the dotfiles repo), and `rex api call server.plugin_restart '{"name":"review-changes"}'` applies an edit.
- `plugins/review-changes/rex/review_changes_block/highlight/init.lua` colours a line of code for the pane (languages by file extension in `FAMILIES`), and `plugins/review-changes/rex/review_changes_block/words/init.lua` finds the changed words between a removed and an added line.
- `collector/dev/demo-loading.sh` replays the pane's loading state on a copy of a finished review: `demo-loading.sh <session directory> [seconds]`.
- `CODING_STANDARDS.md` holds every coding rule (no comments, names spelled out, test placement); read it before writing code.
- `DESIGN-LANGUAGE.md` holds every rule for how the product looks (the taste behind the panes, the band, colours, spacing, and wording on screen); read it before changing the look, and add a rule when Brian's feedback shows a taste.
- `NOTICE.md` credits the code adapted from pulls.review; update it when `collector/src/review/patch.ts`, `collector/src/review/analysis.ts`, or `plugins/review-changes/agents/analyzer.md` takes more from it.
- `DESIGN.md` is the design of the mod, with the verified plugin API facts, and the security model.
- `README.md` is the user-facing description, install guide, target table, and key table.

## Entry points

- `plugins/review-changes/hooks/hooks.json` lists the hooks modules the engine loads.
- `plugins/review-changes/hooks/register.tsx` wires the command, band, agent wait, toast, and hand-back handling.
- `collector/src/main.ts` is the collector's entry and its CLI: `collect`, `ingest`, and `candidate`; its `USAGE` lists them, and `CommandKind` in `collector/src/types.ts` names them.
- `collector/src/contract.ts` defines the session file contract shared by the collector, the hooks, and the review pane: `ReviewSession`, `REVIEW_SESSION_SCHEMA_VERSION`, `SessionAnalysis`, `CollectResult`, `IndexedGroup`.
- `collector/src/types.ts` holds the collector-wide enums: `AnalysisStatus`, `FileStatusCode`, `FileFlag`, `CommandKind`, and `ExitCode`.
- `collector/src/json.ts` holds the helpers that parse untyped JSON and enum strings at a boundary: `isRecord`, `memberOf`, `stringOr`, `optionalString`.
- `collector/build.ts` is the Bun.build script that writes `plugins/review-changes/assets/`, and it fails the build when a `collector/src/` file other than `collector/src/main.ts` writes to a stream.
- `package.json` holds the bun scripts: build:collector, test, test:collector, typecheck, validate.
- `tsconfig.plugin.json` type-checks the hooks module.
- `plugins/review-changes/tsconfig.json` extends the engine-written types config.
- `collector/tsconfig.json` type-checks the collector.

## Where to go for a task

- **Change what the analyzer is told:** `collector/src/review/analysis.ts` builds the small-tier prompt and normalizes the answer, `collector/src/analysis/largePrompt.ts` builds the large-tier prompt, and `plugins/review-changes/agents/analyzer.md` holds the agent's standing instructions; tests are in `collector/src/review/__test__/analysis.test.ts` and `collector/src/analysis/__test__/largePrompt.test.ts`.
- **Change what the analyzer's answer may contain:** `ReviewGroup` and the note types in `collector/src/review/payload.ts`, `normalizeAnalysis` in `collector/src/review/analysis.ts`, `analyzeAnswer` in `collector/src/analysis/ingest.ts`, the schema in `plugins/review-changes/agents/analyzer.md`, and `load_analysis` in `plugins/review-changes/rex/review_changes_block/init.lua`, which reads it for the pane; tests are in `collector/src/review/__test__/analysis.test.ts` and `collector/src/analysis/__test__/ingest.test.ts`.
- **Change how the collector is launched from the engine:** `plugins/review-changes/hooks/run.ts` and `plugins/review-changes/hooks/bun.ts`; tests are in `plugins/review-changes/hooks/__test__/run.test.ts` and `collector/src/__test__/main.test.ts`.
- **Change how the review pane opens (split side, width, focus, close):** `plugins/review-changes/hooks/rex.ts`, called from `plugins/review-changes/hooks/run.ts`; tests are in `plugins/review-changes/hooks/__test__/rex.test.ts` and `plugins/review-changes/hooks/__test__/run.test.ts`.
- **Change what the review pane shows, its keys, or its colours:** `plugins/review-changes/rex/review_changes_block/init.lua`, and the key table in `README.md`; it has no automated tests, and `DESIGN.md` section 9 says how to check it in a separate Rex server.
- **Change the band or its buttons (Review in pane, Open pane, Hide):** `plugins/review-changes/hooks/register.tsx`, with the actions in `plugins/review-changes/hooks/run.ts` and the state in `plugins/review-changes/types/index.d.ts`; when the band appears is `findReviewCandidate` in `collector/src/review/git.ts`; tests are in `plugins/review-changes/hooks/__test__/register.test.tsx` and `collector/src/review/__test__/git.test.ts`.
- **Add a review target form:** `collector/src/review/target.ts` parses it, `TargetRequestKind` in `collector/src/review/types.ts` names it, `collector/src/collect/resolveTarget.ts` resolves it, `modelLabelOf` in `collector/src/collect/collect.ts` labels it, tests go in `collector/src/review/__test__/target.test.ts`, and the target table in `README.md` lists it.
- **Add a collector CLI command:** `collector/src/main.ts` parses it, `CommandKind` in `collector/src/types.ts` names it, and `plugins/review-changes/hooks/run.ts` calls it through `appArguments`; tests are in `collector/src/__test__/main.test.ts` and `plugins/review-changes/hooks/__test__/run.test.ts`.
- **Change what a session directory holds:** `ReviewSession` and `REVIEW_SESSION_SCHEMA_VERSION` in `collector/src/contract.ts`, written by `collector/src/collect/collect.ts`, read by `collector/src/session/readSession.ts` and `load_patch` in `plugins/review-changes/rex/review_changes_block/init.lua`, and parsed on the hooks side by `parseCollectResult` in `plugins/review-changes/hooks/run.ts`; tests are in `collector/src/collect/__test__/collect.test.ts`, `collector/src/session/__test__/readSession.test.ts`, and `plugins/review-changes/hooks/__test__/run.test.ts`.
- **Change a version:** `plugins/review-changes/.claude-plugin/plugin.json`, the plugin entry in `.claude-plugin/marketplace.json`, and its `metadata.version`; it has no tests, and `bun run validate` checks the manifests.
- **After any change under `collector/`:** run `bun run build:collector` and commit the rebuilt `plugins/review-changes/assets/`; `collector/src/__test__/main.test.ts` runs the rebuilt bundle.

## Paths you can predict

- A test sits in a `__test__` folder beside the file it tests and is named after it, as `CODING_STANDARDS.md` states: `collector/src/<area>/__test__/<file>.test.ts`, `plugins/review-changes/hooks/__test__/<file>.test.ts`.
- Test helpers sit in the same `__test__` folders, such as `collector/src/review/__test__/fakeGit.ts`; the shared helpers (bundle paths, review directories, scanned patches) are in `collector/src/__test__/`.
- A `collector/src/` source file is named in camelCase after what it holds, inside the folder of its area, and an area's string enums are in `collector/src/<area>/types.ts`.
- `<git-common-dir>/review-changes/sessions/<slug>/` holds a review's `patch.diff`, `analysis.json`, and session metadata; nothing is written to the working tree.

## Commands

- `bun install` from the repo root installs the types.
- `bun run build:collector` from the repo root bundles `collector/` into `plugins/review-changes/assets/`; it regenerates `plugins/review-changes/assets/review-changes.js`.
- `bun run typecheck` from the repo root type-checks the hooks (`tsconfig.plugin.json`) and the collector (`collector/tsconfig.json`) with `bun check`.
- `bun run test` from the repo root runs the hook tests and the collector tests; `bun run test:collector` runs the collector's tests alone (`bun test` in `collector/`).
- `bun run validate` from the repo root validates the marketplace and the plugin with `claude plugin validate`.
- `claude --plugin-dir <path to this repo>/plugins/review-changes`, run from the repo to review, loads the plugin for one session.

## Places to skip

- Skip `bun.lock`: it is written by `bun install`; a search finds it only with `--no-ignore`.
- Skip `plugins/review-changes/assets/review-changes.js`: it is written by `bun run build:collector` from `collector/src/main.ts`; a search finds it only with `--no-ignore`.
- Skip `plugins/review-changes/.claude-plugin/types/`: it is written by the engine and gitignored; read the engine's declaration file only by grep, it is about 21k lines.
