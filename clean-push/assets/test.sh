#!/usr/bin/env bash
# Runs scan.py against throwaway files and a throwaway git repo. Ends "failed 0" when everything passes.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
scan="python3 $here/scan.py"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1"; fi; }

T=$(mktemp -d); cd "$T"; git init -q .
git config user.name t; git config user.email t@example.com

printf 'def f(x):\n    """This function computes the sum of x."""\n    return sum(x)\n' > tell_doc.py
printf 'x = 1  # ensure that x is set\n' > tell_inline.py
printf '# empty list: nothing to pair\ndef g(xs):\n    return xs[:1]\n' > clean.py
printf "# Overview\nA comprehensive toolkit.\nEverything here is MIT licensed.\n" > README.md
printf '## \xf0\x9f\x9a\x80 Quick start\n' > EMOJI.md
printf 'key = "%s%s"\n' "sk-" "abcdefghijklmnopqrstuvwxyz0123" > secret.py
printf 'out = "/Users/bob/run/x.csv"\n' > path.py
printf '{"model": "claude", "note": "here we go"}\n' > data.json
printf '{"token": "%s%s"}\n' "ghp_" "abcdefghijklmnopqrstuvwxyz0123456789" > data_secret.json
printf '# Claude Code runs this hook\n' > allowed.sh

$scan clean.py >out 2>&1; check "clean file exits 0" '[ $? = 0 ]'
check "clean file has no hits"           'grep -q "^0 hit" out'
$scan tell_doc.py >out 2>&1;  check "docstring tell exits 1" '[ $? = 1 ]'
check "docstring tell found on line 2"   'grep -q "tell_doc.py:2: tell" out'
$scan tell_inline.py >out 2>&1
check "inline comment tell found"        'grep -q "tell_inline.py:1: tell" out'
$scan README.md >out 2>&1
check "prose tell found"                 'grep -q "README.md:2: tell" out'
check "plain \"here is\" not a tell"     '! grep -q "README.md:3" out'
$scan EMOJI.md >out 2>&1
check "emoji in prose found"             'grep -q "EMOJI.md:1: emoji" out'
$scan secret.py >out 2>&1
check "secret found"                     'grep -q "secret.py:1: secret" out'
$scan path.py >out 2>&1
check "local path found"                 'grep -q "path.py:1: local-path" out'
$scan data.json >out 2>&1
check "data: names and tells ignored"    'grep -q "^0 hit" out'
$scan data_secret.json >out 2>&1
check "data: secret still found"         'grep -q "data_secret.json:1: secret" out'
$scan allowed.sh >out 2>&1
check "assistant name found"             'grep -q "allowed.sh:1: assistant" out'
echo 'Claude Code' > .clean-push-allow
$scan allowed.sh >out 2>&1
check "allow regex skips the line"       'grep -q "^0 hit" out'
printf 'path: README.md\n' > .clean-push-allow
$scan README.md >out 2>&1
check "allow path skips the file"        'grep -q "^0 hit" out'
rm .clean-push-allow

mkdir sub; cp tell_doc.py sub/; $scan sub >out 2>&1
check "folder is walked"                 'grep -q "sub/tell_doc.py:2: tell" out'

git add clean.py tell_inline.py; $scan >out 2>&1
check "staged: hit with its line"        'grep -q "tell_inline.py:1: tell" out'
check "staged: clean file not reported"  '! grep -q "clean.py" out'
git commit -q -m "init"
printf 'a = 2\nb = 3  # Note: b must be odd\n' >> clean.py; git add clean.py; $scan >out 2>&1
check "staged: line number of an added line" 'grep -q "clean.py:5: tell" out'
git commit -q -m "fix: odd b"

git checkout -q -b feature/console-redesign
git commit -q --allow-empty -m "feat: add comprehensive pipeline 🚀" -m "Co-Authored-By: Claude <noreply@anthropic.com>"
$scan --log HEAD~1..HEAD >out 2>&1; check "--log exits 1 on a hit" '[ $? = 1 ]'
check "--log: attribution trailer"       'grep -q "commit .*: attribution" out'
check "--log: tell in subject"           'grep -q "commit .*:1: tell" out'
check "--log: emoji in subject"          'grep -q "commit .*:1: emoji" out'
check "--log: author email warning"      'grep -q "warn: commit .*identity" out'
check "--log: branch name warning"       'grep -q "warn: branch feature/console-redesign" out'
git checkout -q -b alvi/redesign-draft
git config user.email "1+t@users.noreply.github.com"
git commit -q --allow-empty -m "Run the tests in R"
$scan --log HEAD~1..HEAD >out 2>&1; check "--log: clean commit exits 0" '[ $? = 0 ]'
check "--log: no warnings for a clean commit"  'grep -q "0 hit(s), 0 warning" out'

cd /; rm -rf "$T"
echo "passed $pass, failed $fail"
[ "$fail" = 0 ]
