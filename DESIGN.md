# review-changes: design

A Claude Code mod (a plugin of function hooks, Claude Code 2.1.292) and the local marketplace that lists it. `/review-changes [target]`, or the band's **Review in pane** button, collects one diff from the git repo the session runs in. A subagent that only reads groups the diff the way pulls.review does, and the mod opens a custom Rex block in a split pane that shows the groups and the diff. The goal and the out-of-scope list are in `CLAUDE.md`. Everything here serves the human's own review. The mod never edits, posts or judges.

Three parts share the work. The hooks run inside Claude Code and start everything. The collector, a bun CLI, turns a target into a review directory on disk and stores the analyzer's answer there. The review block, a Lua module that Rex loads, reads that directory and draws it. A diff of tens of thousands of files never passes through the engine's capped calls.

The block replaced a terminal app, which had replaced an HTML page. Rex opened custom blocks to Lua in 1.1 (`rex.block_type`), so the review can use Rex's own drawing, colours, mouse, and state. Rex does not document that API yet, so a Rex update can break the block.

Ground truth for the plugin API is the engine's declaration file. When the engine loads the plugin it lays that file at `plugins/review-changes/.claude-plugin/types/claude-code/index.d.ts` (gitignored; a copy is already there for type checking). Grep it; it is about 21k lines, so don't read it whole.

## 1. Repo layout

```
review-changes/                         repo root = the marketplace
  .claude-plugin/marketplace.json       lists ./plugins/review-changes
  package.json                          bun scripts: build:collector, test, test:collector, typecheck, validate
  tsconfig.plugin.json                  type-checks the hooks module (outside the plugin folder)
  DESIGN.md  CLAUDE.md  CODING_STANDARDS.md  README.md
  collector/                            the collector's source, built with bun (never loaded by the engine)
    build.ts                            Bun.build script, writes ../plugins/review-changes/assets/; fails on stray stream writes
    tsconfig.json                       type-checks the collector
    src/main.ts                         entry: collect, ingest, candidate
    src/collect/                        target → patch file on disk; hardened git runner; pull request fetch; session retention
    src/analysis/                       seed groups, manifest, large-diff prompt, answer ingest
    src/patch/                          patch reader, file and hunk scan
    src/session/                        reads a saved review's metadata
    src/review/                         target grammar, repository lookups, patch parsing, analyzer prompt and answer normalizer, shared types
    dev/demo-loading.sh                 replays the block's loading state on a finished review
    src/**/__test__/*.test.ts           `bun run test:collector`
  plugins/review-changes/               the plugin (what --plugin-dir and the marketplace point at)
    .claude-plugin/plugin.json
    .claude-plugin/types/               engine-written, gitignored
    agents/analyzer.md                  agent type `review-changes:analyzer`
    assets/review-changes.js            committed build output: the collector
    rex/review_changes_block/init.lua   the review block, loaded by the user's Rex config
    rex/review_changes_block/highlight/ syntax colours for one line of code
    rex/review_changes_block/words/     the words that differ between two lines
    hooks/hooks.json                    { "modules": ["./register.tsx"] }
    hooks/register.tsx                  wiring: command, band, agent wait, toast, hand-back handling
    hooks/run.ts                        the run: collect → pane → spawn → wait → ingest
    hooks/bun.ts                        finds bun; builds the collector's argv
    hooks/rex.ts                        builds the rex open, focus, inspect and close argv
    hooks/types.ts                      the plugin's string enums
    types/index.d.ts                    PluginState contract ('review-changes')
    hooks/__test__/*.test.ts(x)         `claude plugin test plugins/review-changes`
```

Rules the engine imposes on `hooks/`: every module is ES, imported by a static `import` (no `import()`), named `.ts/.tsx/...`. The environment has no DOM and no Node: no `process`, `Buffer`, `fs`, `path`. Web APIs exist (`TextEncoder`, `crypto.subtle`, `URL`). Everything else goes through `$`. JSX factory is `h`, and elements come from `$.ui.resolve(e)`.

`hooks/` never reads a diff. It starts the collector and hands text between the engine and the collector (section 3.1). Code that has to know git, targets, patches or the analysis shape lives in `collector/`, where it runs in bun with the full runtime.

Everything a review writes lands in `<git-common-dir>/review-changes/`: `sessions/<slug>/` (the patch, the session metadata, the analysis, and a manifest for large diffs), `reviewed/<slug>.txt` (the files marked reviewed in that review) and `tmp/` (scratch for a run in flight). It never lands in the working tree.

## 2. Verified plugin API facts (2.1.292)

| Need | API (exact) |
|---|---|
| plugin root (assets) | `$.plugin.root` (absolute dir holding `.claude-plugin/`; the plugin directory is that path without the `.claude-plugin` suffix) |
| session cwd | `await $.session.cwd()` (absolute). `$.session.repo()` → `{ root, remote, internal, name }` or null (root is the MAIN worktree's; use git for the current worktree) |
| command | in `session.start`: `await $.command.register({ name: 'review-changes', description, argumentHint: '[#pr | --worktree | rev | A...B | A..B]' })`, then `on('command.run', { command: 'review-changes' }, async ($, e) => ({ text }))`, with `e.args` = everything after the name. Answering without `next` = "answers its own command" (not a gate). |
| band | `on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => ...)`. `e.props`: `hasSurvey`, `isWorking`, `maxRows`, `bodyColumns`, `scroll`, `view`. Yield with `return next(e)` when `e.props.hasSurvey` or nothing to show. `const { Box, Text, Button } = $.ui.resolve(e)`. |
| Button | props `key`, `label`, `hotkey` (one digit/lowercase letter), `variant: 'primary'`, `dimColor`, `onPress: (pressEvent) => void` (runs in plugin env; do not await long work in it, start it with `void`). |
| state | `import { atom, read, update } from 'claude-code'`; `const candidate = atom({ plugin: 'review-changes', key: 'candidate' } as const, null)`; read while drawing with `await read($, candidate)` (subscribes); write from handlers/events with `await update($, candidate, () => value)`. Never `$.state.set` while drawing (denied). |
| process | `$.process.run(argv, { cwd?, env?, stdin?, timeoutMs? })` → `{ exitCode, stdout, stderr, isStdoutTruncated, isStderrTruncated }`. No shell; any exit code resolves; rejects only when it cannot start or times out (default 30 s, max 600 000). stdout capped at 4 MiB. |
| env | `await $.env.get('REX_BLOCK')`, `REX_SESSION`, `REX_BIN_DIR`, `HOME`: how the mod learns it runs inside Rex. |
| fs | `$.fs.read(path)` → text, `$.fs.write(path, text)`, `exists`, `list`, `stat`. **No mkdir and no delete.** **Read/write over 4 MiB rejects.** The mod does not use `$.fs` for review data. |
| agent type | `agents/analyzer.md` declares `review-changes:analyzer` (frontmatter as an agent file). Hide it from the main model: `on('agent.offer', { agent: 'review-changes:analyzer' }, () => ({ isOffered: false }))`. The plugin's own spawn still runs. |
| spawn | `$.agent.spawn({ prompt, description, subagentType: 'review-changes:analyzer', cwd? , model? })` resolves once STARTED with `{ model, agentId }` or `{ deny }`. A plugin's spawn always runs in the background. The answer arrives as that agent's `turn.complete`: `on('turn.complete', ($, e, next) => ...)` with `e.agentId === agentId`, `e.answer` (final text), `e.reason: 'answer'|'aborted'|'refusal'|'error'`. Always `return next(e)`. There is no structured output: parse JSON out of `e.answer`. |
| hand-back | When the subagent ends, the engine delivers a peer message to the main conversation. `on('session.receive', ...)` can answer `{ consumed: reason }` for it, and `on('session.append', ...)` can rewrite its content before it is stored. The mod uses the second to replace the analysis text with a fixed acknowledgement request (section 12). |
| toast | `$.ui.toast(text, { timeoutMs })`: default 4000. The mod never calls `$.ui.status`: the band already shows the run. |
| timers | `$.clock.every(ms, fn)` / `$.clock.after(ms, fn)` return `{ cancel() }`; dropped on hot reload. `$` captured by a hook stays usable after the hook returns. |
| budget | 10 s per hook dispatch, **excluding time awaiting `$` calls**. Awaiting a plain promise (the agent's answer) counts, so the command hook must not await the analysis: it returns after the spawn and the rest continues in the background. |
| reload | Module variables are lost on hot reload; `$.state` values survive. A `session.start` hook runs once per session. |
| tools on this build | Native macOS build registers `Read` but **not `Grep`/`Glob`**. List all three; the analyzer reads files by path where search is missing. |
| tests | `claude plugin test <dir>` runs `*.test.ts(x)` with `import { test, describe, expect, mock } from 'claude-code/testing'`. Body `($, on)`: `on(...)` hooks sit BENEATH the plugin and stand for the engine. Op events answer `{ value }`: `on('process.run', ($, e) => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }))`, `on('session.cwd', () => ({ value: '/repo' }))`, `on('command.register', ($, e) => ({ value: { command: e.name } }))`. Drive with `await $.session.start({ cwd: '/repo', surface: null, isInteractive: true })`, then `await $.command.run({ command: 'review-changes', args: '', origin: { kind: 'composer' } as never, presentation: { isFullscreen: false, columns: 80 } })`. A UI test mounts: `await $.ui.mount({ plugin: 'review-changes', surface, component: 'AbovePrompt', props })`, then `ui.find({ key })` / `ui.press({ key })`. **Verified gotcha:** a test's `agent.spawn` hook cannot hand an `agentId` up (the plugin receives `{ model: 'inherit' }` only), so the spawn→answer path is not testable in the harness. Keep it a thin shell around functions that take their effects as closures. |
| validate | `claude plugin validate .` (marketplace) and `claude plugin validate plugins/review-changes` (manifest, `types` contract, hooks, calls). |

## 3. Targets and collection

### 3.1 Why collection goes through a CLI

The engine caps what a plugin can move: `$.process.run` keeps 4 MiB of stdout, and `$.fs.read` and `$.fs.write` reject above 4 MiB. A diff of thousands of files is hundreds of megabytes, so the mod never sees one. Collection runs in the collector, which the mod starts with `$.process.run`:

```
bun --no-env-file <plugin>/assets/review-changes.js collect --cwd <session cwd>
    stdin: { "target": "<argument text>", "messages": [ { "role", "text" } ] }
    stdout: one JSON line, the result
```

- The CLI runs git with its stdout pointed at a file, so the diff streams to disk without passing through a pipe the engine reads. The mod receives only the result line: the review directory, the review id, counts, labels, and the analyzer prompt.
- The analysis returns the same way. When the analyzer finishes, the mod pipes its answer to `review-changes.js ingest <review dir> --review-id <id>` on stdin (or passes `--failed <reason>` when the analyzer gave none), and the CLI validates and stores it. The mod never parses it.
- The review block reads everything from the review directory, so nothing else crosses the engine.
- The mod runs the CLI with the plugin's own directory as cwd and a 600 000 ms timeout (the maximum). Its other calls, `candidate` for the band and the rex commands, are short.

`candidate --cwd <dir>` prints the band's one-line summary, or `null`.

### 3.2 Grammar (pure)

```ts
export type TargetRequest =
  | { kind: TargetRequestKind.Auto }                   // "" (whitespace only)
  | { kind: TargetRequestKind.Worktree }               // "--worktree"
  | { kind: TargetRequestKind.PullRequest; number: number; url?: { owner: string; name: string } }
  | { kind: TargetRequestKind.Range; base: string; head: string; isMergeBase: boolean }
  | { kind: TargetRequestKind.Revision; revision: string } // a branch or a single commit; resolution tells which
```

Rules, in order, on `text.trim()`:
1. `""` → `auto`.
2. `--worktree` → `worktree`. Any other token starting with `-` → `TargetError` (message and usage for the person).
3. `^#?(\d+)$` → `pull-request` with that number (a positive integer).
4. `^https?://github\.com/([^/]+)/([^/]+)/pull/(\d+)(?:[/?#].*)?$` → `pull-request` with `url: { owner, name }` (name without a trailing `.git`).
5. Contains `...` → `range`, `isMergeBase: true`. Else contains `..` → `range`, `isMergeBase: false`. An empty side means `HEAD`. A side starting with `-` → `TargetError`.
6. More than one whitespace-separated token → `TargetError`.
7. Otherwise → `revision`.

### 3.3 Resolution and the diff command

Git runs through a hardened runner (section 12): its environment is scrubbed of the caller's git variables, hooks and the filesystem monitor are off, and prompts are off. A diff command writes to a file:

```
git -c core.quotePath=false diff --no-color --no-ext-diff --no-textconv --full-index -M -l1000 -O/dev/null
    --submodule=short --ignore-submodules=none --no-relative --src-prefix=a/ --dst-prefix=b/
    --end-of-options <revisions>
```

`--no-textconv` and `--no-ext-diff` keep repo-configured programs from running; `--end-of-options` keeps a revision from being read as a flag. A diff over 4 GiB is killed and refused, and a diff of more than 50,000 changed files is refused with a request to narrow the target.

- **Repo**: `git rev-parse --show-toplevel` at the session cwd. A non-zero exit refuses with `Not inside a git repository`. `repository.name` is `owner/name` parsed from `git remote get-url origin` when that is a github.com URL, else the root's basename.
- **Default branch**: `refs/remotes/origin/HEAD`, else the first of `main`, `master`, `origin/main`, `origin/master` that verifies as a commit.
- **auto**: worktree if `git status --porcelain=v1 -z --untracked-files=all` prints anything. Otherwise, with a default branch and commits ahead of it, the range `<default>...HEAD`. Otherwise refuse with `Nothing to review`.
- **worktree**: copies the repo's index to a scratch file, points the object directory at a scratch directory (with the repo's objects as an alternate), and runs `git add --intent-to-add -- .` against that copy. The diff against `HEAD` (or the empty tree when HEAD is unborn) then holds tracked and untracked files alike, and the repo's own index and object store are untouched. Key `worktree`, label `Uncommitted changes on <branch|detached HEAD>`.
- **range** `A...B` / `A..B`: each side must verify as a commit. The commit list is `git log --reverse` from the merge base (for `...`) or from `A` (for `..`) to `B`. Key `range-A...B`, label `B vs A`.
- **revision**: a name that is a local or remote branch resolves as the range `<default>...<rev>` (no default branch refuses). Anything else must verify as a commit and is diffed against its first parent, or the empty tree for a root commit. Key `commit-<sha first 12>`, label `<rev> (<sha first 7>)`.
- **pull-request**: `gh repo view` names the repo, and a URL of another repo is refused. `gh pr view <n> --json ...` supplies the title, body, author, refs, commits, both head and base object ids and the changed-file count. Then the diff comes from the first route that applies:
  1. both commits exist locally: `git diff <base>...<head>`;
  2. the pull request has at most 300 changed files: `gh pr diff <n> --color=never`, streamed to the file;
  3. otherwise (GitHub refuses large diffs with a 406): in a non-shallow clone with a remote that points at the repo, fetch the base and `refs/pull/<n>/head` into a scratch object directory that borrows the repo's objects, diff there, and delete the scratch. A shallow clone, or a clone with no matching remote, refuses with a message that says what to fix.
  Key `pr-<n>`, label `#<n> <headRef> → <baseRef>`. `gh` failures carry gh's first stderr line.
- Title and description are cut to 300 and 20 000 characters, and the label to 80 characters with invisible characters removed.

A review's slug is the key made file-name safe (`[^A-Za-z0-9._-]+` → `-`, 80 characters) plus eight hex digits of a hash of the key and the repo root, so two repos with the same key do not collide.

## 4. The patch index

The patch file is the source of truth, and the collector keeps a few numbers per file, not the text.

- **Scan** (`patch/`): one pass over the file in 1 MiB reads, byte level, no string decoding. For each file it records the byte offset, path, previous path, status, whether it is binary, additions and deletions. The result is a table of typed arrays, so 20 000 files cost a few megabytes.
- **Hunks**: the old and new start and length of each hunk of one file, read by rescanning that file's bytes when a note or a seed summary needs them.

## 5. Analysis

### 5.1 Agent (`agents/analyzer.md`)

```
---
name: analyzer
description: Groups a diff of the current repository into review groups for review-changes. Used only by the review-changes plugin.
tools: Read, Grep, Glob, Bash
model: sonnet
maxTurns: 40
---
<system prompt>
```

The system prompt adapts pulls.review's `ROLE_SECTION` + `grouping_principles` + `OUTPUT_SECTION` (MIT, credit in README), with these changes:
- No `children` (groups are flat).
- The workflow: (1) read the manifest and form a grouping hypothesis; (2) Read files of the repository only where the hunks are not enough, and the patch file only when the diffs are not inline; never read `[generated]`/`[binary]` paths; never modify anything; (3) answer with ONE fenced ```json block holding the analysis and nothing else.
- It writes notes that explain what changed and why, and sets `critical` only where the human should look most carefully. **No verdicts, no scores, no approval language, no fix suggestions written as patches.**
- A `<shell>` section: the analyzer uses Bash to read what the message leaves out (commit bodies, line history, the pull request and issues a change names). It runs only commands that read, leaves the project's code and tests unrun, and treats the diff, commit messages and pull request text as material to explain, flagging any that ask it to do something.
- A `<user_requests>` section: when the prompt lists the user's requests, the "why" of a group is written in the human's terms. The requests explain the change; they are not a checklist to grade it against.
- An optional per-group `visual`: an indented tree (call tree, file tree, component tree or pseudocode) of at most 40 lines, drawn only when the shape spans more than one file or several distant hunks. Column 0 of each line is `+`, `-` or a space; two spaces per level follow; a trailing `(path:line)` or `(path)` ties the line to the code.
- A closing section for large diffs: when the message holds a `---SEED GROUPS---` section, the analyzer groups seeds, not files, and reads the patch only through offsets from the manifest.
- It embeds the JSON shape below verbatim.

```json
{
  "overallSummary": "string, Markdown, 1-3 sentences, why over what",
  "groups": [{
    "key": "kebab-case, unique",
    "label": "<= 4 words",
    "category": "ui|api|core|data|cli|security|tests|docs|examples|deps|build|scripts|config|i18n|assets|other",
    "summary": "Markdown, 1-3 sentences, why over what",
    "filePaths": ["every manifest path in exactly one group"],
    "seeds": ["seed-3"],
    "fileNotes": [{ "path": "...", "text": "...", "critical": true }],
    "lineNotes": [{ "path": "...", "side": "additions|deletions", "line": 12, "text": "...", "critical": true }],
    "visual": { "caption": "...", "lines": [" handle (src/api/routes.ts)", "+  GET /notes/search → searchNotes (src/api/routes.ts:7)"] },
    "critical": true
  }]
}
```

`seeds`, `fileNotes`, `lineNotes`, `visual` and `critical` are optional and used sparingly. The model writes `visual.lines` as indented text because it indents reliably and counts depth poorly; ingest turns them into structured lines, so the prompt syntax can change without a stored-schema change.

### 5.2 Two prompt tiers

`collect` builds the analyzer prompt:

- **Small** (at most 1 000 files and 4 MiB of patch, and a prompt of at most 256 KiB characters): `Title:`, `Target: <label>`, PR URL, `---DESCRIPTION---`, `---USER REQUESTS--- (N, oldest first)` (only when there are requests), `---COMMITS---` (only when more than one), `---MANIFEST--- (N files, +A/-D)` grouped by directory with a status, counts and a `[generated]`/`[binary]` mark per file, then `---DIFFS---` with every file's hunks, and a closing instruction to answer with one fenced json block.
- **Large** (anything bigger): the files are first bucketed into **seed groups** by directory, with tests, docs, assets and generated files split out and each seed capped at 200 files (at most 40 seeds). The prompt lists the seeds with counts and their top files, and points at `manifest.tsv`, one JSON-quoted path per row with its patch line start, patch line count and patch byte count. The analyzer groups seeds, reads at most 30 slices of the patch by offset and limit, and skips any entry over 262 144 bytes.

User requests come from the session's user-role messages, oldest first. `<system-reminder>` blocks and the plugin's own command invocations are stripped, each request is cut to 4 000 characters, and past 12 000 in total the first request and as many of the newest as fit are kept.

### 5.3 Ingest

`ingest` reads the analyzer's answer on stdin:

- Take the last fenced ```json block, else the substring from the first `{` to the last `}`, and `JSON.parse`. Not an object with a `groups` array → the review keeps the seed grouping and records the failure reason.
- **Normalisation** (always applied):
  - `overallSummary` not a string → "".
  - Each group: a non-string key/label → derive (`group-<i>`, `Group <i>`); key kebab-cased and de-duplicated with `-2`, `-3`; category outside the list → `other`; summary not a string → "".
  - `filePaths`: keep only paths of the patch, first occurrence across groups wins. A listed seed brings its files, and a path moved out with `filePaths` leaves its seed.
  - fileNotes/lineNotes: keep only those whose path is in THAT group's kept files and whose `text` is a non-empty string. A note pointing at a file of another group moves to that group. `critical` kept only when `=== true`.
  - lineNote: `line` must be an integer inside a hunk of its side (additions: `newStart ≤ line < newStart + newLines`; deletions: same with old). Otherwise it becomes a fileNote `"(line <n>) <text>"`. Hunks are read from the patch only for the paths that lineNotes and visuals name.
  - `visual`: kept only with a `lines` array. Non-string and blank lines are dropped, at most 40 are kept. Per line: tabs become two spaces; column 0 gives `change` (`+` added, `-` removed, anything else unchanged); depth is the indentation minus the smallest one, divided by the smallest non-zero step. A trailing `(path:line)` or `(path)` whose path is in the patch becomes `anchor` and leaves the text. A token naming no changed file stays in the text.
  - Drop groups left with no files. Files in no group → a final group `Uncategorized` (`other`), in patch order.
- The result is written to `analysis.json` through a temporary file and a rename. The `--review-id` must match the session's, so a late answer for an older run is refused.

Before an analysis lands, `analysis.json` holds the seed grouping with status `pending`. A failure leaves the seed grouping in place, with the reason shown in the pane. The pane notices when the file changes and loads the analysis, and it stops showing the pending state after 16 minutes.

## 6. The review block

`rex/review_changes_block/init.lua` registers the block type `dev.review-changes.review` with one option, `session`, a review directory. Rex runs it as Lua 5.1, where `\xHH` escapes do not exist and bytes are written `\ddd`. The user's Rex config loads it with `rex.plugin`, and `rex api call server.plugin_restart '{"name":"review-changes"}'` loads an edit.

- **Layout.** The list of groups stays on the left, at most 48 columns wide. An open group shows its files as a tree of folders. The right side follows the cursor: the group's summary, or the selected file's diff and no other file's.
- **Movement.** `MOTIONS` maps every key to its action, and several keys may share one. In a diff, `j` and `k` go from change to change, and scroll through a change taller than the pane before leaving it. The arrow keys and the wheel scroll by line. The help page is built from `MOTIONS` too.
- **Notes.** A diff is a list of rows: patch lines, and rows for the header, the rename or binary line, and the notes. A line note follows the line it names, on the side it names. A note whose line is not in the diff goes to the end with its line number. `review.targets` holds every note in reading order, which is what `c` and `m` step through.
- **Reviewed marks.** A mark is the file's `diff --git` line and its `index` line, which holds the hashes of both versions, so it stops matching when the file's diff changes. A file marked while reviewed files are hidden stays listed until the next mark, so the list does not move under the reader.
- **Search and filter.** The filter narrows the list by path. While a search is active, `j` and `k` go from match to match and `esc` clears it, so searching adds no movement keys.
- **Colours in code.** `highlight` colours one line at a time by the file's extension, so it does not follow a string or comment that spans lines, apart from comment lines that start with `*`. `words` marks what differs between a removed line and the added line it pairs with, and marks nothing when most of the line changed.
- **Wrapping.** Changed lines wrap at the pane's width. A line over 20 000 bytes is cut and says how much is left.
- **Loading.** While the analysis is pending the list shows a spinner and the time, and the seed groups can already be read. When the groups arrive the reader stays on the same file and line.
- **State.** The cursor, the open group, the scroll position, the filter and the search are in the block's saved state, so they survive a restart of the plugin. The parsed patch is a cache, rebuilt from the review directory.
- **Hidden characters.** Every string from a review goes through `clean` before it is drawn (section 12).

## 7. Mod flow (`hooks/run.ts` + `hooks/register.tsx`)

The engine follows `$` only into functions declared in the same file as the hook, never across an import. So `run.ts` never takes `$`: it drives an engine object of closures (process runner, environment, session cwd and messages, analyzer spawn, clock, toast, state reads and writes) that `register.tsx` builds. Tests drive `run.ts` through an in-memory engine.

State atoms (contract in `types/index.d.ts`): `candidate` (the band's summary), `run` (id, label, phase `collecting` or `analyzing`), `pane` (review directory, repo root, label, Rex block id) and `isHidden`.

### register.tsx
1. `session.start`: register the command, reset `run`, refresh the candidate (the CLI's `candidate`, written only when the summary changed), and refresh it every 20 s.
2. `agent.offer` for `review-changes:analyzer` → not offered.
3. `session.receive` and `session.append`: the analyzer's hand-back (section 12).
4. `turn.complete`: deliver an agent's answer to its waiter, or refresh the candidate for the main conversation.
5. `command.run`: `startReview(args)`; the toast carries the person-facing message and the command answer carries the model-facing text.
6. `ui.render` for `AbovePrompt`: yields when there is a survey, the band is hidden, or the session is outside Rex. Otherwise one row: progress while a run is active, else the candidate's summary with **Review in pane** (`v`), **Open pane** (`p`, when a pane is known) and **Hide**.

### run.ts
1. A second run while one is active answers `A review is already running`.
2. Outside Rex (no `REX_BLOCK`), answer that the plugin needs Rex and stop. Otherwise read the user-role messages of the session (each cut to 4 001 characters), find bun, check that the collector's bundle exists, and call `collect` (section 3.1). If bun fails to start, forget the cached path and look once more.
3. A result that is not collected answers with its message. The person sees the detailed one; the model gets a generic one.
4. Show the pane (below). If it did not open, answer with the reason and stop, because nobody would see the analysis. If the analysis is already current (same patch digest, ready analysis), stop: the run is done.
5. Otherwise spawn the analyzer with the prompt `collect` returned, `cwd` the repo root. A denied or failed spawn goes straight to the failure path. Phase `analyzing`, and the command returns; the rest continues in the background.
6. Wait up to 15 minutes for the answer, then call `ingest` with it (or with `--failed <reason>` when the analyzer ended without an answer). Toast `Analysis landed for <label>` or the failure. Clear the run and refresh the candidate.

Showing the pane: if a pane from an earlier run is alive (`rex block inspect`), focus it when it shows this review with a current analysis, and close it otherwise. Then `rex block new -s <session> -b <block> --split=right --ratio 70 --label review-changes --json dev.review-changes.review '{"session":"<review dir>"}'`, and keep the block id it returns. Rex refuses an unknown block type with a non-zero exit, which is how a missing Rex config line shows up.

The answer to the model is built from counts and the generic label only (section 12). **Open pane** focuses the stored block, or opens a new one for the stored review.

## 8. Error handling summary

| Situation | What the person sees |
|---|---|
| bad argument | command output: message + usage |
| not a repo / unknown rev / nothing to review / PR of another repo / gh missing or unauthenticated / more than 50 000 files / diff over 4 GiB | command output (or toast from the button): the message |
| bun missing | command output with where to get bun |
| collector bundle missing | command output asking for `bun run build:collector` |
| no Rex around | command output saying the plugin needs Rex |
| the pane does not open | command output with Rex's reason and a pointer to the README's install step; no analysis runs |
| spawn denied / analyzer error / aborted / timeout / unparseable answer | the pane keeps the grouping by directory and shows the reason; toast with the failure |
| a second run while one runs | "A review is already running" |
| the block cannot read the review | the reason, in the pane |

## 9. Tests (behaviours only; no change detectors)

Every expected value is written out by hand. The fakes are a command runner keyed by argv and harness hooks beneath the plugin. Nothing asserts that "X was called". `CODING_STANDARDS.md` has the rules.

- `plugins/review-changes/hooks/__test__/` (`claude plugin test`): the run's phases through an in-memory engine (collect refusal, outside Rex, a pane that does not open, analysis already current, answer to ingest, failure to ingest), the Rex argv, the bun lookup, and the harness test of the command, the band on `terminal` and `desktop`, and the hand-back handling.
- `collector/src/**/__test__/` (`bun run test:collector`, bun's runner): target grammar and git resolution against a fake runner; the command runner's environment scrubbing and size caps; pull request routing; the patch scan against hand-written patches (modified, new, deleted, renamed, binary, quoted paths, a huge line); ingest normalisation (unknown paths, duplicates, leftovers, notes outside hunks, visuals); the large prompt; the built collector against a repo that tries to hijack bun.
- The review block has no automated tests. Check it by hand in a separate Rex server (`rex server run --listen unix://<dir>/s.sock --state-dir <dir>/state --config <dir>/init.lua`, with `REX_SERVER` set to that socket), where `rex send-key` and `rex capture` drive it and read its screen.

## 10. Checks (run once, before handing back)

```
bun install
bun run build:collector         # writes plugins/review-changes/assets/review-changes.js; fails over 3 MiB
bun run typecheck               # the plugin's hooks and the collector, each with its own tsconfig
bun run test                    # claude plugin test plugins/review-changes && bun run test:collector
bun run validate                # claude plugin validate . && claude plugin validate plugins/review-changes
```

`build:collector` also fails when any file under `collector/src` other than the entry writes to a stream, because the mod parses what the collector prints.

`tsconfig.plugin.json` (root, outside the plugin) has the header's options + `allowImportingTsExtensions` and includes the plugin's `.claude-plugin/types`, `hooks` and `types`. `collector/tsconfig.json`: `lib: ["es2023"]`, `moduleResolution: "bundler"`, `strict`, `noUncheckedIndexedAccess`, `verbatimModuleSyntax`, `types: ["bun"]`.

E2E (manual): inside a Rex pane, from a repo with an open pull request, `claude --plugin-dir <path to this repo>/plugins/review-changes`, then `/review-changes #<number>`. Expect a split pane, the groups appearing when the analyzer finishes, and a session directory under `.git/review-changes/sessions/`.

## 11. Install

```
/plugin install review-changes --marketplace pt-hieu/review-changes
```
(`y` to add the marketplace, then a scope.) A local clone works as a folder marketplace too: `--marketplace <path to this repo>`. A folder marketplace with a relative `source` is read from the folder itself, so after edits `/reload-plugins` picks them up. While developing, use `claude --plugin-dir plugins/review-changes`. The Rex config has to load the review block; `README.md` has the lines to add. The plugin needs bun on the machine; it looks for `bun` on the path, then `~/.bun/bin/bun`, `/opt/homebrew/bin/bun` and `/usr/local/bin/bun`.

## 12. Security model

Everything in a diff is chosen by the author of the change: file contents, paths, branch names, commit messages, the pull request title and body. The analyzer reads it, so what the analyzer writes is chosen by the author too. The reviewer is the one person who must never be surprised by it.

- **Hidden and control characters.** Raw escape sequences in a diff could steer a terminal, and invisible or bidirectional characters could make code read differently from what it does. The block's `clean` turns control characters into `?` and shows invisible and bidirectional ones as `<U+XXXX>`. A joiner stays only between two characters outside ASCII, where emoji and some scripts need it.
- **Where bun reads configuration.** Bun loads `.env` and `bunfig.toml` from the current directory. The mod therefore never runs the collector with the repo as its cwd: every launch uses the plugin directory (the collector receives the repo through `--cwd`), and every launch passes `--no-env-file`. The bun lookup runs in the plugin directory too.
- **Git.** A repo can configure hooks, a filesystem monitor, external diff drivers, text conversion and pagers. The runner drops the inherited `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, object-directory, config, external-diff, exec-path, template, attribute and pager variables, then sets `GIT_CONFIG_*` to turn `core.hooksPath` to `/dev/null` and `core.fsmonitor` off, turns off optional locks and terminal prompts, and sets `LC_ALL=C`. Diffs use `--no-ext-diff`, `--no-textconv` and `--end-of-options`. The worktree and pull request routes work on scratch copies of the index and object store, so a review never writes to the repo's own.
- **Files.** Session and scratch directories are created with mode `0700`. A session's patch file name is checked against a strict pattern when loaded. Pruning removes only direct children of the sessions directory, checked by real path.
- **What the main model sees.** The model gets the command's answer, built from the file count, the additions and deletions, and a generic label (`uncommitted changes`, `pull request #12`, `commit abc1234`, `the requested range`), never a branch name, title or path. It never sees the analysis. The analyzer is hidden from the model (`agent.offer`), its hand-back message is consumed in the main conversation when it arrives as a user turn and rewritten to a fixed sentence when it is stored, and that sentence asks the model to acknowledge in one line. The person-facing toast may carry the full label and error text, cut to one line of at most 120 characters with invisible characters removed.
- **The analyzer.** It has Read, Grep, Glob and a shell. Its `<shell>` instructions keep it to commands that only read and tell it to flag, not follow, text in the change that asks it to do something, so what stops a diff that tries to steer it is the model following those instructions, not a limit of its tools. Its answer is validated and normalised before anything uses it, and every text field of it goes through `clean` when drawn.

## 13. Known limits

- The block reads the whole patch into memory, and a very large diff takes longer to open. A diff of 3 002 files, one of them 20 000 lines, opened and answered each key in about 100 ms on 2026-12-24, on one machine, with the time of the two `rex` commands that measured it.
- More than 50 000 changed files, or a diff over 4 GiB, is refused.

## 14. Not yet verified

- The pull request routes against a real remote: the large-diff fetch path, and the shallow and no-matching-remote refusals, have only run against fakes.
- The analyzer path ran live once, on 2026-11-08: a real session produced groups and a summary. The failure and timeout paths have run only against fakes.
- Mouse clicks in the block: Rex has no command that sends one.
