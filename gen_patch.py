#!/usr/bin/env python3
# gen_patch.py MODEL RUN_DIR SRC FILE[:FIRST-LAST]...
# Asks a local model (Ollama) for a change, from the run's scan (scan.json), the analysis (analysis.json)
# and the parts of the source files given. Writes RUN_DIR/patch-reply.md (the whole answer) and RUN_DIR/patch.diff.
# The patch is not applied here: the test step applies it in its own worktree.
# The change comes as blocks of old and new text (2026-11-03), the format of aplica_melhoria.py: about half of the
# diffs of the generators did not apply in the night of 11-02. The blocks become the unified diff that the next steps
# read (repair_diff.blocks_to_diff), and a ```diff block is the fallback.
# Env: SNX_TEMPERATURA (the temperature of a local model, 0.2), SNX_GEN_RESPOSTA (a file with an answer, in place of
# the model, for testa-pipeline.sh), SNX_GERADOR_LIMITE (the time limit of this generator in seconds, default from oc.ORCAMENTO_GERADOR, 0 for none).
import json, os, re, signal, subprocess, sys

# M149, M217: one time limit for the whole generator, all its calls and retries. On 2026-11-05 each call of qwen3.8
# took more than 1 hour, and 3 calls took more than 3 hours with no patch. The limit is a BaseException, so the
# "except OSError" of the model calls does not take it for a failed call and ask the next model. subprocess.run kills
# its child (opencode, claude) when the exception goes through it.
# shortcut: subprocess.run is used with ``start_new_session=True`` and ``oc.py`` (lines 215‑221) calls ``killpg``,
# which terminates the entire process group, so the timeout applies to all grandchildren as well.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import oc  # noqa: E402
LIMITE = int(os.environ.get("SNX_GERADOR_LIMITE", str(oc.orcamento_gerador())) or 0)
LIMITE_TEXTO = "no answer: the generator time limit of %d s (SNX_GERADOR_LIMITE)"


class _Limite(BaseException):
    pass


def _alarme(_sig, _frame):
    raise _Limite()


def _fim_do_limite(tipo, valor, tb):
    if not issubclass(tipo, _Limite):
        return sys.__excepthook__(tipo, valor, tb)
    if len(sys.argv) > 2 and os.path.isdir(sys.argv[2]):
        open(os.path.join(sys.argv[2], "patch-reply.md"), "w").write(LIMITE_TEXTO % LIMITE + "\n")
    print("gen_patch.py: " + LIMITE_TEXTO % LIMITE, file=sys.stderr)


if LIMITE > 0 and not os.environ.get("SNX_GEN_RESPOSTA"):
    sys.excepthook = _fim_do_limite
    signal.signal(signal.SIGALRM, _alarme)
    signal.alarm(LIMITE)



def length_messages(system, user, first):
    """The messages of the call after an answer that the token limit cut with no diff: the first answer as the model's
    turn, then a request for the assumptions and the diff only (2026-10-30: qwen3.8 reasoned until num_predict ran out,
    in the middle of a sentence, two rounds in a row)."""
    return [{"role": "system", "content": system}, {"role": "user", "content": user},
            {"role": "assistant", "content": first},
            {"role": "user", "content": "Your answer stopped at the token limit, before the change. Do not reason again. "
                                        "Give only \"Assumptions:\" (one line for each value that you assume) and "
                                        "then the change as blocks of old and new text."}]


def cut_with_no_diff(done_reason, has_diff):
    return done_reason == "length" and not has_diff


def outside_hunks(diff, places, slack=10):
    """(file, line, distance) of each hunk whose first changed line is more than slack lines from each place of the
    plan in its file (2026-10-30: two patches changed sync.c:232 and 262, outside the places 283-343 and 360-420, and
    each one cost a build, a ctest and a game run). A file with no place of the plan, or a plan with no place: no check."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from onde_patch import hunks
    out = []
    for path, _, line in hunks(diff):
        mine = [(int(x["first"]), int(x["last"])) for x in places if isinstance(x, dict) and x.get("file") == path
                and isinstance(x.get("first"), int) and isinstance(x.get("last"), int)]
        dist = min((max(a - line, line - b, 0) for a, b in mine), default=None)
        if dist is not None and dist > slack:
            out.append((path, line, dist))
    return out


if sys.argv[1:] == ["--self-test"]:
    _d = "--- a/k.c\n+++ b/k.c\n@@ -230,3 +230,3 @@\n a\n-b\n+c\n@@ -290,2 +290,2 @@\n-d\n+e\n--- a/h.h\n+++ b/h.h\n@@ -5 +5,2 @@\n x\n+y\n"
    _pl = [{"file": "k.c", "first": 283, "last": 343}, {"file": "k.c", "first": 360, "last": 420}]
    assert outside_hunks(_d, _pl) == [("k.c", 231, 52)], outside_hunks(_d, _pl)
    assert outside_hunks(_d, [{"file": "k.c", "first": 241, "last": 300}]) == []   # 231 is 10 lines from 241
    assert outside_hunks(_d, []) == []
    _m = length_messages("S", "U", "the first answer")
    assert [x["role"] for x in _m] == ["system", "user", "assistant", "user"] and _m[2]["content"] == "the first answer"
    assert cut_with_no_diff("length", False) and not cut_with_no_diff("length", True) and not cut_with_no_diff("stop", False)
    print("self-test OK")
    sys.exit(0)

model, run, src = sys.argv[1], sys.argv[2], sys.argv[3]
specs = sys.argv[4:]
# the inputs of this step: a file that is missing stops the step with 2 and its name, before any work. plano.json is
# not one of them: the generator runs with no plan too
for _need in ("scan.json", "analysis.json"):
    if not os.path.isfile(os.path.join(run, _need)):
        print("gen_patch.py: the input file is missing: %s" % os.path.join(run, _need), file=sys.stderr)
        sys.exit(2)
_done = None   # the done_reason of the local model (Ollama): "length" when num_predict cut the answer
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from classify import compact  # noqa: E402

scan = compact(json.load(open(os.path.join(run, "scan.json"))))
analysis = json.load(open(os.path.join(run, "analysis.json")))
# the planner's plan (etapa 4), when there is one: until 2026-10-29 the generator never read it, and only the code
# ranges of the plan reached it
plan = {}
# the plan's critics (SNX_CRITIC=off turns them off, SNX_CRITIC=a,b sets them), chosen by their test on 10 plans: each
# one had 7 of 9 right and no missed contradiction. They read the final plan one time: the first generator that reads
# plano.json runs them and writes their problems into its check, and the next generators find "critic" in it. Until
# 2026-11-07 plan.py ran them in each plan (4, 4b, 4c), and they repeated the 4v
# off by default since 2026-11-15 (the automatic-session plan, part B): 50 plans had the critics, and they kept 0
# contradictions. SNX_CRITIC=on turns these two on again
CRITIC = "qwen3.6:35b-a3b-coding,hf.co/HauhauCS/Gemma4-26B-A4B-QAT-Uncensored-HauhauCS-Balanced-MTP:Q4_K_M"
if os.path.exists(os.path.join(run, "plano.json")):
    p = json.load(open(os.path.join(run, "plano.json")))
    _critic = os.environ.get("SNX_CRITIC") or "off"
    _critic = CRITIC if _critic == "on" else _critic
    if _critic != "off" and "critic" not in p and not os.environ.get("SNX_PASSO") and not os.environ.get("SNX_GEN_RESPOSTA"):
        from critic import critique_all  # noqa: E402
        print("the critics (%s) read the final plan" % _critic, flush=True)
        _left = signal.alarm(0)   # the time of the critics is not the time of the generator (SNX_GERADOR_LIMITE)
        p["critic"] = _critic
        try:
            kept, p["critics"] = critique_all(_critic.split(","), p, p.get("lines") or {})
            for c in kept:
                p.setdefault("check", []).append("contradicts %s (%s, by %s): %s" % (
                    c["line"], c["item"], "+".join(c["by"]), c["why"][:160]))
        except Exception as e:
            p.setdefault("check", []).append("the critic failed: %s" % str(e)[:100])
        if _left:
            signal.alarm(_left)
        json.dump(p, open(os.path.join(run, "plano.json"), "w"), ensure_ascii=False, indent=1)
    plan = {k: p.get(k) for k in ("hypothesis", "evidence", "places", "steps", "edge_cases", "verify", "missing", "diagnostic")}
    plan["problems found in the plan"] = p.get("check", [])

parts = []
given = []   # (path, first, last) of each part, for the second question below
for spec in specs:
    path, _, rng = spec.partition(":")
    lines = open(os.path.join(src, path), encoding="utf-8", errors="replace").read().split("\n")
    first, last = 1, min(len(lines), 400)
    if rng:
        a, _, b = rng.partition("-")
        first, last = max(1, int(a)), min(len(lines), int(b or a))
    body = "\n".join("%d: %s" % (i, lines[i - 1]) for i in range(first, last + 1))
    parts.append("File %s, lines %d to %d (of %d). Each line starts with its number:\n%s"
                 % (path, first, last, len(lines), body))
    given.append((path, first, last))

# where the identifiers that the plan lists as missing, and those of the goal line's condition, get their value
# (trace_ident.py, no model). 2026-10-30: the plan said "Falta: the definition of needs_f64 and can_preserve_f64",
# no step sent it, and the 3 generators gave no diff because "the files do not show where it is set"
from trace_ident import trace  # noqa: E402
_idents = re.findall(r"`([A-game-A-z_]\w*)`", str(plan.get("missing") or ""))
for _pl in (plan.get("places") or [])[:1]:
    _path = os.path.join(src, str(_pl.get("file", "")))
    if isinstance(_pl.get("first"), int) and os.path.isfile(_path):
        # each if of the place, not only its first line, and the names of "missing" with no backticks that occur in
        # the place. 2026-10-31: the place began at 4419, the goal's if was at 4422, the plan wrote can_subgroup with no
        # backticks, so trace() got no name, and 6 generators in 2 rounds said "no code in the input sets it"
        _all = open(_path, encoding="utf-8", errors="replace").read().split("\n")
        _last = _pl.get("last") if isinstance(_pl.get("last"), int) else _pl["first"]
        _text = "\n".join(_all[_pl["first"] - 1:min(len(_all), max(_last, _pl["first"]), _pl["first"] + 15)])
        for _c in re.finditer(r"\bif\s*\((.*?)\)\s*(return|\{|[a-z_]+\(|$)", _text, re.M):
            _idents += [w for w in re.findall(r"\b([a-z_]\w*)\b", _c.group(1)) if w not in _idents]
        _words = set(re.findall(r"\b([a-z_]\w*)\b", _text))
        _idents += [w for w in re.findall(r"\b([a-z_][a-z0-9]*_[a-z0-9_]+)\b", str(plan.get("missing") or ""))
                    if w in _words and w not in _idents]
# the names that "missing" quotes, in any form, first: trace() takes 6 (2026-10-31, can_subgroup was the 5th of 9)
_miss = str(plan.get("missing") or "")
_idents.sort(key=lambda w: not re.search(r"\b%s\b" % re.escape(w), _miss))
# only those, when there are some: the 6 names of the ifs took more than 2 min, can_subgroup alone 0.1 s
_idents = [w for w in _idents if re.search(r"\b%s\b" % re.escape(w), _miss)] or _idents
_traced = trace(src, _idents[:6]) if _idents else ""
# one hop more for a global in the traced lines (g_vk_subgroup_stages, 2026-10-31): Opus got to pipeline.c:145 and
# asked for the lines that assign it. trace() shows one line around each hit, so the whole statement, to its ";"
# the globals of the expression that a call passes as a traced name first ("passes (g_x & s) != 0 as can_subgroup")
_gx = " ".join(e for e, n in re.findall(r"passes (.+?) as (\w+)\):", _traced) if n in _idents)
for _gv in [w for w in dict.fromkeys(re.findall(r"\b(g_[a-z0-9_]+)\b", _gx + " " + _traced)) if w not in _idents][:2]:
    _r = subprocess.run(["git", "-C", src, "grep", "-n", "-E", r"^[[:space:]]*%s[[:space:]]*(=([^=]|$)|\|=|&=)" % _gv, "--", "src/"],
                        capture_output=True, text=True)
    for _h in _r.stdout.splitlines()[:2]:
        _p, _n, _ = _h.split(":", 2)
        _ls = open(os.path.join(src, _p), encoding="utf-8", errors="replace").read().split("\n")
        _n = int(_n)
        _e = next((k for k in range(_n, min(len(_ls), _n + 14) + 1) if _ls[k - 1].rstrip().endswith(";")), _n)
        _traced += "\n\n%s:%d (%s is set here):\n%s" % (_p, _n, _gv, "\n".join(
            "%d: %s" % (i, _ls[i - 1]) for i in range(max(1, _n - 2), _e + 1)))
if _traced:
    parts.append("Where these identifiers get their value (%s), found in the source without a model:\n%s"
                 % (", ".join(_idents[:6]), _traced))

SYSTEM = """You write one small patch for ScarletNX, a recompiler and runtime for Switch games, in C99.
Rules:
- Change only the files that the user gives. Keep their style.
- First write "Values in this run:". List the values from the log that choose the code path of the code you change
  (quote the log line), the branch that these values take, and what that branch gives now. On 2026-10-29, 7 of 10
  patches changed a branch that the run never took.
- The diff must change what runs with these values. If the change depends on a value that nobody knows yet (see
  the investigation's "values_needed"), say which one and give no diff.
- Then explain the mechanism: what the game expects, and what the runtime gives instead. Use 5 sentences or fewer.
- Do not add delays, retries or special cases for one game.
- Write the smallest diff that fixes the cause. Before you write new code, reuse the helpers, macros and tables that
  the files already have. Add no option, flag, abstraction or code for later. Keep the checks and the error handling
  of the code that you change. (From the Ponytail skill, 2026-11-02.)
- If the files do not show the cause, say so and give no change.
- If the warning is expected (comes from the game's data or design, not from a bug in the runtime), answer with
  "SEM_CORRECAO: <motivo>" and give no diff. The motivo must explain why the runtime cannot fix this.
"""
FORMAT = """- Give the change as blocks of old and new text, one block for each place, in this form:
FILE: path/of/the/file.c
<<<<<<< OLD
(lines copied exactly from the file, without the line-number prefixes, enough of them to be found one time)
=======
(the new lines)
>>>>>>> NEW
- A new file is a block with an empty OLD text.
- If you cannot write blocks, give one unified diff in a ```diff block instead."""
SYSTEM += FORMAT
# a diagnostic plan (plan.py): the places do not show the cause, so the patch only measures. On 2026-11-11 the plan
# asked for LOG lines in the present path, and 3 generators changed its conditions instead (IGUAL each time)
if plan.get("diagnostic"):
    SYSTEM += ("\n- This plan is diagnostic: it measures, it fixes nothing. Add LOG or LOG_LIMIT lines (and the locals "
               "that they print) and change no existing line. A patch that removes or changes a line is refused.")
# the investigation (etapa 5) and the values that somebody measured since (valores.txt, written by hand)
inv = json.load(open(os.path.join(run, "investigacao.json"))) if os.path.exists(os.path.join(run, "investigacao.json")) else {}
inv = {k: inv.get(k) for k in ("functions", "conditions", "values_needed", "how_to_get_them")} if inv else {}
measured = open(os.path.join(run, "valores.txt")).read().strip() if os.path.exists(os.path.join(run, "valores.txt")) else ""
# the patches already tried in this run and what the test or the game said (tentativas.txt). On 2026-10-29 a heap
# that grew from 8 to 33 GiB gave the same failure in the game: the next model must not try it again
tried = open(os.path.join(run, "tentativas.txt")).read().strip() if os.path.exists(os.path.join(run, "tentativas.txt")) else ""
# the last 8 attempts only: on 2026-10-31 the sim's tentativas.txt grew to 61 KB, and a local generator took 20 min
_tries = re.split(r"(?m)^(?=## )", tried)
if len(_tries) > 9:
    tried = "(%d older attempts left out)\n\n%s" % (len(_tries) - 9, "".join(_tries[-8:]).strip())
# a value is measured when its register or address shows in valores.txt: on 2026-10-29 the lock opened with a
# valores.txt of svcGetInfo answers, and none of the x1, x2 that the investigation asked for
def missing_values():
    out = []
    for v in inv.get("values_needed") or []:
        tokens = re.findall(r"\b[xw]\d{1,2}\b|\b[0-9a-f]{7,9}\b", str(v).lower())
        if tokens and not any(re.search(r"\b%s\b" % t, measured.lower()) for t in tokens):
            out.append(str(v))
    return out


def _read(name):
    path = os.path.join(run, name)
    return open(path, encoding="utf-8", errors="replace").read().strip() if os.path.exists(path) else ""
# the objective on the Mac: on 2026-10-29 a generator for an interpreted MME macro wrote a descriptor set check
goal, goal_line = _read("objetivo.txt"), _read("alvo-linha.txt") or _read("alvo.txt")
# a value copied from the warning into a condition hides one case (2026-10-30: "w != 0x0001fff0")
if goal == "aviso":
    SYSTEM += ("\n- Do not compare with a value that you copy from the warning line. Find what the value means (its "
               "fields, from the hardware or the SDK), and handle that meaning for each value.")
# "sm: ssl:s is not implemented": on 2026-10-29 qwen3.8 saw ssl.swipc and gave no diff, because it did not know where
# the runtime registers a name. The generated <Interface>_register macro calls svc_register(name, ctor) for each name
if goal == "aviso" and re.search(r"sm: \S+ is not implemented", goal_line):
    SYSTEM += ("\n- How sm finds a service: in a .swipc file, \"interface nn::x::IFoo is a, b:c {\" registers IFoo under "
               "each name of the list. The build generates nn_x_IFoo_register(ctor), which calls "
               "svc_register(\"a\", ctor) and svc_register(\"b:c\", ctor), and services.c calls it.")
# the result macros of src/nx/hle/result.h are statements that return, not values: on 2026-11-07 two generators of a
# Switch 2 round wrote "rc = R_SUCCEED();" in am.c, and the build failed both times ("expected expression")
SYSTEM += ("\n- R_SUCCEED(), R_THROW(rc), R_UNLESS(cond, rc) and R_TRY(expr) (src/nx/hle/result.h) are statements: "
           "each is a do { ... return ...; } while (0). They have no value. To log the result before the return, "
           "write the LOG line before R_SUCCEED(); or before R_THROW(rc);.")
# facts that earlier measures and tests proved (fatos.txt): a plan can still point at a place they rule out. On
# 2026-10-30 the re-plan of the Mac's game-A pointed at the budget check that a test had ruled out
# SNX_DICAS (Fernando, 2026-11-01): notes from other emulators that solved the same problem, for a platform that the
# runtime does not know yet (the Switch 2). They are hints, not facts: the prompt says so, and they never go into fatos.txt
_dicas_path = os.environ.get("SNX_DICAS", "")
dicas = open(_dicas_path, encoding="utf-8", errors="replace").read()[:9000] if _dicas_path and os.path.exists(_dicas_path) else ""
facts = _read("fatos.txt")
# a measured line whose result a fact rules out ("LimitReached is not the cause") leaves the prompt: on 2026-10-30
# qwen3.8 looped over the LimitReached line and the fact until num_predict ran out
_ruled = set(re.findall(r"(\w+) is not the cause", facts))
measured = "\n".join(l for l in measured.split("\n") if not any("(%s)" % w in l for w in _ruled))
facts = "\n".join(l for l in facts.split("\n") if not any("(%s)" % w in l for w in _ruled))
if dicas:
    SYSTEM += ("\n- Notes from other emulators are given as PRIOR ART. They are hints, not facts. Follow one only "
               "when the game's code or this run's log agrees with it."
               "\n- When the patch follows the PRIOR ART, credit it, as the license of that code requires. Put a comment "
               "above the new code that names the project and its file, for example \"From Eden-NS2 "
               "(graphics_supervisor.cpp), GPL-3.0-or-later\". Add a line for that project to docs/CREDITS.md in the "
               "same diff. Do not state a guess of the prior art as a fact in a comment.")
if facts:
    SYSTEM += ("\n- Facts proved before are given. If the plan points at a cause that they rule out, do not follow "
               "the plan there. Say so, and give no diff for that place.")
# plan explora-60fps 1.4 (2026-11-13): the goal of fps is the drops (fps-quedas-resumo.txt of step 2f), not the mean
_fps_goal = ("fewer drops, without changing the behavior. A drop is one second under the floor of frames per second. %s "
             "There is no failure to fix. The patch is accepted if the median drops of 3 runs go down, and the mean frames "
             "per second fall by 2%% at most." % (_read("fps-quedas-resumo.txt") or "The drops of the base are unknown."))
_goal_text = {"aviso": "the warning \"%s\" must not show in the log. Change only the code that prints it or its condition" % goal_line,
              "fps": _fps_goal}.get(goal) or "the failure must go away"
if goal == "fps":
    user = ("PRIOR ART (hints, not facts):\n%s\n\n" % dicas if dicas else "") + \
           ("Facts proved before:\n%s\n\n" % (facts or "none")) + ("THE GOAL: %s\n\n" % _goal_text) + \
           ("Base run (no failure logged):\n%s\n\nAnalysis:\n%s\n\nPlan (a hypothesis, not a fact; its problems are listed), with the frame profile and the places:\n%s\n\n"
            "Patches already tried in this run, with the result in the test or in the game (a result of IGUAL means no gain, so do not try it again, and use what it rules out):\n%s\n\n"
            "Values measured in this run:\n%s\n\n%s"
            % (json.dumps(scan, ensure_ascii=False), json.dumps(analysis, ensure_ascii=False),
               json.dumps(plan, ensure_ascii=False) if plan else "none",
               tried or "none", measured or "none yet", "\n\n".join(parts)))
else:
    user = ("PRIOR ART (hints, not facts):\n%s\n\n" % dicas if dicas else "") + \
           ("Facts proved before:\n%s\n\n" % (facts or "none")) + ("THE GOAL: %s\n\n" % _goal_text) + \
           ("Run summary:\n%s\n\nAnalysis:\n%s\n\nPlan (a hypothesis, not a fact; its problems are listed):\n%s\n\n"
            "Investigation of the game's code (the conditions that reach the failure):\n%s\n\n"
            "Patches already tried in this run, with the result in the test or in the game (a result of IGUAL means the "
            "same failure: that change is not the cause, so do not try it again, and use what it rules out):\n%s\n\n"
            "Values measured in this run:\n%s\n\n"
            "Values that the investigation needs and that nobody could measure (write what you assume for each one, "
            "under \"Assumptions:\", before the diff):\n%s\n\n%s"
            % (json.dumps(scan, ensure_ascii=False), json.dumps(analysis, ensure_ascii=False),
               json.dumps(plan, ensure_ascii=False) if plan else "none", json.dumps(inv, ensure_ascii=False) if inv else "none",
               tried or "none", measured or "none yet", "\n".join("- " + v for v in (missing_values() if inv else [])) or "none",
               "\n\n".join(parts)))
# SNX_REVISAO: what a free opencode model found wrong in the last answer of this step (validate_step.py, after 3
# rounds in a row with no change, Fernando 2026-10-30)
# SNX_PASSO (feature.py, 2026-11-03): one step of a feature design, in place of the goal of the run
if os.environ.get("SNX_PASSO"):
    SYSTEM = ("You write one step of a feature for ScarletNX, a recompiler and runtime for Switch games, in C99.\nRules:\n"
              "- Write only the step that the user gives, in the file that it names. Keep the style of the file.\n"
              "- Reuse the helpers and macros that the files have. Add no option or code that the step does not ask for.\n"
              "- Do not add delays, retries or special cases for one game.\n"
              "- A new file starts with \"/* SPDX-License-Identifier: GPL-3.0-or-later\" and \"   Copyright 2026 the "
              "ScarletNX contributors */\".\n- The step must compile, and its check must pass.\n" + FORMAT)
    user = open(os.environ["SNX_PASSO"], encoding="utf-8", errors="replace").read().strip() + "\n\n" + "\n\n".join(parts)
if os.environ.get("SNX_REVISAO") and os.path.exists(os.environ["SNX_REVISAO"]):
    user += ("\n\nA reviewer read the last answer of this step and found this problem. Your answer must fix it:\n" +
             open(os.environ["SNX_REVISAO"], encoding="utf-8", errors="replace").read().strip())
# the refusal of the last 9b of this round (revisao.txt, auto.sh): the generators after it got the same plan. On
# 2026-11-04 the council refused a patch of 4+ 2- lines that did only step 1 of 4, and the next two wrote 11 and 7 lines
_recusa = _read("revisao.txt")
_recusa = ("\n\nThe reviewers refused the last patch of this round, which had the same plan. The reason names the steps "
           "of the plan that the patch did not do. Your patch must do them:\n" + _recusa[len("RECUSA:"):].strip()
           ) if _recusa.startswith("RECUSA") else ""
# the new crash that a patch of this round gave in the game (etapa 9: auto.sh writes the verdict and the diff to
# tentativas.txt, after the .herdado bytes of the older rounds). On 2026-11-04 gpt-oss and then qwen3.6 wrote the
# same patch, and each one crashed in MVKDescriptorPool::reset
try:
    _herdado = int(_read(".herdado") or 0)
except ValueError:
    _herdado = 0
_tf = os.path.join(run, "tentativas.txt")
_rodada = open(_tf, "rb").read()[_herdado:].decode("utf-8", "replace") if os.path.exists(_tf) else ""
_crash = [b.strip() for b in re.split(r"(?m)^(?=## )", _rodada) if re.match(r"## [^\n]*: MUDOU: antes .*, com o patch crash", b)]
if _crash:
    _recusa += ("\n\nEarlier patches of this round gave a new crash in the game. Each one shows the verdict line with "
                "the crash, then the diff that the game ran. Before your blocks, under \"Why not the same crash:\", "
                "explain why your patch does not cause this crash:\n" + "\n\n".join(_crash[-3:]))
# the names that do not exist, found by the 8n of an earlier generator of this round (auto.sh gives its nomes.txt
# of build_names.py as SNX_REVISAO), kept in nomes-inexistentes.txt: auto.sh writes nomes.txt again after each build.
# On 2026-11-05 the 6 patches of a round called the same made-up nn_nvdrv_detail_INvDrvServices_new
_inex = [l for l in _read("nomes-inexistentes.txt").split("\n") if l.strip()]
_rev = os.environ.get("SNX_REVISAO", "")
if os.path.basename(_rev) == "nomes.txt" and os.path.exists(_rev):
    _new = [l for l in open(_rev, encoding="utf-8", errors="replace").read().split("\n")
            if re.match(r"- \S+ does not exist in the tree\.", l) and l not in _inex]
    if _new:
        with open(os.path.join(run, "nomes-inexistentes.txt"), "a", encoding="utf-8") as _f:
            _f.write("".join(l + "\n" for l in _new))
        _inex += _new
if _inex:
    _recusa += ("\n\nThese names do not exist in the runtime: %s. Earlier patches of this round used them, and the "
                "build failed. Do not use them. For each one, the names in the tree that look like it:\n%s"
                % (", ".join(dict.fromkeys(l.split()[1] for l in _inex)), "\n".join(_inex)))
# the objection of the plan reviewer 4v (2026-11-10: qwen3.8 wrote the format-0 fallback that the 4v had refused, and
# the 7c cost a round). plano-4c-objecoes.md lists each objection and how the revised plan answers it (plan.py). A
# valida-plan.txt that is not OK is an objection that no later review cleared (validate_step.py writes it again at the 4v2)
_obj4v = _read("plano-4c-objecoes.md")
_veredito = _read("valida-plan.txt")
if _obj4v:
    _recusa += ("\n\nThe plan reviewer (4v) objected to this plan. Do not repeat a step that it objected to. Your patch "
                "must answer each objection:\n" + _obj4v)
if _veredito and not _veredito.startswith("OK"):
    _recusa += "\n\nThe last verdict of the plan reviewer (4v) was not OK. Your patch must answer it:\n" + _veredito[:1200]
user += _recusa
# the size of the prompt and the code that it sends, for the line of this generator in relatorio.md (auto.sh reads
# prompt-gerador.txt). On 2026-11-06 three large models came back with no patch in 13 to 37 s, and nobody knew if
# they got the code of the 2 places of the plan. There is no tokenizer here: 4 characters count as one token
_fora = ["%s:%s-%s" % (x.get("file"), x["first"], x.get("last")) for x in (plan.get("places") or [])
         if isinstance(x, dict) and isinstance(x.get("first"), int)
         and not any(g[0] == x.get("file") and g[1] <= x["first"] and
                     (x["last"] if isinstance(x.get("last"), int) else x["first"]) <= g[2] for g in given)]
_info = "prompt de ~%d tokens (caracteres/4), codigo: %s" % (
    (len(SYSTEM) + len(user)) // 4, ", ".join("%s:%d-%d" % g for g in given) or "nenhum")
if _fora:
    _info += ". AVISO: lugar(es) do plano fora do prompt: %s" % ", ".join(_fora)
    print("gen_patch: AVISO: lugar(es) do plano fora do prompt: %s" % ", ".join(_fora), flush=True)
open(os.path.join(run, "prompt-gerador.txt"), "w", encoding="utf-8").write(_info + "\n")

if os.environ.get("SNX_GEN_RESPOSTA"):   # the self-test: an answer from a file, no model
    text = open(os.environ["SNX_GEN_RESPOSTA"], encoding="utf-8").read()
elif model.startswith(("opencode/", "opencode-go/", "openrouter/", "apinex/", "moonmath-zro/", "kilo-free/", "ovh-free/", "google/", "claude/")):
    # Fernando, 2026-10-30: the round after a failed round of the local models asks a free opencode model for the
    # patch. What leaves the machine, as in review_patch.py: the goal, the facts, the plan, the patches tried, the
    # measured values and the runtime source (a public repository). Only SNX_FILTRA_JOGO=1 removes the game log lines
    # and the disassembly (oc_user below). A game file never goes (Fernando, 2026-11-05)
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import oc

    def _no_log(t):
        return "\n".join(l for l in str(t).split("\n") if not re.match(r"\s*\[\s*\d+\.\d+\]", l))
    _plan = {k: plan.get(k) for k in ("hypothesis", "evidence", "places", "steps", "verify")} if plan else {}
    _oc_goal = {"aviso": "the warning \"%s\" must not show in the log" % goal_line,
                "fps": _fps_goal}.get(goal) or "the failure must go away"
    if goal == "fps":
        oc_user = ("Facts proved before:\n%s\n\nTHE GOAL: %s\n\nPlan (a hypothesis, not a fact), with the frame profile and the places:\n%s\n\n"
                   "Patches already tried, with the result (IGUAL means no gain, so do not try it again):\n%s\n\n"
                   "Values measured in this run:\n%s\n\n%s"
                   % (_no_log(facts) or "none", _oc_goal,
                      _no_log(json.dumps(_plan, ensure_ascii=False)) if _plan else "none", tried or "none",
                      _no_log(measured) or "none", "\n\n".join(parts)))
    else:
        oc_user = ("Facts proved before:\n%s\n\nTHE GOAL: %s\n\nPlan (a hypothesis, not a fact):\n%s\n\n"
                   "Patches already tried, with the result (IGUAL means the same failure, so do not try it again):\n%s\n\n"
                   "Values measured in this run:\n%s\n\n%s"
                   % (_no_log(facts) or "none", _oc_goal,
                      _no_log(json.dumps(_plan, ensure_ascii=False)) if _plan else "none", tried or "none",
                      _no_log(measured) or "none", "\n\n".join(parts)))
    if os.environ.get("SNX_REVISAO") and os.path.exists(os.environ["SNX_REVISAO"]):
        oc_user += "\n\nA reviewer found this problem in the last answer. Fix it:\n" + open(os.environ["SNX_REVISAO"]).read()
    oc_user += _recusa
    # the named model first, then the other free models: a free limit must not end the attempt
    if os.environ.get("SNX_FILTRA_JOGO") != "1" or os.environ.get("SNX_PASSO"):
        oc_user = user
    if model.startswith("claude/"):
        # level 3: the named Claude model first, then the other one
        _c = model[len("claude/"):]
        text, _who = oc.ask_claude(SYSTEM + "\n\n" + oc_user, [_c] + [m for m in oc.CLAUDE if m != _c])
        _who = _who and "claude/" + _who
    else:
        text, _who = oc.ask(SYSTEM + "\n\n" + oc_user, [model] + [m for m in oc.FREE if m != model], timeout=oc.orcamento_gerador())
    if not text:
        open(os.path.join(run, "patch-reply.md"), "w").write("no answer from %s\n" % model)
        sys.exit("gen_patch.py: no answer from %s" % model)
    # the model that answered goes into online-usados.txt, as for a local generator below: the reviewer of the round
    # (validate_step.py, USADOS) is never the author of the patch (2026-11-15: the reviewer levels are the generator levels)
    if _who:
        with open(os.path.join(run, "online-usados.txt"), "a", encoding="utf-8") as _f:
            _f.write(_who + "\n")
else:
    body = {"model": model, "stream": False, "think": "low" if model.startswith("gpt-oss") else False,
            "options": {"temperature": float(os.environ.get("SNX_TEMPERATURA", "0.2")), "num_ctx": 32768, "num_predict": 4096},
            "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": user}]}
    _mm = (sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))) or __import__("memoria_mac"))
    _motivo = None
    import oc
    # the free online models before a large local model (oc.online_primeiro, Fernando 2026-11-05). _call_again then
    # asks the model that answered
    # online-usados.txt: the online models that answered in this round, one for each line. A new generator skips them,
    # and a reviewer's retry (SNX_REVISAO) goes back to the last one (oc.online_primeiro, skip and primeiro)
    _usados_f = os.path.join(run, "online-usados.txt")
    try:
        _usados = open(_usados_f).read().split()
    except OSError:
        _usados = []
    # the local generators are in the file too (below), so the retry goes back to the last online or claude/ one, as before
    _usados_on = [u for u in _usados if u in oc.FREE or u.startswith("claude/")]
    if os.environ.get("SNX_REVISAO") and os.path.exists(os.environ["SNX_REVISAO"]):
        text, _who = oc.online_primeiro(model, SYSTEM, user, primeiro=_usados_on[-1] if _usados_on else None)
    else:
        text, _who = oc.online_primeiro(model, SYSTEM, user, skip=set(_usados))
    if text:
        with open(_usados_f, "a", encoding="utf-8") as _f:
            _f.write(_who + "\n")
        print("gen_patch: respondeu %s (online gratis), e o local %s nao rodou" % (_who, model), flush=True)
        model, _c = _who, ""
        oc_user = oc.sem_jogo(user) if os.environ.get("SNX_FILTRA_JOGO") == "1" else user
    elif not _mm.espera(body.get("model", ""), _mm.MAX_JANELAS):   # a large local model waits for memory
        _motivo = "sem memoria para o modelo local em 2 janelas"
    else:
        try:
            _out = oc.pede_local(body, oc.orcamento_opus())   # through oc.py, with a line in oc-chamadas.tsv (plan part A, item 11)
            text, _done = _out["message"]["content"], _out.get("done_reason")
            if not text.strip():
                _motivo = "o modelo local deu uma resposta vazia"
            else:
                # the local generator goes into online-usados.txt too (2026-11-15): the local reviewer of level 2
                # (validate_step.py, local_model) skips it, so that no local model reviews its own patch
                with open(_usados_f, "a", encoding="utf-8") as _f:
                    _f.write(model + "\n")
        except (OSError, ValueError, KeyError) as e:
            _motivo = "o modelo local falhou (%s)" % str(e)[:100]
    if _motivo:
        # M108, and the local model that fails (Fernando, 2026-11-04): the free opencode models, then Sonnet and Opus
        # (oc.ask_fora). _call_again then asks the same model
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import oc
        text, model = oc.ask_fora(SYSTEM + "\n\n" + user)
        if not text:
            open(os.path.join(run, "patch-reply.md"), "w").write("no answer from opencode or Opus\n")
            sys.exit("gen_patch.py: no answer from opencode or Opus")
        print("gen_patch: %s, respondeu %s" % (_motivo, model), flush=True)
        with open(_usados_f, "a", encoding="utf-8") as _f:   # the author of the patch, as above: never its reviewer
            _f.write(model + "\n")
        _c = model[len("claude/"):] if model.startswith("claude/") else ""
        oc_user = oc.sem_jogo(user) if os.environ.get("SNX_FILTRA_JOGO") == "1" and not model.startswith("claude/") else user


# Fernando, 2026-10-30: an answer with no diff that names a function or a macro outside the lines it got ("layout_for is
# outside lines 632 to 704") gets that code, and the same model answers one more time. On 2026-10-30 Opus found the
# mechanism of the game-A failure on the iPhone, and gave no diff only because layout_for was not in its input
def _call_again(extra, messages=None):
    """messages: the whole conversation for the local model, in place of the user text with extra."""
    if os.environ.get("SNX_GEN_RESPOSTA"):
        return ""
    if model.startswith("claude/"):
        t, _ = oc.ask_claude(SYSTEM + "\n\n" + oc_user + extra, [_c] + [m for m in oc.CLAUDE if m != _c])
        return t or ""
    # model in oc.FREE: an online model that answered first (groq/, tokenharbor/...) asks again online, not the local one
    if model in oc.FREE or model.startswith(("opencode/", "opencode-go/", "openrouter/", "apinex/", "moonmath-zro/", "kilo-free/", "ovh-free/", "google/")):
        t, _ = oc.ask(SYSTEM + "\n\n" + oc_user + extra, [model] + [m for m in oc.FREE if m != model], timeout=oc.orcamento_gerador())
        return t or ""
    b = dict(body)
    b["messages"] = messages or [{"role": "system", "content": SYSTEM}, {"role": "user", "content": user + extra}]
    (sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))) or __import__("memoria_mac")).espera(b.get("model", ""))   # a large local model waits for memory
    try:
        t = __import__("oc").pede_local(b, oc.orcamento_opus())["message"]["content"]   # through oc.py (plan part A, item 11)
        if t.strip():
            return t
    except (OSError, ValueError, KeyError) as e:
        print("gen_patch: o modelo local falhou de novo (%s)" % str(e)[:100], flush=True)
    # the local model failed: opencode, then Opus. Not "import oc" here: a local name oc made each oc. above in this
    # function an UnboundLocalError (2026-11-05, 6 feature steps of a night)
    t, _ = __import__("oc").ask_fora(SYSTEM + "\n\n" + user + extra)
    return t or ""


def _best_hit(hits):
    """Of the definitions of one name ("path:line:text"), the one in a file that the model got, else in the folder
    of such a file, else the first. git grep lists src/gui before src/nx: on 2026-11-05 the model asked for the
    bar_room of src/nx/gpu/vk/cmd.c and got the bar_room of the menu in src/gui/main.c, 3 times."""
    files = {g[0] for g in given}
    dirs = {os.path.dirname(f) for f in files}
    for want in (lambda p: p in files, lambda p: os.path.dirname(p) in dirs):
        for h in hits:
            if want(h.split(":", 1)[0]):
                return h
    return hits[0] if hits else None


def _code_it_asks_for(answer):
    """(path, first, last) for each function or macro that the answer names in backticks or as name(), whose
    definition is in src/ and outside the lines already given. At most 4, each at most 160 lines."""
    names = set(re.findall(r"`([A-game-A-z_][A-game-A-z0-9_]{2,})`", answer)) | set(re.findall(r"\b([a-z_][a-z0-9_]{3,})\(\)", answer))
    out = []
    for n in sorted(names):
        if n.isupper():
            pat = r"^#define %s([^A-game-A-z0-9_]|$)" % n   # git grep -E on macOS has no \\b
        else:
            pat = r"^(static |inline )*[A-game-A-z_][A-game-A-z0-9_ *]*[ *]%s\(" % n
        r = subprocess.run(["git", "-C", src, "grep", "-n", "-E", pat, "--", "src/"], capture_output=True, text=True)
        hits = [l for l in r.stdout.splitlines() if not l.rstrip().endswith(";")]
        hit = _best_hit(hits)
        if not hit:
            continue
        path, num, _ = hit.split(":", 2)
        num = int(num)
        if any(path == g[0] and g[1] <= num <= g[2] for g in given):
            continue
        body = open(os.path.join(src, path), encoding="utf-8", errors="replace").read().split("\n")
        if n.isupper():
            first, last = max(1, num - 8), min(len(body), num + 12)   # the macros around it too
        else:
            first = max(1, num - 4)
            last = next((k for k in range(num, min(len(body), num + 160) + 1) if body[k - 1].startswith("}")), num + 60)
        if not any(path == o[0] and o[1] <= num <= o[2] for o in out):
            out.append((path, first, min(last, len(body))))
    return out[:4]


from repair_diff import BLOCK, blocks_to_diff  # noqa: E402


def _diff_of(t):
    """(the diff of an answer, the reason why its blocks do not apply). The blocks of old and new text first, then a
    ```diff block with a hunk. A diff block with no hunk ("No diff" inside, 2026-10-29) is no patch."""
    err = ""
    try:
        d, _ = blocks_to_diff(t, src)
        if d:
            return d, ""
    except ValueError as ex:
        err = str(ex)
    m = re.search(r"```diff\n(.*?)```", t, re.S)
    return (m.group(1) if m and "@@" in m.group(1) else ""), err


# the token limit cut the answer of the local model, with no diff: one more call, for the assumptions and the diff only
if cut_with_no_diff(_done, bool(_diff_of(text)[0] or BLOCK.search(text))):
    print("the token limit cut the answer, with no diff: asking for the assumptions and the diff only", flush=True)
    _second = _call_again("", length_messages(SYSTEM, user, text))
    if _second:
        open(os.path.join(run, "patch-reply-1.md"), "w").write(text)   # the first answer, cut
        text = _second
if not _diff_of(text)[0] and not BLOCK.search(text):
    _more = _code_it_asks_for(text)
    if _more:
        _extra = []
        for path, first, last in _more:
            # not "body": that is the request that _call_again sends again (2026-11-04: dict(body) of the file's lines)
            _flines = open(os.path.join(src, path), encoding="utf-8", errors="replace").read().split("\n")
            _extra.append("File %s, lines %d to %d. Each line starts with its number:\n%s" % (
                path, first, last, "\n".join("%d: %s" % (i, _flines[i - 1]) for i in range(first, last + 1))))
        print("no diff, and the answer names code outside its lines: asking again with %s" %
              ", ".join("%s:%d-%d" % m for m in _more), flush=True)
        _second = _call_again("\n\nYour last answer gave no diff, because this code was not in the input. Here it "
                              "is. Answer again, and end with the blocks of old and new text:\n\n" + "\n\n".join(_extra))
        if _second:
            open(os.path.join(run, "patch-reply-1.md"), "w").write(text)   # the first answer, with no diff
            text = _second

raw, berr = _diff_of(text)
if not raw and berr:
    # a block whose OLD text is not in the file: the same model once more, with the reason
    print("the blocks do not apply (%s): asking again" % berr[:120], flush=True)
    _second = _call_again("\n\nYour blocks did not apply: %s\nCopy each OLD text exactly from the files above, without "
                          "the line-number prefixes, and give all the blocks again." % berr)
    if _second:
        open(os.path.join(run, "patch-reply-1.md"), "w").write(text)
        text = _second
        raw, berr = _diff_of(text)
if berr:
    print("BLOCKS: %s" % berr[:200])
open(os.path.join(run, "patch-reply.md"), "w").write(text)
def add_headers(diff):
    # Some models write "diff --git a/X b/X" and then the @@ hunks, with no ---/+++ lines. git apply needs them.
    out, lines = [], diff.split("\n")
    for i, line in enumerate(lines):
        out.append(line)
        g = re.match(r"diff --git a/(\S+) b/(\S+)$", line)
        if g and not (i + 1 < len(lines) and lines[i + 1].startswith(("---", "index ", "new file", "deleted file"))):
            out += ["--- a/" + g.group(1), "+++ b/" + g.group(2)]
    return "\n".join(out)


def changes_nothing(diff):
    # A diff whose removed lines are the same as its added lines applies, but changes nothing.
    rem = [l[1:] for l in diff.split("\n") if l.startswith("-") and not l.startswith("---")]
    add = [l[1:] for l in diff.split("\n") if l.startswith("+") and not l.startswith("+++")]
    return rem == add


if raw and changes_nothing(raw):
    open(os.path.join(run, "patch.diff.noop"), "w").write(add_headers(raw))
    if os.path.exists(os.path.join(run, "patch.diff")):
        os.rename(os.path.join(run, "patch.diff"), os.path.join(run, "patch.diff.old"))
    print("the diff changes nothing (patch.diff.noop)")
still_missing = missing_values() if inv else []
# the lock blocks only with no measure at all. With a measure, what is still unknown goes to the model (above), the
# model writes what it assumes, and the tester and the game run (etapas 8 and 9) judge the patch. A hard lock stopped
# every run on 2026-10-29: the return values of calls do not survive until the svcBreak
if raw and inv.get("values_needed") and not measured:
    # the lock: the investigation lists values that nobody measured, so no patch can know which path it changes.
    # On 2026-10-29, 4 of 10 generators wrote "no values were measured" and gave a diff all the same
    open(os.path.join(run, "patch.diff.blocked"), "w").write(add_headers(raw))
    if os.path.exists(os.path.join(run, "patch.diff")):
        os.rename(os.path.join(run, "patch.diff"), os.path.join(run, "patch.diff.old"))
    print("BLOCKED: the investigation needs values that nobody measured (%s). Measure them first (etapa 6). "
          "The model's diff is in patch.diff.blocked" % ", ".join((still_missing or inv["values_needed"])[:4]))
elif raw:
    diff = add_headers(raw)
    path = os.path.join(run, "patch.diff")
    open(path, "w").write(diff)
    # a broken diff (no line numbers, no ---, context that skips lines): rebuild it from the file (repair_diff.py).
    # A bare "@@" applies with no change at all (numstat 0 0, 2026-10-29): that counts as broken too
    ns = subprocess.run(["git", "-C", src, "apply", "--numstat", "--recount", path], capture_output=True, text=True)
    empty = not any(l.split()[:2] != ["0", "0"] for l in ns.stdout.splitlines() if l.strip())
    if empty or subprocess.run(["git", "-C", src, "apply", "--check", "--recount", path], capture_output=True).returncode:
        from repair_diff import repair  # noqa: E402
        fixed, notes = repair(diff, src)
        if fixed and not subprocess.run(["git", "-C", src, "apply", "--check", "-"], input=fixed.encode(),
                                        capture_output=True).returncode:
            open(os.path.join(run, "patch.diff.model"), "w").write(diff)
            open(path, "w").write(fixed)
            print("the model's diff did not apply: repaired from the file (%s)" % ("; ".join(notes) or "headers"))
    # still no line changed after the repair: no patch
    ns = subprocess.run(["git", "-C", src, "apply", "--numstat", "--recount", path], capture_output=True, text=True)
    if os.path.exists(path) and not any(l.split()[:2] != ["0", "0"] for l in ns.stdout.splitlines() if l.strip()):
        os.rename(path, os.path.join(run, "patch.diff.empty"))
        print("EMPTY: the diff changes no line, even after the repair (patch.diff.empty)")
    print("patch.diff written" if os.path.exists(path) else "no patch.diff")
    # a hunk far from each place of the plan, in a file of the plan: no patch (patch.diff.outside)
    _far = outside_hunks(open(path).read(), plan.get("places") or []) if os.path.exists(path) and plan else []
    if _far:
        os.rename(path, os.path.join(run, "patch.diff.outside"))
        print("OUTSIDE: a hunk is more than 10 lines from each place of the plan in its file: %s (patch.diff.outside)"
              % ", ".join("%s:%d, %d lines away" % x for x in _far))
    # the same change as an attempt of tentativas.txt is no new attempt: on 2026-10-29 a model sent back the diff that
    # had just given the same failure in the game, with the history in its prompt
    def changes(t):
        """What a diff really changes: its "-" lines that are not "+" lines, and the other way, without spaces. A
        context line given as both "-" and "+" (a "}" on 2026-10-29) does not count"""
        from collections import Counter
        lines = [l for l in t.split("\n") if l[:1] and l[:1] in "+-" and not l.startswith(("+++", "---"))
                 and not re.match(r"\s*(/\*|\*|//)", l[1:])]  # a comment changes no behavior
        minus = Counter(re.sub(r"\s+", "", l[1:]) for l in lines if l[0] == "-")
        plus = Counter(re.sub(r"\s+", "", l[1:]) for l in lines if l[0] == "+")
        return sorted(("-" + k) for k in (minus - plus).elements()) + sorted(("+" + k) for k in (plus - minus).elements())
    mine = changes(open(path).read()) if os.path.exists(path) else []
    for block in tried.split("\n## ")[0 if tried.startswith("## ") else 1:] if tried else []:
        # a patch that worked (MELHOROU, MUDOU) can come again: a new run starts from main without it (2026-10-30)
        if re.match(r"[^\n]*: (MELHOROU|MUDOU)", block):
            continue
        if mine and changes(block) == mine:
            os.rename(path, os.path.join(run, "patch.diff.repeat"))
            print("REPEAT: this diff is an attempt of tentativas.txt (patch.diff.repeat)")
            break
    # a patch that removes or edits the line that prints the goal warning only hides it. On 2026-10-29 the goal was an
    # "interpreted" MME macro: the interpreter runs it correctly, and a changed LOG_LIMIT would make the warning go
    if os.path.exists(path) and subprocess.run([sys.executable, "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                               "silences.py"), run, path]).returncode:
        os.rename(path, os.path.join(run, "patch.diff.silences"))
        print("SILENCES: the diff hides the goal warning (patch.diff.silences)")
else:
    if os.path.exists(os.path.join(run, "patch.diff")):
        os.rename(os.path.join(run, "patch.diff"), os.path.join(run, "patch.diff.old"))
    print("no diff in the answer")
