#!/usr/bin/env bash
# Caches the plan's 5-hour and weekly usage for statusline.sh.
#
# Claude Code only puts rate_limits in the status line payload when it talks to
# Anthropic itself. With ANTHROPIC_BASE_URL pointed at a gateway the payload has
# none, even though the claude.ai login behind the gateway still has both
# windows. statusline.sh runs this in the background, at most once every 5
# minutes, only when the payload is missing them. The endpoint rate-limits: a
# 429 pauses fetching for 15 minutes ($CACHE.backoff).
#
# Reads the OAuth token Claude Code keeps (macOS Keychain item
# "Claude Code-credentials", else ~/.claude/.credentials.json). Never refreshes
# it. Writes ~/.claude/plan-usage (mode 600), shaped like rate_limits:
#   {"five_hour":{"used_percentage":69,"resets_at":1795974600},"seven_day":{...},"fetched_at":...}
# No token, an error, or no plan windows in the answer: the cache is left alone.

CACHE="$HOME/.claude/plan-usage"
# Fixed on purpose: no override, so nothing can send the token elsewhere.
URL="https://api.anthropic.com/api/oauth/usage"
BACKOFF="$CACHE.backoff"

command -v jq >/dev/null 2>&1 || exit 0
command -v curl >/dev/null 2>&1 || exit 0
now=$(date +%s)
until=$(cat "$BACKOFF" 2>/dev/null)
case "$until" in ''|*[!0-9]*) until=0 ;; esac
[ "$now" -lt "$until" ] && exit 0

creds=""
if command -v security >/dev/null 2>&1; then
    # Two items share this service name; the one under the OS user holds the token.
    creds=$(security find-generic-password -s "Claude Code-credentials" -a "$USER" -w 2>/dev/null) ||
        creds=$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null)
fi
[ -z "$creds" ] && [ -f "$HOME/.claude/.credentials.json" ] && creds=$(cat "$HOME/.claude/.credentials.json")
tok=$(printf '%s' "$creds" | jq -r '.claudeAiOauth.accessToken // empty' 2>/dev/null)
[ -z "$tok" ] && exit 0

# Header on stdin, not argv, so the token never shows in ps (curl 7.55+).
body=$(printf 'Authorization: Bearer %s\n' "$tok" |
    curl -s -m 10 --proto =https "$URL" -H @- -H "anthropic-beta: oauth-2025-04-20" \
        -w '\n%{http_code}' 2>/dev/null)
unset tok creds
code=${body##*$'\n'}; body=${body%$'\n'*}
if [ "$code" = 429 ]; then echo $(( now + 900 )) > "$BACKOFF"; exit 0; fi
rm -f "$BACKOFF"

# resets_at comes as ISO 8601 with fractional seconds and +00:00.
out=$(printf '%s' "$body" | jq -c --argjson now "$now" '
  def epoch: if type == "string"
             then (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null)
             else null end;
  def win: if (.utilization | type) == "number"
           then {used_percentage: .utilization, resets_at: (.resets_at | epoch)}
           else null end;
  select(type == "object") |
  {five_hour: (.five_hour | if . then win else null end),
   seven_day: (.seven_day | if . then win else null end),
   fetched_at: $now} |
  select(.five_hour != null or .seven_day != null)' 2>/dev/null)
[ -z "$out" ] && exit 0

tmp="$CACHE.$$"
( umask 077; printf '%s\n' "$out" > "$tmp" ) && mv -f "$tmp" "$CACHE"
