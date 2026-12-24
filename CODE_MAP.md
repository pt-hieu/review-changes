# Code map

## Areas

- `.claude-plugin/marketplace.json` is the local marketplace that lists `./plugins/review-changes`; open it for the marketplace version.
- `plugins/review-changes/` is the plugin the engine loads (what `--plugin-dir` and the marketplace point at).
- `plugins/review-changes/.claude-plugin/plugin.json` holds the plugin's name, version, and its `types` contract path.
- `plugins/review-changes/agents/analyzer.md` declares the agent type `review-changes:analyzer` (tools Read, Grep, Glob, Bash; model sonnet); open it to change how the analyzer groups files, writes summaries, notes, and "look closely" spots, which tools it has, or what it may run in its shell.
- `plugins/review-changes/hooks/` is the engine-side hooks module: the `/review-changes` command, the band above the prompt, the Rex pane, and the analyzer hand-off; it never reads a diff and imports nothing from `tui/`.
- `plugins/review-changes/hooks/register.tsx` exports `register`: it registers the `/review-changes` command, draws the band with the **Review in pane** / **Review**, **Open pane**, and **Hide** buttons and the "Reviewing <label>: <phase>…" progress line, holds the `candidate`, `run`, `pane`, and `isHidden` atoms, reads `REX_BLOCK`, `REX_SESSION`, and `REX_BIN_DIR` into `parseHookEnvironment`, and hides the analyzer's answer from the model with `withoutAnalyzerAnswer` from `plugins/review-changes/hooks/run.ts`.
- `plugins/review-changes/hooks/run.ts` runs a review: `startReview` and `startReviewWithToast` collect through the app's `collect` command, open the pane, spawn `ANALYZER_AGENT`, wait up to `ANSWER_TIMEOUT_MILLISECONDS`, and `ingest` the answer; `openPane`, `refreshCandidate`, and `resetRun` back the band buttons; `ANALYZER_FINISHED_NOTIFICATION` is the fixed one-line message the model gets.
- `plugins/review-changes/hooks/run.ts` parses the app's `collect` stdout in `parseCollectResult` into `CollectedReview`, so a change to `CollectResult` in `tui/src/contract.ts` has to follow here.
- `plugins/review-changes/hooks/bun.ts` finds bun with `resolveBun` and `bunCandidates`, builds the app's argv with `appArguments`, and holds `BUN_MISSING_MESSAGE`.
- `plugins/review-changes/hooks/rex.ts` builds the rex split, focus, inspect, and close argv (`splitArguments`, `focusArguments`, `inspectArguments`, `closeArguments`), turns the Rex environment into a `RexLocation` with `parseHookEnvironment`, checks the pane with `isBlockAlive`, and sets the pane's `PANE_LABEL` and `PANE_RATIO_PERCENT` width.
- `plugins/review-changes/hooks/types.ts` holds the hooks' string enums `ReviewPhase`, `SessionMessageRole`, and `PaneOutcome`.
- `plugins/review-changes/hooks/__test__/` holds the hook tests, run by `claude plugin test plugins/review-changes`, with the fake engine in `plugins/review-changes/hooks/__test__/fakeWorld.ts`.
- `plugins/review-changes/types/index.d.ts` declares the plugin's `PluginState` contract (`ReviewChangesCandidate`, `ReviewChangesRun`, `ReviewChangesPhase`, `ReviewChangesPane`); a change here follows into the atoms in `plugins/review-changes/hooks/register.tsx` and the state readers in `plugins/review-changes/hooks/run.ts`.
- `plugins/review-changes/assets/` holds the committed build output of the terminal app.
- `tui/` is the terminal app's source, built with bun and never loaded by the engine.
- `tui/src/collect/` turns a target into a patch file on disk: hardened git runner, pull request fetch, session retention.
- `tui/src/collect/collect.ts` is the `collect` command: `collect` and `parseCollectInput` write the session directory, the seed groups, and the analyzer prompt (small or large tier), and `modelLabelOf` makes the generic label the model is told.
- `tui/src/collect/resolveTarget.ts` exports `resolveTarget`, which turns a parsed `TargetRequest` into base and head objects and the diff to run.
- `tui/src/collect/diffCommand.ts` runs `git diff` to a file with `diffToFile` and `PATCH_DIFF_FLAGS`, and sets the limits `MAXIMUM_CHANGED_ENTRIES` (the 50,000-file refusal) and `MAXIMUM_PATCH_BYTES`.
- `tui/src/collect/worktree.ts` exports `diffWorktreeToFile`, the uncommitted-changes (`--worktree`) diff including untracked files.
- `tui/src/collect/pullRequest.ts` fetches a pull request through `gh` with `collectPullRequestToFile` and `fetchIntoQuarantine`.
- `tui/src/collect/commandRunner.ts` holds `HARDENED_GIT_ENVIRONMENT`, `createCommandRunner`, and `runCommandToFile`, the only way the app runs git and gh.
- `tui/src/collect/retention.ts` keeps the five most recent sessions with `pruneSessions` and clears stale scratch entries with `pruneTemporaryEntries`.
- `tui/src/analysis/` holds seed groups, the manifest, the large-diff prompt, answer ingest, and the note index.
- `tui/src/analysis/seedGroups.ts` exports `seedGroups`, the grouping by directory the pane shows before the analyzer finishes; `FileClass` in `tui/src/analysis/types.ts` sorts files into code, tests, docs, assets, and generated.
- `tui/src/analysis/manifest.ts` exports `buildManifest`, the file list with status letters the analyzer is given.
- `tui/src/analysis/largePrompt.ts` exports `buildLargeAnalyzerPrompt` and its limits (`LARGE_PROMPT_BYTE_LIMIT`, `MAXIMUM_PROMPT_READS`), the prompt tier for diffs too big to inline; `tui/src/analysis/seedSummaries.ts` feeds it `summarizeSeeds`.
- `tui/src/analysis/ingest.ts` is the `ingest` command: `ingestAnalysis` and `analyzeAnswer` turn the analyzer's answer into `<git-common-dir>/review-changes/sessions/<slug>/analysis.json`, and `plainReason` cleans a failure reason.
- `tui/src/analysis/sessionAnalysis.ts` reads and validates `<git-common-dir>/review-changes/sessions/<slug>/analysis.json` (`ANALYSIS_FILE_NAME`, `loadAnalysis`, `parseSessionAnalysis`, `ANALYSIS_TIMEOUT_MILLISECONDS`).
- `tui/src/analysis/noteIndex.ts` exports `NoteIndex`, which finds the notes and "look closely" spots that `m` / `M` and `c` / `C` jump between.
- `tui/src/patch/` holds the patch reader, the file and hunk scan, and the per-file line index.
- `tui/src/patch/scanIndex.ts` scans `<git-common-dir>/review-changes/sessions/<slug>/patch.diff` once into a `FileTable` with `scanPatch`, reads one file's hunks with `scanFileHunks`, and decodes quoted git paths with `unquoteGitPathBytes`.
- `tui/src/patch/fileTable.ts` holds `FileTable`, `HunkTable`, and `FileTableBuilder`, the compact per-file and per-hunk tables every panel reads.
- `tui/src/patch/lineIndex.ts` holds `LineIndex`, `LineIndexCache`, and `MAXIMUM_ROWS_PER_FILE`, the lazy row index for one file's diff.
- `tui/src/patch/patchReader.ts` exports `PatchReader`, the byte-range reader over `<git-common-dir>/review-changes/sessions/<slug>/patch.diff`.
- `tui/src/highlight/` holds the syntax highlighting worker, its client, and the language table.
- `tui/src/highlight/worker.ts` runs shiki off the input path; `tui/src/highlight/client.ts` talks to it with `createHighlightClient` over the messages in `tui/src/highlight/protocol.ts` (`WorkerInput`, `WorkerOutput`, `parseWorkerOutput`).
- `tui/src/highlight/languageNames.ts` maps a file extension to a language with `languageForPath`, and `tui/src/highlight/languages.ts` loads that language's grammar from `LANGUAGE_LOADERS`.
- `tui/src/main-view/` builds the rows of the main (diff) pane: diff rows, word diff, search, text rows.
- `tui/src/main-view/diffRows.ts` exports `DiffRows`, the diff's rows with the inline "note:" and "look closely:" lines.
- `tui/src/main-view/textRows.ts` builds the non-diff main views: `buildOverview` (Summary), `buildGroupOverview` and `buildGroupDetail` (a group and its tree of connected pieces), and `buildHelp` (the `?` Help screen, listed from `BINDINGS`).
- `tui/src/main-view/wordDiff.ts` exports `wordDiff`, the word-level highlighting, and `tui/src/main-view/lineStyle.ts` merges it with syntax colours in `styledContent`.
- `tui/src/main-view/rowSource.ts` declares `RowSource`, the `rowCount` / `materialize` shape every main view implements; a change follows into `tui/src/main-view/diffRows.ts` and `tui/src/main-view/textRows.ts`.
- `tui/src/main-view/search.ts` exports `FileSearch`, the `/` search in the diff stepped with `n` / `N`.
- `tui/src/panels/` holds the side panels, the file tree, the filter, and the key bar.
- `tui/src/panels/reviewPanel.ts` exports `reviewPanelRows`, the summary panel (key `1`).
- `tui/src/panels/groupsPanel.ts` exports `groupsPanelRows`, the groups panel (key `2`).
- `tui/src/panels/filesPanel.ts` exports `filesPanelRows`, the file list with reviewed marks (key `3`, "diff"), built from `buildFileList` in `tui/src/panels/fileTree.ts`.
- `tui/src/panels/filter.ts` exports `PathFilter`, the `/` filter of the file list.
- `tui/src/panels/keyBar.ts` exports `keyBarRow`, the footer that always shows `1`, `2`, `3` and the panel's keys from `barBindings`.
- `tui/src/panels/listPanel.ts` holds `clampList` and `compactCount`, shared by the list panels.
- `tui/src/view/` holds app state, the keymap, layout, the frame writer, and the runtime loop.
- `tui/src/view/appState.ts` exports `ReviewApp`, which handles every `Action`, owns focus, the main view, and scroll, and calls each panel's rows function.
- `tui/src/view/keymap.ts` holds `BINDINGS` (each key, its footer label, and its `Action`), `resolveAction`, `bindingsForPanel`, and `barBindings`.
- `tui/src/view/layout.ts` exports `computeLayout`, the side panel heights and the main pane size (`+` / `_`, zoom `z`).
- `tui/src/view/runtime.ts` exports `runApp`, the loop that reads keys, loads the review, and redraws, and runs `rex zoom` for the `Z` (rex zoom pane) key when `REX_BLOCK` is set; `tui/src/view/frame.ts` (`FrameWriter`) and `tui/src/view/box.ts` (`renderBox`, `renderCollapsed`, `titleText`) draw the frame and the panel borders.
- `tui/src/terminal/` holds raw mode and alt-screen lifecycle, the input parser, and the one output module.
- `tui/src/terminal/lifecycle.ts` holds `TerminalSession`, `ENTER_SEQUENCE`, and `LEAVE_SEQUENCE`; `tui/src/terminal/input.ts` holds `InputParser`.
- `tui/src/terminal/output.ts` (`writeAll`, `printLine`, `printError`, `terminalSize`) is the only `tui/src/` file besides `tui/src/main.ts` that may write to a stream, which `tui/build.ts` enforces.
- `tui/src/terminal/styles.ts` holds the colours: `Theme`, `createTheme`, and the `STYLE_*` sequences.
- `tui/src/text/` holds the sanitizer, width tables, word wrapping, and plain Markdown.
- `tui/src/text/sanitize.ts` is the choke point every on-screen string passes through: `DisplayText`, `sanitizeLine`, `sanitizeBlock`, `trustedLiteral`, `fitToWidth`.
- `tui/src/text/width.ts` (`codePointWidth`), `tui/src/text/wrapWords.ts` (`wrapWords`), and `tui/src/text/plainMarkdown.ts` (`plainMarkdown`) measure, wrap, and flatten the analyzer's text.
- `tui/src/store/reviewedStore.ts` holds reviewed marks (`space`, next unreviewed `u`): `ReviewedStore` and `loadOrCreateSeed`.
- `tui/src/session/loadReview.ts` loads a saved review: `loadReview`, `readSession`, `parseReviewSession`, `UnsupportedSchemaError`.
- `tui/src/review/` holds the target grammar, repository lookups, patch parsing, the analyzer prompt and answer normalizer, and shared review types.
- `tui/src/review/target.ts` parses the `/review-changes` argument (`#53`, `--worktree`, `A...B`, `A..B`, a branch or rev) with `parseTargetArgument` into a `TargetRequest`, or throws `TargetError`.
- `tui/src/review/git.ts` holds the git `Runner`, `openRepository`, `findDefaultBranch`, `countCommitsAhead`, and `findReviewCandidate`, which decides whether the band shows changes worth reviewing.
- `tui/src/review/analysis.ts` builds the small-tier analyzer prompt with `buildAnalyzerPrompt` and `selectUserRequests`, normalizes the answer with `extractJsonText` and `normalizeAnalysis` (files left out go to "Uncategorized"), and marks generated files with `isGeneratedPath`.
- `tui/src/review/payload.ts` declares the review's shapes: `ReviewTarget`, `ReviewFile`, `ReviewGroup`, `ReviewAnalysis`, `ReviewFileNote`, `ReviewLineNote`, `ReviewVisual`.
- `tui/src/review/types.ts` holds the review enums: `ReviewCategory`, `ReviewTargetKind`, `TargetRequestKind`, `ReviewFileStatus`, `ReviewLineSide`.
- `tui/src/review/patch.ts` (`buildReviewFiles`) and `tui/src/review/counts.ts` (`plural`, `lineCountsLabel`) turn a patch into `ReviewFile` entries and count labels.
- `tui/dev/` holds the fixture generator (`generateFixture` in `tui/dev/generate-fixtures.ts`, scenarios in `FixtureScenario` in `tui/dev/types.ts`) and the benchmarks `tui/dev/benchmark.ts` (data path) and `tui/dev/ui-benchmark.ts` (launch, key latency, memory in a pseudo-terminal).
- `prototypes/rex-block/` is a throwaway prototype that draws the review as a Rex custom block; it depends on `rex.block_type`, which Rex 1.1 preview does not document, so a Rex update may break it, and the plugin does not use it.
- `prototypes/rex-block/review_changes_block/init.lua` holds the block `dev.review-changes.groups` (option `session`, a session directory): the group tree, the diff of the selected file, the loading state, and the keys in `MOTIONS`; Brian's dotfiles `rex/init.lua` loads it, and `rex api call server.plugin_restart '{"name":"review-changes"}'` applies an edit.
- `prototypes/rex-block/demo-loading.sh` replays the block's loading state on a copy of a finished review: `demo-loading.sh <session directory> [seconds]`.
- `CODING_STANDARDS.md` holds every coding rule (no comments, names spelled out, test placement); read it before writing code.
- `DESIGN-LANGUAGE.md` holds every rule for how the product looks (the taste behind the panes, the band, colours, spacing, and wording on screen); read it before changing the look, and add a rule when Brian's feedback shows a taste.
- `NOTICE.md` credits the code adapted from pulls.review; update it when `tui/src/review/patch.ts`, `tui/src/review/analysis.ts`, or `plugins/review-changes/agents/analyzer.md` takes more from it.
- `DESIGN.md` is the design of the mod, with the verified plugin API facts, the security model, and the performance budgets.
- `README.md` is the user-facing description, install guide, target table, and key table.

## Entry points

- `plugins/review-changes/hooks/hooks.json` lists the hooks modules the engine loads.
- `plugins/review-changes/hooks/register.tsx` wires the command, band, agent wait, toast, and hand-back handling.
- `tui/src/main.ts` is the app's entry and its CLI: `open`, `stat`, `collect`, `ingest`, `candidate`, or a direct launch with `--cwd`; its `USAGE` lists them, and `CommandKind` in `tui/src/types.ts` names them.
- `tui/src/contract.ts` defines the session file contract shared by the app and its callers: `ReviewSession`, `REVIEW_SESSION_SCHEMA_VERSION`, `SessionAnalysis`, `CollectResult`, `IndexedGroup`.
- `tui/src/types.ts` holds the app-level enums, among them `Action`, `PanelId`, `MainViewKind`, `StyleRole`, and `AnalysisStatus`.
- `tui/src/json.ts` holds the helpers that parse untyped JSON and enum strings at a boundary: `isRecord`, `memberOf`, `stringOr`, `optionalString`.
- `tui/build.ts` is the Bun.build script that writes `plugins/review-changes/assets/`, and it fails the build when a `tui/src/` file other than `tui/src/terminal/output.ts` or `tui/src/main.ts` writes to a stream.
- `package.json` holds the bun scripts: build:tui, test, test:tui, typecheck, validate, bench:tui, bench:tui:data.
- `tsconfig.plugin.json` type-checks the hooks module.
- `plugins/review-changes/tsconfig.json` extends the engine-written types config.
- `tui/tsconfig.json` type-checks the app.

## Where to go for a task

- **Change what the analyzer is told:** `tui/src/review/analysis.ts` builds the small-tier prompt and normalizes the answer, `tui/src/analysis/largePrompt.ts` builds the large-tier prompt, and `plugins/review-changes/agents/analyzer.md` holds the agent's standing instructions; tests are in `tui/src/review/__test__/analysis.test.ts` and `tui/src/analysis/__test__/largePrompt.test.ts`.
- **Change what the analyzer's answer may contain:** `ReviewGroup` and the note types in `tui/src/review/payload.ts`, `normalizeAnalysis` in `tui/src/review/analysis.ts`, `analyzeAnswer` in `tui/src/analysis/ingest.ts`, the schema in `plugins/review-changes/agents/analyzer.md`, and the views that show it in `tui/src/main-view/textRows.ts` and `tui/src/main-view/diffRows.ts`; tests are in `tui/src/review/__test__/analysis.test.ts` and `tui/src/analysis/__test__/ingest.test.ts`.
- **Change how the app is launched from the engine:** `plugins/review-changes/hooks/run.ts` and `plugins/review-changes/hooks/bun.ts`; tests are in `plugins/review-changes/hooks/__test__/run.test.ts` and `tui/src/__test__/main.test.ts`.
- **Change the Rex pane behavior (split side, width, focus, close):** `plugins/review-changes/hooks/rex.ts`, called from `plugins/review-changes/hooks/run.ts`; tests are in `plugins/review-changes/hooks/__test__/rex.test.ts` and `plugins/review-changes/hooks/__test__/run.test.ts`.
- **Change the band or its buttons (Review in pane, Open pane, Hide):** `plugins/review-changes/hooks/register.tsx`, with the actions in `plugins/review-changes/hooks/run.ts` and the state in `plugins/review-changes/types/index.d.ts`; when the band appears is `findReviewCandidate` in `tui/src/review/git.ts`; tests are in `plugins/review-changes/hooks/__test__/register.test.tsx` and `tui/src/review/__test__/git.test.ts`.
- **Add a review target form:** `tui/src/review/target.ts` parses it, `TargetRequestKind` in `tui/src/review/types.ts` names it, `tui/src/collect/resolveTarget.ts` resolves it, `modelLabelOf` in `tui/src/collect/collect.ts` labels it, tests go in `tui/src/review/__test__/target.test.ts`, and the target table in `README.md` lists it.
- **Add an app CLI command:** `tui/src/main.ts` parses it, `CommandKind` in `tui/src/types.ts` names it, and `plugins/review-changes/hooks/run.ts` calls it through `appArguments`; tests are in `tui/src/__test__/main.test.ts` and `plugins/review-changes/hooks/__test__/run.test.ts`.
- **Change a panel:** the file in `tui/src/panels/`, called from `ReviewApp` in `tui/src/view/appState.ts`, sized by `computeLayout` in `tui/src/view/layout.ts`; tests are in `tui/src/view/__test__/appState.test.ts`, and in `tui/src/panels/__test__/filter.test.ts` for the path filter.
- **Add or change a key binding:** the binding in `BINDINGS` in `tui/src/view/keymap.ts`, a new `Action` member in `tui/src/types.ts`, its handling in `ReviewApp` in `tui/src/view/appState.ts`, and the key table in `README.md`; the footer and the `?` Help screen read `BINDINGS`; tests are in `tui/src/view/__test__/appState.test.ts`, and in `tui/src/terminal/__test__/input.test.ts` for key parsing.
- **Change the diff pane's rows:** `tui/src/main-view/diffRows.ts` for the diff, `tui/src/main-view/textRows.ts` for Summary, group, and Help views; tests are in `tui/src/view/__test__/appState.test.ts` and `tui/src/view/__test__/frame.test.ts`.
- **Change colours:** `createTheme` in `tui/src/terminal/styles.ts` and `StyleRole` / `SyntaxSlot` in `tui/src/types.ts`; a colour has no test of its own, and `tui/src/highlight/__test__/worker.test.ts` checks syntax colours in the built app.
- **Add a highlighted language:** the extension in `tui/src/highlight/languageNames.ts` and its grammar loader in `LANGUAGE_LOADERS` in `tui/src/highlight/languages.ts`; tests are in `tui/src/highlight/__test__/worker.test.ts`.
- **Change what a session directory holds:** `ReviewSession` and `REVIEW_SESSION_SCHEMA_VERSION` in `tui/src/contract.ts`, written by `tui/src/collect/collect.ts`, read by `tui/src/session/loadReview.ts`, and parsed on the hooks side by `parseCollectResult` in `plugins/review-changes/hooks/run.ts`; tests are in `tui/src/collect/__test__/collect.test.ts`, `tui/src/session/__test__/loadReview.test.ts`, and `plugins/review-changes/hooks/__test__/run.test.ts`.
- **Change a version:** `plugins/review-changes/.claude-plugin/plugin.json`, the plugin entry in `.claude-plugin/marketplace.json`, and its `metadata.version`; it has no tests, and `bun run validate` checks the manifests.
- **After any change under `tui/`:** run `bun run build:tui` and commit the rebuilt `plugins/review-changes/assets/`; the tests that run the built app, `tui/src/highlight/__test__/worker.test.ts` and `tui/src/terminal/__test__/lifecycle.test.ts`, read the rebuilt bundle.

## Paths you can predict

- A test sits in a `__test__` folder beside the file it tests and is named after it, as `CODING_STANDARDS.md` states: `tui/src/<area>/__test__/<file>.test.ts`, `plugins/review-changes/hooks/__test__/<file>.test.ts`.
- Test helpers sit in the same `__test__` folders, such as `tui/src/review/__test__/fakeGit.ts`; the app-wide helpers (pseudo-terminal, bundle paths, review directories) are in `tui/src/__test__/`.
- A `tui/src/` source file is named in camelCase after what it holds, inside the folder of its area, and an area's string enums are in `tui/src/<area>/types.ts`.
- `<git-common-dir>/review-changes/sessions/<slug>/` holds a review's `patch.diff`, `analysis.json`, and session metadata, and `<git-common-dir>/review-changes/reviewed/<slug>.jsonl` holds its reviewed marks; nothing is written to the working tree.

## Commands

- `bun install` from the repo root installs shiki and the types.
- `bun run build:tui` from the repo root bundles `tui/` into `plugins/review-changes/assets/`; it regenerates `plugins/review-changes/assets/review-changes.js` and `plugins/review-changes/assets/highlight-worker.js`.
- `bun run typecheck` from the repo root type-checks the hooks (`tsconfig.plugin.json`) and the app (`tui/tsconfig.json`) with `bun check`.
- `bun run test` from the repo root runs the hook tests and the app tests; `bun run test:tui` runs the app's tests alone (`bun test` in `tui/`).
- `bun run validate` from the repo root validates the marketplace and the plugin with `claude plugin validate`.
- `bun run bench:tui` from the repo root builds, then measures launch, key latency, and memory in a pseudo-terminal; `bun run bench:tui:data` measures the data path.
- `claude --plugin-dir <path to this repo>/plugins/review-changes`, run from the repo to review, loads the plugin for one session.

## Places to skip

- Skip `bun.lock`: it is written by `bun install`; a search finds it only with `--no-ignore`.
- Skip `plugins/review-changes/assets/review-changes.js`: it is written by `bun run build:tui` from `tui/src/main.ts`; a search finds it only with `--no-ignore`.
- Skip `plugins/review-changes/assets/highlight-worker.js`: it is written by `bun run build:tui` from `tui/src/highlight/worker.ts`; a search finds it only with `--no-ignore`.
- Skip `plugins/review-changes/.claude-plugin/types/`: it is written by the engine and gitignored; read the engine's declaration file only by grep, it is about 21k lines.
