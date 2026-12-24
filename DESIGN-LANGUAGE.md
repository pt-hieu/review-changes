# Design language

The rules in this file are the product's taste. The code records each screen's parts, labels, counts, sizes, and positions.

## Writing a rule

Add or change a design rule when feedback shows a taste. Feedback usually comes about one screen ("too even", "too big", "don't cover the wordmark"), so work out what it says about the product and write that.

- **A rule outlives its screen.** Write a sentence in `DESIGN-LANGUAGE.md` if it stays true after the screen that prompted it is redesigned. "The settings page lists Profile, Billing, then Delete account" is a spec for the code; "an action on a thing itself goes in a menu beside it" is a rule.
- **A feature that follows the rules adds no text.** When a change fits the existing rules, leave `DESIGN-LANGUAGE.md` as it is. Adding the feature's details to the nearest rule turns the file into a feature list.
- **Two or three sentences per rule.** State what a screen does and why. The reason lets the rule decide cases it does not name, and a rule that grows past three sentences is collecting a spec.
- **Check a new rule against the other screens.** Where a screen breaks it, decide which changes: the rule, or the screen through a filed issue. That keeps the file describing the product as it is.
- **One rule, one place.** Put a rule where it generalises, and put an exception beside the rule it qualifies.
- **How it is built goes elsewhere.** Tools, file formats, component names, and code locations go in `CODING_STANDARDS.md` (the coding rules), `CODE_MAP.md` (where things live), and `DESIGN.md` (how the mod is built).

## Rules

- **The reader never loses the map.** The list of what changed stays on screen while the reader reads one part of it, at a width that fits its text and leaves the rest to the code. Its highlight shows where they are.
- **One action, one meaning.** Opening is one action whether it opens a group, a folder, or a file, and it never needs a different key for each. Several familiar keys may do the same action.
- **Movement follows changes.** The main keys in a diff go from change to change, because the changes are what the reader came for. Unchanged lines are context to pass over.
- **Changed code is never cut off.** A long line wraps, because a hidden end of a line is a change the reader did not see. Names in a list may be shortened.
- **Waiting is visible and does not block.** While the analysis runs, the screen says so and shows the time, and the reader can already read. When the result arrives, they keep their place.
