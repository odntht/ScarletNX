#!/usr/bin/env python3
# review_patch.py RUN_DIR SRC [DIFF]: a second opinion on a patch that the judge accepted (MELHOROU or MUDOU), from a
# free model of opencode. On 2026-10-30 the judge accepted a game-D patch that made a pushbuffer header eat a method
# word: the warning went, and the command stream broke. A person caught it. Fernando chose a free opencode model for
# this review.
#
# What leaves the machine: the goal line, the diff, the runtime source around each hunk (a public repository) and
# the facts of fatos.txt (measured values and addresses). No game log, no file of the game.
# Prints "APROVA: why" or "RECUSA: why". Exit 0 for APROVA, 1 for RECUSA, 2 when no model answered.
import os, re, subprocess, sys, tempfile

run, src = sys.argv[1], sys.argv[2]
diff_path = sys.argv[3] if len(sys.argv) > 3 else os.path.join(run, "patch.diff")


def read(path, limit=None):
    if not os.path.exists(path):
        return ""
    t = open(path, encoding="utf-8", errors="replace").read().strip()
    return t[:limit] if limit else t


diff = read(diff_path)
goal = read(os.path.join(run, "objetivo.txt"))
goal_line = read(os.path.join(run, "alvo-linha.txt")) or read(os.path.join(run, "alvo.txt"))
if goal != "aviso":
    goal_line = "the failure: " + (re.search(r'"signature":\s*"([^"]*)"', read(os.path.join(run, "scan.json"))) or
                                   re.search(r"()", "")).group(1)
facts = "\n".join(l for l in read(os.path.join(run, "fatos.txt")).split("\n") if not l.startswith("reject diff:"))[:3000]

# the source around each hunk, from SRC (the code before the patch)
context = []
for m in re.finditer(r"^\+\+\+ b/(\S+)\n(.*?)(?=^\+\+\+ b/|\Z)", diff, re.M | re.S):
    path, body = m.group(1), m.group(2)
    lines = read(os.path.join(src, path)).split("\n")
    for h in re.finditer(r"^@@ -(\d+)", body, re.M):
        a = max(1, int(h.group(1)) - 40)
        b = min(len(lines), int(h.group(1)) + 60)
        context.append("%s, lines %d-%d:\n%s" % (path, a, b, "\n".join("%5d  %s" % (i + a, l) for i, l in
                                                                      enumerate(lines[a - 1:b]))))
context = "\n\n".join(context)[:14000]

prompt = """You review one patch for ScarletNX, a static recompiler and runtime for Switch games, in C99.
Another program made the patch to remove a warning or a failure. A test build passed, and the game ran 60 seconds
with no failure, and the goal line went away. That does not prove the patch is correct.

Check:
1. Does the patch fix what the goal line describes? Or does it only hide the line (it removes or guards the
   message, special-cases one value, calls something supported with no code that does it, or answers with stubs)?
   A patch that deletes the LOG call of the goal line and keeps the same branch (the same return, the same skip)
   only hides it: RECUSA. On 2026-10-31 a reviewer approved one as "only the log noise", and the draw was still skipped.
2. Does the patch change the behavior for other inputs in a way that is wrong for the hardware or the SDK? Look at
   the comments in the source: they often tell why the code is as it is.
3. Does it contradict a measured fact?
Answer with one line that starts with APROVA or RECUSA, then one to three sentences why. Nothing else.

Goal: %s

Facts measured before (values, not advice):
%s

The source before the patch:
%s

The patch:
%s
""" % (goal_line, facts or "none", context or "none", diff[:8000])

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from oc import ask, FREE  # noqa: E402
left = os.environ["SNX_OC_MODEL"].split(",") if os.environ.get("SNX_OC_MODEL") else list(FREE)
while left:  # a model that gives no verdict: the next one
    text, model = ask(prompt, left)
    if not text:
        break
    left = left[left.index(model) + 1:]
    m = re.search(r"\b(APROVA|RECUSA)\b[:\s-]*(.*)", text, re.S)
    if m:
        why = " ".join(m.group(2).split())[:400]
        print("%s: %s (%s)" % (m.group(1), why, model.split("/")[-1]))
        sys.exit(0 if m.group(1) == "APROVA" else 1)
    print("# %s: no verdict (%s)" % (model, text[-120:].replace("\n", " ")), file=sys.stderr)
print("SEM REVISAO: nenhum modelo do opencode respondeu")
sys.exit(2)
