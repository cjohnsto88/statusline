# Claude Code status line

A [status line](https://code.claude.com/docs/en/statusline) for Claude Code that shows the model, context usage, session cost, remaining budget, and a live view of the **prompt cache**: whether it's warm, how well it's being hit, a countdown to when it expires, how big a rebuild would be, and why the last cache miss happened.

```
[Opus] | ctx 71% | $3.50 | $186 left | 🔥 88% 2:59 ↻140k ✗1 (tools +2)
cache misses: tools_changed:1
```

The script is a single Bash file that reads the JSON Claude Code sends to it and makes one `jq` call, so it's cheap enough to refresh every second.

## Install

1. Install the dependencies: `bash`, [`jq`](https://jqlang.org/) and `awk`.
2. Copy the script and make it executable:

   ```bash
   curl -o ~/.claude/statusline.sh https://raw.githubusercontent.com/cjohnsto88/statusline/main/statusline.sh
   chmod +x ~/.claude/statusline.sh
   ```

3. Add this to `~/.claude/settings.json` (also in [`settings.example.json`](settings.example.json)):

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "~/.claude/statusline.sh",
       "refreshInterval": 1
     }
   }
   ```

`refreshInterval: 1` re-runs the script every second so the cache countdown ticks while you're idle. Set it to `5` or so if you only want a rough countdown, or remove it to update only when Claude Code has something new. Claude Code re-runs the script by itself at the moment the cache expires, so the switch to 🧊 is on time either way.

### Version requirements

| Feature | Claude Code version |
|---|---|
| Model, context, cost | any recent version |
| Prompt cache segment, spend limit percentage | v2.1.251+ |
| Last miss cause and miss tally | v2.1.260+ |
| Spend limit in dollars | v2.1.284+ (Claude Code and gateway) |

On older versions the newer elements are simply left out.

## What each element means

### Line 1

```
[Opus] | ctx 71% | $3.50 | $186 left | 🔥 88% 2:59 ↻140k ✗1 (tools +2)
  ①        ②        ③        ④        ⑤   ⑥   ⑦     ⑧     ⑨     ⑩
```

| # | Element | Source field | Meaning |
|---|---|---|---|
| ① | `[Opus]` | `model.display_name` | The model in use. |
| ② | `ctx 71%` | `context_window.used_percentage` | How full the context window is, measured against the auto-compact threshold. Green below 70%, yellow from 70%, red from 90%. |
| ③ | `$3.50` | `cost.total_cost_usd` | Estimated cost of the session so far, at list price (or your organisation's `modelPricing` rates). It resets on `/clear`. |
| ④ | `$186 left` | `rate_limits.*` | Budget remaining. See [Budget](#budget) below. |
| ⑤ | `🔥` / `🧊` | `prompt_cache.warm` | 🔥 means the cached prompt is still within its TTL, so the next request reads it cheaply. 🧊 means it has expired, and the next request will write it to the cache again at the full cache-write price. |
| ⑥ | `88%` | `prompt_cache.hit_ratio` | The share of all input tokens this session that were read from the cache. It's low at the start of a session (the first request writes everything) and climbs as later requests reuse the cache. Because it covers the whole session, a single miss only nudges it down. |
| ⑦ | `2:59` | `prompt_cache.expires_at` | Countdown (minutes:seconds) until the cache goes cold. Shown only while warm. Yellow under 5 minutes, red under 1. The cache lasts 5 minutes or 1 hour (`prompt_cache.ttl`), and each request that uses it resets the clock. |
| ⑧ | `↻140k` | `prompt_cache.recache_tokens_if_cold` | How many tokens the next request will have to re-cache if the cache is cold by then. Shown only when the cache is cold or has less than 5 minutes left, which is when it matters. Hidden right after a compaction until the next request records the new size. |
| ⑨ | `✗1` | `prompt_cache.misses` | Cache misses this session: requests that re-processed a significant amount of content the cache should already have held. Rebuilds that follow a compaction are not counted. |
| ⑩ | `(tools +2)` | `prompt_cache.last_miss_cause` | The likely cause of the most recent miss. Left out when Claude Code couldn't identify one. |

#### Budget

The budget element (④) shows the first of these that's available:

| Shown as | When | Source fields |
|---|---|---|
| `$186 left` | Behind a Claude apps gateway that reports spend in dollars | `rate_limits.spend_limit.limit_usd` − `used_usd` |
| `60% left` | Behind a gateway that only reports the percentage so far | 100 − `rate_limits.spend_limit.used_percentage` |
| `5h 24% 7d 41%` | Claude Pro, Max or Ultra plans | `rate_limits.five_hour.used_percentage`, `rate_limits.seven_day.used_percentage` (percentage used, not remaining) |

If none of these are present, for example when using an API key, the element is left out.

#### Miss causes

| Shown as | Cause | What happened |
|---|---|---|
| `tools +N` / `tools -N` | `tools_changed` | Tools were added or removed, for example by connecting or disconnecting an MCP server. Tool definitions are part of the cached prefix. |
| `sys` | `system_prompt_changed` | The system prompt changed between requests. |
| `ttl5m` | `ttl_expired_5m` | You were idle for longer than the 5-minute TTL. |
| `server` | `likely_server_side` | Nothing changed locally, so the cache was most likely evicted on the server. Nothing to fix. |
| *anything else* | | Any other cause name is shown as-is. |

### Line 2

```
cache misses: tools_changed:2 ttl_expired_5m:1
```

A tally of every diagnosed miss this session by cause (`prompt_cache.miss_causes`). It only appears after the first diagnosed miss. Line 1 shows only the most recent cause, so this line tells you whether something keeps breaking the cache.

## Reading it in practice

| Status line | What it tells you |
|---|---|
| `🔥 94% 52:00` | All good: warm cache on the 1-hour TTL, high hit ratio, no misses. |
| `🔥 88% 2:59 ↻140k` | The cache expires in 3 minutes. Reply before then to avoid re-caching 140k tokens. |
| `🧊 85% ↻1.2M ✗3 (ttl5m)` | The cache has gone cold and the next message will re-cache 1.2M tokens. This is a good moment to `/compact` or `/clear`: the cache is already lost, so compacting doesn't throw anything away, and the rebuild becomes summary-sized. |
| `🔥 80% 0:45 ✗1` | A miss with no identified cause, and the cache is about to expire. |
| repeated `ttl5m` in the tally | You regularly pause for longer than 5 minutes. The 1-hour cache TTL would suit you better. |
| repeated `tools_changed` | Connecting or disconnecting MCP servers mid-session keeps invalidating the cache. Set them up before you start. |

## Testing

The [`examples/`](examples) folder holds sample JSON payloads. `STATUSLINE_NOW` fixes the clock so the countdown is predictable:

```bash
for f in examples/*.json; do
  STATUSLINE_NOW=1765700000 ./statusline.sh < "$f"
done
```

| File | Output |
|---|---|
| `warm.json` | `[Opus] \| ctx 42% \| $1.23 \| 5h 24% 7d 41% \| 🔥 94% 52:00` |
| `expiring.json` | `[Opus] \| ctx 71% \| $3.50 \| $186 left \| 🔥 88% 2:59 ↻140k ✗1 (tools +2)` |
| `unknown-cause.json` | `[Opus] \| ctx 30% \| $0.50 \| 🔥 80% 0:45 ✗1` |
| `cold.json` | `[Sonnet] \| ctx 93% \| $0.87 \| 60% left \| 🧊 85% ↻1.2M ✗3 (ttl5m)` |
| `session-start.json` | `[Opus] \| ctx 0% \| $0.00` (no cache data before the first response) |

## Notes

- The prompt cache statistics cover the main conversation only. Subagent requests aren't counted.
- The same cache statistics appear on the `Prompt cache (main)` line of `/usage`.
- The status line hides while menus and permission prompts are open.
- Field reference: [Claude Code status line docs](https://code.claude.com/docs/en/statusline#available-data).
