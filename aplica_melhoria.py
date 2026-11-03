#!/usr/bin/env python3
# aplica_melhoria.py MELHORIAS_MD [--escolhe]: after melhorias.py, the pipeline implements one open entry by itself
# (Fernando, 2026-11-02: "deixa o script mesmo implementar as melhorias"). It takes the oldest open entry, asks a model
# for a unified diff of the files that the entry names, applies it, checks the syntax, runs testa-pipeline.sh, and
# commits only when every case passes. Otherwise it restores the files and counts the try in the entry: after 2 tries
# the entry waits for a person. An entry whose idea starts with "decidir" is a decision of Fernando, never a patch.
# --escolhe: print the entry that a run would take, and change nothing (for testa-pipeline.sh).
# Env: SNX_MELHORIA_MODELO (default claude/claude-opus-5-5), SNX_MELHORIA_PATCH (a diff file in place of the model).
# Prints one line, which the caller puts in the round report. It never stops the round.
import fcntl, os, re, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
md = os.path.abspath(sys.argv[1])
only_pick = "--escolhe" in sys.argv[2:]
MAX_TRIES = 2
MAX_LINES = 4000   # of each file that goes to the model
# shortcut: the same regex as melhorias.py, which runs at import and cannot be imported. Keep the two the same
ENTRY = re.compile(r"^- \*\*M(\d+)\*\*, (aberta|feita|descartada)(.*?): (.*)$")


def parse(lines):
    out, cur = [], None
    for n, l in enumerate(lines):
        m = ENTRY.match(l)
        if m:
            cur = {"id": int(m.group(1)), "estado": m.group(2), "ideia": m.group(4), "at": n}
            out.append(cur)
        elif cur and (m := re.match(r"^  - (\w+): (.*)$", l)):
            cur[m.group(1)] = m.group(2)
    return out


def files_of(e):
    """The files of the entry that exist in logcls, never the tests' expected results, git or this file."""
    out = []
    for f in re.split(r"[,\s]+", re.sub(r"\(.*?\)", " ", e.get("arquivo", ""))):
        p = os.path.normpath(os.path.join(HERE, f))
        if (f and os.path.isfile(p) and p.startswith(HERE + os.sep) and "/.git/" not in p and "esperado" not in p
                and os.path.basename(p) not in ("MELHORIAS.md", "aplica_melhoria.py")):
            out.append(os.path.relpath(p, HERE))
    return list(dict.fromkeys(out))[:3]


def pick(entries):
    # an entry with "  - prioridade: alta" goes first, then the oldest (2026-11-03: an important entry waited behind 14)
    for e in sorted(entries, key=lambda x: (x.get("prioridade", "").strip() != "alta", x["id"])):
        tries = int((re.match(r"(\d+)", e.get("tentativas", "0")) or ["", "0"])[1])
        if e["estado"] == "aberta" and not e["ideia"].lower().startswith("decidir") and tries < MAX_TRIES and files_of(e):
            return e, tries
    return None, 0


def git(*a):
    return subprocess.run(["git", "-C", HERE] + list(a), capture_output=True, text=True)


def mark(lines, e, state, note):
    """Set the state of the entry, or its count of tries with the reason."""
    n = e["at"]
    if state:
        lines[n] = re.sub(r"\*\*, aberta(.*?): ", "**, %s (%s): " % (state, note), lines[n], count=1)
        return
    k = n + 1
    while k < len(lines) and lines[k].startswith("  - "):
        if lines[k].startswith("  - tentativas: "):
            lines[k] = "  - tentativas: %s" % note
            return
        k += 1
    lines.insert(k, "  - tentativas: %s" % note)


def write(lines):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(md), prefix=".melhorias.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    os.replace(tmp, md)


def diff_of(e, files, erro=""):
    if os.environ.get("SNX_MELHORIA_PATCH"):
        return open(os.environ["SNX_MELHORIA_PATCH"], encoding="utf-8").read()
    import oc
    code = ""
    for f in files:
        body = open(os.path.join(HERE, f), encoding="utf-8", errors="replace").read().split("\n")
        code += "\n=== %s (%d lines%s)\n%s\n" % (f, len(body), ", the first %d" % MAX_LINES if len(body) > MAX_LINES else "",
                                              "\n".join(body[:MAX_LINES]))
    system = ("You change the scripts of a test pipeline for a game runtime. Make the smallest change that does what the "
              "entry asks. Keep the style and the comments of the file. Do not change any other behavior. Answer with one "
              "unified diff and nothing else, in a ```diff block, with the paths a/FILE and b/FILE as given below.")
    # the local models that exist here: a patch named one that this machine does not have (2026-11-02, M008)
    try:
        import json, urllib.request
        tags = [m["name"] for m in json.load(urllib.request.urlopen("http://localhost:11434/api/tags", timeout=10))["models"]]
    except Exception:
        tags = []
    user = "The entry:\n%s\nfile: %s\nevidence: %s\nchange: %s\n\nThe local Ollama models on this machine: %s\n\nThe files:%s" % (
        e["ideia"], e.get("arquivo", ""), e.get("evidencia", ""), e.get("mudanca", ""), ", ".join(tags) or "?", code)
    if erro:  # the second try: the diff before did not apply, and git said where
        user += "\n\nYour diff before did not apply. git apply said:\n%s\nCopy the context lines exactly from the files above." % erro
    text = oc.chat(os.environ.get("SNX_MELHORIA_MODELO", "claude/claude-opus-5-5"), system, user, timeout=1800)
    m = re.search(r"```(?:diff)?\n(.*?)```", text, re.S)
    return (m.group(1) if m else text).strip("\n") + "\n"


def checks(files):
    """The syntax of each changed file, then the self-test. The first failure as text, or None."""
    for f in files:
        p = os.path.join(HERE, f)
        r = (subprocess.run(["bash", "-n", p], capture_output=True, text=True) if f.endswith(".sh") else
             subprocess.run([sys.executable, "-I", "-m", "py_compile", p], capture_output=True, text=True)
             if f.endswith(".py") else None)
        if r and r.returncode:
            return "%s: %s" % (f, (r.stderr.strip().split("\n") or ["?"])[-1][:160])
    r = subprocess.run([os.path.join(HERE, "testa-pipeline.sh")], capture_output=True, text=True, timeout=900)
    return None if r.returncode == 0 else "testa-pipeline: %s" % (r.stdout.strip().split("\n") or ["?"])[-1][:160]


def main():
    lock = open(md + ".lock", "w")
    fcntl.flock(lock, fcntl.LOCK_EX)   # melhorias.py of another pass can write at the same time
    lines = open(md, encoding="utf-8").read().split("\n")
    e, tries = pick(parse(lines))
    if not e:
        print("aplica_melhoria: nenhuma entrada aberta para o pipeline")
        return
    files = files_of(e)
    if only_pick:
        print("M%03d %s" % (e["id"], " ".join(files)))
        return
    if git("status", "--porcelain", "--", *files).stdout.strip():
        print("aplica_melhoria: M%03d: %s tem mudancas sem commit, fica para depois" % (e["id"], " ".join(files)))
        return
    try:
        diff = diff_of(e, files)
    except Exception as ex:
        print("aplica_melhoria: M%03d: o modelo nao respondeu (%s)" % (e["id"], str(ex)[:120]))
        return
    pf = os.path.join(tempfile.mkdtemp(prefix="snx-melhoria-"), "m.diff")
    open(pf, "w", encoding="utf-8").write(diff)
    # a diff of a model often has a context line that is not exact (2026-11-03, M032): less context, then one more try
    # of the model with the error of git
    ctx = []
    if git("apply", "--check", "--recount", pf).returncode:
        ctx = ["-C1"]
        err = git("apply", "--check", "--recount", *ctx, pf).stderr.strip()
        if err and not os.environ.get("SNX_MELHORIA_PATCH"):
            try:
                diff = diff_of(e, files, err)
                open(pf, "w", encoding="utf-8").write(diff)
                ctx = [] if not git("apply", "--check", "--recount", pf).returncode else ["-C1"]
            except Exception:
                pass
    touched = [l[6:].strip() for l in diff.split("\n") if l.startswith("+++ b/")]
    why = None
    if not touched or any(t not in files for t in touched):
        why = "o patch muda arquivos fora da entrada (%s)" % " ".join(touched)[:120]
    elif git("apply", "--check", "--recount", *ctx, pf).returncode:
        why = "o patch nao aplica: %s" % git("apply", "--check", "--recount", *ctx, pf).stderr.strip()[:140]
    else:
        git("apply", "--recount", *ctx, pf)
        why = checks(touched)
        if why:
            git("checkout", "--", *touched)   # the files had no change before the patch (checked above)
    if why:
        why = " ".join(why.split())   # one line in MELHORIAS.md
        mark(lines, e, None, "%d (a ultima: %s)" % (tries + 1, why))
        write(lines)
        print("aplica_melhoria: M%03d: desfeito, %s" % (e["id"], why))
        return
    git("add", "--", *touched)
    c = git("commit", "-q", "-m", "melhorias: M%03d by the pipeline, %s" % (e["id"], e["ideia"][:70]))
    if c.returncode:
        git("reset", "-q", "--", *touched)
        git("checkout", "--", *touched)
        print("aplica_melhoria: M%03d: o commit falhou (%s), desfeito" % (e["id"], c.stderr.strip()[:120]))
        return
    h = git("log", "-1", "--format=%h").stdout.strip()
    mark(lines, e, "feita", "commit %s, pelo pipeline" % h)
    write(lines)
    git("add", "--", md)
    git("commit", "-q", "-m", "melhorias: M%03d feita (%s)" % (e["id"], h))
    print("aplica_melhoria: M%03d feita pelo pipeline, commit %s (%s)" % (e["id"], h, " ".join(touched)))


try:
    main()
except Exception as ex:
    print("aplica_melhoria: erro: %s" % str(ex)[:200])
