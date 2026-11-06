#!/usr/bin/env python3
# feature.py: the feature mode of the rounds (2026-11-03). A night of rounds did not get a game past its first cutscene
# on the iPhone: the game needs about 4 GiB, and the iOS limit is about 4 GiB. Small patches cannot fix that. A feature
# of features/<CATEGORY>.txt can: Opus writes a design of small steps (one file, about 40 lines and a check each), the
# generators write one step at a time, and the game runs at the end (rodada_feature in snx-etapas.sh).
# The state of each feature is in features/estado/<issue>.md, and the sum of its steps in <issue>.diff, so that the next
# round or pass continues it.
# Commands:
#   proxima CAT                  the issue of the first feature of features/CAT.txt that is not done
#   desenho ISSUE CAT RUN SRC    Opus writes the design, when the state has none. Then 3 EGM reviewers read it, and
#                                Opus writes it again once (review)
#   passo ISSUE SRC              the next step, "N|FILE|SPEC|CHECK" (SPEC for gen_patch.py), nothing at the end
#   prompt ISSUE N [ERRO]        the text of step N for gen_patch.py (SNX_PASSO), with the error of the last try
#   marca ISSUE ok N MODEL | falhou N TEXT | lab N EXCEPTION | jogo VERDICT    one line in the history, and the state
# Env: SNX_FEATURE_MODELO (claude/claude-opus-5-5), SNX_FEATURE_RESPOSTA (a file with a design, in place of the model).
import datetime, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
EST = os.path.join(HERE, "features", "estado")
MAX_FALHAS = 3          # rounds with the same step failing: then the feature stops for a person
MAX_JOGO = 2            # ends with no verdict of the game
# the reviewers of a new design: the EGM agent prompts, always Opus, never a local model. Step 6 of #731 changed the
# parameters of tex_create and left the call at texture.c:1400 for a later step, and the feature stopped after 3 rounds
# of "too few arguments" (2026-11-03). A reviewer with no context reads only the design and the code that it names
REVISORES = ("implementation_readiness", "codebase_details", "design_critic")
REVISOR_MODELO = "claude/claude-opus-5-5"
REVISOR_DIR = os.path.expanduser("~/.claude/plugins/marketplaces/egm/agents")
FIELD = re.compile(r"^- ([a-z][a-z ]*): (.*)$")
STEP = re.compile(r"^STEP (\d+)\b.*$", re.M)


def features(cat):
    out = []
    for line in open(os.path.join(HERE, "features", cat + ".txt"), encoding="utf-8"):
        parts = [p.strip() for p in line.split("|")]
        if line.startswith("#") or len(parts) < 3 or not parts[0].isdigit():
            continue
        out.append({"issue": parts[0], "title": parts[1], "desc": " | ".join(parts[2:])})
    return out


def path(issue):
    return os.path.join(EST, "%s.md" % issue)


def load(issue):
    """{"fields": {name: value}, "design": text, "history": [lines]} of the state file, or None."""
    if not os.path.exists(path(issue)):
        return None
    st = {"fields": {}, "design": "", "history": [], "head": ""}
    part = "fields"
    for line in open(path(issue), encoding="utf-8").read().split("\n"):
        if line.startswith("# "):
            st["head"] = line
        elif line == "## desenho":
            part = "design"
        elif line == "## historico":
            part = "history"
        elif part == "fields" and (m := FIELD.match(line)):
            st["fields"][m.group(1)] = m.group(2)
        elif part == "design":
            st["design"] += line + "\n"
        elif part == "history" and line.strip():
            st["history"].append(line)
    st["design"] = st["design"].strip()
    return st


def save(issue, st, note=None):
    if note:
        st["history"].append("- %s %s" % (datetime.datetime.now().strftime("%Y-%m-%d %H:%M"), " ".join(note.split())[:400]))
    os.makedirs(EST, exist_ok=True)
    text = st["head"] + "\n\n" + "".join("- %s: %s\n" % kv for kv in st["fields"].items())
    text += "\n## desenho\n\n%s\n\n## historico\n\n%s\n" % (st["design"] or "(nenhum ainda)", "\n".join(st["history"]))
    tmp = path(issue) + ".tmp"
    open(tmp, "w", encoding="utf-8").write(text)
    os.replace(tmp, path(issue))


def steps(design):
    """[{"n", "title", "file", "where", "change", "check"}] of a design text."""
    out = []
    marks = list(STEP.finditer(design))
    for i, m in enumerate(marks):
        body = design[m.end():marks[i + 1].start() if i + 1 < len(marks) else len(design)]
        st, key = {"n": int(m.group(1)), "title": m.group(0)}, None
        for line in body.split("\n"):
            f = re.match(r"^\s*(file|where|change|check):\s*(.*)$", line, re.I)
            if f:
                key = f.group(1).lower()
                st[key] = f.group(2).strip()
            elif key == "change" and line.strip():
                st[key] += "\n" + line.rstrip()
        st["file"] = st.get("file", "").strip("`").strip()
        out.append(st)
    return out


def problems(design, src):
    sts = steps(design)
    if not sts:
        return ["the design has no STEP"]
    out = []
    for k, s in enumerate(sts, 1):
        if s["n"] != k:
            out.append("the steps are not numbered 1, 2, 3 in order")
        if not s.get("file") or not s.get("check") or not s.get("change"):
            out.append("step %d has no file, change or check" % k)
        elif not os.path.isfile(os.path.join(src, s["file"])) and not (
                s.get("where", "").lower().startswith("new file") and s["file"].startswith(("src/", "tests/"))):
            out.append("step %d: %s is not a file of the tree (a new file says \"where: new file\")" % (k, s["file"]))
    if len(sts) > 12:
        out.append("the design has %d steps, more than 12" % len(sts))
    return list(dict.fromkeys(out))


def ask(system, user):
    if os.environ.get("SNX_FEATURE_RESPOSTA"):
        return open(os.environ["SNX_FEATURE_RESPOSTA"], encoding="utf-8").read()
    import oc
    return oc.chat(os.environ.get("SNX_FEATURE_MODELO", "claude/claude-opus-5-5"), system, user, timeout=1800)


SYSTEM = """You design a change to ScarletNX, a recompiler and runtime for Switch games, in strict C99 (Clang only).
A game dies on an iPhone because it needs more memory than iOS gives. Small patches did not fix it. You design one
feature that makes the runtime take less memory. Rules of the project: no delays, no retries, no special case for a
title ID. GPU work stays on the GPU. Code for tests stays in tests/. A new file starts with the two lines
"/* SPDX-License-Identifier: GPL-3.0-or-later" and "   Copyright 2026 the ScarletNX contributors */". A new setting
goes in src/nx/runtime/settings.txt (the build generates snx_settings.h from it)."""

FORMAT = """Split the feature into steps, in order. Each step changes one file, with at most about 40 lines, and has a
check. The check is "ctest NAME" (a test of tests/ that the step makes pass, a regular expression for ctest -R) or
"compile". Each step must compile and pass its check on top of the steps before it. The game runs only at the end.
A step that changes the parameters of a function also changes each call of that function in the same file, so that the
step compiles alone. A call in another file goes in the same step only if the step names that file too.
Write each step in this form, and nothing after the last step:
STEP 1: a short title
file: path/of/the/file.c
where: a function name or a short text that is in the file now, or "new file"
change: what to change, so that a small model can write it from this text and the code of the file
check: ctest NAME, or compile"""


def review(issue, text, src):
    """[(reviewer, findings)] of the 3 reviewers, in parallel, also in features/estado/<issue>-revisao.md."""
    import concurrent.futures
    import oc
    code, total = "", 0
    for p in dict.fromkeys(s["file"] for s in steps(text)):
        if not os.path.isfile(os.path.join(src, p)):
            continue
        lines = open(os.path.join(src, p), encoding="utf-8", errors="replace").read().split("\n")[:3000]
        if total + len(lines) > 12000:
            break
        total += len(lines)
        code += "\n=== %s (%d lines)\n%s\n" % (p, len(lines), "\n".join(lines))
    user = ("A design of a feature for ScarletNX, a recompiler and runtime for Switch games, in strict C99 (Clang only). "
            "Small models write it one step at a time, and each step must compile and pass its check alone. You have no "
            "tool: the design and the code that it names are below.\n\nThe rules of the steps:\n%s\n\nTHE DESIGN:\n%s\n\n"
            "THE CODE THAT THE DESIGN NAMES:%s" % (FORMAT, text, code or " none (only new files)"))

    def one(name):
        try:
            system = open(os.path.join(REVISOR_DIR, name + ".md"), encoding="utf-8").read()
            # with read tools in the source tree: a reviewer must find the callers and the users that the design does
            # not name (the shaders, render.c and a test of the first #731 design)
            text, _ = oc.ask_claude(system + "\n\n" + user + "\n\nYou can read and search the source tree with your "
                                    "tools: look also at the code that the design does not name.",
                                    [REVISOR_MODELO.split("/", 1)[1]], timeout=1800, tools="Read,Grep,Glob", cwd=src)
            if not text:
                raise RuntimeError("no answer from %s" % REVISOR_MODELO)
            return name, text.strip()
        except Exception as e:
            return name, "(no answer: %s)" % " ".join(str(e).split())[:300]
    with concurrent.futures.ThreadPoolExecutor(len(REVISORES)) as ex:
        out = list(ex.map(one, REVISORES))
    os.makedirs(EST, exist_ok=True)
    rev = "# Revisao do desenho da feature #%s (%s, %s)\n" % (
        issue, datetime.datetime.now().strftime("%Y-%m-%d %H:%M"), REVISOR_MODELO)
    rev += "".join("\n## %s\n\n%s\n" % (n, f or "(empty answer)") for n, f in out)
    open(os.path.join(EST, "%s-revisao.md" % issue), "w", encoding="utf-8").write(rev)
    return out


def design(issue, cat, run, src):
    st = load(issue)
    if st and st["design"] and not problems(st["design"], src):
        return 0
    f = next((x for x in features(cat) if x["issue"] == issue), None)
    if not f:
        sys.exit("feature.py: no issue %s in features/%s.txt" % (issue, cat))
    mem = subprocess.run([sys.executable, "-I", os.path.join(HERE, "memoria.py"), os.path.join(run, "jogo.log")],
                         capture_output=True, text=True).stdout.strip() if os.path.exists(os.path.join(run, "jogo.log")) else ""
    facts = open(os.path.join(run, "fatos.txt"), encoding="utf-8", errors="replace").read().strip() \
        if os.path.exists(os.path.join(run, "fatos.txt")) else ""
    files = subprocess.run(["git", "-C", src, "ls-files", "src", "tests"], capture_output=True, text=True).stdout
    if cat == "FPS":   # the goal is the frame rate, not a death (M081)
        fps = open(os.path.join(run, "fps-antes.txt")).read().strip() if os.path.exists(os.path.join(run, "fps-antes.txt")) else "?"
        goal = "The goal: a higher frame rate. The game runs at %s fps without the feature, with no fps limit." % fps
    else:
        goal = "The failure: %s. The memory before the death (from the log):\n%s" % (cat, mem or "none")
    user = ("THE FEATURE: issue #%s, %s. %s\n\n%s\n\n"
            "Facts that earlier runs proved:\n%s\n\nThe files of the tree:\n%s"
            % (issue, f["title"], f["desc"], goal, facts[-6000:] or "none", files))
    # first the files that the design must read: the model has no tool to read the tree
    if os.environ.get("SNX_FEATURE_RESPOSTA"):
        want = []
    else:
        a = ask(SYSTEM, user + "\n\nDo not write the design yet. Give the files that you must read to design the feature, "
                "at most 6, one a line, as FILE: path")
        want = [p for p in re.findall(r"^FILE:\s*`?(\S+?)`?\s*$", a, re.M) if os.path.isfile(os.path.join(src, p))][:6]
    code, total = "", 0
    for p in want:
        lines = open(os.path.join(src, p), encoding="utf-8", errors="replace").read().split("\n")[:3000]
        if total + len(lines) > 12000:
            break
        total += len(lines)
        code += "\n=== %s (%d lines)\n%s\n" % (p, len(lines), "\n".join(lines))
    user += "\n\nThe files that you asked for:%s\n\n%s" % (code or " none", FORMAT)
    text = ask(SYSTEM, user)
    bad = problems(text, src)
    if bad and not os.environ.get("SNX_FEATURE_RESPOSTA"):
        text = ask(SYSTEM, user + "\n\nYour design before had these problems. Write it again:\n- " + "\n- ".join(bad)
                   + "\n\nYour design before:\n" + text)
        bad = problems(text, src)
    if bad:
        sys.exit("feature.py: the design of #%s has problems: %s" % (issue, "; ".join(bad)))
    text = text[text.index("STEP 1"):].strip() if "STEP 1" in text else text.strip()
    # a new design only: 3 reviewers with no context read it, and Opus writes it again once with their findings
    rev_note = ""
    if not os.environ.get("SNX_FEATURE_RESPOSTA"):
        found = [(n, x) for n, x in review(issue, text, src) if x and not x.startswith("(no answer")]
        if not found:
            rev_note = ", sem revisao (nenhum revisor respondeu)"
        else:
            again = ask(SYSTEM, user + "\n\nYour design before:\n" + text + "\n\nThree reviewers that did not see this "
                        "conversation read only the design and the code that it names. Their findings:\n"
                        + "\n".join("\n== %s\n%s" % (n, x) for n, x in found)
                        + "\n\nWrite the design again, once. Use the findings that are correct, and leave out the ones "
                        "that the code shows are wrong.")
            if problems(again, src):
                rev_note = ", revisto por %d revisores, mas o desenho novo tinha problemas: fica o primeiro" % len(found)
            else:
                text = again[again.index("STEP 1"):].strip() if "STEP 1" in again else again.strip()
                rev_note = ", revisto por %d revisores" % len(found)
        rev_note += " (%s-revisao.md)" % issue
    st = {"head": "# Feature #%s: %s" % (issue, f["title"]), "design": text, "history": (st or {}).get("history", []),
          "fields": {"categoria": cat, "estado": "passos", "passos feitos": "0", "falhas do passo": "0",
                     "jogos sem veredito": "0"}}
    save(issue, st, "desenho: %d passos (%s)%s" % (len(steps(text)), os.environ.get("SNX_FEATURE_MODELO", "claude/claude-opus-5-5"),
                                                   rev_note))
    print("%d passos" % len(steps(text)))
    return 0


def next_step(issue, src):
    st = load(issue)
    sts = steps(st["design"]) if st else []
    done = int(st["fields"].get("passos feitos", "0")) if st else 0
    if not sts:
        return
    if done >= len(sts):
        if st["fields"].get("estado") == "passos":
            st["fields"]["estado"] = "pronta"
            save(issue, st, "todos os %d passos feitos: o jogo roda com a feature" % len(sts))
        return
    s = sts[done]
    spec = ""
    p = os.path.join(src, s["file"])
    if os.path.isfile(p):
        lines = open(p, encoding="utf-8", errors="replace").read().split("\n")
        if len(lines) <= 600:
            spec = "%s:1-%d" % (s["file"], len(lines))
        else:
            # the place that the step names: its text, or else the first long name in it
            # the quoted text first, then names with "_" or a capital, then the other words: "table g_graphics_ini, after
            # the block "setting Anisotropic filtering"" found "table" in line 3 and sent lines 1 to 205 (2026-11-03)
            w = s.get("where", "")
            names = re.findall(r"[A-game-A-z_][A-game-A-z0-9_]{3,}", w)
            keys = ([w] + re.findall(r'"([^"]{4,})"', w) + [k for k in names if "_" in k or k[0].isupper()] +
                    [k for k in names if "_" not in k and not k[0].isupper()])
            at = next((i for k in keys if k for i, l in enumerate(lines) if k in l), 0)
            spec = "%s:%d-%d" % (s["file"], max(1, at - 60), min(len(lines), at + 200))
    print("%d|%s|%s|%s" % (s["n"], s["file"], spec, s.get("check", "compile")))


def prompt(issue, n, erro):
    st = load(issue)
    sts = steps(st["design"])
    s = sts[n - 1]
    out = ("THE STEP: step %d of %d of a feature, issue #%s (%s).\nfile: %s\nwhere: %s\nchange: %s\ncheck: %s\n\n"
           "Write only this step, in this file. Steps 1 to %d are already in the files. The whole design, for the context:\n%s"
           % (n, len(sts), issue, st["head"].split(": ", 1)[-1], s["file"], s.get("where", ""), s.get("change", ""),
              s.get("check", ""), n - 1, st["design"]))
    # a step that changes the parameters of a function and leaves its calls compiles only with a later step: step 6 of
    # #731 failed 3 rounds on "too few arguments" at a call in the same file (2026-11-03)
    out += ("\n\nIf this step changes the parameters of a function, also change each call of that function in this file,"
            " in the same step, so that the step compiles alone.")
    if erro:
        out += "\n\nThe last try of this step failed:\n%s\nWrite the step again, so that it does not fail." % erro
    print(out)


def mark(issue, what, args):
    st = load(issue)
    if not st:
        sys.exit("feature.py: no state for #%s" % issue)
    f = st["fields"]
    if what == "ok":
        f["passos feitos"], f["falhas do passo"] = args[0], "0"
        save(issue, st, "passo %s feito (%s)" % (args[0], " ".join(args[1:])))
    elif what == "falhou":
        f["falhas do passo"] = str(int(f.get("falhas do passo", "0")) + 1)
        if int(f["falhas do passo"]) >= MAX_FALHAS:
            f["estado"] = "parada"
        save(issue, st, "passo %s falhou em todos os geradores da rodada%s: %s" % (
            args[0], ", a feature para (%d rodadas)" % MAX_FALHAS if f["estado"] == "parada" else "", " ".join(args[1:])))
    elif what == "lab":
        # an exception of the pipeline, not a bad answer of the model: no count of failures, and the feature waits for a
        # person to fix the lab and set the state to "passos" again (rodadas-ios/2026-11-05_050021/relatorio.md:19)
        f["estado"] = "bloqueada"
        save(issue, st, "passo %s bloqueado pelo lab (uma excecao do pipeline), a feature espera o conserto: %s" % (
            args[0], " ".join(args[1:])))
    elif what == "jogo":
        v = " ".join(args)
        if v.startswith(("MELHOROU", "MUDOU")):
            f["estado"] = "feita"
        elif v.startswith(("IGUAL", "PIOROU")):
            f["estado"] = "testada"
        else:
            f["jogos sem veredito"] = str(int(f.get("jogos sem veredito", "0")) + 1)
            if int(f["jogos sem veredito"]) >= MAX_JOGO:
                f["estado"] = "parada"
        save(issue, st, "jogo: %s (estado %s)" % (v, f["estado"]))
    else:
        sys.exit("feature.py: marca ok, falhou, lab or jogo, not %s" % what)


def pendente(reply):
    """The lines after the last block of an answer that say that a part of the step is still to do, or nothing. On
    2026-11-05 Opus ended with "Ainda pendente neste passo (2 blocos): 1. #include <errno.h> ...", and the build
    failed on that include 3 rounds in a row."""
    text = open(reply, encoding="utf-8", errors="replace").read()
    tail = text.rsplit(">>>>>>> NEW", 1)[-1] if ">>>>>>> NEW" in text else ""
    m = re.search(r"(?im)^.*\b(pendente|pendentes|faltam|falta fazer|pending|still to do|not done|remaining|left for later|todo)\b.*$", tail)
    if not m:
        return ""
    return "\n".join(l for l in tail[m.start():].strip().split("\n")[:12] if l.strip())


def main(a):
    cmd = a[0] if a else ""
    if cmd == "proxima":
        for f in features(a[1]):
            st = load(f["issue"])
            if not st or st["fields"].get("estado") not in ("feita", "testada", "parada"):
                print(f["issue"])
                return
    elif cmd == "desenho":
        return design(a[1], a[2], a[3], a[4])
    elif cmd == "passo":
        next_step(a[1], a[2])
    elif cmd == "prompt":
        prompt(a[1], int(a[2]), open(a[3], encoding="utf-8", errors="replace").read().strip()
               if len(a) > 3 and os.path.exists(a[3]) else "")
    elif cmd == "pendente":
        print(pendente(a[1]))
    elif cmd == "marca":
        mark(a[1], a[2], a[3:])
    else:
        sys.exit(__doc__ or "feature.py: proxima, desenho, passo, prompt or marca")


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
