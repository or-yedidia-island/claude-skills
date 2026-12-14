"""Keep only requested code owners that own a file in the PR's current diff.

GitHub leaves a code-owner review request in place after the files that triggered it
leave the diff, so requests alone over-report. stdin: {"prs": {url: {"requested": [...],
"files": [...] | null}}, "codeowners": {"owner/repo": text | null}}. stdout: {url: [owners]}.
A PR whose files or CODEOWNERS are unknown keeps its requested list unfiltered.
"""
import json
import re
import sys


def pattern_regex(pat):
    anchored = pat.startswith("/") or "/" in pat.rstrip("/")
    pat = pat.strip("/")
    out, i = "", 0
    while i < len(pat):
        if pat.startswith("**/", i):
            out, i = out + "(?:.*/)?", i + 3
        elif pat.startswith("**", i):
            out, i = out + ".*", i + 2
        elif pat[i] == "*":
            out, i = out + "[^/]*", i + 1
        elif pat[i] == "?":
            out, i = out + "[^/]", i + 1
        else:
            out, i = out + re.escape(pat[i]), i + 1
    # `dir/*` matches direct children only; anything else also covers paths below it.
    tail = "$" if pat.endswith("/*") else "(?:/.*)?$"
    return re.compile(("^" if anchored else "^(?:.*/)?") + out + tail)


def parse_rules(text):
    rules = []
    for line in text.splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        pat, *owners = line.split()
        ids = set()
        for o in owners:
            if o.startswith("@") and "/" in o:
                ids.add(o.split("/", 1)[1].lower())
            elif o.startswith("@"):
                ids.add("user:" + o[1:].lower())
        rules.append((pattern_regex(pat), ids))
    return rules


def file_owners(rules, path):
    for rx, ids in reversed(rules):
        if rx.match(path):
            return ids
    return set()


def main():
    data = json.load(sys.stdin)
    rules_by_repo = {r: parse_rules(t) for r, t in data.get("codeowners", {}).items() if t}
    result = {}
    for url, pr in data.get("prs", {}).items():
        requested = pr.get("requested") or []
        repo = "/".join(url.split("/")[3:5])
        rules, files = rules_by_repo.get(repo), pr.get("files")
        if not rules or files is None:
            result[url] = requested
            continue
        owning = set()
        for f in files:
            owning |= file_owners(rules, f)
        result[url] = [r for r in requested if r.lower() in owning]
    json.dump(result, sys.stdout)


if __name__ == "__main__":
    main()
