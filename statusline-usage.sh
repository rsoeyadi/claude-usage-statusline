#!/bin/bash
# Claude Code status line: usage % for each rate-limit window (same values
# as the claude.ai usage dashboard), plus context-window fill, session cost,
# cwd/git branch, burn-rate projection for the session window, and one-time
# macOS notifications at 80% / 95% usage.
#
# Data source: the JSON Claude Code pipes to statusline commands on stdin.
# rate_limits is only present for Pro/Max subscribers after the first API
# response of the session.
#
# Env overrides:
#   STATUSLINE_STATE_FILE  state file for burn-rate samples + notification dedupe
#   CLAUDE_CTX_LIMIT       context window size used for ctx % (default 200000)
#   STATUSLINE_TEST        if set, suppress osascript notifications

input=$(cat)

if ! command -v jq >/dev/null 2>&1; then
  echo "statusline: jq not installed (brew install jq)"
  exit 0
fi

STATE_FILE="${STATUSLINE_STATE_FILE:-$HOME/.claude/statusline-usage-state.json}"
CTX_LIMIT="${CLAUDE_CTX_LIMIT:-200000}"

state=$(cat "$STATE_FILE" 2>/dev/null)
printf '%s' "$state" | jq -e . >/dev/null 2>&1 || state='{}'

# Transcript path + working dir (needed before the main pass).
meta=$(printf '%s' "$input" | jq -r '[(.transcript_path // ""), (.workspace.current_dir // .cwd // "")] | @tsv' 2>/dev/null)
tp=${meta%%$'\t'*}
wd=${meta#*$'\t'}

branch=""
if [ -n "$wd" ] && [ -d "$wd" ]; then
  branch=$(git -C "$wd" rev-parse --abbrev-ref HEAD 2>/dev/null) || branch=""
  [ "$branch" = "HEAD" ] && branch=""
fi

# Context fill: tokens of the last main-chain assistant message in the transcript.
ctx=0
if [ -n "$tp" ] && [ -f "$tp" ]; then
  ctx=$(tail -n 120 "$tp" 2>/dev/null | jq -rs '
    [.[] | select(type == "object" and .isSidechain != true)
         | .message?.usage? | select(. != null) | select(.input_tokens != null)]
    | if length == 0 then 0
      else (last | .input_tokens + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0))
      end' 2>/dev/null) || ctx=0
fi
case "$ctx" in ''|*[!0-9]*) ctx=0 ;; esac

out=$(printf '%s' "$input" | jq -r \
  --argjson state "$state" \
  --argjson ctx "$ctx" \
  --argjson ctxlimit "$CTX_LIMIT" \
  --arg branch "$branch" '
  def dim: "[2m";
  def rst: "[0m";
  def color(p): if p >= 95 then "[1;31m" elif p >= 80 then "[31m"
                elif p >= 50 then "[33m" else "[32m" end;
  def rep(s; n): if n <= 0 then "" else s * n end;
  def bar(p): (((p / 20) + 0.5) | floor) as $f | rep("█"; $f) + rep("░"; 5 - $f);
  def clockfmt(e): (e | localtime | strftime("%I%p")) | sub("^0"; "") | ascii_downcase;
  def resetfmt(e; nw): (e - nw) as $d
    | if $d <= 60 then "soon"
      elif $d < 5400 then "in \((($d / 60) | ceil)) min"
      elif $d < 86400 then clockfmt(e)
      else ((e | localtime | strftime("%a")) + " " + clockfmt(e))
      end;
  def wlabel(k):
    if k == "five_hour" then "session (all models)"
    elif k == "seven_day" then "week (all models)"
    elif k == "seven_day_opus" then "week (Fable only)"
    elif (k | startswith("seven_day_")) then "week (" + (k | .[10:]) + " only)"
    else k end;
  def money(v): ((v * 100) | round) as $c
    | "$" + (($c / 100) | floor | tostring) + "." + (((($c % 100) + 100) | tostring) | .[1:]);
  def pctseg(k; p; extra): ((p + 0.5) | floor) as $pi
    | color($pi) + (if $pi >= 80 then "⚠ " else "" end)
      + wlabel(k) + " " + bar($pi) + " \($pi)%" + rst + extra;

  now as $now
  | (.rate_limits // {}) as $rl
  | ($rl.five_hour // null) as $fh

  # --- burn-rate samples (session window only) ---
  | ([($state.samples // [])[]
      | select($fh != null and .r == $fh.resets_at and .t > ($now - 18000))]) as $olds
  | (if $fh == null then ($state.samples // [])
     elif ($olds | length) == 0 or ($olds[-1].t < $now - 60)
     then ($olds + [{t: $now, p: $fh.used_percentage, r: $fh.resets_at}]) | .[-120:]
     else $olds end) as $samples
  | (if $fh != null and ($olds | length) >= 1 and ($now - $olds[0].t) >= 300
     then (($fh.used_percentage - $olds[0].p) / (($now - $olds[0].t) / 3600))
     else null end) as $rate
  | (if $rate != null and $rate > 0.1 and $fh != null
     then ((([$fh.used_percentage + $rate * (($fh.resets_at - $now) / 3600), 100] | min) + 0.5) | floor)
     else null end) as $proj
  | (if $proj == null or $fh == null then ""
     elif $proj >= 100
     then " [31m⚠ ~\((((100 - $fh.used_percentage) / $rate * 60) | ceil))m to 100%[0m"
     elif $proj > ((($fh.used_percentage + 0.5) | floor) + 1)
     then " " + dim + "→ ~\($proj)% by reset" + rst
     else "" end) as $projtxt

  # --- usage segments ---
  | ([$rl | to_entries[] | select(.value.used_percentage != null)
      | (.value.resets_at // 0) as $ra
      | pctseg(.key; .value.used_percentage;
          (if $ra > 0 then " " + dim + "↻ " + resetfmt($ra; $now) + rst else "" end)
          + (if .key == "five_hour" then $projtxt else "" end))
     ]) as $usage

  # --- notification thresholds (80 / 95, once per window per reset cycle) ---
  | ([$rl | to_entries[] | select(.value.used_percentage != null)
      | .key as $k
      | ((.value.used_percentage + 0.5) | floor) as $p
      | (.value.resets_at // 0) as $ra
      | ((($state.notified // {})[$k] // {})) as $n
      | (if $n.r == $ra then ($n.lvl // 0) else 0 end) as $old
      | (if $p >= 95 then 95 elif $p >= 80 then 80 else 0 end) as $new
      | {k: $k, r: $ra, lvl: ([$old, $new] | max),
         msg: (if $new > $old then "\(wlabel($k)) at \($p)% used" else null end)}
     ]) as $nstates

  # --- other segments ---
  | (.model.display_name // "") as $model
  | ((.workspace.current_dir // .cwd // "") | split("/") | last // "") as $dir
  | (if $dir != "" then dim + $dir + (if $branch != "" then " ⎇ " + $branch else "" end) + rst
     elif $branch != "" then dim + "⎇ " + $branch + rst
     else "" end) as $dirseg
  | (if $ctx > 0 then
       (((($ctx / $ctxlimit * 100) + 0.5) | floor) as $cp
        | (if .exceeds_200k_tokens == true and $cp < 100 then 100 else $cp end) as $cp2
        | color($cp2) + "ctx " + bar($cp2) + " \($cp2)%" + rst)
     else "" end) as $ctxseg
  | ((.cost.total_cost_usd // 0) as $c
     | if $c >= 0.01 then dim + money($c) + rst else "" end) as $costseg
  | (if $model != "" then dim + "model: " + $model + rst else "" end) as $modelseg
  | (if ($usage | length) == 0
     then [dim + "usage: — (waiting for first response)" + rst]
     else $usage end) as $usage2
  | ([$modelseg, $dirseg, $ctxseg] + $usage2 + [$costseg]
     | map(select(. != "")) | join(dim + " │ " + rst)) as $line

  # --- output: 3 lines (status line / new state / notification text) ---
  | $line,
    ({samples: $samples,
      notified: (($state.notified // {})
                 + ($nstates | map({key: .k, value: {r: .r, lvl: .lvl}}) | from_entries))}
     | tojson),
    ([$nstates[].msg | select(. != null)] | join(" · "))
' 2>/dev/null)

if [ -z "$out" ]; then
  echo "usage: —"
  exit 0
fi

{
  IFS= read -r line
  IFS= read -r newstate
  IFS= read -r notify
} <<< "$out"

[ -n "$newstate" ] && printf '%s' "$newstate" > "$STATE_FILE" 2>/dev/null

if [ -n "$notify" ] && [ -z "${STATUSLINE_TEST:-}" ] && command -v osascript >/dev/null 2>&1; then
  osascript -e "display notification \"${notify//\"/}\" with title \"Claude usage\"" >/dev/null 2>&1 &
fi

printf '%s\n' "$line"
