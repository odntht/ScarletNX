#!/usr/bin/env python3
# validate_step.py plan|patch RUN_DIR SRC: a free model of opencode checks the answer of a local model, after 3 rounds
# in a row that did not change the failure (Fernando, 2026-10-30). The local models still write the plan and the code.
# The opencode model only says OK or PROBLEM, and the step runs one more time with the problem in its prompt
# (SNX_REVISAO, read by plan.py and gen_patch.py).
#
# What leaves the machine, as in review_patch.py: the goal line, the plan or the diff, the runtime source around each
# place (a public repository) and the facts of fatos.txt. No game log, no file of the game, no disassembly.
# Prints "OK" or "PROBLEMA: why", and writes RUN_DIR/valida-<step>.txt. Exit 0 for OK, 1 for PROBLEMA, 2 when no model
# answered.
import json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import oc

step, run, src = sys.argv[1], sys.argv[2], sys.argv[3]


def read(path, limit=None):
    if not os.path.exists(path):
        return ""
    t = open(path, encoding="utf-8", errors="replace").read().strip()
    return t[:limit] if limit else t


def no_log(text):
    # a quoted game log line ("[   4.42] ...") stays on the machine
    return "\n".join(l for l in text.split("\n") if not re.match(r"\s*\[\s*\d+\.\d+\]", l))


def code_at(path, first, last):
    full = os.path.join(src, path)
    if not os.path.exists(full):
        return "(no file %s)" % path
    lines = open(full, encoding="utf-8", errors="replace").read().split("\n")
    first, last = max(1, first - 10), min(len(lines), last + 10)
    return "%s:%d-%d\n%s" % (path, first, last, "\n".join(lines[first - 1:last]))


scan = read(os.path.join(run, "scan.json"))
goal = "the failure: " + ((re.search(r'"signature":\s*"([^"]*)"', scan) or re.search(r"()", "")).group(1))
facts = no_log("\n".join(l for l in read(os.path.join(run, "fatos.txt")).split("\n")
                         if not l.startswith("reject diff:"))[:3000])
plan = json.load(open(os.path.join(run, "plano.json"))) if os.path.exists(os.path.join(run, "plano.json")) else {}
places = plan.get("places") or []
code = "\n\n".join(code_at(p["file"], p.get("first", 1), p.get("last", p.get("first", 1) + 20)) for p in places[:4])
plan_text = no_log(json.dumps({k: plan.get(k) for k in ("hypothesis", "evidence", "places", "steps")}, ensure_ascii=False))

if step == "plan":
    question = ("Another model wrote this plan to fix a failure in ScarletNX, a C99 runtime for Switch games.\n\n"
                "Goal: %s\n\nFacts that measures proved:\n%s\n\nThe plan:\n%s\n\nThe runtime code at the places of the "
                "plan:\n%s\n\nCheck the plan against the code and the facts. Does the hypothesis agree with the facts? "
                "Do the places hold the code that makes the failure? Answer OK, or PROBLEM: and one to three sentences "
                "that say what is wrong and where to look." % (goal, facts or "none", plan_text, code or "none"))
elif step == "patch":
    diff = read(os.path.join(run, "patch.diff"), 6000)
    question = ("Another model wrote this patch for ScarletNX, a C99 runtime for Switch games, from the plan below.\n\n"
                "Goal: %s\n\nFacts that measures proved:\n%s\n\nThe plan:\n%s\n\nThe patch:\n%s\n\nThe runtime code "
                "around the places:\n%s\n\nCheck the patch. Does it do what the plan says, with a change that real "
                "hardware would also make? Does it break other callers? Answer OK, or PROBLEM: and one to three sentences "
                "that say what is wrong and what the patch must do instead." % (goal, facts or "none", plan_text, diff,
                                                                                code or "none"))
else:
    sys.exit("validate_step.py: plan or patch")

text, model = oc.ask(question)
out = os.path.join(run, "valida-%s.txt" % step)
if not text:
    open(out, "w").write("SEM RESPOSTA\n")
    print("SEM RESPOSTA: nenhum modelo do opencode respondeu")
    sys.exit(2)
m = re.search(r"PROBLEM:?\s*(.*)", text, re.S)
if m and not re.match(r"\s*OK\b", text):
    verdict = "PROBLEMA (%s): %s" % (model.split("/")[-1], " ".join(m.group(1).split())[:600])
    open(out, "w").write(verdict + "\n")
    print(verdict)
    sys.exit(1)
open(out, "w").write("OK (%s)\n" % model.split("/")[-1])
print("OK (%s)" % model.split("/")[-1])
