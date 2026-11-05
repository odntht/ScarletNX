#!/usr/bin/env python3
# write_probe.py RUN_DIR SRC CATEGORY: step 6b. A free model of opencode writes a new lab probe for the values that
# the investigation still asks for after the measure (investigacao.json "values_needed"). Fernando's option C,
# 2026-10-30: the pipeline writes its own probes, and Claude does not.
#
# What leaves the machine: the values that the investigation asks for (registers, game addresses), the runtime source
# (a public repository) and the existing probes. No game file. Since 2026-11-05 also the log lines near the crash
# (oc.linhas_do_log, Fernando).
#
# Checks with no model, each one or no probe:
#   1. the diff only adds lines (a probe logs and changes nothing),
#   2. it adds a LOG line with "probe:" and a "LAB PROBE" comment,
#   3. it applies with the probes of CATEGORY, before them and after them (the measure applies them in name order),
#   4. each changed .c file compiles for macOS and for iOS (check_compile.py).
# Writes probes/auto-<date>-<time>.patch and its .txt, prints the name and exits 0. Exit 3: the model says that no
# probe can read the values. Exit 1: no probe passed the checks.
import datetime, glob, json, os, re, subprocess, sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from oc import ask, FREE, linhas_do_log, sem_jogo  # noqa: E402
from repair_diff import repair  # noqa: E402

run, src, category = sys.argv[1:4]
# SNX_GENCHECK: the iPhone pass has its own, because it runs beside the Mac pass (2026-10-30)
CHECK = os.path.expanduser(os.environ.get("SNX_GENCHECK") or "~/snx-lab/wt-gencheck")
inv = json.load(open(os.path.join(run, "investigacao.json")))
needed = inv.get("values_needed") or []
if not needed:
    sys.exit("no values needed")


def read(path, limit=None):
    t = open(path, encoding="utf-8", errors="replace").read() if os.path.exists(path) else ""
    return t[:limit] if limit else t


def git(*a, cwd=CHECK):
    return subprocess.run(["git", "-C", cwd] + list(a), capture_output=True, text=True)


probes = sorted(p for p in glob.glob(os.path.join(here, "probes", "*.patch")) if not os.path.basename(p).startswith("_"))
mine = [p for p in probes if category in read(p[:-6] + ".txt")]
listing = "\n".join("- %s: %s" % (os.path.basename(p)[:-6], " ".join(read(p[:-6] + ".txt").split())[:300]) for p in mine)
example = read(os.path.join(here, "probes", "regs-at-crash.patch"), 4000)
source = "\n\n".join("%s:\n%s" % (f, read(os.path.join(src, f), limit))
                     for f, limit in (("src/nx/runtime/crash.c", 9000), ("src/nx/memory/mem.h", 5000)))

# the log lines near the crash (Fernando, 2026-11-05): the crash report and the probes that ran tell the model what is
# logged already and where the game stopped
log_text = "\n".join(linhas_do_log(os.path.join(run, "jogo.log"), 40, 30))[:6000]
if os.environ.get("SNX_FILTRA_JOGO") == "1":
    log_text = sem_jogo(log_text)

prompt = """You write one lab probe for ScarletNX, a static recompiler and runtime for Switch games, in C99.
A lab probe is a patch of the runtime that only logs values for a person who looks for the cause of a game crash.
It changes no behavior and is never committed.

The investigation of the crash still needs these values:
%s

The crash report (crash_report in crash.c) runs on the crashing game thread. It has the thread t, and t->cpu.x[0..30]
holds the game's registers at the crash. GP(addr) gives the host pointer of a game address, and mem_query(addr, &block)
tells if that memory is mapped and readable. The recompiled game code calls no runtime function at the entry of a game
function, so a probe cannot read an argument at a function's entry. Say so for such a value.

Rules:
- Only add lines. Do not change or remove a line.
- Put the comment "/* LAB PROBE (not a fix, never commit): ... */" above the code.
- Log each value with LOG("probe: ...\\n", ...), with a name that tells what it is.
- Read game memory only after mem_query says that it is mapped and readable.
- Do not log a value that a probe below already logs.

The probes that already run for this crash:
%s

An example probe (regs-at-crash.patch):
%s

The runtime source:
%s

The game log near the crash (error, crash and probe lines, then the end of the log):
%s

Give one unified diff in a ```diff block, with paths a/<file> and b/<file>. If no value can be read in the runtime,
answer only the word NONE and one sentence why.""" % ("\n".join("- " + str(v) for v in needed), listing or "none",
                                                       example, source, log_text or "none")


def checks(diff):
    """None when the diff passes, else the reason."""
    plus = [l[1:] for l in diff.split("\n") if l.startswith("+") and not l.startswith("+++")]
    minus = [l for l in diff.split("\n") if l.startswith("-") and not l.startswith("---")]
    if minus:
        return "it removes or changes %d lines" % len(minus)
    if not any(re.search(r'\bLOG\w*\s*\(\s*"probe:', l) for l in plus):
        return 'no LOG("probe: ...") line'
    if not any("LAB PROBE" in l for l in plus):
        return "no LAB PROBE comment"
    base = subprocess.run(["git", "-C", src, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    open(os.path.join(run, "probe-auto.diff"), "w").write(diff)
    for order in ("after", "before"):
        git("checkout", "-q", "--detach", base)
        git("checkout", "-q", "--", ".")
        seq = mine + [os.path.join(run, "probe-auto.diff")] if order == "after" else [os.path.join(run, "probe-auto.diff")] + mine
        for p in seq:
            r = git("apply", "--recount", p)
            # a probe of the lab written on another base applies with one line of context, where its neighbours
            # changed (2026-11-01: memory-svcs on the Switch 2 branch, whose svcGetInfo has more ids), as
            # snx-etapas.sh applies it
            if r.returncode and p in mine:
                r = git("apply", "--recount", "-C1", p)
            if r.returncode:
                git("checkout", "-q", "--", ".")
                return "it does not apply %s the other probes (%s): %s" % (order, os.path.basename(p),
                                                                           r.stderr.strip()[:120])
        r = subprocess.run([sys.executable, "-I", os.path.join(here, "check_compile.py"), CHECK], capture_output=True,
                           text=True)
        git("checkout", "-q", "--", ".")
        if r.returncode:
            return "it does not compile: " + " ".join(l for l in r.stdout.split("\n") if "error:" in l)[:300]
    return None


left, why = (os.environ["SNX_OC_MODEL"].split(",") if os.environ.get("SNX_OC_MODEL") else list(FREE)), ""
for attempt in range(3):
    text, model = ask(prompt + (("\n\nThe last diff failed a check: %s. Give a corrected diff." % why) if why else ""),
                      left)
    if not text:
        break
    if re.match(r"\s*NONE\b", text) or ("```" not in text and re.search(r"\bNONE\b", text)):
        print("NONE: %s (%s)" % (" ".join(text.split())[:300], model.split("/")[-1]))
        sys.exit(3)
    m = re.search(r"```(?:diff)?\n(.*?)```", text, re.S)
    if not m:
        why = "no ```diff block"
        continue
    diff = m.group(1)
    fixed, _ = repair(diff, src)
    diff = fixed or diff
    why = checks(diff)
    print("# %s: %s" % (model.split("/")[-1], why or "passed"), file=sys.stderr)
    if why:
        continue
    # the saved probe: one line of context, so that it applies next to the others (2026-10-30)
    git("apply", "--recount", os.path.join(run, "probe-auto.diff"))
    saved = git("diff", "-U1").stdout
    git("checkout", "-q", "--", ".")
    name = "auto-" + datetime.datetime.now().strftime("%Y%m%d-%H%M")
    open(os.path.join(here, "probes", name + ".patch"), "w").write(saved)
    open(os.path.join(here, "probes", name + ".txt"), "w").write(
        "Written by %s on %s (write_probe.py, step 6b). Logs: %s.\nUse it for (%s).\n" % (
            model.split("/")[-1], datetime.date.today(), "; ".join(str(v) for v in needed)[:400], category))
    print(name)
    sys.exit(0)
print("no probe passed the checks: %s" % (why or "no model answered"))
sys.exit(1)
