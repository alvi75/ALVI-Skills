#!/usr/bin/env bash
# Tests for the gateway fallback: plan-usage.sh and the part of statusline.sh
# that reads its cache. Offline: security and curl are replaced by shims.
#   bash test-plan-usage.sh
HERE="$(cd "$(dirname "$0")" && pwd)"
pass=0; fail=0
ok()   { pass=$((pass+1)); }
bad()  { fail=$((fail+1)); printf 'FAIL: %s\n' "$1"; }
check() { if eval "$2"; then ok; else bad "$1"; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T/home" TMPDIR="$T/tmp" COLUMNS=200 ANTHROPIC_BASE_URL=http://localhost:4000
mkdir -p "$HOME/.claude" "$TMPDIR" "$T/bin" "$T/sl"
cp "$HERE/statusline.sh" "$T/sl/statusline.sh"

NOW=$(date +%s)
NOPLAN='{"model":{"display_name":"Opus 5"},"workspace":{"current_dir":"/nowhere"},"context_window":{"used_percentage":10,"total_input_tokens":100000,"context_window_size":1000000},"session_id":"t1"}'
WITHPLAN='{"model":{"display_name":"Opus 5"},"workspace":{"current_dir":"/nowhere"},"context_window":{"used_percentage":10},"session_id":"t2","rate_limits":{"five_hour":{"used_percentage":12,"resets_at":'$((NOW+3600))'},"seven_day":{"used_percentage":3,"resets_at":'$((NOW+86400))'}}}'
strip() { sed $'s/\033\\[[0-9;]*m//g'; }
render() { printf '%s' "$1" | "$T/sl/statusline.sh" --layout meters | strip; }
cache() { printf '{"five_hour":{"used_percentage":69,"resets_at":%s},"seven_day":{"used_percentage":37,"resets_at":%s},"fetched_at":%s}\n' \
    $((NOW+7200)) $((NOW+200000)) "$1" > "$HOME/.claude/plan-usage"; }

# A fetcher that only records that it ran.
cat > "$T/sl/plan-usage.sh" <<EOF
#!/usr/bin/env bash
touch "$T/fetched"
EOF
chmod +x "$T/sl/plan-usage.sh"

# ---- statusline.sh reads the cache ----
cache "$NOW"
out=$(render "$NOPLAN")
check "fresh cache fills the session meter" '[[ "$out" == *"Session: 69%"* ]]'
check "fresh cache fills the weekly meter" '[[ "$out" == *"Weekly: 37%"* ]]'
check "fresh cache shows the 5h countdown" '[[ "$out" == *"resets in 2h"* || "$out" == *"resets in 1h 59m"* ]]'

out=$(render "$WITHPLAN")
check "payload rate_limits win over the cache" '[[ "$out" == *"Session: 12%"* && "$out" != *"69%"* ]]'

cache $((NOW - 1801))
out=$(render "$NOPLAN")
check "cache older than 30 min is ignored" '[[ "$out" != *"Session"* && "$out" == *"Context: 10%"* ]]'

cache $((NOW - 1799))
out=$(render "$NOPLAN")
check "cache just under 30 min is used" '[[ "$out" == *"Session: 69%"* ]]'

rm -f "$HOME/.claude/plan-usage"
out=$(render "$NOPLAN")
check "no cache falls back to the context meter" '[[ "$out" == *"Context: 10%"* ]]'

printf 'not json' > "$HOME/.claude/plan-usage"
out=$(render "$NOPLAN")
check "garbage cache falls back to the context meter" '[[ "$out" == *"Context: 10%"* ]]'

out=$(printf '%s' "$NOPLAN" | "$T/sl/statusline.sh" --layout context | strip)
cache "$NOW"
out=$(printf '%s' "$NOPLAN" | "$T/sl/statusline.sh" --layout context | strip)
check "context layout shows the cached 5h figure" '[[ "$out" == *"5h 69%"* ]]'

out=$(ANTHROPIC_BASE_URL= render "$NOPLAN")
check "without a gateway the cache is not used" '[[ "$out" != *"Session"* ]]'

printf '{"five_hour":{"used_percentage":40,"resets_at":null},"fetched_at":%s}\n' "$NOW" > "$HOME/.claude/plan-usage"
out=$(render "$NOPLAN")
check "unknown reset time shows no countdown" '[[ "$out" == *"Session: 40%"* && "$out" != *"resetting"* ]]'
cache "$NOW"

# ---- background fetch throttle ----
rm -f "$T/fetched" "$TMPDIR/cc-plan-usage.last"
render "$NOPLAN" >/dev/null; sleep 1
check "missing rate_limits starts the fetcher" '[ -f "$T/fetched" ]'
rm -f "$T/fetched"
render "$NOPLAN" >/dev/null; sleep 1
check "a second render within 5 minutes does not fetch again" '[ ! -f "$T/fetched" ]'
touch -t "$(date -r $((NOW - 120)) +%Y%m%d%H%M.%S 2>/dev/null || date -d @$((NOW - 120)) +%Y%m%d%H%M.%S)" "$TMPDIR/cc-plan-usage.last"
render "$NOPLAN" >/dev/null; sleep 1
check "two minutes later it still waits" '[ ! -f "$T/fetched" ]'
touch -t "$(date -r $((NOW - 400)) +%Y%m%d%H%M.%S 2>/dev/null || date -d @$((NOW - 400)) +%Y%m%d%H%M.%S)" "$TMPDIR/cc-plan-usage.last"
render "$NOPLAN" >/dev/null; sleep 1
check "after 5 minutes it fetches again" '[ -f "$T/fetched" ]'
rm -f "$T/fetched" "$TMPDIR/cc-plan-usage.last"
render "$WITHPLAN" >/dev/null; sleep 1
check "payload with rate_limits never fetches" '[ ! -f "$T/fetched" ]'
ANTHROPIC_BASE_URL= render "$NOPLAN" >/dev/null; sleep 1
check "no gateway, no fetch" '[ ! -f "$T/fetched" ]'

start=$(date +%s)
cat > "$T/sl/plan-usage.sh" <<'EOF'
#!/usr/bin/env bash
sleep 5
EOF
rm -f "$TMPDIR/cc-plan-usage.last"
render "$NOPLAN" >/dev/null
check "a slow fetcher does not hold up the bar" '[ $(( $(date +%s) - start )) -lt 3 ]'

# ---- plan-usage.sh ----
FETCH="$HERE/plan-usage.sh"
cat > "$T/bin/security" <<'EOF'
#!/usr/bin/env bash
[ -n "$NO_TOKEN" ] && exit 44
printf '%s' '{"claudeAiOauth":{"accessToken":"fake-access-token-for-tests","refreshToken":"r","expiresAt":1}}'
EOF
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf 'ARGV %s\n' "$*" >> "$CURL_LOG"
case " $* " in *" @- "*) printf 'STDIN %s\n' "$(cat)" >> "$CURL_LOG" ;; esac
cat "$CURL_BODY"
case " $* " in *" -w "*) printf '\n%s' "${CURL_CODE:-200}" ;; esac
EOF
chmod +x "$T/bin/security" "$T/bin/curl"
export PATH="$T/bin:$PATH" CURL_LOG="$T/curl.log" CURL_BODY="$T/body.json"

printf '%s' '{"five_hour":{"utilization":69.0,"resets_at":"2026-11-29T16:49:59.891105+00:00"},"seven_day":{"utilization":37.0,"resets_at":"2026-12-01T12:59:59.891127+00:00"},"extra_usage":{}}' > "$CURL_BODY"
rm -f "$HOME/.claude/plan-usage"
"$FETCH"
c="$HOME/.claude/plan-usage"
check "fetcher writes the cache" '[ -f "$c" ]'
check "five_hour percentage" '[ "$(jq -r ".five_hour.used_percentage == 69" "$c")" = true ]'
check "five_hour reset as epoch seconds" '[ "$(jq -r .five_hour.resets_at "$c")" = 1795970999 ]'
check "seven_day reset as epoch seconds" '[ "$(jq -r .seven_day.resets_at "$c")" = 1796129999 ]'
check "fetched_at is now" '[ $(( $(jq -r .fetched_at "$c") - NOW )) -lt 30 ]'
check "token never lands in the cache" '! grep -q fake-access-token "$c"'
check "cache is private (600)" '[ "$(stat -f %Lp "$c" 2>/dev/null || stat -c %a "$c")" = 600 ]'
check "token sent as a bearer header on stdin" 'grep -q "^STDIN Authorization: Bearer fake-access-token-for-tests" "$CURL_LOG"'
check "calls only https://api.anthropic.com, https enforced" 'grep "^ARGV" "$CURL_LOG" | head -1 | grep -q -- "--proto =https https://api.anthropic.com/api/oauth/usage"'
PLAN_USAGE_URL=http://evil.example "$FETCH"
check "an env override cannot change the address" '! grep -q evil.example "$CURL_LOG"'
check "token never in curl argv (ps)" '! grep "^ARGV" "$CURL_LOG" | grep -q fake-access-token'

cp "$c" "$T/good"
printf '%s' '{"type":"error","error":{"type":"authentication_error"}}' > "$CURL_BODY"
"$FETCH"
check "an error answer leaves the cache alone" 'cmp -s "$c" "$T/good"'
printf '%s' '<html>bad gateway</html>' > "$CURL_BODY"
"$FETCH"
check "a non-JSON answer leaves the cache alone" 'cmp -s "$c" "$T/good"'

printf '%s' '{"seven_day":{"utilization":5,"resets_at":"2026-12-01T12:59:59Z"}}' > "$CURL_BODY"
"$FETCH"
check "one window present is enough" '[ "$(jq -r .seven_day.used_percentage "$c")" = 5 ] && [ "$(jq -r .five_hour "$c")" = null ]'

: > "$CURL_LOG"; cp "$T/good" "$c"
NO_TOKEN=1 "$FETCH"
check "no token, no network call" '[ ! -s "$CURL_LOG" ]'
check "no token leaves the cache alone" 'cmp -s "$c" "$T/good"'

cp "$T/good" "$c"; : > "$CURL_LOG"
printf '%s' '{"error":{"type":"rate_limit_error"}}' > "$CURL_BODY"
CURL_CODE=429 "$FETCH"
check "a 429 leaves the cache alone" 'cmp -s "$c" "$T/good"'
check "a 429 pauses fetching for about 15 minutes" '[ $(( $(cat "$c.backoff") - NOW )) -ge 890 ]'
: > "$CURL_LOG"
"$FETCH"
check "no call while paused" '[ ! -s "$CURL_LOG" ]'
echo $((NOW - 1)) > "$c.backoff"
printf '%s' '{"five_hour":{"utilization":11,"resets_at":"2026-11-29T16:49:59Z"}}' > "$CURL_BODY"
"$FETCH"
check "fetches again once the pause is over" '[ "$(jq -r ".five_hour.used_percentage == 11" "$c")" = true ]'
check "a good answer clears the pause" '[ ! -f "$c.backoff" ]'

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
