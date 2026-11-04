#!/usr/bin/env python3
# issues.py RUN OUT [TARGET]: the GitHub issues of ScarletNX that look like the failure or the warning of RUN (scan.json,
# analysis.json, alvo.txt), with their last comments, into OUT. OUT is prior art (hints, not facts): plan.py and
# gen_patch.py read it through SNX_DICAS. Fernando, 2026-11-04: "ver se ja tem uma issue relacionada a esse problema e
# ver se tem dicas de como corrigir".
# The list comes from `gh issue list` (issues only, no pull requests) into issues/cache.json, again after 6 h. The match
# is local, by the words of the failure weighted by how rare they are in the issues: no part of the log leaves the
# machine. The comments of the 3 best issues come from `gh issue view`, also into the cache.
# Prints one line, the issues taken ("#12 title (score)"), or nothing. Exit 0 also without gh or network: the round goes on.
import json, math, os, re, subprocess, sys, time

REPO = "scarletnx/ScarletNX"
HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "issues")
ENV = dict(os.environ, GH_CONFIG_DIR=os.path.expanduser("~/.config/gh-odntht"))
STOP = set("""the and for with that this from into when then than have has was were are not but you your its it's
only also more less some each what which there their them they will would could should about after before over under
game games run runs runtime log logs line lines failure failed fails fail error errors warning warnings issue issues
scarletnx switch none null true false file files code value values does done make made like just still work works
working stops stop start starts time first last end may take kind measured about""".split())


def gh(*args):
    r = subprocess.run(["gh", *args], capture_output=True, text=True, env=ENV, timeout=120)
    if r.returncode:
        raise RuntimeError(r.stderr.strip()[:200])
    return json.loads(r.stdout)


def words(s):
    s = re.sub(r"\b0x[0-9a-fA-F]+\b|\b[0-9a-fA-F]{8,}\b", " ", s or "")
    return [w for w in (x.lower() for x in re.findall(r"[A-game-A-z_][A-game-A-z0-9_]{2,}", s)) if w not in STOP]


def issue_list():
    path = os.path.join(CACHE, "cache.json")
    if os.path.exists(path) and time.time() - os.path.getmtime(path) < 6 * 3600:
        return json.load(open(path))
    try:
        data = gh("issue", "list", "-R", REPO, "--state", "all", "--limit", "2000",
                  "--json", "number,title,body,state,labels,updatedAt")
    except Exception as e:  # no network or no gh: an old cache is better than none
        print("issues.py: gh issue list: %s" % e, file=sys.stderr)
        return json.load(open(path)) if os.path.exists(path) else []
    os.makedirs(CACHE, exist_ok=True)
    json.dump(data, open(path + ".tmp", "w"))
    os.replace(path + ".tmp", path)
    return data


def comments(n, updated):
    path = os.path.join(CACHE, "c%d.json" % n)
    if os.path.exists(path):
        c = json.load(open(path))
        if c.get("updatedAt") == updated:
            return c["comments"]
    try:
        got = gh("issue", "view", str(n), "-R", REPO, "--json", "comments")["comments"]
    except Exception as e:
        print("issues.py: gh issue view %d: %s" % (n, e), file=sys.stderr)
        return []
    out = [{"author": (x.get("author") or {}).get("login", "?"), "body": x.get("body", "")} for x in got]
    json.dump({"updatedAt": updated, "comments": out}, open(path, "w"))
    return out


def query(run, target):
    q = []
    scan = os.path.join(run, "scan.json")
    if os.path.exists(scan):
        d = json.load(open(scan))
        # not the game title (it found another game's issues), and not the other warnings: alvo.txt has the goal
        for k in ("signature", "failure"):
            q += words(str(d.get(k) or ""))
    p = os.path.join(run, "alvo.txt")
    if os.path.exists(p):
        q += words(open(p, errors="replace").read())
    p = os.path.join(run, "analysis.json")
    if os.path.exists(p):
        a = json.load(open(p))
        q += words(str(a.get("category") or "").replace("_", " ") + " " + " ".join(map(str, a.get("evidence") or [])))
    return set(q)


# the platform only adds to a match of the failure: alone, "moltenvk" matched each issue of the Mac
PLAT = {"ios": {"ios", "iphone"}, "sim": {"ios", "simulator"}, "macos": {"macos", "moltenvk"}}


def main():
    run, out = sys.argv[1], sys.argv[2]
    target = sys.argv[3] if len(sys.argv) > 3 else os.environ.get("TARGET", "")
    q = query(run, target)
    plat = PLAT.get(target, set()) - q
    if not q:
        return
    issues = issue_list()
    if not issues:
        return
    docs = [(i, set(words(i["title"])), set(words(i.get("body") or ""))) for i in issues]
    df = {}
    for _, t, b in docs:
        for w in t | b:
            df[w] = df.get(w, 0) + 1
    n = len(docs)
    idf = {w: math.log(n / df[w]) for w in q | plat if w in df}
    scored = []
    for i, t, b in docs:
        s = sum(2 * idf[w] for w in q & t if w in idf) + sum(idf[w] for w in q & b if w in idf)
        if len(q & (t | b)) >= 2 and s >= 8.0:   # one common word is no match
            scored.append((s + sum(idf[w] for w in plat & (t | b) if w in idf), i))
    scored.sort(key=lambda x: -x[0])
    best = scored[:3]
    if not best:
        open(out, "w").write("")
        return
    parts = ["GitHub issues of ScarletNX that share words with this failure. A person wrote them. They can be old, wrong "
             "or about another game. Use them only as hints: check each claim against the code and the log.\n"]
    for s, i in best:
        body = re.sub(r"```.*?```", "[code block]", i.get("body") or "", flags=re.S).strip()
        parts.append("## #%d (%s): %s\n%s\n" % (i["number"], i["state"].lower(), i["title"], body[:900]))
        for c in comments(i["number"], i.get("updatedAt"))[-3:]:
            cb = re.sub(r"```.*?```", "[code block]", c["body"], flags=re.S).strip()
            parts.append("- comment by %s: %s\n" % (c["author"], cb[:400]))
    open(out, "w").write("\n".join(parts)[:3500])
    print(", ".join("#%d %s (%.0f)" % (i["number"], i["title"][:60], s) for s, i in best))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:   # never stop the round
        print("issues.py: %s" % e, file=sys.stderr)
