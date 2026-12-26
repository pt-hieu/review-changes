# review-changes

A Claude Code plugin, and the marketplace that lists it, that helps you review code changes faster, the way [pulls.review](https://pulls.review) does. It lays a set of changes out for you in a Rex pane next to your Claude Code session. It never reviews on your behalf and never changes the code under review.

The pane is a custom block in [Rex](https://www.superlogical.com/rex), a terminal, so the plugin only works in a Claude Code session inside Rex.

## What it does

Each run:

1. Collects one target from the git repo the Claude Code session runs in: uncommitted changes, a branch, a commit, a range, or a pull request of that same repo. The diff goes to a file on disk, so the plugin engine's size caps do not limit it.
2. Has an analyzer subagent (`review-changes:analyzer`, tools Read, Grep, Glob and Bash) group the changed files by concern. It uses the shell to read what the diff leaves out, such as commit bodies and the pull request a change names. It reads what you asked for in the session, so it can explain why each change exists in your terms. It summarises each group, draws a small tree of how a group's new pieces connect when they span files, notes what changed and why on files and lines, and flags the spots that deserve the closest look. Every changed file lands in exactly one group, and files the analyzer leaves out go to "Uncategorized".
3. Opens the review in a Rex pane to the right of the session. The list of groups and their files stays on the left, and the right side shows the selected group's summary or the selected file's diff. The pane shows a grouping by directory at once, and the analyzer's groups appear in it when the analyzer finishes. A group's summary carries its tree and its notes, and a diff shows each note under the line it is about, with the spots to look at closely in amber. You can mark files reviewed as you go.
4. Tells the model, in a short note, how many files changed and which target was opened. The note carries counts and a generic label, never text from the change, because a change's author can steer what the analyzer writes and what paths and branch names say. The analyzer's own finished-notification reaches the model as a fixed one-line message that asks it only to acknowledge the run, so the analysis never lands in the conversation.

## What it does not do

- Fix, edit, or commit code in the repo under review. The analyzer has a shell and no edit tools, and its instructions keep the shell to commands that only read.
- Post reviews, comments, or approvals to GitHub or anywhere else.
- Give verdicts ("LGTM", "request changes"), scores, or exhaustive bug hunts. The notes point you at what to look at; you decide.
- Review targets outside the session's current repo.

## Install

The plugin needs:

- Claude Code 2.1.292 or later
- [Rex](https://www.superlogical.com/rex) 1.1 or later
- [bun](https://bun.sh)
- [`gh`](https://cli.github.com), signed in, to review pull requests

It has been tested on macOS with Apple silicon.

From any Claude Code session:

```
/plugin install review-changes --marketplace pt-hieu/review-changes
```

Answer `y` to add the marketplace, then pick a scope.

Then tell Rex to load the review block. Add this to `~/.config/rex/init.lua` and run `rex config reload`:

```lua
local review_blocks = os.getenv("HOME") .. "/.claude/plugins/marketplaces/review-changes/plugins/review-changes/rex"
package.path = review_blocks .. "/?/init.lua;" .. package.path
rex.plugin{ name = "review-changes", module = "review_changes_block" }
```

`rex block types` lists `dev.review-changes.review` when it worked. Rex does not document its block API yet, so a Rex update can break the pane.

For development, clone this repo and load the plugin straight from its folder for one session, run from the repo you want to review:

```
claude --plugin-dir <path to this repo>/plugins/review-changes
```

Point `review_blocks` in the Rex config at `<path to this repo>/plugins/review-changes/rex` too. After an edit to the block, `rex api call server.plugin_restart '{"name":"review-changes"}'` loads it.

## Usage

```
/review-changes [#pr | --worktree | rev | A...B | A..B]
```

| Target | Reviews |
|---|---|
| (none) | uncommitted changes (tracked and untracked) when there are any, else the current branch against the default branch (`<default>...HEAD`) |
| `--worktree` | uncommitted changes against `HEAD`, including untracked files |
| `#53`, `53`, or `https://github.com/<owner>/<repo>/pull/53` | that pull request of the current repo, via `gh` |
| `A...B` | `B` against its merge base with `A`; an empty side means `HEAD` |
| `A..B` | `B` against `A` directly; an empty side means `HEAD` |
| `<branch>` | that branch against the default branch (`<default>...<branch>`) |
| `<rev>` | that single commit against its parent |

Pull requests need an authenticated `gh`. A pull request URL of another repo is refused. A target of more than 50,000 changed files is refused with a request to narrow it.

The command opens the review in a split. Running it again when the pane for that target is open and its analysis is current focuses the pane. Outside Rex the command says so and does nothing. When the pane cannot open, it gives the reason and skips the analysis.

When the repo has changes worth reviewing (uncommitted files, or commits ahead of the default branch), a band above the prompt shows them inside Rex with these buttons:

- **Review in pane** (`v`): the same as `/review-changes` with no target.
- **Open pane** (`p`): goes to the last review's pane, or opens it again.
- **Hide**: hides the band.

While a review runs, the band shows its progress, and a toast reports when the analysis landed or the run failed.

### Moving around

| Key | Does |
|---|---|
| `j` / `k` | move in the list; in a diff, go to the next or previous change, or search match |
| `↓` / `↑` | move in the list; in a diff, scroll by line |
| `enter`, `space`, `l`, `→` | open the selected group, folder or file |
| `h`, `←` | go back, or close the group or folder |
| `n` / `p` | next or previous file |
| `ctrl+d` / `ctrl+u`, `pagedown` / `pageup` | scroll the right side a page |
| `g` / `G`, `home` / `end` | first or last |
| `c` / `C` | next or previous spot to look at closely |
| `m` / `M` | next or previous note |
| `i` | show or hide the notes in diffs |
| `r` | mark the file, folder or group reviewed, or not |
| `u` | next file not reviewed |
| `R` | show or hide reviewed files |
| `/` | filter the files by path; in a diff, search it |
| `?` | show or hide the help |
| `esc`, `q` | go back, clear a search or filter, then close the pane |

Clicking a row opens it, clicking a note or a `→` line in a summary goes to its code, and the wheel scrolls. A filter or search ignores case unless it has a capital letter.

## Output

Each review is a session directory at `<git-common-dir>/review-changes/sessions/<slug>/` (for example `.git/review-changes/sessions/pr-53-1a2b3c4d/`) holding the raw `patch.diff`, the analysis, and the session metadata. That is inside the git directory, so it is never committed and never shows up as a change. The plugin keeps the five most recent sessions of a repo and removes older ones. The files you marked reviewed are listed beside them, in `.git/review-changes/reviewed/`, so the marks outlive a session. A mark clears when that file's diff changes.

## Development

```
bun install
bun run build:collector  # bundles collector/ into plugins/review-changes/assets/
bun run typecheck
bun run test             # plugin tests and collector tests
bun run test:collector   # the collector's tests alone
bun run validate         # validates the marketplace and the plugin
```

`bun run typecheck` reads type files that Claude Code writes when an interactive session loads the plugin. In a fresh clone, run `claude --plugin-dir plugins/review-changes` once from the repo root and trust the folder when asked.

The pane is `plugins/review-changes/rex/review_changes_block/`, starting at its `init.lua`. The collector, which turns a target into a saved review and stores the analyzer's answer, lives in `collector/` and is built with `bun build`. Its output, `plugins/review-changes/assets/review-changes.js`, is committed, because the plugin runs the bundle directly. Rebuild it after any change under `collector/`.

`DESIGN.md` describes the design in detail; `CLAUDE.md` sets the scope.

## Credits

- [pulls.review](https://github.com/antfu/pulls.review) by Anthony Fu (MIT): the analysis schema, the analyzer prompt, and the target logic are adapted from it.
