#!/usr/bin/env python3
"""Block employer- and customer-specific terms from entering the kit.

The kit has to stay company-neutral so it can leave with you. This scans text
for terms listed in a blocklist that lives OUTSIDE the repo (so the list of
customer names never gets committed either):

    ~/.config/claude-kit/blocked-terms.txt   (override with CLAUDE_KIT_TERMS)

Blocklist format, one entry per line, case-insensitive, '#' starts a comment:
    Acme Health        whole-word match
    acme*              prefix match (catches acme_health, AcmeCorp)

Modes:
    check_terms.py --staged    lines being added in the current git commit
                               (what the pre-commit hook runs)
    check_terms.py --all       every tracked or untracked-but-not-ignored file
    check_terms.py --history   every commit: author and committer identities,
                               messages, file names and added lines. Run before
                               making a repo public: a term deleted later is
                               still readable in history.
    check_terms.py FILE...     just these files

Exit 1 with a report when anything matches, 0 when clean. If the blocklist is
missing it exits 1 too: an unguarded commit is the failure this exists to stop.
"""
import os
import re
import subprocess
import sys

TERMS_PATH = os.environ.get(
    "CLAUDE_KIT_TERMS",
    os.path.expanduser("~/.config/claude-kit/blocked-terms.txt"),
)
SKIP_FILES = {"guard/blocked-terms.example.txt"}


def load_pattern():
    if not os.path.isfile(TERMS_PATH):
        sys.exit(
            f"claude-kit guard: no blocklist at {TERMS_PATH}.\n"
            "Copy guard/blocked-terms.example.txt there and list your current "
            "employer, its customers, colleagues and internal system names."
        )
    parts = []
    with open(TERMS_PATH, encoding="utf-8") as fh:
        for raw in fh:
            term = raw.split("#", 1)[0].strip()
            if not term:
                continue
            if term.endswith("*"):
                parts.append(r"(?<![A-Za-z0-9])" + re.escape(term[:-1]))
            else:
                parts.append(r"(?<![A-Za-z0-9_])" + re.escape(term) + r"(?![A-Za-z0-9_])")
    if not parts:
        sys.exit(f"claude-kit guard: {TERMS_PATH} has no terms in it.")
    return re.compile("|".join(parts), re.IGNORECASE)


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout


def staged_lines():
    """Yield (file, line_no, text) for every added line in the index."""
    out = git("diff", "--cached", "-U0", "--no-color", "--diff-filter=ACMR")
    current, line_no = None, 0
    for line in out.splitlines():
        if line.startswith("+++ "):
            current = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("@@"):
            m = re.search(r"\+(\d+)", line)
            line_no = int(m.group(1)) if m else 0
        elif line.startswith("+") and current:
            yield current, line_no, line[1:]
            line_no += 1
    for name in git("diff", "--cached", "--name-only", "--diff-filter=ACR").splitlines():
        yield f"{name} (file name)", 0, name  # file names can leak too


def file_lines(paths):
    for path in paths:
        if path in SKIP_FILES or not os.path.isfile(path):
            continue
        yield f"{path} (file name)", 0, path
        try:
            with open(path, encoding="utf-8") as fh:
                for i, text in enumerate(fh, 1):
                    yield path, i, text.rstrip("\n")
        except UnicodeDecodeError:
            continue


def history_lines():
    """Yield (where, 0, text) for identities, messages, file names and added lines in all history."""
    for row in git("log", "--all", "--format=%h%x09%an <%ae>%x09%cn <%ce>").splitlines():
        sha, author, committer = row.split("\t")
        yield f"{sha} author", 0, author
        yield f"{sha} committer", 0, committer
    out = git("log", "--all", "-p", "--no-color", "--format=@@COMMIT %h%n%B")
    sha, current, in_diff = "", None, False
    for line in out.splitlines():
        if line.startswith("@@COMMIT "):
            sha, current, in_diff = line[9:], None, False
        elif line.startswith("diff --git "):
            in_diff = True
            current = line.split(" b/", 1)[1] if " b/" in line else None
            if current and current not in SKIP_FILES:
                yield f"{sha} file name", 0, current
        elif not in_diff:
            yield f"{sha} message", 0, line
        elif line.startswith("+") and not line.startswith("+++") and current not in SKIP_FILES:
            yield f"{sha} added {current}", 0, line[1:]


def main(argv):
    pattern = load_pattern()
    if argv[:1] == ["--staged"]:
        source = staged_lines()
    elif argv[:1] == ["--all"]:
        files = git("ls-files", "--cached", "--others", "--exclude-standard").splitlines()
        source = file_lines(files)
    elif argv[:1] == ["--history"]:
        source = history_lines()
    elif argv:
        source = file_lines(argv)
    else:
        sys.exit(__doc__)

    hits = []
    for path, no, text in source:
        if path in SKIP_FILES:
            continue
        for m in pattern.finditer(text):
            where = f"{path}:{no}" if no else path
            hits.append(f"  {where}: '{m.group(0)}'  in: {text.strip()[:120]}")
    if hits:
        print(f"claude-kit guard: {len(hits)} blocked term(s) found. Generalise these before committing:")
        print("\n".join(hits))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
