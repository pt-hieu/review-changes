# TODO

## Draw the review as a Rex custom block

**Waiting on:** Rex Server 1.1 in a stable release, and public docs for the block protocol or an SDK. Checked 2026-12-22: custom blocks are only in the 1.1 preview and are called experimental, and the Rex docs have no guide to writing one.

Rex custom blocks register at runtime and can draw a terminal-style grid with no pty, shell, or child process. The author says porting an existing TUI is "fairly trivial". A block can be written in Lua, or in any language over JSON and HTTP, which suits this app's TypeScript on Bun.

What it would give the reviewer:

- A diff or a file opens as a real Rex pane.
- Claude can ask the block which file or hunk is selected, through a method the block defines, instead of reading the screen.

Approach: add the block as a second frontend, and keep the terminal app for people outside Rex. The diff parsing, analysis, and review state should carry over, so the new work is mostly drawing, input, and startup (`tui/src/view/` and `tui/src/terminal/`).

First step: prototype a small read-only block, such as the groups panel, to learn whether the API is ready for the full interface.

Sources: [demo and explanation](https://x.com/mitchellh/status/2135139540893577598), [Lua blocks and the protocol](https://x.com/mitchellh/status/2135149987374027048).
