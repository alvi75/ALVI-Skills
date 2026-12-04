---
name: clean-push
description: Use before any commit, push, pull request, or public repository release, and whenever the user asks that code, comments, commit messages, branch names or a README not look AI-written. Checks comments, docstrings, commit messages, branch names, PR text, READMEs, identity and secrets, and runs a scanner over the change.
---

# Clean Push

*ALVI Skills — a Claude Code skill toolchain collected by Alvi to make the work easier.*

Code that leaves this machine should read like a careful developer wrote it: few comments, plain commit messages,
a README in a person's voice, and nothing from the session that produced it. Assistant-written code gives itself
away in predictable places. This skill covers those places, in the order they are usually missed.

It is about how the work reads, not about hiding anything someone is owed. If a venue, course, employer or license
asks for AI use to be disclosed, that rule wins: say so to the user, once, and let them decide.

## Before every commit or push

1. **Run the scanner** on what is about to go out:
   ```
   python3 ~/.claude/skills/clean-push/assets/scan.py                # staged changes
   python3 ~/.claude/skills/clean-push/assets/scan.py path/ file.py  # files or folders
   python3 ~/.claude/skills/clean-push/assets/scan.py --log origin/main..HEAD   # commit messages and authors
   ```
   It exits 1 on a hit and prints `file:line: rule: text`. A hit is a prompt to look, not a verdict: a repository
   about a model may name that model. Allow such terms in `.clean-push-allow` at the repository root, one regular
   expression per line.
2. **Read every new comment yourself.** The scanner catches words, not tone. Apply the rules below.
3. **Check what is shipped.** No `CLAUDE.md`, `AGENTS.md`, `.claude/`, `.cursor/`, session notes, progress logs,
   scratch files or `__pycache__` in a shared or public repository unless it already tracks them on purpose.
4. **Leave other people's files alone.** A co-author's kit, a vendored library, generated files: do not "clean"
   their comments.

## Comments

- Write a comment only where a reader would otherwise stop: a non-obvious why, a unit, a data quirk, a trap.
  Most functions need none.
- Lower case, short, often a fragment. No narration of what the next line does.
- Match the file. If the lab's R scripts use `# ===== HELPER FUNCTIONS =====` banners, an R script may too.
- Never: "This function...", "Note:", "Here we...", "Let's...", "Step 1:", emoji, "comprehensive", "robust",
  "seamless", "leverage", "utilize", "ensure that", "in order to", or a recap of the code below.

| Assistant-style | Human-style |
| --- | --- |
| `# This function computes the exact p-value by enumerating all permutations using dynamic programming to ensure accuracy.` | `# exact p: count permutations by DP over the ranks already used` |
| `# Note: We need to handle the case where the list is empty to avoid errors.` | `# empty list: nothing to pair` |
| `# Step 2: Load the data from the CSV file` | (no comment) |

## Docstrings

One or two lines: what it does and how to run it, plus anything surprising. No `Args:` / `Returns:` blocks unless
the repository already uses them everywhere.

## Commit messages

- The repository's own convention; otherwise `type: description` (feat, fix, docs, refactor, chore, test).
- Subject under about 70 characters, imperative, no period, no emoji. A body only to say why.
- No `Co-Authored-By` trailer for an assistant, no "Generated with ..." line, no tool names.

| Assistant-style | Human-style |
| --- | --- |
| `feat: Add comprehensive statistical analysis pipeline 🚀` | `Run the statistical tests in R` |
| `fix: Resolve issue where the figure was not properly aligned` | `fix: even margins on the README figures` |

## Branch names and pull requests

- Branches: `<name>/<topic>`, chosen by you (`alvi/redesign-draft`). Not `feature/...` or `fix/...` patterns an
  assistant tends to produce, and not a word copied literally from the request.
- One branch per person per repository for follow-ups, unless the repository works otherwise.
- PR text: short and plain, like the other contributors'. No checklists of everything touched, no headings per
  file, no "Summary / Changes / Testing" template unless the repository asks for it.

## READMEs

- A person's voice: what it is, how to run it, where the results are. Figures and tables over adjectives.
- No marketing words, no emoji headers, no "This repository provides a comprehensive...".
- Credit what is borrowed (icons, fonts, data) with source and license.
  When a license asks for its text to travel with the copy, put it in `LICENSES/`, one file per source.

## Identity and private data

- Public repositories: commit under the GitHub no-reply address unless the repository already uses another one.
- No local paths (`/Users/...`, `/home/...`, `~/.claude`), host names, user names, scratch directories, or
  private data (hidden test sets, student records) in files or commit messages.
- Private inputs a script expects inside the repository (a hidden test log folder) go in `.gitignore`, so
  `git add .` cannot publish them.
- No keys or tokens; the scanner looks for the common formats, but rotate anything that slipped out even once.

## When something already went out

Fix it in a new commit. Rewrite history only on a branch nobody else has pulled, and only with the user's go.
