# claude-usage-statusline

A status line for [Claude Code](https://claude.com/claude-code) that shows your
plan usage — the same percentages as the claude.ai usage dashboard — at the
bottom of your terminal, with an early warning before you hit a rate limit.

```
model: Fable 5 │ myrepo ⎇ main │ ctx ██░░░ 40% │ session (all models) ██░░░ 30% ↻ in 27 min → ~70% by reset │ week (all models) █░░░░ 12% ↻ Wed 6am │ $1.20
```

## What it shows

| Segment | Meaning |
|---|---|
| `model:` | The model this session is running |
| `dir ⎇ branch` | Working directory and git branch (branch shown when in a repo) |
| `ctx` | How full this conversation's context window is |
| `session (all models)` | 5-hour rate-limit window, % used, with reset countdown |
| `week (all models)` | Weekly rate-limit window, % used, with reset day/time |
| `week (… only)` | Model-specific weekly window, if your plan reports one |
| `$1.20` | API-equivalent cost of the session |

Extras:

- **Burn-rate projection** — once it has ~5 minutes of samples, the session
  segment projects where you'll land by reset (`→ ~70% by reset`), or warns
  in red (`⚠ ~45m to 100%`) when your current pace will exhaust the window
  *before* it resets.
- **Threshold alerts** — segments turn yellow at 50% used, red with a ⚠ at
  80%, bold red at 95%. On macOS you also get a one-time desktop notification
  at 80% and 95% per window per reset cycle.
- **Color coding** — green/yellow/red track consumption at a glance.

## Requirements

- Claude Code ≥ 2.x with a Pro/Max subscription (rate-limit data is only
  provided for subscribers, and only after the first API response of a session)
- `jq`
- macOS for desktop notifications (everything else works on Linux too)

## Install

```sh
./install.sh
```

This copies the script to `~/.claude/statusline-usage.sh` and registers it in
`~/.claude/settings.json` (a `.bak` backup of your settings is made; nothing
else in them is touched). Start a new Claude Code session to see it.

## Configuration

Environment variables, set wherever Claude Code inherits its environment:

| Variable | Default | Effect |
|---|---|---|
| `CLAUDE_CTX_LIMIT` | `200000` | Context window size used for the `ctx` % |
| `STATUSLINE_STATE_FILE` | `~/.claude/statusline-usage-state.json` | Where burn-rate samples and notification dedupe state live |
| `STATUSLINE_TEST` | unset | Set to suppress desktop notifications |

To change labels, colors, or thresholds, edit the `wlabel`/`color` functions
at the top of the jq program in `statusline-usage.sh`.

## Uninstall

Remove the `statusLine` key from `~/.claude/settings.json` and delete
`~/.claude/statusline-usage.sh` and `~/.claude/statusline-usage-state.json`.
