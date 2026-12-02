# review-changes

## Goal

review-changes is a Claude Code plugin that helps a human review code changes faster, the way https://pulls.review does. It analyzes a set of changes and lays them out for the human. **It never reviews on the human's behalf and never changes the code under review.**

## Out of scope

Anything that drifts from the goal:

- Fixing, editing, or committing code in the repo under review. The analyzer has no write tools.
- Posting reviews, comments, or approvals to GitHub, or anywhere else.
- Producing verdicts ("LGTM", "request changes"), scores, or exhaustive bug hunts. Notes point the human at what to look at; the human decides.
- Targets outside the session's current repo.

When a feature request or design choice does not make the human's own review faster or clearer, it does not belong here.

Every coding rule is in `CODING_STANDARDS.md`.

`CODE_MAP.md` says where things live in this repo, one fact per line, and it is searched, not read through. Before searching the code, run one case-insensitive `rg` over the map for the words of the request (the thing's name as Brian says it, a label on screen, a symbol, a path), in a call of its own, because a code search sent alongside it cannot use the answer. Open the paths the matching lines name. For a change, `rg -o '^- \*\*[^*]+' CODE_MAP.md` lists the tasks the map knows, and a search for a task's name returns every file that change touches. When no line answers, search the code, then add the line that would have answered. A brief to a subagent that will work in the code carries this instruction. A change that adds, moves, or removes a directory, an entry point, or a path the map names updates the map in the same commit.

## Before committing

**Version bumps** — in the same commit as any change to `plugins/review-changes/`:

1. `plugins/review-changes/.claude-plugin/plugin.json` — the plugin's `version`.
2. `.claude-plugin/marketplace.json` — the matching per-plugin `version` entry.
3. `.claude-plugin/marketplace.json` — the top-level `metadata.version`.

**App bundle** — after any change under `tui/`, run `bun run build:tui` and commit the rebuilt `plugins/review-changes/assets/`.
