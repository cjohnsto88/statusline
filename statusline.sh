#!/usr/bin/env bash
#
# Claude Code status line
#
# Shows the model, context usage, session cost, remaining budget and a live
# view of the prompt cache: warm/cold, hit ratio, a countdown to expiry, the
# tokens a rebuild would re-cache, and cache misses with their likely cause.
#
# Claude Code pipes session JSON to this script on stdin and displays whatever
# it prints. See README.md for setup and an explanation of every element.
#
# Requires: bash, jq, awk

input=$(cat)

# Current time. STATUSLINE_NOW lets you test the countdown with a fixed clock.
NOW=${STATUSLINE_NOW:-$(date +%s)}

# ---------------------------------------------------------------------------
# Read every field in a single jq call (the script may run every second).
# Fields are separated by the ASCII unit separator so empty values survive.
# ---------------------------------------------------------------------------
US=$'\x1f'
IFS=$US read -r MODEL CTX COST SL_USED SL_LIMIT SL_PCT FIVE_H SEVEN_D \
  PC WARM HIT EXP RECACHE MISSES LAST TALLY < <(
  printf '%s' "$input" | jq -r --arg us "$US" '
    # Short names for miss causes; unknown causes pass through unchanged
    def short: {
      tools_changed: "tools",
      system_prompt_changed: "sys",
      ttl_expired_5m: "ttl5m",
      likely_server_side: "server"
    }[.] // .;

    .prompt_cache as $pc
    | [
        (.model.display_name // "?"),
        (.context_window.used_percentage // 0 | floor),
        (.cost.total_cost_usd // 0),
        (.rate_limits.spend_limit.used_usd // ""),
        (.rate_limits.spend_limit.limit_usd // ""),
        (.rate_limits.spend_limit.used_percentage // ""),
        (.rate_limits.five_hour.used_percentage // ""),
        (.rate_limits.seven_day.used_percentage // ""),
        (if $pc then "1" else "" end),
        ($pc.warm // false),
        ($pc.hit_ratio // "" | if . == "" then . else . * 100 | round end),
        ($pc.expires_at // ""),
        ($pc.recache_tokens_if_cold // ""),
        ($pc.misses // 0),
        ($pc.last_miss_cause
          | if . == null then ""
            else ([.causes[]? | short] | join(","))
              + (if (.tools_added // 0) > 0 then " +\(.tools_added)" else "" end)
              + (if (.tools_removed // 0) > 0 then " -\(.tools_removed)" else "" end)
            end),
        ($pc.miss_causes // {} | to_entries | map("\(.key):\(.value)") | join(" "))
      ]
    | map(tostring) | join($us)'
)

# Colours
DIM=$'\033[2m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RED=$'\033[31m'
CYAN=$'\033[36m'; RESET=$'\033[0m'

parts=()

# --- Model ------------------------------------------------------------------
parts+=("${CYAN}[${MODEL}]${RESET}")

# --- Context usage ----------------------------------------------------------
if   [ "$CTX" -ge 90 ]; then C=$RED
elif [ "$CTX" -ge 70 ]; then C=$YELLOW
else C=$GREEN; fi
parts+=("ctx ${C}${CTX}%${RESET}")

# --- Session cost -----------------------------------------------------------
parts+=("$(printf '$%.2f' "$COST")")

# --- Budget remaining -------------------------------------------------------
# Gateway spend limit in dollars, else as a percentage, else plan rate limits.
BUDGET=""
if [ -n "$SL_USED" ] && [ -n "$SL_LIMIT" ]; then
  BUDGET=$(awk -v u="$SL_USED" -v l="$SL_LIMIT" 'BEGIN{printf "$%.0f left", l-u}')
elif [ -n "$SL_PCT" ]; then
  BUDGET=$(awk -v p="$SL_PCT" 'BEGIN{printf "%.0f%% left", 100-p}')
else
  [ -n "$FIVE_H" ]  && BUDGET="5h $(printf '%.0f' "$FIVE_H")%"
  [ -n "$SEVEN_D" ] && BUDGET="${BUDGET:+$BUDGET }7d $(printf '%.0f' "$SEVEN_D")%"
fi
[ -n "$BUDGET" ] && parts+=("$BUDGET")

# --- Prompt cache -----------------------------------------------------------
CACHE=""
if [ -n "$PC" ]; then
  # Warm or cold
  [ "$WARM" = "true" ] && CACHE="🔥" || CACHE="🧊"

  # Session hit ratio
  [ -n "$HIT" ] && CACHE="$CACHE ${HIT}%"

  # Countdown to expiry (m:ss) while warm
  SECS_LEFT=""
  if [ "$WARM" = "true" ] && [ -n "$EXP" ]; then
    SECS_LEFT=$(( EXP - NOW ))
    [ "$SECS_LEFT" -lt 0 ] && SECS_LEFT=0
    if [ "$SECS_LEFT" -lt 60 ]; then T=$RED
    elif [ "$SECS_LEFT" -lt 300 ]; then T=$YELLOW
    else T=""; fi
    CACHE="$CACHE ${T}$(printf '%d:%02d' $((SECS_LEFT / 60)) $((SECS_LEFT % 60)))${T:+$RESET}"
  fi

  # Tokens a rebuild would re-cache: only when cold or under 5 minutes left
  if [ -n "$RECACHE" ] && { [ "$WARM" != "true" ] || [ "${SECS_LEFT:-0}" -lt 300 ]; }; then
    if   [ "$RECACHE" -ge 1000000 ]; then R=$(awk -v t="$RECACHE" 'BEGIN{printf "%.1fM", t/1000000}')
    elif [ "$RECACHE" -ge 1000 ];    then R="$((RECACHE / 1000))k"
    else R="$RECACHE"; fi
    CACHE="$CACHE ↻$R"
  fi

  # Misses and the likely cause of the last one
  if [ "$MISSES" -gt 0 ]; then
    CACHE="$CACHE ${RED}✗${MISSES}${RESET}${LAST:+ ($LAST)}"
  fi

  parts+=("$CACHE")
fi

# --- Output -----------------------------------------------------------------
SEP=" ${DIM}|${RESET} "
line=""
for p in "${parts[@]}"; do line="${line:+$line$SEP}$p"; done
printf '%s\n' "$line"

# Second line: tally of miss causes this session (only after a miss)
[ -n "$TALLY" ] && printf '%s\n' "${DIM}cache misses: ${TALLY}${RESET}"

exit 0
