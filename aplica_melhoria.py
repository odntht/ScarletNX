#!/usr/bin/env python3
# aplica_melhoria.py MELHORIAS_MD [--escolhe] [--id N] [--categoria X] [--pula N,...]: after melhorias.py, the pipeline implements one open entry by itself
# (Fernando, 2026-11-02: "deixa o script mesmo implementar as melhorias"). It takes the oldest open entry, asks a model
# for a unified diff of the files that the entry names, applies it, checks the syntax, runs testa-pipeline.sh, and
# commits only when every case passes. Otherwise it restores the files and counts the try in the entry: after 2 tries
# the entry waits for a person. An entry whose idea starts with "decidir" is a decision of Fernando, never a patch.
# --escolhe: print the entry that a run would take, and change nothing (for testa-pipeline.sh).
# --categoria X: only the entries of category X (iOS, MacOS, SW2, Simulador, Mini, Script; categoria.py).
# --id N: take entry MN (open, not a decision, with files), also after 2 tries (option 8 of the menu, 2026-11-06).
# An entry with more than 3 files is split into entries of 1 to 3 files, and the run ends there (divide, 2026-11-13).
# --pula N,N...: do not take these entries (melhorias-todas.sh: their files have changes of another session).
# When the model answers that the change belongs in other files of the folder (MOVE:), the entry gets those files and
# the model is asked again with them (M124). Before, 7 entries of 2026-11-06 were discarded for that reason.
# One run at a time: testes/.aplica-melhoria.lock (a round and option 8 can start it together).
# The patch and the review: the order of the other steps (Fernando, 2026-11-06, oc.em_cascata). First the free online
# models of opencode, then LOCAL, with only the text of the files. Claude is the last one (Sonnet, then Opus, oc.CLAUDE),
# with its tools in the folder.
# Before 2026-11-06 only Opus answered (Fernando, 2026-11-04: "sempre o Opus").
# A SKIP or a MOVE comes only from Claude: from the other models it is no answer, and the next model answers.
# Env: SNX_MELHORIA_PATCH (a diff file in place of the model),
# SNX_MELHORIA_RESPOSTA (a file with the blocks of an answer, in place of the model).
# Worker mode (melhorias-paralelo.sh, plan melhorias-3workers, 2026-11-13): SNX_MELHORIA_WORKER names the worker, and this
# file runs in its git worktree. SNX_MELHORIA_MAIN is the main tree, with the claims (testes/claims). The pick takes only
# an entry whose files no other worker holds. Its commit goes to the main tree by a fast-forward, one worker at a time
# (testes/.melhorias-integra.lock), and only after testa-pipeline.sh passed on top of the main tree of that moment.
# Then the list of the main tree gets its commit there.
# The judge (the automatic-session plan, part C, decision D3 of 2026-11-15): the GATE files, this file, a .md file and a
# file outside logcls (FORA_OK) change only by a patch of Claude (juiz_ok). Such an entry goes to Claude directly, and
# Sonnet reviews a judge change of Opus, Opus one of Sonnet. A change to testa-pipeline.sh also runs the cases of the
# base commit (testes_antigos). Env: SNX_MELHORIA_QUEM, the model of SNX_MELHORIA_RESPOSTA (the self-test).
# Prints one line, which the caller puts in the round report. It never stops the round.
import contextlib, fcntl, glob, hashlib, os, re, shutil, signal, subprocess, sys, tempfile, time, traceback

HERE = os.path.dirname(os.path.abspath(__file__))
LOCAL = os.environ.get("SNX_MELHORIA_LOCAL", "qwen3.8:27b")
sys.path.insert(0, HERE)
import arquiva_melhorias  # noqa: E402
# M1039: "aplica_melhoria.py --escolhe" took the option as the list and made the lock "--escolhe.lock" in the cwd
if len(sys.argv) < 2 or sys.argv[1].startswith("-") or not os.path.isfile(sys.argv[1]):
    sys.exit("uso: aplica_melhoria.py MELHORIAS_MD [--escolhe] [--id N] [--categoria X] [--pula N,...]")
md = os.path.abspath(sys.argv[1])
only_pick = "--escolhe" in sys.argv[2:]
_ida = sys.argv.index("--id") if "--id" in sys.argv else -1
only_id = int(sys.argv[_ida + 1].lstrip("Mm")) if _ida > 0 and len(sys.argv) > _ida + 1 else None
_ica = sys.argv.index("--categoria") if "--categoria" in sys.argv else -1
only_cat = sys.argv[_ica + 1].lower() if _ica > 0 and len(sys.argv) > _ica + 1 else None
_ipu = sys.argv.index("--pula") if "--pula" in sys.argv else -1
pula = {int(x.lstrip("Mm")) for x in sys.argv[_ipu + 1].split(",") if x} if _ipu > 0 and len(sys.argv) > _ipu + 1 else set()
MAX_TRIES = 2
MAX_TRIES_CASO = 3   # Fernando, 2026-11-20: an entry whose last try failed on the new case (step 4) gets one try more
CASO_FALHOU = re.compile(r"a ultima: .*(o caso nao tem a forma|caso novo)")


def limite(tent):
    """The tries of an entry, by its tentativas field: MAX_TRIES_CASO when the last one failed on the case."""
    return MAX_TRIES_CASO if CASO_FALHOU.search(tent) else MAX_TRIES
MAX_MOVES = 3   # the places that one try follows (MOVE of the model)
WORKER = os.environ.get("SNX_MELHORIA_WORKER", "")
MAIN = os.path.abspath(os.environ.get("SNX_MELHORIA_MAIN") or HERE)
CLAIMS = {}   # worker mode: the files of the entry that this process holds, path -> its open lock file
BASE = ""     # worker mode: the HEAD of the main tree when this apply set its worktree to it
_INTEGRA = []   # worker mode: the open integration lock while this process holds it
MAX_LINES = 4000   # of each file that goes to the model
# the ScarletNX trees that the scripts build, patch and read, for the read tools of Opus (2026-11-10, Fernando: M698,
# a port of probes, was discarded because the model saw only this folder)
TREES = [d for d in (os.path.expanduser("~/snx-lab/" + n) for n in ("wt-switch2", "wt-switch2-ios", "wt-main",
         "wt-iphone", "wt-macos", "wt-simulador", "wt-caminhos", "iphone")) if os.path.isdir(d)]
# shortcut: the same regex as melhorias.py, which runs at import and cannot be imported. Keep the two the same
ENTRY = re.compile(r"^- \*\*M(\d+)\*\*, (aberta|feita|descartada)(.*?): (.*)$")
# M837 (2026-11-11): an entry can make a new probe, probes/<dir>/<name>.patch, which does not exist yet (M824). The
# model writes it from the tree of the platform (its read tools), and the check is git apply --check in that tree
PROBE_TREES = {"switch2": "wt-switch2", "switch2-ios": "wt-switch2-ios", "ios": "wt-iphone"}
NEW_PROBE = re.compile(r"probes/([\w.-]+)/[\w.-]+\.patch")


def new_probe(rel):
    """rel is a new probe of an entry: probes/<dir>/<name>.patch, not there yet, in a dir of PROBE_TREES that exists."""
    m = NEW_PROBE.fullmatch(rel)
    return bool(m and m.group(1) in PROBE_TREES and os.path.isdir(os.path.join(HERE, "probes", m.group(1)))
                and not os.path.exists(os.path.join(HERE, rel)))


def parse(lines):
    out, cur = [], None
    for n, l in enumerate(lines):
        m = ENTRY.match(l)
        if m:
            cur = {"id": int(m.group(1)), "estado": m.group(2), "ideia": m.group(4), "at": n}
            out.append(cur)
        elif cur and (m := re.match(r"^  - decisao(?: \([^)]+\))?: (.*)$", l)):
            cur["decisao"] = m.group(1)
        elif cur and (m := re.match(r"^  - (\w+): (.*)$", l)):
            cur[m.group(1)] = m.group(2)
    return out


# the files that decide a commit (M365, Fernando 2026-11-07). Before 2026-11-15 a model changed them only for an entry
# that Fernando decided ("  - decisao:"). Since the automatic-session plan (part C, items 3 and 4, decision D3) any
# entry can name them, and only a patch of Claude can change them (juiz_ok): a decisao: line of decidir.auto opened
# them to the first model that answered, a free online one too
GATE = ("commit_patch.py", "regras.py", "review_patch.py", "veredito.py", "etapas/patch-teste.sh", "testa-pipeline.sh")
# oc.py gives the who of juiz_ok, and a free model that changed it could report claude/ for its own answer. repair_diff.py,
# arquiva_melhorias.py and seguro.py also decide what the applier keeps and what goes out to a model
JUIZ = GATE + ("aplica_melhoria.py", "oc.py", "repair_diff.py", "arquiva_melhorias.py", "seguro.py")
# the folders outside logcls that a patch of Claude can change (plan part C, item 9). The file must be writable: the
# applier keeps a copy <file>.antes-MNNN, and git does not see these files
FORA_OK = [os.path.expanduser("~/snx-lab/iphone") + os.sep]


def fora(p):
    """p (absolute) is a file of a FORA_OK folder."""
    return any(os.path.realpath(p).startswith(os.path.realpath(d) + os.sep) for d in FORA_OK)


def do_juiz(f):
    """Only a patch of Claude can change f (plan part C, item 3): a file of the judge, a .md file, a file outside logcls,
    a file of the cases of testa-pipeline.sh (an expected result that a model changes lets its own patch pass)."""
    return f in JUIZ or f.endswith(".md") or os.path.isabs(f) or f.startswith("testes-pipeline/")


def so_do_claude(f):
    """The try of f goes to Claude directly: a file of do_juiz, or a probe that the tree of its platform decides (M837,
    and the probe ports of porta_probes.py, plan part C, item 8: only Claude reads the tree, PROBE_TREES)."""
    m = NEW_PROBE.fullmatch(f)
    return do_juiz(f) or bool(m and m.group(1) in PROBE_TREES)


def juiz_ok(diff, who):
    """Plan part C, item 3: False when the diff (its file names, not the arquivo: field) changes a file of do_juiz, and
    who does not start with claude/. The files outside logcls are in BODIES, not in the diff."""
    nomes = re.findall(r"^\+\+\+ b/(\S+)", diff, re.M) + re.findall(r"^--- a/(\S+)", diff, re.M)
    nomes += [f for f in BODIES if os.path.isabs(f)]
    if str(who).startswith("claude/"):
        return True
    if sem_claude():   # Fernando, 2026-11-20: the online models take the place of Claude. 2 of them review (dupla_revisao)
        return True
    return not any(do_juiz(f) for f in nomes)


def sem_claude():
    """True when Claude is off: SNX_CLAUDE is not 1, as oc.SEM_CLAUDE (no import, for the copies of the self-test)."""
    return os.environ.get("SNX_CLAUDE") != "1"


def arvore_da_probe(e, files):
    """With Claude off: the files of the ScarletNX tree that the probes of the entry change, for the read copy of the
    online models (oc.LEITURA_EXTRA). An existing probe names them in its +++ lines. A new probe takes the src/ paths of
    the entry's text. -> the text for the prompt, or ""."""
    import oc
    oc.LEITURA_EXTRA.clear()
    for f in files:
        m = NEW_PROBE.fullmatch(f)
        if not (m and m.group(1) in PROBE_TREES):
            continue
        arv = PROBE_TREES[m.group(1)]
        p = os.path.join(HERE, f)
        texto = open(p, encoding="utf-8").read() if os.path.isfile(p) else " ".join(str(v) for v in e.values())
        for n in set(re.findall(r"^\+\+\+ b/(\S+)", texto, re.M) or re.findall(r"\bsrc/[\w/.-]+\.[ch]\b", texto)):
            oc.LEITURA_EXTRA["%s/%s" % (arv, n)] = os.path.expanduser("~/snx-lab/%s/%s" % (arv, n))
    if not oc.LEITURA_EXTRA:
        return ""
    return ("\n\nA copy of the files of the ScarletNX tree that the probe changes is in the working folder, under "
            "these names: %s. Write the probe as a unified diff against them." % ", ".join(sorted(oc.LEITURA_EXTRA)))


def files_of(e):
    """The files of the entry that exist in logcls or in FORA_OK, never the tests' expected results, git or the list."""
    return valid_files(e.get("arquivo", ""))


def too_big(e):
    """2026-11-07: M360 has 6 files and the cut to 3 failed both tries (a block for the 5th is "not a file of the entry")."""
    return len(valid_files(e.get("arquivo", ""), None)) > 3


CASOS = "testes-pipeline/casos/"


def caso_de(e):
    """Plan autonomia, step 4 (2026-11-20): with Claude off, the answer of the model brings a new case first,
    testes-pipeline/casos/MNNN.sh, which fails on the tree before the change and passes after it. An entry with
    "teste: nenhum" (only a person or a session writes it) has no case. -> the path, or None."""
    if not sem_claude() or e.get("teste", "").strip() == "nenhum":
        return None
    return CASOS + "M%03d.sh" % e["id"]


def novo(f):
    """f is a file that a try makes, so the undo removes it: a new probe (M837) or the case of an entry."""
    return bool(NEW_PROBE.fullmatch(f) or f.startswith(CASOS)) and not git("ls-files", "--", f).stdout.strip()


def forma_do_caso(body, n):
    """The fixed form of a case file (plan autonomia, Design 4). -> the rule that body breaks, or None."""
    ls = body.split("\n")
    linha = 'compara %s "$OUT/%s.txt" "$OUT/%s.esperado" || falhas=$((falhas + 1))' % (n, n, n)
    for ok, regra in (
            (ls[0].startswith("# caso %s: " % n), "a 1a linha e '# caso %s: <o que confere>'" % n),
            ("casos=$((casos + 1))" in ls, "sem a linha casos=$((casos + 1))"),
            ("unset SNX_CLAUDE" in body, "sem o unset SNX_CLAUDE no subshell"),
            ('> "$OUT/%s.txt" 2>&1' % n in body, 'sem a saida do subshell em "$OUT/%s.txt"' % n),
            ('> "$OUT/%s.esperado"' % n in body, 'sem o printf do esperado em "$OUT/%s.esperado"' % n),
            ([l.strip() for l in ls].count(linha) == 1, "sem uma linha so: " + linha),
            (not re.search(r"\bexit\b", body), "exit"),
            (body.count("falhas=") == 1, "falhas= fora da linha do compara"),
            (body.count("compara ") == 1, "mais de um compara"),
            ("testes-pipeline" not in body and not re.search(r"\$\{?T\b", body), "escreve em testes-pipeline")):
        if not ok:
            return regra
    return None


def confere_caso(caso, e):
    """Plan autonomia, step 4: the new case has the form, and it fails on a copy of HEAD with the case and no change
    (roda-caso.sh, in seconds). -> the failure as text, or None."""
    n = "M%03d" % e["id"]
    body = open(os.path.join(HERE, caso), encoding="utf-8").read()
    regra = forma_do_caso(body, n)
    if regra:
        return "o caso nao tem a forma: %s" % regra
    d = tempfile.mkdtemp(prefix="snx-caso-")
    try:
        tar = subprocess.run(["git", "-C", HERE, "archive", "HEAD"], capture_output=True).stdout
        subprocess.run(["tar", "-x", "-C", d], input=tar, check=True)
        os.makedirs(os.path.join(d, CASOS), exist_ok=True)
        open(os.path.join(d, caso), "w", encoding="utf-8").write(body)
        r = subprocess.run([os.path.join(d, "testes-pipeline", "roda-caso.sh"), n], capture_output=True, text=True,
                           timeout=300)
    except (OSError, subprocess.SubprocessError) as x:
        return "o caso novo nao roda sem a mudanca: %s" % x
    finally:
        shutil.rmtree(d, ignore_errors=True)
    if re.search(r"^OK %s$" % n, r.stdout, re.M):
        return "o caso novo passa sem a mudanca"
    if not re.search(r"^FALHOU %s:" % n, r.stdout, re.M):
        return "o caso novo nao roda sem a mudanca: %s" % " ".join((r.stdout + r.stderr).split())[-140:]
    return None


LIMPA = []   # the files of this try. They had no change before it (main checks it), so a failure sets them back


def desfaz():
    """M364: a try that ends with no commit leaves no change. A model with tools can write the files itself."""
    if LIMPA:
        for f in dict.fromkeys(LIMPA):   # M837: a new probe has no HEAD version, so the undo removes it. Also a new case
            if novo(f) and os.path.isfile(os.path.join(HERE, f)):
                os.remove(os.path.join(HERE, f))
        git("checkout", "--", *[f for f in dict.fromkeys(LIMPA) if not os.path.isabs(f) and git("ls-files", "--", f).stdout.strip()])
        git("checkout", "--", "testes-pipeline")
    devolve_fora()


def devolve_fora():
    """Plan part C, item 9: each file outside logcls that this try wrote gets its copy back."""
    for f, copia in COPIAS.items():
        if os.path.isfile(copia):
            os.replace(copia, f)
    COPIAS.clear()


COPIAS = {}   # the files outside logcls that this try wrote: path -> its copy <path>.antes-MNNN


def valid_files(text, cap=3):
    out = []
    for f in re.split(r"[,\s]+", re.sub(r"\(.*?\)", " ", text)):
        f = re.sub(r":\d+(-\d+)?$", "", f)   # "arquivo: x.sh:86-89" names x.sh (M1035 was never picked)
        p = os.path.normpath(os.path.join(HERE, os.path.expanduser(f)))
        # a file of FORA_OK goes with its absolute path, and only when it is writable (plan part C, item 9: falta:)
        if f and fora(p) and os.path.isfile(p) and os.access(p, os.W_OK):
            out.append(p)
        # .md files and this file since 2026-11-15 (plan part C, item 4): only Claude writes them (so_do_claude)
        elif (f and (os.path.isfile(p) or new_probe(os.path.relpath(p, HERE))) and p.startswith(HERE + os.sep) and "/.git/" not in p and "esperado" not in p
                and os.path.basename(p) not in ("MELHORIAS.md", "MELHORIAS-FEITAS.md", "MELHORIAS-DESCARTADAS.md", "MELHORIAS-DECIDIR.md")):
            out.append(os.path.relpath(p, HERE))
    return list(dict.fromkeys(out))[:cap]


def so_leitura(e):
    """The files of FORA_OK that the entry names and that are not writable (plan part C, item 9)."""
    out = []
    for f in re.split(r"[,\s]+", re.sub(r"\(.*?\)", " ", e.get("arquivo", ""))):
        p = os.path.normpath(os.path.join(HERE, os.path.expanduser(f)))
        if f and fora(p) and os.path.isfile(p) and not os.access(p, os.W_OK):
            out.append(p)
    return out


def claim(files):
    """Worker mode: one fcntl lock in MAIN/testes/claims for each file, which this process holds until it ends. A dead
    process frees its locks, so no cleanup is necessary. -> True when this process holds all of them. When one is busy,
    the locks of this call go free, and -> False. Out of worker mode: True. A file of FORA_OK also takes the lock FORA:
    the workers have no copy of those folders, so the test of one worker reads the try of another (Fernando,
    2026-11-19: every category in the workers)."""
    if not WORKER:
        return True
    d = os.path.join(MAIN, "testes", "claims")
    os.makedirs(d, exist_ok=True)
    novos = {}
    for f in dict.fromkeys(list(files) + (["FORA"] if any(os.path.isabs(x) for x in files) else [])):
        if f in CLAIMS:
            continue
        fh = open(os.path.join(d, hashlib.sha1(f.encode()).hexdigest()[:16] + ".lock"), "w")
        try:
            fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            fh.close()
            for g in novos.values():
                g.close()
            return False
        novos[f] = fh
    CLAIMS.update(novos)
    return True


def prioridade(e):
    """0 to 10, 10 first (Fernando, 2026-11-17: the entries of the script first). An entry with no number: 7 for the
    script (categoria Script), 3 for the others. The old words count as alta 8, media 6, baixa 2."""
    p = e.get("prioridade", "").strip().lower()
    if p.isdigit():
        return min(int(p), 10)
    return {"alta": 8, "media": 6, "baixa": 2}.get(p, 7 if e.get("categoria", "Script").strip() == "Script" else 3)


def pick(entries):
    if only_id is not None:
        e = next((x for x in entries if x["id"] == only_id), None)
        if e and e["estado"] == "aberta" and not e["ideia"].lower().startswith("decidir") and files_of(e) and too_big(e):
            e["dividir"] = True   # main splits it (divide), with no claim: the split changes only the list
            return e, 0
        if e and e["estado"] == "aberta" and not e["ideia"].lower().startswith("decidir") and files_of(e) and claim(files_of(e)):
            return e, int((re.match(r"(\d+)", e.get("tentativas", "0")) or ["", "0"])[1])
        return None, 0
    # the highest "  - prioridade: N" (0 to 10, Fernando 2026-11-17) goes first, then the entries of the rules and of the
    # sessions, then the ideas of the local model ("origem: modelo ..."), the oldest first in each
    for e in sorted(entries, key=lambda x: (-prioridade(x), x.get("origem", "").startswith("modelo"), x["id"])):
        if only_cat and e.get("categoria", "Script").strip().lower() != only_cat:
            continue
        if e["id"] in pula:
            continue
        tries = int((re.match(r"(\d+)", e.get("tentativas", "0")) or ["", "0"])[1])
        if e["estado"] == "aberta" and not e["ideia"].lower().startswith("decidir") and tries < limite(e.get("tentativas", "")) and files_of(e):
            if too_big(e):   # Fernando, 2026-11-13: the pipeline splits the entry itself (divide), not a person
                e["dividir"] = True
                return ocupadas(e, tries)
            if not claim(files_of(e)):
                OCUPADAS.append(e["id"])
                continue
            return ocupadas(e, tries)
    return ocupadas(None, 0)


OCUPADAS = []   # the entries that pick passed over: a file of each one is with another worker


def ocupadas(e, tries):
    """One line for the entries that wait for a file of another worker (Fernando, 2026-11-18: 68 entries name plan.py,
    and a worker wrote one line for each of them). -> (e, tries)."""
    if OCUPADAS:
        print("aplica_melhoria: %d entrada(s) puladas, com um arquivo de outro worker (%s)" % (
            len(OCUPADAS), " ".join("M%03d" % i for i in OCUPADAS[:8]) + (" ..." if len(OCUPADAS) > 8 else "")),
            file=sys.stderr)
    return e, tries


def git(*a, d=HERE):
    return subprocess.run(["git", "-C", d] + list(a), capture_output=True, text=True)


@contextlib.contextmanager
def integra():
    """Worker mode: MAIN/testes/.melhorias-integra.lock, so that one worker at a time changes the main tree, its list and
    the shared wt-switch2 (porta_probes.py in checks). A call inside another one takes nothing. Out of worker mode:
    nothing."""
    if not WORKER or _INTEGRA:
        yield
        return
    os.makedirs(os.path.join(MAIN, "testes"), exist_ok=True)
    with open(os.path.join(MAIN, "testes", ".melhorias-integra.lock"), "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        _INTEGRA.append(f)
        try:
            yield
        finally:
            _INTEGRA.clear()


def no_main(files):
    """Worker mode, under integra(): the commit at HEAD of the worktree goes to the main tree by a fast-forward. When the
    main tree moved since BASE, the commit goes on top of it first (cherry-pick), and testa-pipeline.sh runs again. A
    move of only the list files needs no new test. -> None when the main tree has the commit, else (kind, why). kind:
    "tentativa" (a try of the entry), "passada" (the entry waits for another pass) or "falhou" (the merge failed)."""
    head = git("rev-parse", "HEAD", d=MAIN).stdout.strip()
    if head != BASE:
        meu = git("rev-parse", "HEAD").stdout.strip()
        git("reset", "-q", "--hard", head)
        r = git("cherry-pick", meu)
        if r.returncode:
            conflito = " ".join(git("diff", "--name-only", "--diff-filter=U").stdout.split())
            git("cherry-pick", "--abort")
            git("reset", "-q", "--hard", head)
            return "tentativa", "o patch nao aplica sobre o main de agora (conflito em %s)" % (conflito or "?")
        lista = [os.path.relpath(p, MAIN) for p in [md] + arquiva_melhorias.caminhos(md)]
        if [f for f in git("diff", "--name-only", BASE, head).stdout.split() if f not in lista]:
            why = checks(files)
            if why:
                git("reset", "-q", "--hard", head)
                return "tentativa", "sobre o main de agora: " + why
    # the check of the start of main(), now on the main tree: a session can edit it while this worker runs
    if git("status", "--porcelain", "--", *files, "testes-pipeline", d=MAIN).stdout.strip():
        git("reset", "-q", "--hard", head)
        return "passada", "o main tem mudancas sem commit em %s" % " ".join(files)
    r = git("merge", "-q", "--ff-only", git("rev-parse", "HEAD").stdout.strip(), d=MAIN)
    if r.returncode:
        git("reset", "-q", "--hard", head)
        return "falhou", "merge --ff-only no main: " + " ".join(r.stderr.split())[:120]
    # plan autonomia, step 1: the tree of the new HEAD of main passed testa-pipeline.sh (checks of this try, or the run
    # above). melhorias-paralelo.sh does not test this HEAD again at the start of the next pass
    with open(os.path.join(MAIN, "testes", ".teste-main-ok"), "w") as f:
        f.write(git("rev-parse", "HEAD", d=MAIN).stdout.strip() + "\n")
    return None


def commit_lista(msg):
    """The commit of the list and of its archive files (arquiva), in the tree of the list: the main tree of a worker."""
    a = arquiva(md)
    git("add", "--", *a, d=MAIN)
    git("commit", "-q", "-m", msg, "--", *a, d=MAIN)


def para_decidir(e, note):
    """Fernando, 2026-11-13: an entry that needs him goes to MELHORIAS-DECIDIR.md (decidir.py), and does not wait as an
    open entry with its tries. -> the reason, or "". note is the new tentativas field, or None (no try).
    Since 2026-11-15 (plan part C, item 4) a GATE file is no reason: juiz_ok protects it. A falta: line (a file outside
    logcls that is read-only, item 9) is one: only Fernando can make the file writable."""
    if e["ideia"].lower().startswith("decidir"):
        return ""
    if e.get("falta") and not files_of(e):
        if "is read-only" in e["falta"]:
            arq = e["falta"].split(" is read-only")[0].strip()
            return "liberar a escrita em %s" % arq
        return "falta: " + e["falta"][:80]
    tent = note if note is not None else e.get("tentativas", "")
    gastas = int((re.match(r"(\d+)", tent) or ["", "0"])[1]) >= limite(tent)
    if "da trava" in tent or "decisao:" in tent:
        return "pede uma decisao"
    # plan autonomia, step 4 (Fernando, 2026-11-20): the case of the test first failed in each try, with each free model
    if gastas and CASO_FALHOU.search(tent):
        return "nenhum modelo gratis conseguiu fazer o caso de teste, %d tentativas" % MAX_TRIES_CASO
    return "%d tentativas" % MAX_TRIES if gastas else ""


assert para_decidir({"ideia": "x", "arquivo": "veredito.py"}, "1 (a ultima: y)") == ""
assert para_decidir({"ideia": "x", "arquivo": "veredito.py", "decisao": "z"}, "1 (a ultima: y)") == ""
assert para_decidir({"ideia": "x", "arquivo": "/nao/ha", "falta": "/nao/ha is read-only"}, None) == "liberar a escrita em /nao/ha"
assert para_decidir({"ideia": "x", "arquivo": "oc.py"}, "2 (a ultima: y)") == "2 tentativas"
assert para_decidir({"ideia": "x", "arquivo": "oc.py"}, "1 (a ultima: y)") == ""
assert para_decidir({"ideia": "x", "arquivo": "oc.py"}, "2 (a ultima: o caso nao tem a forma: exit)") == ""
assert para_decidir({"ideia": "x", "arquivo": "oc.py"}, "3 (a ultima: no usable answer, the last one was refused: o caso "
                    "nao tem a forma: exit)") == "nenhum modelo gratis conseguiu fazer o caso de teste, 3 tentativas"
assert para_decidir({"ideia": "decidir: x", "arquivo": "veredito.py"}, "2 (a ultima: y)") == ""
assert para_decidir({"ideia": "x", "arquivo": "oc.py", "tentativas": "2 (a ultima: y)"}, None) == "2 tentativas"


def mark(lines, e, state, note):
    """Set the state of the entry, or its count of tries with the reason. An entry that needs Fernando gets the head
    "decidir (reason):", and arquiva moves it to MELHORIAS-DECIDIR.md (para_decidir)."""
    n = e["at"]
    if state:
        lines[n] = re.sub(r"\*\*, aberta(.*?): ", "**, %s (%s): " % (state, note), lines[n], count=1)
        return
    campo = "externa" if EXTERNA else "tentativas"   # an external try has its own count, and never goes to decidir
    k = n + 1
    while k < len(lines) and lines[k].startswith("  - "):
        if lines[k].startswith("  - %s: " % campo):
            lines[k] = "  - %s: %s" % (campo, note)
            break
        k += 1
    else:
        lines.insert(k, "  - %s: %s" % (campo, note))
    if EXTERNA:
        return
    porque = para_decidir(e, note)
    if porque:
        lines[n] = re.sub(r"\*\*, aberta: ", "**, aberta: decidir (%s): " % porque, lines[n], count=1)


def write(lines):
    # the night worktree has a link in place of the list (lib/noite-wt.sh): os.replace on the link puts a file there
    real = os.path.realpath(md)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".melhorias.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    os.replace(tmp, real)


def round_context(rodada):
    """The last lines of relatorio.md and of each .err file of the round that rodada names ("2026-11-04_005747
    (macos)"), from rodadas/, rodadas-ios/, rodadas-sim/ or rodadas-switch2/. Empty when the round is not here."""
    rid = rodada.split()[0] if rodada.split() else ""
    if not re.match(r"^\d{4}-\d\d-\d\d_\d{6}$", rid):
        return ""
    for base in ("rodadas", "rodadas-ios", "rodadas-sim", "rodadas-switch2"):
        d = os.path.join(HERE, base, rid)
        if os.path.isdir(d):
            break
    else:
        return ""
    out = "\n\nThe round of the entry, %s/%s:" % (base, rid)
    for name in ["relatorio.md"] + sorted(f for f in os.listdir(d) if f.endswith(".err")):
        try:
            tail = open(os.path.join(d, name), encoding="utf-8", errors="replace").read().split("\n")[-60 if name == "relatorio.md" else -15:]
        except OSError:
            continue
        if any(l.strip() for l in tail):
            out += "\n=== %s (the last lines)\n%s" % (name, "\n".join(tail))
    return out[:20000]


QUEM = [""]   # the model of the last answer of diff_of (juiz_ok, and the reviewer of a judge change)
# an entry done with an external AI (externa.sh, Fernando 2026-11-23): SNX_MELHORIA_EXTERNA_PROMPT writes the prompt
# and stops, SNX_MELHORIA_EXTERNA reads the answer, and SNX_MELHORIA_QUEM is externo/<name>. These are real tries
# (the lock, the checks, the review, the commit), with their own count, the externa: field, at most EXTERNA_MAX
EXTERNA_PROMPT = os.environ.get("SNX_MELHORIA_EXTERNA_PROMPT")
EXTERNA = os.environ.get("SNX_MELHORIA_EXTERNA")
EXTERNA_MAX = int(os.environ.get("SNX_MELHORIA_EXTERNA_MAX") or 3)   # externa.sh gives 3 more when Fernando asks
TRIES = [0]   # the tries of the entry before this one (main)


def leitura(arvore=""):
    """2026-11-23: the first try (TRIES 0) asks the online models with no read tools, for the patch and the review. With
    the tools they read files for minutes, and one entry waited more than 1 h. The second try reads the folder. A new
    probe (arvore) always reads, because it needs the ScarletNX tree. Claude on: always the tools, as before."""
    return not sem_claude() or TRIES[0] >= 1 or bool(arvore)


assert leitura() == (not sem_claude()) and leitura("tree")
TRIES[0] = 1
assert leitura()
TRIES[0] = 0


def sem_cota():
    """The reason when Claude gave no answer for its limit (oc.CLAUDE_SEM_COTA: SNX_CLAUDE_MAX or the limit of the plan),
    else "". Plan part C, item 10: then the try does not count."""
    oc = sys.modules.get("oc")
    return getattr(oc, "CLAUDE_SEM_COTA", "") if oc else ""


def sem_modelo_com_cota():
    """M1265: oc.nenhum_com_cota() (every online provider marked out of quota, Claude off), else "". """
    oc = sys.modules.get("oc")
    return oc.nenhum_com_cota() if oc and hasattr(oc, "nenhum_com_cota") else ""


INTEIRO = 300   # lines: a file up to this goes to the model whole (M1269)
PERTO = 40      # lines of context around each place that the entry names (M1269)


def trechos(f, body, e):
    """M1269: the parts of a file of more than INTEIRO lines that the entry names, as [(first, end)] (0-based, end out),
    with PERTO lines around each. A place is file:line (file:1,2 and file:1-2 too) or name() of a function that the
    file defines. On 2026-11-21 the prompts had 14 to 52 thousand tokens: groq refused them, and the local model has
    32768. [] when the file is short or the entry names no place in it: then the file goes whole, as before."""
    if len(body) <= INTEIRO:
        return []
    texto = "\n".join(str(e.get(k, "")) for k in ("ideia", "evidencia", "mudanca", "decisao", "pista", "reaberta", "falha"))
    linhas = set()
    for nome in {f, os.path.basename(f)}:
        for m in re.finditer(r"(?<![\w/.])%s:(\d+(?:[,-]\d+)*)" % re.escape(nome), texto):
            for x in re.split(r"[,-]", m.group(1)):
                if 0 < int(x) <= len(body):
                    linhas.add(int(x) - 1)
    palavras = set(re.findall(r"[A-game-A-z_][A-game-A-z0-9_]{3,}", texto))
    for k, l in enumerate(body):   # a function of the file that the entry names (python def, or a shell function)
        m = re.match(r"\s*(?:def ([A-game-A-z_]\w*)\(|(?:function )?([A-game-A-z_]\w*)\(\) *\{)", l)
        if m and (m.group(1) or m.group(2)) in palavras:
            linhas.add(k)
    out = []
    for k in sorted(linhas):
        a, b = max(0, k - PERTO), min(len(body), k + PERTO + 1)
        if out and a <= out[-1][1]:
            out[-1] = (out[-1][0], max(out[-1][1], b))
        else:
            out.append((a, b))
    return out


assert trechos("x.sh", ["l"] * 300, {"mudanca": "x.sh:5"}) == []
assert trechos("lib/x.sh", ["l"] * 400, {"mudanca": "lib/x.sh:100,120 e x.sh:390"}) == [(59, 160), (349, 400)]
assert trechos("x.py", ["l"] * 200 + ["def fazer(a):"] + ["l"] * 200, {"ideia": "fazer() perde a linha"}) == [(160, 241)]
assert trechos("x.py", ["l"] * 400, {"ideia": "y.x.py:5 e x.py:0"}) == []
assert trechos("x.sh", ["l"] * 350 + ["need_wifi() {"] + ["l"] * 50, {"ideia": "o need_wifi sai calado"}) == [(310, 391)]


def diff_of(e, files, erro="", claude=False):
    """claude: go to Claude directly (oc.em_cascata so_claude), as for a file of so_do_claude (plan part C)."""
    if os.environ.get("SNX_MELHORIA_PATCH"):
        QUEM[0] = os.environ.get("SNX_MELHORIA_QUEM", "SNX_MELHORIA_PATCH")
        return open(os.environ["SNX_MELHORIA_PATCH"], encoding="utf-8").read()
    if os.environ.get("SNX_MELHORIA_RESPOSTA"):   # an answer of the model in a file, for the self-test
        QUEM[0] = os.environ.get("SNX_MELHORIA_QUEM", "SNX_MELHORIA_RESPOSTA")
        t = open(os.environ["SNX_MELHORIA_RESPOSTA"], encoding="utf-8").read()
        if t.strip().startswith(("SKIP:", "MOVE:", "NEED:", "DONE:")):
            raise {"SKIP:": Skip, "MOVE:": Move, "NEED:": Need, "DONE:": Done}[t.strip()[:5]](t.strip()[5:].split("\n")[0].strip())
        return blocks_to_diff(t, files)
    import oc
    oc.CLAUDE_SEM_COTA = ""   # only the limit of this try
    code = ""
    for f in files:
        if f.startswith(CASOS) and not os.path.isfile(os.path.join(HERE, f)):   # plan autonomia, step 4
            n = os.path.basename(f)[:-3]
            code += ("\n=== %s (a new test case: write it first, with one block with an empty OLD text. It must fail on "
                     "the files as they are now, and pass after your other blocks. testa-pipeline.sh sources it, with "
                     "HERE (this folder), OUT (a temporary folder) and the compara function. Use exactly this form, and "
                     "no exit, no other compara, no write to testes-pipeline:\n# caso %s: <one sentence of what it "
                     "checks>\ncasos=$((casos + 1))\n(   unset SNX_CLAUDE\n    <commands that run the changed code, "
                     "for example python3 -I \"$HERE/x.py\" or a function of \"$HERE/y.sh\">\n) > \"$OUT/%s.txt\" 2>&1\n"
                     "printf '%%s\\n' \"<line 1 of the expected output>\" \"<line 2>\" > \"$OUT/%s.esperado\"\n"
                     "compara %s \"$OUT/%s.txt\" \"$OUT/%s.esperado\" || falhas=$((falhas + 1))\n\n"
                     "Example of a working test case (write the new case in this form):\n"
                     "# caso %s: example test case\ncasos=$((casos + 1))\n(   unset SNX_CLAUDE\n"
                     "    echo \"hello\"\n) > \"$OUT/%s.txt\" 2>&1\n"
                     "printf '%%s\\n' \"hello\" > \"$OUT/%s.esperado\"\n"
                     "compara %s \"$OUT/%s.txt\" \"$OUT/%s.esperado\" || falhas=$((falhas + 1))\n" % (
                         f, n, n, n, n, n, n, n, n, n, n, n, n))
            continue
        if not os.path.isfile(os.path.join(HERE, f)):   # M837: a new probe
            m = NEW_PROBE.fullmatch(f)
            code += ("\n=== %s (a new file: write it with one block with an empty OLD text. It is a unified diff for "
                     "git apply in %s, made from the code of that tree)\n" % (f, os.path.expanduser("~/snx-lab/" + PROBE_TREES[m.group(1)])))
            continue
        body = open(os.path.join(HERE, f), encoding="utf-8", errors="replace").read().split("\n")
        partes = [] if (EXTERNA_PROMPT or EXTERNA) else trechos(f, body, e)   # an external AI gets the files whole
        if partes:
            code += "\n=== %s (%d lines, only the parts that the entry names. Copy each OLD text from these lines)\n%s\n" % (
                f, len(body), "\n".join("--- lines %d to %d ---\n%s" % (a + 1, b, "\n".join(body[a:b])) for a, b in partes))
            continue
        code += "\n=== %s (%d lines%s)\n%s\n" % (f, len(body), ", the first %d" % MAX_LINES if len(body) > MAX_LINES else "",
                                              "\n".join(body[:MAX_LINES]))
    # blocks of old and new text, not a unified diff: a diff of a model missed its context lines or line numbers in a
    # file of 3000 lines two times (2026-11-03, M032). A block applies only when its old text is in the file one time
    system = ("You change the scripts of a test pipeline for a game runtime. Make the smallest change that does what the "
              "entry asks. Keep the style and the comments of the file. Do not change any other behavior. Answer only "
              "with blocks in this form, one for each change:\nFILE: path\n<<<<<<< OLD\n(lines copied exactly from the "
              "file, enough of them to be found one time)\n=======\n(the new lines)\n>>>>>>> NEW\nChange only the files below. If the entry is vague, or the change needs a "
              "format or a behavior that no file of the folder shows, do not guess. Then answer only "
              "with one line: SKIP: the reason. If the change belongs in other files of this folder than the files "
              "below (the entry named the wrong file), answer only with one line: MOVE: path, path (at most 3 "
              "paths, relative to this folder). If the change needs a thing that this pipeline cannot give you (a "
              "tool, a build, a place to read or write, a step), answer only with one line: NEED: what the pipeline "
              "must get so that a later try can make the change. If the files already do what the entry asks, answer only "
              "with one line: DONE: path:line, the code that does it. Use SKIP only when the change is not worth it or "
              "cannot be made at all. Never change a "
              "doc that is not one of the files below. If the change makes a doc or a README out of date, add one line after the blocks for each doc: "
              "DOC: path: what is now out of date")
    # the local models that exist here: a patch named one that this machine does not have (2026-11-02, M008)
    try:
        import json, urllib.request
        tags = [m["name"] for m in json.load(urllib.request.urlopen("http://localhost:11434/api/tags", timeout=10))["models"]]
    except Exception:
        tags = []
    user = "The entry:\n%s\nfile: %s\nevidence: %s\nchange: %s\n\nThe local Ollama models on this machine: %s\n\nThe files:%s" % (
        e["ideia"], e.get("arquivo", ""), e.get("evidencia", ""), e.get("mudanca", "") +
        # the approach that Fernando chose in the menu "Decidir melhorias" (decidir.py)
        ("\nThe approach that the owner chose (do it this way): " + e["decisao"] if e.get("decisao") else ""),
        ", ".join(tags) or "?", code)
    # the round that made the entry: the end of its report and of its .err files. Without them the model gave SKIP to
    # entries on the time of a step ("the files do not show what step 7 waited for", M084, 2026-11-04)
    user += round_context(e.get("rodada", ""))
    antes = falha_antes(e)
    if antes:  # 2026-11-07: without the reason, the second try made the same defect again
        user += "\n\nA try before was undone for this reason. Do not make the same defect:\n%s" % antes
    if erro:  # the second try: the blocks before did not apply
        user += "\n\nYour blocks before did not apply:\n%s\nCopy each OLD text exactly from the files above." % erro
    # with tools (2026-11-04): with only the text of the named files, Opus gave SKIP to 8 of 10 entries for a
    # helper or a caller that it could not see (M106: oc.py and jsonfix.py)
    # the other models get only the files above. Their answer counts only when its blocks apply (no SKIP or MOVE)
    tools = ("\n\nYou can read and search the other files of this folder with your tools: read the callers, the "
             "helpers and the files that the scripts write before you answer. You can also read (never write) the "
             "ScarletNX trees and lab scripts that the pipeline uses: %s. Read them when the change needs their code, "
             "for example the functions under a probe patch, a log line that a script greps, or a command line." %
             ", ".join(TREES))
    # a SKIP, a MOVE, a NEED or a DONE counts only from Claude: Sonnet has the same read tools as Opus (plan part A,
    # item 3, 2026-11-15)
    recusa = [""]   # M1036: the reason of the last answer that the check refused, for the line of a failure
    caso = next((f for f in files if f.startswith(CASOS)), None)

    def check(t):
        try:
            d = blocks_to_diff(t, files)
            # plan autonomia, step 4 (Fernando, 2026-11-20): an answer with no case, or with a case out of the form, goes
            # to the next model. So a try that fails here means that no free model wrote the case (para_decidir)
            if caso and caso not in BODIES:
                raise ValueError("o patch nao tem o caso novo (%s)" % caso)
            regra = caso and forma_do_caso(BODIES[caso], os.path.basename(caso)[:-3])
            if regra:
                raise ValueError("o caso nao tem a forma: %s" % regra)
            return d
        except Exception as x:
            recusa[0] = str(x)
            raise

    def claude_ok(t):
        if sem_claude() and t.strip().startswith("SKIP:"):   # Fernando, 2026-11-20: cohere/command-a-03-2025 answered
            # "file not found" first, about 25 times in one afternoon, and the other online models were never asked
            raise ValueError("um SKIP de um modelo online, pergunta o proximo: %s" % " ".join(t.split())[:100])
        if not t.strip().startswith(("SKIP:", "MOVE:", "NEED:", "DONE:")):
            check(t)
    if EXTERNA_PROMPT:
        erros = sorted(glob.glob(os.path.join(externa_dir(e["id"]), "erro-*.txt")))
        if erros:   # the error of the external try before, whole
            user += "\n\nYour answer before was refused for this reason. Do not make the same defect:\n%s" % open(
                erros[-1], encoding="utf-8").read()
        open(EXTERNA_PROMPT, "w", encoding="utf-8").write(oc.sem_jogo(system + "\n\n" + user))
        raise Prompt(EXTERNA_PROMPT)
    if EXTERNA:
        if erro:   # no second answer in the same run: the error goes to the next prompt (erro-N.txt)
            raise RuntimeError(erro)
        QUEM[0] = os.environ.get("SNX_MELHORIA_QUEM", "externo/?")
        t = tira_cercas(open(EXTERNA, encoding="utf-8").read()).strip()
        if t.startswith(("SKIP:", "MOVE:", "NEED:", "DONE:")):
            raise Externa(" ".join(t.split("\n")[0].split())[:300])
        return check(t)
    arvore = arvore_da_probe(e, files) if sem_claude() else ""
    le = leitura(arvore)
    text, who = oc.em_cascata(LOCAL, system, user, check=check, claude_check=claude_ok,
                              claude_user=user + tools + arvore, tools="Read,Grep,Glob" if le else "",
                              cwd=HERE if le else None,
                              # M837: a new probe needs the tree, and only Claude reads it (M824 and M838: the free
                              # models wrote a corrupt patch on the first try). Since 2026-11-15 also each file that
                              # only Claude can change (plan part C, items 3, 4, 8 and 9: so_do_claude)
                              so_claude=claude or bool(antes) or any(not os.path.isfile(os.path.join(HERE, f)) or
                                                                    so_do_claude(f) for f in files),
                              dirs=TREES)
    QUEM[0] = who or ""
    if not text:
        # a block for a file out of the entry: the place is wrong, a failure of the entry (tipo_falha), not of the system
        if "not a file of the entry" in recusa[0]:
            raise Move("o modelo apontou um arquivo fora da entrada: %s" % recusa[0][:120])
        if recusa[0]:
            raise RuntimeError("no usable answer, the last one was refused: %s" % recusa[0][:160])
        raise RuntimeError("no answer from opencode, %s%s" % (LOCAL, "" if oc.SEM_CLAUDE else " or Claude (%s)" % ", ".join(oc.CLAUDE)))
    print("# aplica_melhoria: o patch veio de %s" % who, file=sys.stderr)
    open(os.path.join(HERE, "melhorias-resposta.txt"), "w", encoding="utf-8").write(text)   # the last answer, to read later
    if text.strip().startswith("SKIP:"):
        raise Skip(" ".join(text.strip()[5:].split())[:200])
    if text.strip().startswith("MOVE:"):
        raise Move(text.strip()[5:].split("\n")[0])
    if text.strip().startswith("DONE:"):
        raise Done(" ".join(text.strip()[5:].split("\n")[0].split())[:300])
    if text.strip().startswith("NEED:"):
        # 2026-11-16: no [:300] here. need_entry writes the NEED into a new entry, and a cut text made Claude drop that
        # entry as "cortada" (M1122, M1129)
        raise Need(" ".join(text.strip()[5:].split("\n")[0].split()))
    return blocks_to_diff(text, files)


def falha_antes(e):
    """The reason of the last failed try of entry e (its "tentativas:" field), or ""."""
    t = e.get("tentativas", "")
    return t.split("a ultima:", 1)[1].strip().rstrip(")") if "a ultima:" in t else ""


assert falha_antes({"tentativas": "1 (a ultima: revisao: PROBLEM: x)"}) == "revisao: PROBLEM: x"
assert falha_antes({}) == "" and falha_antes({"tentativas": "0"}) == ""


class Skip(Exception):
    """The model found the entry too vague to change the files with no guess."""


class Done(Exception):
    """M1041: the code already does what the entry asks. The argument: the place (path:line) that does it."""


class Need(Exception):
    """NEED: the change needs a thing that the pipeline cannot give the model. A new entry asks for it (2026-11-10)."""


class Prompt(Exception):   # the prompt for an external AI is written (SNX_MELHORIA_EXTERNA_PROMPT)
    pass


class Externa(Exception):   # an external AI answered SKIP, MOVE, NEED or DONE: no effect, and no try
    pass


def externa_dir(n):
    return os.path.join(HERE, "testes", "externa", "M%03d" % n)


def externa_base(e, files):
    """The SHA-1 of each file of the entry, for the check of the answer run (the files must not change between the
    prompt and the answer). No HEAD (2026-11-23): a commit of another file, by a worker or a session, refused the
    answer of M1275 with its files the same."""
    return "\n".join([
        "%s %s" % (hashlib.sha1(open(os.path.join(HERE, f), "rb").read()).hexdigest() if os.path.isfile(
            os.path.join(HERE, f)) else "-", f) for f in files]) + "\n"


def tira_cercas(t):
    """An answer copied from a browser, with no code fence lines (```, ```diff)."""
    return re.sub(r"(?m)^\s*```[\w+-]*\s*$\n?", "", t)


assert tira_cercas("```diff\nFILE: x\n```\n") == "FILE: x\n"


class Busy(Exception):
    """Worker mode: another worker holds a file of the entry. The entry waits for another pass, with no try counted."""


class Move(Exception):
    """The model says that the change belongs in other files (M124). The argument: the paths, as the model wrote them."""


def review(e, files):
    """None when a second model finds no defect in the change, else the defect. The self-test passed two changes
    that broke the rounds (2026-11-03): M019 read a file that no round writes, and M020 stopped the planner at 120 s,
    before the Opus answers and before the memory gate lets a model run."""
    import oc
    def diff(*ctx):
        import difflib   # a file outside logcls (plan part C, item 9): git does not see it, its copy is the old text
        fora_d = "".join("".join(difflib.unified_diff(open(c, encoding="utf-8").readlines(), open(f, encoding="utf-8").readlines(),
                                                      f, f, n=100000 if ctx else 3)) for f, c in COPIAS.items() if f in files)
        d = [f for f in files if not os.path.isabs(f)]   # "git diff --" with no path is the diff of the whole tree
        return ((git("diff", *ctx, "--", *d).stdout if d else "") + fora_d)[:60000]
    q = ("You review a change to the scripts of a test pipeline in this folder. The self-test passed. Find a defect "
         "that the self-test does not see. Read the callers and the other files of the folder with your tools.\n"
         "Only the files of this folder count. The other checkouts of this repo (logcls-wt/w1, w2, w3 and "
         "logcls-noite-*) get the change through git, so their old text is never a defect.\n"
         "These are defects:\n- The change reads a file, a field or a format that no script writes.\n"
         "- A time limit stops a step that can take longer: an Opus call takes minutes, and memoria_mac.py waits 300 s "
         "or more before a local model of more than 9B runs.\n- The change removes or skips an older behavior.\n"
         "- The change does nothing for the entry.\nA change that does only a part of the entry is OK. A doc or a "
         "README that the change makes out of date is OK: the pipeline records it as a new entry. The first line of your answer must be OK or PROBLEM: the "
         "defect, with the file and line.\n\nThe entry:\n%s\nchange: %s\n\nThe diff:\n%s" % (
             e["ideia"], e.get("mudanca", ""), "\0DIFF\0"))
    def first_ok(t):
        if not t.strip().split("\n")[0].strip().upper().startswith(("OK", "PROBLEM")):
            raise ValueError("no OK or PROBLEM in the first line")
    # the models with no tools get each changed file whole in the diff: with 3 lines of context, a reviewer said 3 times on
    # 2026-11-07 that WT of commit_patch.py was not defined (line 13 defines it), and undid a good M370 patch
    no_tools = q.replace(" Read the callers and the other files of the folder with your tools.",
                         " The diff has each changed file whole, and it is all that you get.")
    if any(do_juiz(f) for f in files) and sem_claude():
        # the diff goes in first: with "\0DIFF\0" in the prompt, the opencode argv raised "embedded null byte" (M1263)
        return dupla_revisao(q.replace("\0DIFF\0", diff()), first_ok, no_tools.replace("\0DIFF\0", diff("-U100000")))
    if any(do_juiz(f) for f in files):
        # plan part C, item 6: a judge change gets the other Claude model as its reviewer, with the read tools. The two
        # are both Claude, so their errors can be the same: the old cases of testes_antigos are the second control
        text, who = oc.claude_em_ordem(q.replace("\0DIFF\0", diff()), check=first_ok, timeout=1200, tools="Read,Grep,Glob",
                                       cwd=HERE, models=revisor_do_juiz(QUEM[0]))
        if not text:
            return "revisao: sem resposta do revisor"
        print("# aplica_melhoria: a revisao do juiz veio de %s" % who, file=sys.stderr)
        first = text.strip().split("\n")[0].strip()
        return None if first.upper().startswith("OK") else "revisao: " + " ".join(text.split())[:300]
    text, who = oc.em_cascata(LOCAL, "", no_tools.replace("\0DIFF\0", diff("-U100000")), check=first_ok,
                              claude_user=q.replace("\0DIFF\0", diff()), tools="Read,Grep,Glob" if leitura() else "",
                              cwd=HERE if leitura() else None, timeout=1200)
    if not text:
        return "revisao: sem resposta do revisor"
    print("# aplica_melhoria: a revisao veio de %s" % who, file=sys.stderr)
    first = text.strip().split("\n")[0].strip()
    if not first.upper().startswith("OK") and not who.startswith("claude/"):
        # Opus with tools checks the PROBLEM of a model with no tools before the undo. On 2026-11-07 the free reviewers
        # undid good patches with defects that were not there: WT of commit_patch.py "not defined" (line 13 defines
        # it), and "git apply --index is not in older Git" (it is in all of them)
        again, _ = oc.ask_claude(q.replace("\0DIFF\0", diff()) + "\n\nAnother reviewer, with no tools, found this "
                                 "defect. Read the files and check it. If the defect is not real, and you find no other "
                                 "defect, the first line is OK:\n" + " ".join(text.split())[:2000],
                                 oc.CLAUDE, timeout=1200, tools="Read,Grep,Glob", cwd=HERE)   # Sonnet, then Opus
        again_first = (again or "").strip().split("\n")[0].strip().upper()
        if again_first.startswith("OK"):
            print("# aplica_melhoria: o Claude conferiu e nao viu o defeito: %s" % first[:200], file=sys.stderr)
            return None
        if again_first.startswith("PROBLEM"):
            print("# aplica_melhoria: o Claude confirmou o defeito", file=sys.stderr)
            text = again
        # no answer from Opus: the PROBLEM of the first reviewer stands
    first = text.strip().split("\n")[0].strip()
    return None if first.upper().startswith("OK") else "revisao: " + " ".join(text.split())[:300]


# the local reviewers of an external try, one for each reviewer of the judge, of 2 families (validate_step.py has the
# same defaults)
REVISORES_LOCAIS = (os.environ.get("SNX_REVISOR_LOCAL", "devstral-small-2:24b"),
                    os.environ.get("SNX_REVISOR_LOCAL_ALT", "gpt-oss:20b").split(",")[0])


def dupla_revisao(q, first_ok, q_local=""):
    """Fernando, 2026-11-20: with Claude off, a judge change needs OK from 2 free online models of 2 providers. Neither
    is of the provider of the patch. Both read the folder with the agent so-leitura (a copy). An external try
    (Fernando, 2026-11-23): when no online model answers a reviewer, a local model of REVISORES_LOCAIS reviews q_local,
    which has the changed files whole. -> None, or the reason."""
    import oc
    pasta = oc.copia_leitura(HERE)
    try:
        usados = [QUEM[0]]
        for k in (1, 2):
            oc._ONLINE_FALHOU = False   # each reviewer asks the whole list again
            fora = fora_revisao(oc.FREE, usados)
            text, who = oc.online_primeiro("revisor %d do juiz" % k, "", q, check=first_ok, skip=fora, pasta=pasta)
            if not text and EXTERNA and q_local:   # skip=FREE: no online model again, only the local one
                text, who = oc.em_cascata(REVISORES_LOCAIS[k - 1], "", q_local, check=first_ok, skip=oc.FREE)
            if not text:
                return "revisao: sem resposta do revisor %d do juiz" % k
            first = text.strip().split("\n")[0].strip()
            print("# aplica_melhoria: revisor %d do juiz, %s: %s" % (k, who, first[:120]), file=sys.stderr)
            if not first.upper().startswith("OK"):
                return "revisao (%s): %s" % (who, " ".join(text.split())[:300])
            usados.append(who)
        return None
    finally:
        shutil.rmtree(pasta, ignore_errors=True)


def familia(m):
    """The model family of a model id: "opencode-go/glm-5.3-flash" -> "glm"."""
    return re.match(r"[a-z]*", m.split("/")[-1].lower()).group()


def fora_revisao(models, usados):
    """The models that cannot review: the provider of each used model, but OpenCode Go only for the same family
    (Fernando, 2026-11-21: a glm-5.3 patch can get a deepseek or kimi review of Go, never a glm one)."""
    provs = {u.split("/", 1)[0] for u in usados} - {"opencode-go"}
    fams = {familia(u) for u in usados if u.startswith("opencode-go/")}
    return {m for m in models if m.split("/", 1)[0] in provs or (m.startswith("opencode-go/") and familia(m) in fams)}


assert fora_revisao(["opencode-go/glm-5.3-flash", "opencode-go/kimi-k3.1-pro", "cohere/c", "agnes/a"],
                    ["opencode-go/glm-5.3", "cohere/x"]) == {"opencode-go/glm-5.3-flash", "cohere/c"}


def revisor_do_juiz(who):
    """The Claude models that can review a judge change of who: never the model that wrote it."""
    return [m for m in __import__("oc").CLAUDE if "claude/" + m != who]


DOCS = []    # the "DOC: path: what" lines of the last answer: docs that the change makes out of date
BODIES = {}   # the new text of each file of the last blocks: written directly when git apply refuses their diff


def blocks_to_diff(text, files):
    """The blocks of the answer as one unified diff of the files, for git apply (repair_diff.blocks_to_diff, which the
    generators of the rounds also use). Raises with the reason of a block whose OLD text is not in its file exactly one
    time."""
    from repair_diff import BLOCK, blocks_to_diff as to_diff
    # a file outside logcls (FORA_OK, plan part C, item 9) has an absolute path, and repair_diff takes only paths under
    # its root. Its blocks apply here, with the OLD text exactly one time, and they give a body but no diff
    fora_b = {}
    for f, old, rep in BLOCK.findall(text):
        if os.path.isabs(f) and f in files:
            cur = fora_b.get(f) if f in fora_b else open(f, encoding="utf-8").read()
            if cur.count(old) != 1:
                raise ValueError("the OLD text of a block of %s is there %d times, not 1: %s" % (f, cur.count(old), old[:80]))
            fora_b[f] = cur.replace(old, rep, 1)
    diff, bodies = to_diff(BLOCK.sub(lambda m: "" if m.group(1) in fora_b else m.group(0), text), HERE, files)
    DOCS[:] = [l[4:].strip() for l in text.split("\n") if l.startswith("DOC:") and l[4:].strip()]
    BODIES.clear()
    BODIES.update(bodies)
    BODIES.update(fora_b)
    if not BODIES:
        raise ValueError("the answer has no block")
    return diff


def need_entry(e, need):
    """A NEED of the model becomes an open entry of high priority, once for each entry. -> its id, None when it is open
    already, or the reason when need:MX was discarded (M1174, 2026-11-17: need:M1134 came and went out 3 times)."""
    chave = "need:M%03d" % e["id"]
    for p in arquiva_melhorias.caminhos(md):
        t = open(p, encoding="utf-8").read() if os.path.exists(p) else ""
        i = t.find("  - chave: %s\n" % chave)
        if i >= 0:
            head = t[t.rfind("\n- **M", 0, i) + 1:].split("\n", 1)[0]
            return re.sub(r"^- \*\*M\d+\*\*, ", "", head)[:200]
    # the files that the NEED names, else the two files of the models (M1167 needed lib/jogar.sh)
    arq = ", ".join(valid_files(re.sub(r"[`'\"()]", " ", need))) or "aplica_melhoria.py, oc.py"
    # the ID lock of melhorias.adiciona, also in a worker (md is the list of the main tree)
    os.makedirs(os.path.join(os.path.dirname(md), "testes"), exist_ok=True)
    with open(os.path.join(os.path.dirname(md), "testes", ".melhorias-id.lock"), "w") as idl, open(md + ".lock", "w") as lock:
        fcntl.flock(idl, fcntl.LOCK_EX)
        fcntl.flock(lock, fcntl.LOCK_EX)
        t = open(md, encoding="utf-8").read()
        if chave in t:
            return None
        ids = [int(x) for p in [md] + arquiva_melhorias.caminhos(md) if os.path.exists(p)
               for x in re.findall(r"^- \*\*M(\d+)\*\*", open(p, encoding="utf-8").read(), re.M)]
        n = max(ids or [0]) + 1
        t = t.rstrip("\n") + "\n" + (
            "- **M%03d**, aberta: Ampliar o pipeline para que a M%03d possa ser feita: %s\n  - data: %s\n"
            "  - rodada: nenhuma (aplica_melhoria.py, linha NEED da M%03d)\n  - arquivo: %s\n"
            "  - evidencia: o modelo da M%03d respondeu NEED: %s\n  - mudanca: dar ao aplica_melhoria.py (ou a outra "
            "etapa) o que falta, e reabrir a M%03d depois\n  - origem: pipeline (linha NEED do modelo)\n"
            "  - chave: %s\n  - prioridade: 9\n  - categoria: Script\n" % (
                n, e["id"], need[:150], time.strftime("%Y-%m-%d"), e["id"], arq, e["id"], need, e["id"], chave))
        open(md, "w", encoding="utf-8").write(t)
    return n


def doc_entries(e, h):
    """Each DOC line of the answer becomes a new entry for a person (Fernando, 2026-11-07). -> the new ids."""
    if not DOCS:
        return []
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        t = open(md, encoding="utf-8").read()
        ids = [int(x) for p in [md] + arquiva_melhorias.caminhos(md) if os.path.exists(p)
               for x in re.findall(r"^- \*\*M(\d+)\*\*", open(p, encoding="utf-8").read(), re.M)]
        n, out = max(ids or [0]), []
        for d in DOCS:
            path, _, what = d.partition(":")
            n += 1
            out.append(n)
            t = t.rstrip("\n") + "\n" + (
                "- **M%03d**, aberta: a documentacao ficou desatualizada: %s\n  - data: %s\n  - rodada: nenhuma "
                "(aplica_melhoria.py, depois da M%03d)\n  - arquivo: %s\n  - evidencia: commit %s, da M%03d\n"
                "  - mudanca: %s\n  - origem: pipeline (linha DOC do modelo)\n  - chave: doc:M%03d:%s\n"
                "  - categoria: Script\n" % (n, what.strip()[:150], time.strftime("%Y-%m-%d"), e["id"], path.strip(),
                                            h, e["id"], what.strip(), e["id"], path.strip()))
        open(md, "w", encoding="utf-8").write(t)
    return out


def diff_dos_casos(saida):
    """The diff that compara printed under each FALHOU line, on one line (2026-11-23: an external AI got only "1 de 99
    caso(s) com diferenca (M1265)" two times, and its case kept the stderr of oc.ask in the output). -> "" or ": ..."."""
    partes, dentro = [], False
    for l in saida.split("\n"):
        if l.startswith("FALHOU "):
            dentro = True
        elif l.startswith(("OK ", "testa-pipeline:", "ATUALIZADO ")):
            dentro = False
        if dentro and not l.startswith(("---", "+++", "@@")):
            partes.append(TMP_OUT.sub("$OUT", l.strip()))
    # an external AI gets the whole diff in its next prompt (2026-11-23: the cut at 800 kept the expected lines, full of
    # temporary paths, and lost the error at the end). The paths are $OUT, as the case writes them
    return (": " + " | ".join(p for p in partes if p))[:4000 if EXTERNA else 800] if partes else ""


TMP_OUT = re.compile(r"(?:/private)?/var/folders/[^/\s]+/[^/\s]+/T/tmp\.[A-game-A-z0-9]+")
assert TMP_OUT.sub("$OUT", "-ios|/var/folders/n4/_42wd/T/tmp.NgFmuAwZAq/home | x") == "-ios|$OUT/home | x"


assert diff_dos_casos("OK a\nFALHOU b:\n--- e\n+++ r\n@@ -1 +1,2 @@\n+# x: rc 1\n ok\nOK c\ntesta-pipeline: 1") == \
    ": FALHOU b: | +# x: rc 1 | ok"
assert diff_dos_casos("OK a\ntesta-pipeline: 0") == ""


def checks(files):
    """The syntax of each changed file, then the self-test. The first failure as text, or None."""
    for f in files:
        p = os.path.join(HERE, f)
        m = NEW_PROBE.fullmatch(f)
        if m and m.group(1) in PROBE_TREES:   # M837: a probe applies in the tree of its platform, or it is no probe
            t = os.path.expanduser("~/snx-lab/" + PROBE_TREES[m.group(1)])
            r = subprocess.run(["git", "-C", t, "apply", "--check", p], capture_output=True, text=True)
            if r.returncode:
                return "%s: nao aplica na %s: %s" % (f, t, (r.stderr.strip().split("\n") or ["?"])[0][:140])
            continue
        r = (subprocess.run(["bash", "-n", p], capture_output=True, text=True) if f.endswith(".sh") else
             subprocess.run([sys.executable, "-I", "-m", "py_compile", p], capture_output=True, text=True)
             if f.endswith(".py") else None)
        if r and r.returncode:
            return "%s: %s" % (f, (r.stderr.strip().split("\n") or ["?"])[-1][:160])
    # 2026-11-10: the M293 commit (560ac3b) left a "=======" line of a change block in etapas/auto.sh, and bash -n
    # passes on it. A new line that is only a block marker is a part of the answer, not of the change
    d = [f for f in files if not os.path.isabs(f)]   # "git diff --" with no path is the diff of the whole tree
    added = git("diff", "-U0", "--", *d).stdout if d else ""
    m = re.search(r"^\+(=======|<<<<<<< ?\w*|>>>>>>> ?\w*)\s*$", added, re.M)
    if m:
        return "o patch deixa uma linha de marcador de bloco (%s)" % m.group(1)
    r = subprocess.run([os.path.join(HERE, "testa-pipeline.sh")], capture_output=True, text=True, timeout=900)
    if r.returncode == 0:
        return testes_antigos(files)
    # the names of the cases that failed: a case that fails for each entry is a fault of the test, not of the entry
    # (2026-11-06: 6 entries failed on "1 de 34", and no line said which case)
    casos = re.findall(r"^FALHOU ([^:\s]+)", r.stdout, re.M)
    # M1070: the port of one probe failed on the other probes that still do not apply, 2 times for each of 12 ports.
    # The loop at the top of checks() applied each probe of the entry in its own tree, so that is its whole judge
    so_portes = files and all(NEW_PROBE.fullmatch(f) and f.startswith("probes/switch2") for f in files)
    if casos and set(casos) <= {"probes-switch2"} and so_portes:
        print("aplica_melhoria: o caso probes-switch2 falha por outras probes. As desta entrada aplicam", flush=True)
        return None
    # 2026-11-10: a base that moved broke the probes of probes/switch2, and that case undid M423 and M426, which do not
    # touch probes. Such a failure is not the entry's: the probes get their port (porta_probes.py), and the test runs again
    if casos and set(casos) <= {"probes-switch2"} and not any(f.startswith("probes/") for f in files):
        w = os.path.expanduser("~/snx-lab/wt-switch2")
        with integra():   # wt-switch2 is shared by the workers
            subprocess.run([sys.executable, "-I", os.path.join(HERE, "porta_probes.py"), w,
                            os.path.join(HERE, "probes", "switch2"), "--categoria", "SW2"], timeout=900)
            r = subprocess.run([os.path.join(HERE, "testa-pipeline.sh")], capture_output=True, text=True, timeout=900)
        casos = re.findall(r"^FALHOU ([^:\s]+)", r.stdout, re.M)
        if r.returncode == 0 or set(casos) <= {"probes-switch2"}:
            print("aplica_melhoria: o caso probes-switch2 falha por uma base que mudou, nao pela entrada", flush=True)
            return testes_antigos(files)
    return "testa-pipeline: %s%s%s" % ((r.stdout.strip().split("\n") or ["?"])[-1][:160],
                                       " (%s)" % " ".join(casos) if casos else "", diff_dos_casos(r.stdout))


def testes_antigos(files):
    """Plan part C, item 5: a change to testa-pipeline.sh also runs the testa-pipeline.sh of the base commit on the
    changed tree, so a change that removes or weakens a case fails. Another judge file needs no second run: the cases of
    the base commit are the cases of now. -> the failure as text, or None."""
    if "testa-pipeline.sh" not in files:
        return None
    base = BASE or "HEAD"   # worker mode: the main tree when this apply started, also after a cherry-pick in no_main
    velho = git("show", "%s:testa-pipeline.sh" % base).stdout
    if not velho.strip():
        return "os casos do commit base: sem testa-pipeline.sh em %s" % base
    p = os.path.join(HERE, ".testa-pipeline-base.sh")   # in HERE: the script finds its folder by its own path
    with open(p, "w", encoding="utf-8") as f:
        f.write(velho)
    os.chmod(p, 0o755)
    try:
        r = subprocess.run([p], capture_output=True, text=True, timeout=900)
    finally:
        os.remove(p)
    if r.returncode == 0:
        return None
    casos = re.findall(r"^FALHOU ([^:\s]+)", r.stdout, re.M)
    # no "testa-pipeline" in the text: melhorias-todas.sh (tipo_falha) counts that as a failure of the system
    return "os casos do commit base falham: %s" % (" ".join(casos) or "saida %d" % r.returncode)


def arquiva(md):
    """The feita and descartada entries go to their files (arquiva_melhorias.py). -> the files for git add."""
    arquiva_melhorias.arquiva(md)
    return [md] + [p for p in arquiva_melhorias.caminhos(md) if os.path.exists(p)]


def save_files(eid, ideia, files):
    """The arquivo: field of entry eid becomes FILES (M124), so that a later try uses them too."""
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        lines = open(md, encoding="utf-8").read().split("\n")
        e = next((x for x in parse(lines) if x["id"] == eid and x["ideia"] == ideia), None)
        if not e:
            return
        k = e["at"] + 1
        while k < len(lines) and lines[k].startswith("  - "):
            if lines[k].startswith("  - arquivo: "):
                lines[k] = "  - arquivo: %s (antes: %s)" % (", ".join(files), lines[k][len("  - arquivo: "):][:120])
                write(lines)
                return
            k += 1
        lines.insert(k, "  - arquivo: %s" % ", ".join(files))
        write(lines)


def save(eid, state, note, ideia=None):
    """The state or the tries of entry eid, in the file as it is now: the model takes minutes, and an entry that came in
    meanwhile was lost when the copy of the start went back (2026-11-03, two entries of the night)."""
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)   # melhorias.py of another pass can write at the same time
        lines = open(md, encoding="utf-8").read().split("\n")
        # the id and the idea: two entries had one id (M013), and the second stayed open after its commit (2026-11-03)
        e = next((x for x in parse(lines) if x["id"] == eid and (ideia is None or x["ideia"] == ideia)), None)
        if e:
            mark(lines, e, state, note)
            write(lines)
            if EXTERNA and not state:   # the whole reason, for the second prompt (externa.sh)
                os.makedirs(externa_dir(eid), exist_ok=True)
                open(os.path.join(externa_dir(eid), "erro-%s.txt" % note.split(" ")[0]), "w", encoding="utf-8").write(
                    re.sub(r"^\d+ \(a ultima: (.*)\)$", r"\1", note, flags=re.S) + "\n")
            if not state:
                arquiva_melhorias.arquiva(md, travado=True)   # an entry that went to decidir (mark): MELHORIAS-DECIDIR.md


def parts_of(text, files):
    """The lines "PART: path, path | change" of a split answer. -> [(files, change)]. Raises when the parts are fewer
    than 2, when a part has no file or more than 3, or when a file of FILES is in no part."""
    out = []
    for l in text.split("\n"):
        m = re.match(r"\s*PART:\s*(.*?)\s*\|\s*(.+)$", l)
        if m:
            fs = [f for f in valid_files(m.group(1), None) if f in files]
            if not 1 <= len(fs) <= 3:
                raise ValueError("a part with %d files of the entry: %s" % (len(fs), l[:120]))
            out.append((fs, m.group(2).strip()))
    sem = set(files) - {f for fs, _ in out for f in fs}
    if len(out) < 2 or sem:
        raise ValueError("%d parts, files in no part: %s" % (len(out), " ".join(sorted(sem))))
    return out


def divide(e):
    """Fernando, 2026-11-13: an entry with more than 3 files becomes 2 or more entries of 1 to 3 files, and each one works
    without the others. A model gives the parts (oc.em_cascata). With no answer that passes parts_of, one entry for each
    file. Before, the entry waited for a person ("divida a entrada"), and M967 waited the whole night.
    SNX_MELHORIA_DIVISAO: a file with the answer, in place of the model (testa-pipeline.sh). -> (parts, who)."""
    files = valid_files(e.get("arquivo", ""), None)
    if os.environ.get("SNX_MELHORIA_DIVISAO"):
        text, who = open(os.environ["SNX_MELHORIA_DIVISAO"], encoding="utf-8").read(), "SNX_MELHORIA_DIVISAO"
    else:
        import oc
        system = ("You split one entry of a list of changes to the scripts of a test pipeline. The entry names more files "
                  "than one change can take. Split it into 2 or more parts. Each part changes 1 to 3 of the files of the "
                  "entry. Each part must work and pass the tests without the other parts: keep a function and its "
                  "callers in the same part. Each file of the entry goes into a part. Answer only with one line for "
                  "each part, in this form:\nPART: path, path | the change of this part, in one sentence")
        user = "The entry:\n%s\nfiles: %s\nevidence: %s\nchange: %s%s" % (
            e["ideia"], ", ".join(files), e.get("evidencia", ""), e.get("mudanca", ""),
            "\nThe approach that the owner chose: " + e["decisao"] if e.get("decisao") else "")
        text, who = oc.em_cascata(LOCAL, system, user, check=lambda t: parts_of(t, files),
                                  claude_user=user + "\n\nRead the files with your tools before you split.",
                                  tools="Read,Grep,Glob", cwd=HERE, dirs=TREES)
    try:
        return parts_of(text or "", files), who
    except ValueError as ex:
        print("# aplica_melhoria: sem divisao do modelo (%s), uma entrada por arquivo" % ex, file=sys.stderr)
        return [([f], e.get("mudanca", "")) for f in files], "uma por arquivo"


def split_entry(e, parts, who):
    """The parts become open entries at the end of the list, and E becomes descartada. -> the new ids, or [] when E is
    no longer open (a worker split it before)."""
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        lines = open(md, encoding="utf-8").read().split("\n")
        x = next((y for y in parse(lines) if y["id"] == e["id"] and y["ideia"] == e["ideia"] and y["estado"] == "aberta"), None)
        if not x:
            return []
        campos = []   # the fields of E that each part keeps
        k = x["at"] + 1
        while k < len(lines) and lines[k].startswith("  - "):
            if not lines[k].startswith(("  - arquivo: ", "  - mudanca: ", "  - tentativas: ", "  - chave: ")):
                campos.append(lines[k])
            k += 1
        ids = [int(y) for p in [md] + arquiva_melhorias.caminhos(md) if os.path.exists(p)
               for y in re.findall(r"^- \*\*M(\d+)\*\*", open(p, encoding="utf-8").read(), re.M)]
        novos = list(range(max(ids or [0]) + 1, max(ids or [0]) + 1 + len(parts)))
        mark(lines, x, "descartada", "dividida em %s pelo pipeline, mais de 3 arquivos, divisao de %s" % (
            ", ".join("M%03d" % n for n in novos), who))
        while lines and not lines[-1].strip():
            lines.pop()
        for i, (n, (fs, mud)) in enumerate(zip(novos, parts), 1):
            outros = ", ".join("M%03d" % m for m in novos if m != n)
            lines += ["- **M%03d**, aberta: %s (parte %d de %d da M%03d)" % (n, x["ideia"], i, len(parts), x["id"])] + campos + [
                "  - arquivo: %s" % ", ".join(fs),
                "  - mudanca: %s (a mudanca toda da M%03d: %s)" % (mud, x["id"], x.get("mudanca", "")),
                "  - parte: %d de %d, junto com %s" % (i, len(parts), outros),
                "  - chave: %s:parte%d" % (x.get("chave", "M%03d" % x["id"]), i)]
        write(lines + [""])
    return novos


def autor():
    """Who wrote the patch, for the commit: an external AI by its name (R3), else the pipeline (the old form)."""
    return QUEM[0] if EXTERNA and QUEM[0].startswith("externo/") else "the pipeline"


def externa_recusa(e, files):
    """The reason why an external AI cannot do entry e, or "" (externa.sh, design R4 and E5)."""
    if e.get("dividir"):
        return "tem mais de 3 arquivos: divida a entrada antes (uma passada divide sozinha)"
    if any(NEW_PROBE.fullmatch(f) and not os.path.isfile(os.path.join(HERE, f)) for f in files):
        return "precisa de uma probe nova: so um modelo que le a arvore do ScarletNX a escreve"
    n = int((re.match(r"(\d+)", e.get("externa", "0")) or ["", "0"])[1])
    if (EXTERNA or EXTERNA_PROMPT) and n >= EXTERNA_MAX:   # also before the prompt, so no answer is lost
        return "ja teve %d tentativas externas" % n
    return ""


def de_volta_do_decidir(lines, n):
    """Entry n of MELHORIAS-DECIDIR.md back in MELHORIAS.md, with no "decidir (...):" head, for an external try (R4).
    -> the lines of MELHORIAS.md."""
    dec = os.path.join(os.path.dirname(os.path.abspath(md)), "MELHORIAS-DECIDIR.md")
    if not os.path.exists(dec):
        return lines
    t = open(dec, encoding="utf-8").read()
    m = re.search(r"(?ms)^- \*\*M%03d\*\*, .*?(?=^- \*\*M|\Z)" % n, t)
    if not m:
        return lines
    bloco = re.sub(r"\*\*, aberta: decidir \([^)]*\): ", "**, aberta: ", m.group(0), count=1)
    bloco = re.sub(r"\*\*, aberta: decidir: ", "**, aberta: ", bloco, count=1)
    open(dec, "w", encoding="utf-8").write(t[:m.start()] + t[m.end():])
    lines = lines + [l for l in bloco.rstrip("\n").split("\n")]
    write(lines)
    print("aplica_melhoria: M%03d volta do Decidir melhorias para a tentativa externa" % n)
    return open(md, encoding="utf-8").read().split("\n")


def main():
    global BASE
    os.makedirs(os.path.join(HERE, "testes"), exist_ok=True)
    # not in the test modes: testa-pipeline.sh runs inside an application (checks), and its cases call this file again
    if not (only_pick or os.environ.get("SNX_MELHORIA_RESPOSTA") or os.environ.get("SNX_MELHORIA_PATCH")):
        one = open(os.path.join(HERE, "testes", ".aplica-melhoria.lock"), "w")
        try:
            fcntl.flock(one, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            print("aplica_melhoria: outra aplicacao de melhoria roda agora, fica para depois")
            return
        # Fernando, 2026-11-13: an entry that went to MELHORIAS-DECIDIR.md comes back with its recommended approach
        # (decidir.auto), so that no entry waits for a choice that a model can make. Not in the test modes
        if not (os.environ.get("SNX_MELHORIA_DIVISAO") or EXTERNA or EXTERNA_PROMPT):
            import decidir
            decidir.auto(md)   # it prints each entry on stderr
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        lines = open(md, encoding="utf-8").read().split("\n")
        # plan part C, item 9: a file outside logcls that is read-only stays, and the entry gets a falta: line, once
        faltas = [x for x in parse(lines) if x["estado"] == "aberta" and not x.get("falta") and so_leitura(x)]
        for x in reversed(faltas):
            k = x["at"] + 1
            while k < len(lines) and lines[k].startswith("  - "):
                k += 1
            lines.insert(k, "  - falta: %s is read-only" % ", ".join(so_leitura(x)))
        if faltas and not only_pick:
            write(lines)
            lines = open(md, encoding="utf-8").read().split("\n")
        # an open entry with only files that Fernando opens is never picked: it goes to decidir now (para_decidir)
        if (EXTERNA or EXTERNA_PROMPT) and only_id is not None and not any(x["id"] == only_id for x in parse(lines)):
            lines = de_volta_do_decidir(lines, only_id)
        travadas = [x for x in parse(lines) if x["estado"] == "aberta" and para_decidir(x, None)
                    and not ((EXTERNA or EXTERNA_PROMPT) and x["id"] == only_id)]
        if travadas and not only_pick:
            for x in travadas:
                lines[x["at"]] = re.sub(r"\*\*, aberta: ", "**, aberta: decidir (%s): " % para_decidir(x, None), lines[x["at"]], count=1)
                print("aplica_melhoria: M%03d vai para o Decidir melhorias (%s)" % (x["id"], para_decidir(x, None)))
            write(lines)
            arquiva_melhorias.arquiva(md, travado=True)
            lines = open(md, encoding="utf-8").read().split("\n")
        e, tries = pick(parse(lines))   # under the lock of the list: the pick and the claim of a worker are atomic
    if not e:
        print("aplica_melhoria: nenhuma entrada aberta para o pipeline")
        return
    TRIES[0] = tries
    files = files_of(e)
    if only_pick:
        print("M%03d %s" % (e["id"], " ".join(valid_files(e.get("arquivo", ""), None) if e.get("dividir") else files)))
        return
    if EXTERNA or EXTERNA_PROMPT:
        recusa = externa_recusa(e, files)
        if recusa:
            print("aplica_melhoria: M%03d: %s" % (e["id"], recusa))
            return
        tries = int((re.match(r"(\d+)", e.get("externa", "0")) or ["", "0"])[1])
        TRIES[0] = tries
    if e.get("dividir"):
        parts, who = divide(e)
        with integra():
            novos = split_entry(e, parts, who)
            if novos:
                commit_lista("melhorias: M%03d dividida em %d partes" % (e["id"], len(novos)))
        print("aplica_melhoria: M%03d dividida em %s (mais de 3 arquivos, divisao de %s)" % (
            e["id"], ", ".join("M%03d" % n for n in novos) or "nada, ja nao estava aberta", who))
        return
    if WORKER:   # the worktree of a worker starts each entry at the HEAD of the main tree
        BASE = git("rev-parse", "HEAD", d=MAIN).stdout.strip()
        git("reset", "-q", "--hard", BASE)
    # testes-pipeline too (M367): a failed try sets it back with checkout, and that took the work of a person
    if git("status", "--porcelain", "--", *files, "testes-pipeline").stdout.strip():
        print("aplica_melhoria: M%03d: %s tem mudancas sem commit, fica para depois" % (e["id"], " ".join(files)))
        return
    caso = caso_de(e)
    com_caso = lambda fs: fs + [caso] if caso else fs   # not in claim: one file for each entry, no other worker writes it
    if EXTERNA_PROMPT:
        os.makedirs(externa_dir(e["id"]), exist_ok=True)
    if EXTERNA:
        bp = os.path.join(externa_dir(e["id"]), "base.txt")
        if not os.path.exists(bp) or open(bp, encoding="utf-8").read() != externa_base(e, com_caso(files)):
            print("aplica_melhoria: M%03d: os arquivos mudaram, gere outro prompt" % e["id"])
            return
    LIMPA[:] = com_caso(files)
    try:
        try:
            # M124: the right files, then the model again with them. 2026-11-13 (Fernando): up to MAX_MOVES places in one
            # try, while each one is new. Before, the second MOVE ended the try: the cut to 3 files took etapas/medir.sh
            # out of the first MOVE of M967, and the second MOVE asked for it again
            vistos = [files]
            while True:
                try:
                    diff = diff_of(e, com_caso(files))
                    break
                except Move as mv:
                    novos = valid_files(str(mv), None)   # a GATE file too since 2026-11-15: juiz_ok protects it
                    if not novos or (novos == files and len(vistos) == 1):
                        raise RuntimeError("o modelo apontou outro lugar que nao existe aqui: %s" % str(mv)[:120])
                    if novos in vistos:
                        raise Move("o modelo apontou de novo um lugar que ja veio: %s" % " ".join(novos))
                    if len(vistos) > MAX_MOVES:
                        raise Move("o modelo apontou outro lugar %d vezes: %s" % (len(vistos), " ".join(novos)))
                    if len(novos) > 3:   # the next pick splits the entry (divide), and this try does not count
                        desfaz()
                        save_files(e["id"], e["ideia"], novos)
                        print("aplica_melhoria: M%03d: o lugar certo tem %d arquivos (%s), a proxima vez divide a entrada"
                              % (e["id"], len(novos), " ".join(novos)))
                        return
                    if git("status", "--porcelain", "--", *novos).stdout.strip():
                        raise RuntimeError("o lugar certo (%s) tem mudancas sem commit" % " ".join(novos))
                    if not claim(novos):
                        raise Busy("o lugar certo (%s) esta com outro worker" % " ".join(novos))
                    LIMPA.extend(novos)
                    save_files(e["id"], e["ideia"], novos)
                    e["arquivo"] = ", ".join(novos)
                    print("aplica_melhoria: M%03d: o lugar certo e %s, e nao %s" % (e["id"], " ".join(novos), " ".join(files)), flush=True)
                    files = novos
                    vistos.append(novos)
        except ValueError as ex:   # a block that does not apply: one more try with the reason
            diff = diff_of(e, com_caso(files), str(ex))
        # plan part C, item 3 (decision D3): only a patch of Claude changes the judge, a .md file or a file outside
        # logcls. Another model's patch goes once more to the ladder, with Claude directly
        if not juiz_ok(diff, QUEM[0]):
            print("# aplica_melhoria: o juiz so muda pelo Claude, e o patch veio de %s: pergunta o Claude" % QUEM[0],
                  file=sys.stderr)
            diff = diff_of(e, com_caso(files), claude=True)
            if not juiz_ok(diff, QUEM[0]):
                raise RuntimeError("o juiz so muda pelo Claude (o patch veio de %s)" % QUEM[0])
    except Move as ex:
        why = str(ex)[:160] if str(ex).startswith("o modelo apontou") else "o modelo apontou outro lugar: %s" % str(ex)[:120]
        save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, why), e["ideia"])
        desfaz()
        print("aplica_melhoria: M%03d: sem patch, %s" % (e["id"], why))
        return
    except Need as ex:   # the entry stays open, and a new entry of high priority asks for what the model lacks
        desfaz()
        n = need_entry(e, str(ex))
        if isinstance(n, str):   # need:MX went out: MX waits for Fernando (para_decidir reads "decisao:")
            save(e["id"], None, "%d (a ultima: decisao: a need:M%03d saiu, %s)" % (tries + 1, e["id"], n), e["ideia"])
            print("aplica_melhoria: M%03d: vai para decidir, a need:M%03d saiu: %s" % (e["id"], e["id"], n))
            return
        save(e["id"], None, "%d (a ultima: o modelo precisa de: %s%s)" % (tries + 1, str(ex)[:120],
                                                                       ", M%d aberta" % n if n else ""), e["ideia"])
        print("aplica_melhoria: M%03d: fica aberta, o pipeline precisa de: %s%s" % (e["id"], ex, " (M%d)" % n if n else ""))
        return
    except Busy as ex:
        desfaz()
        print("aplica_melhoria: M%03d: %s, fica para outra passada" % (e["id"], ex))
        return
    except Prompt as ex:
        desfaz()
        open(os.path.join(externa_dir(e["id"]), "base.txt"), "w", encoding="utf-8").write(externa_base(e, com_caso(files)))
        print("aplica_melhoria: M%03d: prompt em %s" % (e["id"], ex))
        return
    except Externa as ex:
        desfaz()
        print("aplica_melhoria: M%03d: a IA externa respondeu: %s" % (e["id"], ex))
        return
    except Done as ex:   # M1041: an old entry whose change is already in the code, with the place as its proof
        desfaz()
        with integra():
            save(e["id"], "descartada", "pelo pipeline, o codigo ja faz o que ela pede: %s" % ex, e["ideia"])
            commit_lista("melhorias: M%03d descartada, o codigo ja faz" % e["id"])
        print("aplica_melhoria: M%03d: descartada, o codigo ja faz o que ela pede: %s" % (e["id"], ex))
        return
    except Skip as ex:   # a person can open the entry again with a clearer change
        desfaz()
        if not QUEM[0].startswith("claude/"):   # Fernando, 2026-11-20: a SKIP counts only from Claude. With Claude off,
            # 79 entries in one night went out on "file not found" from free models that did not read the file. As a
            # try, it still went out after 2 decisions (M1194). So no try counts: the next pass asks again
            print("aplica_melhoria: M%03d: SKIP de %s, que nao e o Claude (%s), fica para outra passada" % (
                e["id"], QUEM[0] or "?", str(ex)[:120]))
            return
        if e.get("decisao"):   # 2026-11-16: 16 entries with a good idea went out as vague. With the approach of
            # Fernando, a SKIP is one try, and the entry stays open with the reason for the next try
            save(e["id"], None, "%d (a ultima: SKIP com a abordagem do Fernando: %s)" % (tries + 1, str(ex)[:120]), e["ideia"])
            print("aplica_melhoria: M%03d: fica aberta, SKIP com a abordagem do Fernando: %s" % (e["id"], ex))
            return
        with integra():
            save(e["id"], "descartada", "pelo pipeline, o modelo nao achou como mudar sem adivinhar: %s" % ex, e["ideia"])
            commit_lista("melhorias: M%03d descartada pelo modelo" % e["id"])
        print("aplica_melhoria: M%03d: descartada pelo modelo, %s" % (e["id"], ex))
        return
    except Exception as ex:
        if sem_cota():   # plan part C, item 10: no answer for the Claude limit is not a try of the entry
            desfaz()
            print("aplica_melhoria: M%03d: o Claude esta sem cota (%s), fica para outra passada" % (e["id"], sem_cota()))
            return
        fim = sem_modelo_com_cota()
        if fim:   # M1265: no provider has quota, so the try is not the fault of the entry; melhorias-todas.sh stops
            desfaz()
            print("aplica_melhoria: M%03d: parar a passada: %s" % (e["id"], fim))
            return
        why = " ".join(str(ex).split())[:160]
        save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, why), e["ideia"])
        desfaz()
        print("aplica_melhoria: M%03d: sem patch, %s" % (e["id"], why))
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
                diff = diff_of(e, com_caso(files), err)
                open(pf, "w", encoding="utf-8").write(diff)
                ctx = [] if not git("apply", "--check", "--recount", pf).returncode else ["-C1"]
            except Exception:
                pass
    # the files outside logcls (plan part C, item 9) are in BODIES only, with their absolute path
    fora_t = [f for f in BODIES if os.path.isabs(f)]
    touched = [l[6:].strip() for l in diff.split("\n") if l.startswith("+++ b/")] + fora_t
    why, cota = None, ""
    if not touched or any(t not in com_caso(files) for t in touched):
        why = "o patch muda arquivos fora da entrada (%s)" % " ".join(touched)[:120]
    elif caso and caso not in touched:   # plan autonomia, step 4: the test first
        why = "o patch nao tem o caso novo (%s)" % caso
    elif caso and len(touched) < 2:
        why = "o patch so tem o caso novo, sem a mudanca"
    elif not juiz_ok(diff, QUEM[0]):   # also after the second answer for git apply, above
        why = "o juiz so muda pelo Claude (o patch veio de %s)" % QUEM[0]
    elif "testa-pipeline.sh" in touched and len(touched) > 1:   # M368: the patch cannot change the test that judges it
        why = "o patch muda o testa-pipeline.sh junto com outro arquivo (%s)" % " ".join(touched)[:120]
    elif git("apply", "--check", "--recount", *ctx, pf).returncode and not BODIES:
        why = "o patch nao aplica: %s" % git("apply", "--check", "--recount", *ctx, pf).stderr.strip()[:140]
    else:
        for f in fora_t:   # a copy first, which the undo puts back and a commit keeps (<file>.antes-MNNN)
            COPIAS[f] = "%s.antes-M%03d" % (f, e["id"])
            shutil.copy2(f, COPIAS[f])
            open(f, "w", encoding="utf-8").write(BODIES[f])
        if git("apply", "--check", "--recount", *ctx, pf).returncode:
            for f, body in BODIES.items():   # the blocks applied in memory: their text goes in, the checks decide
                if not os.path.isabs(f):
                    open(os.path.join(HERE, f), "w", encoding="utf-8").write(body)
        else:
            git("apply", "--recount", *ctx, pf)
        why = (confere_caso(caso, e) if caso else None) or checks(touched)
        # an entry can name the self-test cases that it changes ("  - esperados: cruzado"), and only a person or a
        # Claude Code session writes that field: then the expected results of those cases, and of no other, follow the
        # change (2026-11-03: M055 made the case cruzado right, and the old expected result undid it)
        allowed = [c for c in re.split(r"[,\s]+", e.get("esperados", "")) if c]
        # M368 (2026-11-07): no more "new section" rule. A patch to testa-pipeline.sh alone changed its own judge
        if why and why.startswith("testa-pipeline") and allowed:
            subprocess.run([os.path.join(HERE, "testa-pipeline.sh"), "--atualiza"], capture_output=True, text=True,
                           timeout=900)
            moved = [x for x in git("diff", "--name-only", "--", "testes-pipeline").stdout.split() if x]
            if moved and all(any(c in x for c in allowed) for x in moved):
                why = checks(touched)
                touched += moved
            else:
                git("checkout", "--", "testes-pipeline")
                why = "testa-pipeline: mudou o esperado de casos fora de esperados: %s" % " ".join(moved)[:120]
        if not why and not os.environ.get("SNX_MELHORIA_RESPOSTA") and not os.environ.get("SNX_MELHORIA_PATCH"):
            why = review(e, touched)
            cota = why == "revisao: sem resposta do revisor" and sem_cota()
        if why:
            for t in touched:   # M837: a new probe has no HEAD version. Also a new case (step 4)
                if novo(t) and os.path.isfile(os.path.join(HERE, t)):
                    os.remove(os.path.join(HERE, t))
            git("checkout", "--", *[t for t in touched if not t.startswith("testes-pipeline") and git("ls-files", "--", t).stdout.strip()])
            git("checkout", "--", "testes-pipeline")   # the files had no change before the patch (checked above)
            devolve_fora()
    if why and EXTERNA and why.startswith("revisao: sem resposta"):   # R7: no try, the same answer runs again later
        print("aplica_melhoria: M%03d: nenhum revisor respondeu, rode a mesma resposta de novo depois" % e["id"])
        return
    if why and cota:   # plan part C, item 10: no review for the Claude limit is not a try of the entry
        print("aplica_melhoria: M%03d: o Claude esta sem cota (%s), fica para outra passada" % (e["id"], cota))
        return
    if why:
        why = " ".join(why.split())   # one line in MELHORIAS.md
        save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, why), e["ideia"])
        print("aplica_melhoria: M%03d: desfeito, %s" % (e["id"], why))
        return
    dentro = [t for t in touched if not os.path.isabs(t)]   # git has only the files of logcls
    if dentro:
        git("add", "--", *dentro)
        c = git("commit", "-q", "-m", "melhorias: M%03d by %s, %s" % (e["id"], autor(), e["ideia"][:70]), "--", *dentro)
        if c.returncode:
            git("reset", "-q", "--", *dentro)
            git("checkout", "--", *dentro)
            devolve_fora()
            print("aplica_melhoria: M%03d: o commit falhou (%s), desfeito" % (e["id"], c.stderr.strip()[:120]))
            return
    copias = dict(COPIAS)
    COPIAS.clear()   # the change stays: the copies stay too, and the undo of an error below does not take them
    with integra():
        falha = no_main(dentro) if WORKER and dentro else None
        if falha:
            COPIAS.update(copias)   # the change did not reach the main tree: each file outside logcls gets its old text back
            devolve_fora()
            kind, why = falha
            if kind == "tentativa":
                save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, " ".join(why.split())), e["ideia"])
                print("aplica_melhoria: M%03d: desfeito, %s" % (e["id"], why))
            elif kind == "passada":
                print("aplica_melhoria: M%03d: %s, fica para outra passada" % (e["id"], why))
            else:
                print("aplica_melhoria: M%03d: o commit falhou (%s), desfeito" % (e["id"], why))
            return
        h = git("log", "-1", "--format=%h").stdout.strip() if dentro else "nenhum"   # worker mode: as the main tree has it
        docs = doc_entries(e, h)
        save(e["id"], "feita", "commit %s, %s%s" % (h, "por " + QUEM[0] if EXTERNA else "pelo pipeline", "".join(", fora do logcls: %s (a copia: %s)" % (f, c)
                                                                       for f, c in copias.items())), e["ideia"])
        commit_lista("melhorias: M%03d feita (%s)" % (e["id"], h))
    print("aplica_melhoria: M%03d feita %s, commit %s (%s)%s" % (e["id"], "por " + QUEM[0] if EXTERNA else "pelo pipeline", h, " ".join(touched),
          "".join(", doc desatualizada: M%03d" % i for i in docs)))


# 2026-11-08: a closed Terminal window (SIGHUP) killed a try with no undo, and left the patch of M174 in
# lib/experimentos.sh. As an exception, the signal goes through desfaz() below
def _sinal(n, _frame):
    raise SystemExit(128 + n)


for _s in (signal.SIGHUP, signal.SIGTERM):
    signal.signal(_s, _sinal)
try:
    main()
except BaseException as ex:   # also a timeout of checks() and a Ctrl+C (M364)
    desfaz()
    if isinstance(ex, KeyboardInterrupt):   # a Ctrl+C: one line, not a traceback (2026-11-08)
        print("aplica_melhoria: parado com Ctrl+C, o patch foi desfeito")
        sys.exit(130)
    if not isinstance(ex, Exception):
        raise
    # M1263: the file and the line of the error, so that the next "embedded null byte" names its call
    _tb = traceback.extract_tb(ex.__traceback__)
    print("aplica_melhoria: erro: %s%s" % (str(ex)[:200], " (%s:%d)" % (os.path.basename(_tb[-1].filename), _tb[-1].lineno)
                                             if _tb else ""))
