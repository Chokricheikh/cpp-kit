---
description: Turn the cpp-kit compile gate off or back on for this project
argument-hint: "[on|off]"
allowed-tools: Bash
---

The user wants the cpp-kit gate turned `$ARGUMENTS` for this project (if empty, toggle it).
The gate is off when `.claude/cpp-kit.off` exists.

- Off: `mkdir -p .claude && touch .claude/cpp-kit.off`
- On: `rm -f .claude/cpp-kit.off`

Do it, then tell the user in one line whether the gate is now on or off.
