#!/usr/bin/env python3
# validate_step.py plan|patch RUN_DIR SRC: a reviewer checks the plan or the patch of a generator model. The reviewer
# follows the level of the round (SNX_NIVEL, Fernando, 2026-10-31): 1 a local model of another family than the
# generators (SNX_REVISOR_LOCAL, default devstral-small-2:24b), 2 the free models of opencode (oc.ask), 3 Claude Code
# (oc.ask_claude). A round that does not change the failure goes up one level. The reviewer only says OK or PROBLEM,
# and the step runs one more time with the problem in its prompt (SNX_REVISAO, read by plan.py and gen_patch.py).
#
# What leaves the machine at level 2 and 3, as in review_patch.py: the goal line, the plan or the diff, the runtime
# source around each place (a public repository) and the facts of fatos.txt. No game log, no file of the game, no
# disassembly. Level 1 sends the same prompt to Ollama on this machine.
# Prints "OK", "PROBLEMA: why" or "SEM PROVA: step", and writes RUN_DIR/valida-<step>.txt. Exit 0 for OK, 1 for PROBLEMA,
# 2 when no model answered, 3 for SEM PROVA (a step of the prior art that only the game can prove, with SNX_DICAS).
import json, os, re, sys, urllib.error, urllib.request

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
# the service commands that the game sent and no interface declares: the runtime's own "[undeclared] <interface> cmd
# <n>" lines. They name a ScarletNX interface and a number, nothing of the game, so they can leave the machine. On
# 2026-11-01 the reviewer said "no evidence shows that the game sends command 1402", because no_log drops every log line
_und = {}
for _l in read(os.path.join(run, "jogo.log")).split("\n"):
    _m = re.search(r"\[undeclared\] (\S+) cmd (\d+)", _l)
    if _m:
        _und.setdefault(_m.group(1), [])
        if _m.group(2) not in _und[_m.group(1)]:
            _und[_m.group(1)].append(_m.group(2))
if _und:
    facts = (facts + "\n" if facts else "") + "\n".join(
        "The runtime logged: the game sent command(s) %s to %s, which the runtime does not declare. The runtime answered "
        "each with success and zeros." % (", ".join(c), i) for i, c in _und.items())
# SNX_DICAS: notes from other emulators (hints, not facts), as plan.py and gen_patch.py get them
_dp = os.environ.get("SNX_DICAS", "")
dicas = read(_dp, 6000) if _dp else ""
plan = json.load(open(os.path.join(run, "plano.json"))) if os.path.exists(os.path.join(run, "plano.json")) else {}
places = plan.get("places") or []
code = "\n\n".join(code_at(p["file"], p.get("first", 1), p.get("last", p.get("first", 1) + 20)) for p in places[:4])
plan_text = no_log(json.dumps({k: plan.get(k) for k in ("hypothesis", "evidence", "places", "steps")}, ensure_ascii=False))

# Fernando, 2026-11-01: a step that follows the prior art can only be proved in the game. When the one problem is that
# no measure of this run proves it, the reviewer answers UNPROVEN, and the patch goes to the game test with a warning
UNPROVEN = ""
if dicas:
    UNPROVEN = ("\n\nPRIOR ART from other emulators (hints, not facts):\n%s\n\nIf the only problem is that no measure "
                "of this run proves a step, and the step follows the prior art above, answer UNPROVEN: and one sentence "
                "that names the step. The game test decides such a step. Use PROBLEM: for any other fault." % dicas)
if step == "plan":
    question = ("Another model wrote this plan to fix a failure in ScarletNX, a C99 runtime for Switch games.\n\n"
                "Goal: %s\n\nFacts that measures proved:\n%s\n\nThe plan:\n%s\n\nThe runtime code at the places of the "
                "plan:\n%s\n\nCheck the plan against the code and the facts. Does the hypothesis agree with the facts? "
                "Do the places hold the code that makes the failure? Answer OK, or PROBLEM: and one to three sentences "
                "that say what is wrong and where to look.%s" % (goal, facts or "none", plan_text, code or "none", UNPROVEN))
elif step == "patch":
    diff = read(os.path.join(run, "patch.diff"), 6000)
    question = ("Another model wrote this patch for ScarletNX, a C99 runtime for Switch games, from the plan below.\n\n"
                "Goal: %s\n\nFacts that measures proved:\n%s\n\nThe plan:\n%s\n\nThe patch:\n%s\n\nThe runtime code "
                "around the places:\n%s\n\nCheck the patch. Does it do what the plan says, with a change that real "
                "hardware would also make? Does it break other callers? Answer OK, or PROBLEM: and one to three sentences "
                "that say what is wrong and what the patch must do instead.%s" % (goal, facts or "none", plan_text, diff,
                                                                                  code or "none", UNPROVEN))
else:
    sys.exit("validate_step.py: plan or patch")



def ask_local(prompt, model, timeout=900):
    body = {"model": model, "stream": False, "think": False,
            "options": {"temperature": 0, "num_ctx": 16384, "num_predict": 1024},
            "messages": [{"role": "user", "content": prompt}]}
    req = urllib.request.Request("http://127.0.0.1:11434/api/chat", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            text = json.load(r).get("message", {}).get("content", "").strip()
    except (OSError, ValueError) as e:
        print("# %s: %s" % (model, e), file=sys.stderr)
        return None, None
    return (text, model) if text else (None, None)


# The "causa" lens (from the zoom-out reviewer of Google's elephant-goldfish-model, 2026-11-02): a second, fresh question
# that only asks if the change hits the cause. On 2026-10-30 the judge and the reviewer passed a game-D patch that made
# a pushbuffer header eat a method word: the warning went, and the command stream broke. A person caught it.
# Levels 2 and 3 only (SNX_LENTES sets it). It runs only when the first question finds no problem, so it costs one more call
CAUSA = {
    "plan": "Does the hypothesis explain WHY the failure happens (the state or value that is wrong, and where it comes "
            "from), or only WHERE it shows? A plan that skips a check, a warning or an error path, or that returns "
            "success without the work, hides the cause.",
    "patch": "Does the patch fix the cause, or does it only silence the symptom? A patch that adds support that was "
             "missing, or that removes a check that the facts or the code show is wrong, fixes the cause: answer OK. "
             "Answer PROBLEM only when you can quote a line of the patch that makes the runtime consume, skip or drop "
             "data (words, bytes, commands, arguments) that the code shown does not justify, or that answers success "
             "without doing the work, so that the message goes away while the state stays wrong.",
}[step]
# The test of 2026-11-02 (the game-D patch of aceitos/rejeitados and the 2 patches of aceitos/, which the game proved):
# devstral-small-2:24b (level 1) refused all 3 with a first, looser wording, and passed all 3 with this one, so level 1
# has no lens. glm-5.3-flash-free (level 2) refused the game-D patch with the right mechanism ("case 0: makes pb_decode
# treat a mode-0 word as a method-call header"), passed one good patch, and refused the other because no measured fact
# showed the removed budget check was wrong
causa_q = ("You check one %s for ScarletNX, a C99 runtime for Switch games. You do not check style or the details. "
           "You check only one thing.\n\nGoal: %s\n\nFacts that measures proved:\n%s\n\nThe %s:\n%s\n\nThe runtime code "
           "around the places:\n%s\n\n%s\nAnswer OK, or PROBLEM: and one to three sentences that name the symptom it "
           "hides and the cause to fix instead." % (step, goal, facts or "none", step,
                                                   diff if step == "patch" else plan_text, code or "none", CAUSA))
level = os.environ.get("SNX_NIVEL", "1")
lenses = [l for l in os.environ.get("SNX_LENTES", "geral" if level == "1" else "geral,causa").split(",")
          if l in ("geral", "causa")] or ["geral"]


def ask_level(q):
    if level == "3":
        return oc.ask_claude(q)
    if level == "2":
        return oc.ask(q)
    return ask_local(q, os.environ.get("SNX_REVISOR_LOCAL", "devstral-small-2:24b"))


def problem(text):
    m = re.search(r"PROBLEM:?\s*(.*)", text, re.S)
    return " ".join(m.group(1).split())[:600] if m and not re.match(r"\s*OK\b", text) else None


out = os.path.join(run, "valida-%s.txt" % step)


def finish(verdict, code):
    open(out, "w").write(verdict + "\n")
    print(verdict)
    sys.exit(code)


verdict, code = None, 0
if "geral" in lenses:
    text, model = ask_level(question)
    if not text:
        finish("SEM RESPOSTA: nenhum revisor do nivel %s respondeu" % level, 2)
    name = model.split("/")[-1]
    u = re.search(r"UNPROVEN:?\s*(.*)", text, re.S)
    p = problem(text)
    if dicas and u and not re.search(r"PROBLEM:", text):
        verdict, code = "SEM PROVA (%s): %s" % (name, " ".join(u.group(1).split())[:600]), 3
    elif p:
        finish("PROBLEMA (%s): %s" % (name, p), 1)
    else:
        verdict = "OK (%s)" % name
if "causa" in lenses:
    text, model = ask_level(causa_q)
    if text:
        p = problem(text)
        if p:
            finish("PROBLEMA (%s, causa): %s" % (model.split("/")[-1], p), 1)
        verdict = verdict or "OK (%s, causa)" % model.split("/")[-1]
    elif not verdict:
        finish("SEM RESPOSTA: nenhum revisor do nivel %s respondeu" % level, 2)
finish(verdict, code)
