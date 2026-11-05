"""Re-mine review comments for the deep-review skill.

python3 mine_reviews.py --since 2026-10-19 [--out DIR]
Writes given.md (comments you left on others' PRs) and received.md (comments on your PRs,
CI bots dropped) for PRs updated since DATE. Distill them into checklist.md / repos/*.md.
"""
import argparse, json, os, re, subprocess, tempfile, time
from concurrent.futures import ThreadPoolExecutor

NOISE_BOTS = {"nx-cloud[bot]", "github-actions[bot]", "island-pr-bot[bot]"}


def gh(*args):
    for attempt in range(6):
        r = subprocess.run(["gh", *args], capture_output=True, text=True)
        if not r.returncode:
            return r.stdout
        if "rate limit" in r.stderr:
            time.sleep(60 * (attempt + 1))
            continue
        return ""
    return ""


def clean(body):
    body = re.sub(r"<!--.*?-->|<details>.*?</details>", "", body, flags=re.S)
    body = re.sub(r"<[^>]+>", "", body)
    return re.sub(r"\n{3,}", "\n\n", body).strip()[:1500]


def comments(pr):
    repo, n = pr["repository"]["nameWithOwner"], pr["number"]
    rows = []
    for path, jq in (
        (f"repos/{repo}/pulls/{n}/comments", '.[] | {u:.user.login, b:.body, p:.path, h:.diff_hunk, irt:.in_reply_to_id}'),
        (f"repos/{repo}/pulls/{n}/reviews", '.[] | select(.body != "") | {u:.user.login, b:.body}'),
    ):
        for line in gh("api", "--paginate", path, "--jq", jq).splitlines():
            c = json.loads(line)
            c.update(repo=repo, n=n, title=pr["title"])
            rows.append(c)
    return rows


def fmt(c):
    hunk = f"```\n{c['h'][-400:]}\n```\n" if c.get("h") else ""
    return f"### {c['repo']}#{c['n']} ({c['title']}) by {c['u']} [{c.get('p') or 'review'}]\n{hunk}{clean(c['b'])}\n\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--since", required=True)
    ap.add_argument("--out", default=tempfile.mkdtemp(prefix="deep-review-mine-"))
    args = ap.parse_args()
    me = gh("api", "user", "--jq", ".login").strip()
    for flag, name, keep in (
        ("--reviewed-by=@me", "given.md", lambda c: c["u"] == me),
        ("--author=@me", "received.md", lambda c: c["u"] != me and c["u"] not in NOISE_BOTS
            and not (c["u"].endswith("[bot]") and c.get("irt"))),
    ):
        prs = json.loads(gh("search", "prs", flag, f"--updated=>={args.since}", "--limit", "1000",
                            "--json", "repository,number,title") or "[]")
        with ThreadPoolExecutor(3) as ex, open(os.path.join(args.out, name), "w") as f:
            for rows in ex.map(comments, prs):
                f.writelines(fmt(c) for c in rows if keep(c))
        print(f"{name}: {len(prs)} PRs")
    print("output:", args.out)


if __name__ == "__main__":
    main()
