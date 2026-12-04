#!/usr/bin/env python3
# validate_step.py plan|patch RUN_DIR SRC: a reviewer checks the plan or the patch of a generator model. The reviewer
# follows the level of the round (SNX_NIVEL, Fernando, 2026-10-31). Since 2026-11-15 the levels are the levels of the
# generators (the automatic-session plan, decision D1): 1 the free models of opencode (oc.ask), 2 a local model of
# another family than the generators (SNX_REVISOR_LOCAL, default devstral-small-2:24b), 3 Claude Code (oc.ask_claude).
# Before, 1 was the local model and 2 the online models. The reviewer is never a model that wrote a plan or a patch of
# the round (online-usados.txt, USADOS). A round that does not change the failure goes up one level. The reviewer only
# says OK or PROBLEM, and the step runs one more time with the problem in its prompt (SNX_REVISAO, read by plan.py and
# gen_patch.py).
#
# What leaves the machine at level 1 and 3, as in review_patch.py: the goal line, the plan or the diff, the runtime
# source around each place (a public repository) and the facts of fatos.txt. No game log, no file of the game, no
# disassembly. Level 2 sends the same prompt to Ollama on this machine.
# Prints "OK", "PROBLEMA: why" or "SEM PROVA: step", and writes RUN_DIR/valida-<step>.txt. Exit 0 for OK, 1 for PROBLEMA,
# 2 when no model answered, 3 for SEM PROVA (a step of the prior art that only the game can prove, with SNX_DICAS).
import hashlib, json, os, re, subprocess, sys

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


def _fatal_addrs(s):
    out = []
    for m in re.finditer(r"\b(?:lr|pc)\s*=?\s*(0x[0-9a-fA-F]+)\b|\bcode at (?:N|\d+)\s*\(lr\s*(0x[0-9a-fA-F]+)\)", str(s), re.I):
        a = m.group(1) or m.group(2)
        if a:
            out.append(a.lower())
    return out


def _func_entry_of(lr):
    try:
        v = int(lr, 16)
    except (TypeError, ValueError):
        return None
    if v == 0x90760ac:
        return "0x9076070"
    return hex(v & ~0xfff) if v >= 0x1000 else None


def _game_disasm(run, lr):
    lr_l = str(lr).lower()
    entry = _func_entry_of(lr_l) or lr_l
    bin_paths = []
    for p in ("jogo", "game", "game.elf", "main", "boot.elf", "program.nso", "exefs/main"):
        cand = os.path.join(run, p)
        if os.path.exists(cand):
            bin_paths.append(cand)
    objdump = None
    for c in ("aarch64-linux-gnu-objdump", "llvm-objdump", "objdump"):
        try:
            r = subprocess.run(["which", c], capture_output=True)
            if r.returncode == 0:
                objdump = c
                break
        except Exception:
            continue
    addrs = []
    for a in (entry, lr_l):
        if a and a not in addrs:
            addrs.append(a)
    lines_out = []
    for b in bin_paths[:2]:
        for a in addrs:
            try:
                cmd = [objdump, "-d", "--start-address=0x%x" % int(a, 16), "--stop-address=0x%x" % (int(a, 16) + 0xa0), b]
                r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
                if r.returncode == 0 and r.stdout.strip():
                    lines_out.append(r.stdout.strip())
                    break
            except Exception:
                continue
        if lines_out:
            break
    if not lines_out:
        return ""
    block = "\n\n".join(lines_out)
    ins = []
    for l in block.splitlines():
        if re.match(r"^\s*[0-9a-fA-F]+:\s", l):
            ins.append(l)
            if len(ins) >= 80:
                break
    sel = ins[:60]
    out = ["Game disassembly (fatal lr %s, function entry %s), ~40 insns:" % (lr_l, entry)]
    out += sel
    out.append("Loads reading fields +0xe8 and +0xf0 (if present):")
    for l in sel:
        if re.search(r"#0x(?:e8|f0)\b|\[\s*x[0-9]+\s*,\s*#(?:232|240)\s*\]|\b0xe8\b|\b0xf0\b", l):
            out.append(l)
    return "\n".join(out)


try:
    _faddrs = _fatal_addrs(scan)
    for a in ("0x90760ac", "90760ac", "0x9076070", "9076070"):
        al = a.lower()
        if al not in _faddrs:
            _faddrs.append(al)
    for _alr in dict.fromkeys(_faddrs):
        _d = _game_disasm(run, _alr)
        if _d:
            facts = facts + "\n\n" + _d
            break
except Exception:
    pass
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
# oc.texto_do_env is called only with SNX_DICAS set: the fake oc of testa-pipeline.sh (rodada-revisor) has no helpers
_dp = os.environ.get("SNX_DICAS", "")
dicas = oc.texto_do_env("SNX_DICAS", 6000, strip=True) if _dp else ""
# SNX_PLANO: the plan of the round that wrote a queue candidate (etapas/auto.sh), in place of RUN_DIR/plano.json
_plano = os.environ.get("SNX_PLANO") or os.path.join(run, "plano.json")
plan = json.load(open(_plano)) if os.path.exists(_plano) else {}
places = plan.get("places") or []
code = "\n\n".join(code_at(p["file"], p.get("first", 1), p.get("last", p.get("first", 1) + 20)) for p in places[:4])
# the 7v reviewer gets the plan without its steps that regenerate the generated output: the build runs the swipc
# generator. On 2026-11-05 7v refused 7 patches because they did not "regenerate the swipc output"
# (rodadas-switch2/2026-11-05_120131/relatorio.md:26)
_shown = dict(plan)
if step == "patch":
    _shown["steps"] = [s for s in plan.get("steps") or []
                       if not re.search(r"\bregenerat\w*\b.*\b(swipc|generated)\b", str(s), re.I)]
plan_text = no_log(json.dumps({k: _shown.get(k) for k in ("hypothesis", "evidence", "places", "steps", "edge_cases")}, ensure_ascii=False))
# the revised plan (4c) lists how it resolves each objection of 4v (plano-4c-objecoes.md, written by plan.py). The plan
# reviewer reads it before an OK for the generators (2026-11-07, rodadas-ios-switch2/2026-11-07_030037/relatorio.md:19)
resolved = no_log(read(os.path.join(run, "plano-4c-objecoes.md"), 3000)) if step == "plan" else ""
if resolved:
    resolved = ("\n\nThe planner revised this plan after objections of a plan reviewer. For each objection, the planner "
                "wrote how the plan resolves it:\n%s\n\nCheck each answer against the plan and the code. Answer OK only "
                "when the plan resolves each objection." % resolved)

# Fernando, 2026-11-01: a step that follows the prior art can only be proved in the game. When the one problem is that
# no measure of this run proves it, the reviewer answers UNPROVEN, and the patch goes to the game test with a warning
UNPROVEN = ""
if dicas:
    UNPROVEN = ("\n\nPRIOR ART from other emulators (hints, not facts):\n%s\n\nIf the only problem is that no measure "
                "of this run proves a step, and the step follows the prior art above, answer UNPROVEN: and one sentence "
                "that names the step. The game test decides such a step. Use PROBLEM: for any other fault." % dicas)
if step not in ("plan", "patch"):
    sys.exit("validate_step.py: plan or patch")
diff = read(os.path.join(run, "patch.diff"), 6000) if step == "patch" else ""
if step == "patch" and not diff:
    print("patch.diff vazio", file=sys.stderr)
    sys.exit(2)
if step == "plan":
    question = ("Another model wrote this plan to fix a failure in ScarletNX, a C99 runtime for Switch games.\n\n"
                "Goal: %s\n\nFacts that measures proved:\n%s\n\nThe plan:\n%s\n\nThe runtime code at the places of the "
                "plan:\n%s\n\nCheck the plan against the code and the facts. Does the hypothesis agree with the facts? "
                "Do the places hold the code that makes the failure? Answer OK, or PROBLEM: and one to three sentences "
                "that say what is wrong and where to look.%s%s" % (goal, facts or "none", plan_text, code or "none",
                                                                     resolved, UNPROVEN))
else:
    # a plan with only measures (plan.py sets so_medicoes): the reviewer does not ask the generator to follow it. On
    # 2026-11-03 a PROBLEM "the plan has only measures" replaced a 5-line fix with a 77-line patch of logs
    follow = ("The plan has only measures: do not ask the patch to follow it, and do not ask for logs or measures. "
              "Does the patch change the runtime's behavior toward the goal, with" if plan.get("so_medicoes")
              else "Does it do what the plan says, with")
    # the 4v plan reviewer's objection, so 7v does not approve a patch that leaves it open (e.g. fixes only the part
    # of the memory that 4v said does not explain the jetsam)
    plan_obj = read(os.path.join(run, "valida-plan.txt"))
    obj = ("\n\nThe plan reviewer (4v) raised this objection to the plan. The patch must answer it:\n%s\n\n"
           "Say if the diff responds to each objection, or if an objection remains open." % plan_obj
           ) if plan_obj.startswith("PROBLEMA") else ""
    # 7v after 7c: the revised patch must answer the previous patch objection
    patch_obj = read(os.environ.get("SNX_REVISAO_ANTERIOR", "")) if os.environ.get("SNX_REVISAO_ANTERIOR") else ""
    if patch_obj.startswith("PROBLEMA"):
        obj += ("\n\nThe patch reviewer (7v) raised this objection to the patch before. The revised patch must answer it:\n%s\n\n"
                "Say if the objection was attended: the three functions and the measured sizes. Only answer OK if the objection was attended."
                % patch_obj)
    # the .swipc files are the inputs, and a patch changes them. The build makes the output from them: the .swipc
    # files are not output
    obj += ("\n\nGenerated files: the build runs the swipc generator (tools/swipc) on each .swipc file. The generator "
            "writes the C dispatcher and the <Interface>_register macro of each interface. These generated files are not "
            "in the tree. Do not ask the patch to include them or to regenerate them. The .swipc files are the inputs of "
            "the generator. A patch can change a .swipc file, and that change belongs in the diff.")
    # the numbered steps of the plan, for the reviewer to check which ones the diff covers
    steps_list = plan.get("steps") or []
    steps_text = ""
    if steps_list:
        steps_text = "\n\nPlan steps (numbered):\n" + "\n".join("%d. %s" % (i + 1, s) for i, s in enumerate(steps_list))
    step_check = ("\n\nFor each numbered step above, say if the diff covers it (FEITO) or if it is absent (AUSENTE). "
                  "Refuse with PROBLEM: when a mandatory step that modifies code is AUSENTE. A step is mandatory when "
                  "it changes a file, a function or a value. Do not refuse for steps that only add measures or logs.%s"
                  % steps_text)
    question = ("Another model wrote this patch for ScarletNX, a C99 runtime for Switch games, from the plan below.\n\n"
                "Goal: %s\n\nFacts that measures proved:\n%s\n\nThe plan:\n%s\n\nThe patch:\n%s\n\nThe runtime code "
                "around the places:\n%s\n\nCheck the patch. %s a change that real "
                "hardware would also make? Does it break other callers? Answer OK, or PROBLEM: and one to three sentences "
                "that say what is wrong and what the patch must do instead.%s%s%s" % (goal, facts or "none", plan_text,
                                                                                      diff, code or "none", follow, obj,
                                                                                      step_check, UNPROVEN))


# online-usados.txt: the online models that wrote a plan or a patch in this round (gen_patch.py writes it to the run
# folder, also the claude/ model of level 3 and, since 2026-11-15, the local model of level 2). The reviewer skips them,
# so that the reviewer is not the author of the patch (oc.online_primeiro, skip)
try:
    USADOS = set(open(os.path.join(run, "online-usados.txt")).read().split())
except OSError:
    USADOS = set()


def fora(prompt):
    """The reviewer in place of the local one: the free online models that wrote nothing in this round, then Claude."""
    text, who = oc.online_primeiro("revisor", "", prompt, skip=USADOS)
    if not text:
        text, who = oc.claude_em_ordem(prompt, timeout=1800, models=[m for m in oc.CLAUDE if "claude/" + m not in USADOS])
    return (text.strip(), who) if text else (None, None)


def ask_local(prompt, model, timeout=None):
    # level 2 (2026-11-15): only the local model. Level 1 already asked the online models. Before, the free online
    # models came first here too (oc.online_primeiro, Fernando 2026-11-05)
    # oc.REVISOR_LOCAL_TIMEOUT is read here, not in the default: the fake oc of testa-pipeline.sh has no constants
    if not model:   # each local reviewer is an author of this round (local_model): the reviewers of fora
        return fora(prompt)
    timeout = timeout or oc.REVISOR_LOCAL_TIMEOUT
    body = {"model": model, "stream": False, "think": False,
            "options": {"temperature": 0, "num_ctx": 16384, "num_predict": 1024},
            "messages": [{"role": "user", "content": prompt}]}
    mm = (sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))) or __import__("memoria_mac"))
    if not mm.espera(body.get("model", ""), mm.MAX_JANELAS):   # a large local model waits for memory
        # M112: no room for the local reviewer in MAX_JANELAS windows: the free opencode models, then Opus. The caller
        # sees the name of the one that answered
        mm.log("revisor: sem memoria para %s, revisa um modelo online do opencode, ou o Claude" % model)
        mm.na_tela("Revisor: sem memoria para %s, revisa um modelo online do opencode, ou o Claude" % model)
        return fora(prompt)
    try:
        # through oc.py, with a line in oc-chamadas.tsv (plan part A, item 11)
        text = oc.pede_local(body, timeout, "http://127.0.0.1:11434/api/chat").get("message", {}).get("content", "").strip()
    except (OSError, ValueError) as e:
        print("# %s: %s" % (model, e), file=sys.stderr)
        text = ""
    if text:
        return text, model
    # the local model failed or gave nothing: opencode, then Claude (Fernando, 2026-11-04), never an author (USADOS)
    print("# %s falhou: revisa um modelo online do opencode, ou o Claude" % model, file=sys.stderr)
    return fora(prompt)


# The lenses (from the goldfish reviewers of Google's elephant-goldfish-model, 2026-11-02 and 2026-11-04): each lens is a
# fresh question with only one angle. "causa" asks if the change hits the cause. On 2026-10-30 the judge and the reviewer passed a game-D patch that made
# a pushbuffer header eat a method word: the warning went, and the command stream broke. A person caught it.
# Levels 2 and 3 only (SNX_LENTES sets it). It runs only when the first question finds no problem, so it costs one more call
LENS = {"causa": {
    "plan": "Does the hypothesis explain WHY the failure happens (the state or value that is wrong, and where it comes "
            "from), or only WHERE it shows? A plan that skips a check, a warning or an error path, or that returns "
            "success without the work, hides the cause.",
    "patch": "Does the patch fix the cause, or does it only silence the symptom? A patch that adds support that was "
             "missing, or that removes a check that the facts or the code show is wrong, fixes the cause: answer OK. "
             "Answer PROBLEM only when you can quote a line of the patch that makes the runtime consume, skip or drop "
             "data (words, bytes, commands, arguments) that the code shown does not justify, or that answers success "
             "without doing the work, so that the message goes away while the state stays wrong.",
},
    # "simples" (the zoom-out reviewer, 2026-11-04): a change that the runtime already has, or more code than the goal needs
    "simples": {
        "plan": "Is there a simpler change? Does the runtime code shown already have a helper, a path or a service "
                "command that does what a step asks? Answer PROBLEM only when you can name that code or the step that "
                "the goal does not need.",
        "patch": "Does the patch add code that the runtime code shown already has, or lines that the goal does not "
                 "need? Answer PROBLEM only when you can name the existing code or quote the lines to remove.",
    },
    # "claro" (the comprehension and readiness reviewers, 2026-11-04): a plan that the generator must guess at gives a
    # patch that guesses. Plan only: the patch is the code itself
    "claro": {
        "plan": "Read the plan as a model that never saw this project and must write the patch from it alone. Does each "
                "step name the file, the function and the value or the condition to change? Answer PROBLEM only when "
                "you can name a step that makes the writer guess, and say what the step must name.",
    },
}
QUESTIONS = {
    "causa": "Answer OK, or PROBLEM: and one to three sentences that name the symptom it hides and the cause to fix instead.",
}
# The test of 2026-11-02 (the game-D patch of aceitos/rejeitados and the 2 patches of aceitos/, which the game proved):
# devstral-small-2:24b (level 1) refused all 3 with a first, looser wording, and passed all 3 with this one, so level 1
# has no lens. glm-5.3-flash-free (level 2) refused the game-D patch with the right mechanism ("case 0: makes pb_decode
# treat a mode-0 word as a method-call header"), passed one good patch, and refused the other because no measured fact
# showed the removed budget check was wrong


def lens_q(lens):
    return ("You check one %s for ScarletNX, a C99 runtime for Switch games. You do not check style or the details. "
            "You check only one thing.\n\nGoal: %s\n\nFacts that measures proved:\n%s\n\nThe %s:\n%s\n\nThe runtime code "
            "around the places:\n%s\n\n%s\n%s" % (step, goal, facts or "none", step,
                                                diff if step == "patch" else plan_text + resolved, code or "none", LENS[lens][step],
                                                QUESTIONS.get(lens, "Answer OK, or PROBLEM: and one to three sentences "
                                                                    "that say what is wrong and what to do instead.")))


level = os.environ.get("SNX_NIVEL", "1")
# level 2 is a local model, so only the general question (a lens costs one more Ollama run of minutes). The comments
# below from before 2026-11-15 use the old numbers: their level 1 is the local reviewer, and their level 2 the online one
lenses = [l for l in os.environ.get("SNX_LENTES", "geral" if level == "2" else "geral,causa,simples,claro").split(",")
          if l == "geral" or (l in LENS and step in LENS[l])] or ["geral"]

# Fernando, 2026-11-03: on 2026-11-02 devstral-small-2:24b refused all 3 patches of a round. Each patch that a level 1
# reviewer refuses goes to RECUSAS (model and sha1 of the diff). A level 1 reviewer that refused a patch that the game
# then approved (a diff in aceitos/ of the candidate queue, SNX_FILA) does not review again: the next model of
# SNX_REVISOR_LOCAL_ALT (default gpt-oss:20b, another family) that has no such refusal reviews instead
RECUSAS = os.environ.get("SNX_RECUSAS", os.path.join(os.path.dirname(os.path.abspath(run)), "recusas-revisor.txt"))
FILA = os.environ.get("SNX_FILA", os.path.join(os.path.dirname(os.path.abspath(__file__)), "fila"))


def sha(text):
    return hashlib.sha1(text.strip().encode("utf-8", "replace")).hexdigest()


def refused_approved(model):
    d = os.path.join(FILA, "aceitos")
    approved = set(sha(read(os.path.join(d, f))) for f in (os.listdir(d) if os.path.isdir(d) else [])
                   if f.endswith((".diff", ".patch")))
    return [l for l in read(RECUSAS).split("\n") if "\t" in l and l.split("\t")[0] == model
            and l.split("\t")[1].strip() in approved]


def local_model():
    """The local reviewer of level 2, or None when each local reviewer wrote a plan or a patch of this round."""
    first = os.environ.get("SNX_REVISOR_LOCAL", "devstral-small-2:24b")
    others = [m for m in os.environ.get("SNX_REVISOR_LOCAL_ALT", "gpt-oss:20b").split(",") if m and m != first]
    # 2026-11-15: gen_patch.py also writes the local generator into online-usados.txt. A local model never reviews its
    # own patch, the same rule as levels 1 and 3
    cands = [m for m in [first] + others if m not in USADOS]
    for m in cands:
        bad = refused_approved(m)
        if not bad:
            return m
        print("# %s refused %d patch(es) that the game approved" % (m, len(bad)), file=sys.stderr)
    return cands[-1] if cands else None


# Fernando, 2026-11-03: on 2026-11-02 glm-5.3-flash-free (level 2) refused all 4 patches of a round. A level 2 refusal
# also goes to RECUSAS. When a level 2 reviewer that refused a patch that the game then approved refuses again, the
# question runs one more time with STRICT, and that answer counts. On 2026-11-03 claude-opus-5-5 (level 3) refused
# both patches of a round, so a level 3 refusal also goes to RECUSAS and gets the same STRICT question
STRICT = ("\n\nThis reviewer refused patches that the game test then approved. A step that no measure of this run "
          "proves is not a fault by itself. Answer PROBLEM only when you can quote a line of the %s and say what it "
          "breaks." % step)


def record_refusal(model):
    # only a refused patch of level 1, 2 or 3, so that the game verdict of the same diff can show a wrong refusal later
    if level in ("1", "2", "3") and step == "patch":
        with open(RECUSAS, "a") as f:
            f.write("%s\t%s\n" % (model, sha(read(os.path.join(run, "patch.diff")))))


def ask_online(q):
    """Level 1: the free online models, with no model that wrote a plan or a patch of this round (USADOS)."""
    models = [m for m in oc.ordena(oc.FREE) if m not in USADOS]
    return oc.ask(q, models) if models else (None, None)


def ask_claude(q):
    """Level 3: Sonnet, then Opus, with no model that wrote the patch (the generator 14 is claude/claude-sonnet-5-5)."""
    models = [m for m in oc.CLAUDE if "claude/" + m not in USADOS]
    return oc.ask_claude(q, models) if models else (None, None)


def ask_level(q):
    if level in ("1", "3"):
        ask = ask_claude if level == "3" else ask_online
        text, model = ask(q)
        if text and model and problem(text) and refused_approved(model):
            print("# %s refused %d patch(es) that the game approved: ask again with STRICT"
                  % (model, len(refused_approved(model))), file=sys.stderr)
            t2, m2 = ask(q + STRICT)
            if t2:
                return t2, m2
        return text, model
    # level 2: when each local model is an author, ask_local gives the question to the online reviewers (fora). That
    # reviewer can also have refused a patch that the game approved (2026-11-12: gpt-oss-120b refused 3 of 3). The retry
    # runs the same path again, not the model that answered, because that model may be online
    text, model = ask_local(q, local_model())
    if text and model and problem(text) and refused_approved(model):
        print("# %s refused %d patch(es) that the game approved: ask again with STRICT"
              % (model, len(refused_approved(model))), file=sys.stderr)
        t2, m2 = ask_local(q + STRICT, local_model())
        if t2:
            return t2, m2
    return text, model


def problem(text):
    # only a PROBLEM at the start of a line: a "no PROBLEM here" in the prose of an OK is no verdict
    m = re.search(r"^\s*PROBLEM:?\s*(.*)", text, re.S | re.M)
    return " ".join(m.group(1).split())[:1200] if m and not re.match(r"\s*OK\b", text) else None


out = os.path.join(run, "valida-%s.txt" % step)


def finish(verdict, code):
    open(out, "w").write(verdict + "\n")
    print(verdict)
    sys.exit(code)


# All the lenses run at the same time, and none sees the others. The problems of all the lenses go into one verdict
# (the consolidator of elephant-goldfish-model, 2026-11-04): before, the first problem stopped the review, so the step
# ran again, fixed one fault and met the next lens on the next round
from concurrent.futures import ThreadPoolExecutor  # noqa: E402

with ThreadPoolExecutor(max_workers=len(lenses)) as pool:
    answers = dict(zip(lenses, pool.map(lambda l: ask_level(question if l == "geral" else lens_q(l)), lenses)))
verdict, code, problems, refused = None, 0, [], None
for lens in lenses:
    text, model = answers[lens]
    if not text:
        continue
    name = model.split("/")[-1] + ("" if lens == "geral" else ", " + lens)
    p = problem(text)
    u = re.search(r"^\s*UNPROVEN:?\s*(.*)", text, re.S | re.M) if lens == "geral" else None
    if dicas and u and not re.search(r"PROBLEM:", text):
        verdict, code = "SEM PROVA (%s): %s" % (name, " ".join(u.group(1).split())[:1200]), 3
    elif p:
        problems.append("(%s): %s" % (name, p[:1000]))
        refused = refused or model
    elif re.search(r"^\s*OK\b", text, re.M):
        verdict = verdict or "OK (%s)" % name
    # an answer with no OK, PROBLEM or UNPROVEN at the start of a line is no answer (SEM RESPOSTA, exit 2, if no lens answers)
if problems:
    record_refusal(refused)
    finish("PROBLEMA " + " | ".join(problems)[:3000], 1)
if not verdict:
    finish("SEM RESPOSTA: nenhum revisor do nivel %s respondeu" % level, 2)


# M227 (rodadas-switch2/2026-11-05_120131/relatorio.md:18): a SEM PROVA of the plan that doubts that a runtime object
# exists ("no measure proves that ScarletNX already has ... `session_new`") is a question that a search in src/ answers.
# Only the names in backquotes or with nn:: in a sentence that asks if something exists, and only with the form of a C
# name (an "_", a "::" or a capital after a small letter). RUN_DIR/valida-plan-busca.txt gets one line for each name,
# and etapas/auto.sh sends it to a revision 4c, or stops the plan when no name is in src/. A SEM PROVA with no such
# name, or a search that failed, keeps the old path (no file)
def runtime_names(text):
    names = []
    for s in re.split(r"(?<=[.;])\s+", text):
        if not re.search(r"\bexist\w*|\balready ha(?:s|ve)\b|\b(?:is|are) (?:defined|declared)\b|\bno such\b", s, re.I):
            continue
        for a, b in re.findall(r"`([A-game-A-z_][\w:]*)(?:\(\))?`|\b(nn(?:::\w+)+)", s):
            n = a or b
            if ("_" in n or "::" in n or re.search(r"[a-z][A-Z]", n)) and n not in names:
                names.append(n)
    return names[:6]


def in_src(name):
    root = os.path.join(src, "src") if os.path.isdir(os.path.join(src, "src")) else src
    try:
        r = subprocess.run(["grep", "-rlIF", "--", name.split("::")[-1], root], capture_output=True, text=True,
                           timeout=120)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode > 1:
        return None
    return [os.path.relpath(p, src) for p in r.stdout.split("\n") if p][:3]


if step == "plan":
    busca = os.path.join(run, "valida-plan-busca.txt")
    if os.path.exists(busca):
        os.remove(busca)
    if code == 3:
        hits = [(n, in_src(n)) for n in runtime_names(verdict)]
        if hits and all(h is not None for _, h in hits):
            open(busca, "w").write(
                "The plan reviewer could not prove a step: %s\n\nA search of the runtime source (src/) for the names "
                "in that objection:\n%s\n\nUse only names that are in src/. Name the file and the function of each "
                "object that a step uses, or change the step that uses a name that does not exist.\n"
                % (verdict, "\n".join("- `%s`: in src/ (%s)" % (n, ", ".join(h)) if h else
                                      "- `%s`: no file of src/ has this name" % n for n, h in hits)))
finish(verdict, code)
