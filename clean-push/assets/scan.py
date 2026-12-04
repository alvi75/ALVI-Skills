#!/usr/bin/env python3
"""Look for traces an assistant leaves in code, docs and commits before they go out.

    scan.py                      staged changes (added lines only)
    scan.py PATH...              files and folders
    scan.py --log REV_RANGE      commit messages, authors and the current branch

Prints file:line: rule: text and exits 1 if any rule fails. Warnings do not change the exit code.
.clean-push-allow at the repository root: one regex per line skips matching lines; a line "path: GLOB"
skips whole files (e.g. "path: docs/vendor/*").
"""
import fnmatch
import os
import re
import subprocess
import sys

CODE_COMMENT = {
    "#": {".py", ".r", ".sh", ".bash", ".zsh", ".rb", ".pl", ".yml", ".yaml", ".toml", ".cfg", ".ini", ".ps1",
          ".dockerfile", ".mk", ".cmake"},
    "//": {".js", ".jsx", ".ts", ".tsx", ".java", ".c", ".h", ".cc", ".cpp", ".hpp", ".cs", ".go", ".swift", ".kt",
           ".rs", ".scala", ".dart", ".php", ".m"},
    "%": {".tex", ".sty", ".cls", ".bib"},
    "--": {".sql", ".lua", ".hs"},
}
PROSE = {".md", ".rst", ".txt", ".adoc"}
DATA = {".json", ".jsonl", ".csv", ".tsv", ".log", ".xml", ".svg", ".ipynb"}
SKIP_DIRS = {".git", "node_modules", "__pycache__", ".venv", "venv", ".mypy_cache", ".pytest_cache"}
MAX_BYTES = 2_000_000

EMOJI = re.compile("[\U0001F300-\U0001FAFF\U00002600-\U000027BF\U0001F000-\U0001F2FF]")
RULES = {
    # everywhere
    "attribution": re.compile(r"co-authored-by:.*(claude|anthropic|gpt|openai|copilot|cursor|codex|gemini)"
                              r"|generated (with|by) (claude|chatgpt|copilot|cursor|an ai\b|ai\b)|noreply@anthropic\.com"
                              r"|\U0001F916", re.I),
    "secret": re.compile(r"\bsk-(proj-)?[A-Za-z0-9_-]{20,}|\bghp_[A-Za-z0-9]{30,}|\bgithub_pat_[A-Za-z0-9_]{20,}"
                         r"|\bAKIA[0-9A-Z]{16}\b|-----BEGIN [A-Z ]*PRIVATE KEY-----|\bhf_[A-Za-z0-9]{30,}"
                         r"|\bxox[abpr]-[A-Za-z0-9-]{10,}"),
    "local-path": re.compile(r"/Users/[A-Za-z0-9._-]+/|/home/[A-Za-z0-9._-]+/|~/\.claude\b|/private/tmp/|scratchpad"),
    # code, docs and commit messages
    "assistant": re.compile(r"\b(claude|anthropic|chatgpt|copilot|ai[- ]generated|llm[- ]generated|as an ai)\b", re.I),
    # comments, prose and commit messages
    "tell": re.compile(r"\b(this|the following) (function|method|class|script|module|code|file) (is|will|does|"
                       r"takes|returns|computes|handles|ensures|provides)\b|\bnote:|(?:^|[.!?]\s+)[\s#/*%-]*here('s| is| we)\b|\blet's\b"
                       r"|\bstep \d+:|\b(comprehensive|robust|seamless(ly)?|leverag\w*|utiliz\w*|delve\w*|crucial)\b"
                       r"|\bensure that\b|\bin order to\b|\bit is (important|worth) (to note|noting)\b", re.I),
    "emoji": EMOJI,
}
BRANCH_TELL = re.compile(r"^(feature|feat|fix|bugfix|hotfix|chore|refactor)/|claude|copilot|\bai\b", re.I)


def allow_list(root):
    path = os.path.join(root, ".clean-push-allow")
    lines, paths = [], []
    if os.path.exists(path):
        for line in map(str.strip, open(path)):
            if not line or line.startswith("#"):
                continue
            if line.startswith("path:"):
                paths.append(line[5:].strip())
            else:
                lines.append(re.compile(line))
    return lines, paths


def skipped(path, globs, root):
    rel = os.path.relpath(os.path.abspath(path), root)
    return any(fnmatch.fnmatch(rel, g) for g in globs)


def kind(path):
    ext = os.path.splitext(path)[1].lower() or os.path.basename(path).lower()
    if ext in DATA:
        return "data", None
    if ext in PROSE:
        return "prose", None
    for mark, exts in CODE_COMMENT.items():
        if ext in exts:
            return "code", mark
    return "other", None


def comment_part(line, mark, in_doc):
    """Text of the comment on this line, if any, and whether a Python docstring is still open after it."""
    s = line.strip()
    if mark == "#" and in_doc is not None:
        quotes = s.count('"""') + s.count("'''")
        if in_doc:
            return s, quotes % 2 == 0
        if quotes:
            return s, quotes % 2 == 1
    if mark == "//" and (s.startswith("/*") or s.startswith("*")):
        return s, in_doc
    if mark and mark in line:
        return line[line.index(mark):], in_doc
    return None, in_doc


def check(where, text, part, allow, out):
    """part: 'data' (secrets, paths, attribution), 'code' (adds assistant names), 'comment' or 'prose' (all)."""
    if any(a.search(text) for a in allow):
        return
    names = ["attribution", "secret", "local-path"]
    if part in ("code", "comment", "prose", "commit"):
        names.append("assistant")
    if part in ("comment", "prose", "commit"):
        names += ["tell", "emoji"]
    for name in names:
        if RULES[name].search(text):
            out.append(f"{where}: {name}: {text.strip()[:140]}")


def scan_lines(path, lines, allow, out, numbers=None):
    k, mark = kind(path)
    in_doc = False if path.endswith(".py") else None
    for i, line in enumerate(lines):
        n = numbers[i] if numbers else i + 1
        where = f"{path}:{n}"
        if k == "data" or k == "other":
            check(where, line, "data", allow, out)
            continue
        if k == "prose":
            check(where, line, "prose", allow, out)
            continue
        comment, in_doc = comment_part(line, mark, in_doc)
        check(where, line, "code", allow, out)
        if comment:
            for name in ("tell", "emoji"):
                if RULES[name].search(comment) and not any(a.search(line) for a in allow):
                    out.append(f"{where}: {name}: {comment.strip()[:140]}")


def files_under(paths):
    for p in paths:
        if os.path.isdir(p):
            for root, dirs, names in os.walk(p):
                dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
                for name in names:
                    yield os.path.join(root, name)
        else:
            yield p


def read_text(path):
    try:
        if os.path.getsize(path) > MAX_BYTES:
            return None
        data = open(path, "rb").read()
    except OSError:
        return None
    if b"\0" in data[:4096]:
        return None
    return data.decode("utf-8", "replace").splitlines()


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True).stdout


def scan_staged(allow, globs, root, out):
    diff = git("diff", "--cached", "-U0", "--no-color")
    path, n = None, 0
    added, numbers = {}, {}
    for line in diff.splitlines():
        if line.startswith("+++ "):
            path = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("@@"):
            n = int(re.search(r"\+(\d+)", line).group(1))
        elif path and line.startswith("+"):
            added.setdefault(path, []).append(line[1:])
            numbers.setdefault(path, []).append(n)
            n += 1
    for path, lines in added.items():
        if not skipped(os.path.join(root, path), globs, root):
            scan_lines(path, lines, allow, out, numbers[path])


def scan_log(rev, allow, out, warn):
    log = git("log", "--format=%h%x00%an%x00%ae%x00%B%x01", rev)
    for entry in filter(None, (e.strip("\n") for e in log.split("\x01"))):
        sha, name, email, body = entry.split("\x00", 3)
        for i, line in enumerate(body.splitlines(), 1):
            check(f"commit {sha}:{i}", line, "commit", allow, out)
        if not email.endswith("users.noreply.github.com"):
            warn.append(f"commit {sha}: identity: author email is {email}; public repositories usually use the "
                        f"GitHub no-reply address")
    branch = git("rev-parse", "--abbrev-ref", "HEAD").strip()
    if branch and branch not in ("main", "master", "HEAD") and BRANCH_TELL.search(branch):
        warn.append(f"branch {branch}: branch: pick a name like <name>/<topic>")


def main(argv):
    root = git("rev-parse", "--show-toplevel").strip() or os.getcwd()
    allow, globs = allow_list(root)
    out, warn = [], []
    if argv[:1] == ["--log"]:
        if len(argv) < 2:
            sys.exit("usage: scan.py --log REV_RANGE")
        scan_log(argv[1], allow, out, warn)
    elif argv:
        for path in files_under(argv):
            if skipped(path, globs, root):
                continue
            lines = read_text(path)
            if lines is not None:
                scan_lines(path, lines, allow, out)
    else:
        scan_staged(allow, globs, root, out)
    for line in out:
        print(line)
    for line in warn:
        print("warn: " + line)
    print(f"{len(out)} hit(s), {len(warn)} warning(s)", file=sys.stderr)
    return 1 if out else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
