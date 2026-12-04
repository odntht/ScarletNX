#!/usr/bin/env python3
# melhorias.py RUN MELHORIAS_MD RODADAS [TEMPOS_OFFSET]: the last step of each automatic round. It writes possible
# improvements of the pipeline into MELHORIAS_MD, one entry for each improvement. It never changes a script itself:
# aplica_melhoria.py implements one open entry after it (Fernando, 2026-11-02), and a Claude Code session can too.
# First the rules (no model), then one local model gives more ideas from the round report. Since 2026-11-21 a
# candidate needs a second round (VEZES), and a night gets at most TETO new entries.
# An entry that already exists (the same key, the same idea in other words, or the same change for a model) does not go
# in again: adiciona(), which porta_probes.py and decidir_sem_jogo.py call too, gives the ID of each new entry.
# TEMPOS_OFFSET: the count of lines of tempos.tsv at the start of the round, for the rule of the slow step.
# Env: SNX_MELHORIAS_MODELO (default qwen3.8:27b: the order of the other steps, oc.em_cascata, Fernando 2026-11-06.
# First the free online models of opencode, then this local model, then Opus. A "claude/" name asks only Claude Code.
# On 2026-11-04 huihui_ai/qwen3.5-abliterated:27b alone waited 49 min for memory and gave vague ideas. "nenhum" for no
# model).
# Prints one line for each new entry. On an error it prints one line that starts with "melhorias: erro" and exits 1:
# the caller writes that line into the round report and the round continues.
import fcntl, glob, json, os, re, statistics, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import arquiva_melhorias  # noqa: E402
# the arguments come in the __main__ block at the end: porta_probes.py and decidir_sem_jogo.py import adiciona()
run = md = rodadas = offset = None
errors = []

HEADER = """# Melhorias do pipeline

No fim de cada rodada automatica, o melhorias.py escreve entradas novas, e o aplica_melhoria.py implementa a entrada
aberta mais antiga: um patch do modelo, a sintaxe e o testa-pipeline.sh, e o commit so quando tudo passa. Uma entrada
que comeca com "decidir" espera o Fernando. Uma sessao do Claude Code tambem pode implementar uma entrada. Para agir numa entrada: leia a evidencia, mude o arquivo que ela da, rode
./testa-pipeline.sh, faca o commit e mude o estado para feita (com o hash) ou descartada (com o motivo).

"""


def rel(path):
    """A path in the logcls folder relative to it, another path whole."""
    path = os.path.abspath(path)
    return os.path.relpath(path, HERE) if path.startswith(HERE + os.sep) else path


def read_lines(path):
    try:
        return open(path, encoding="utf-8", errors="replace").read().split("\n")
    except OSError:
        return []


def report(r):
    """[(line number, text)] of the report of a round, the text with no "- HH:MM:SS"."""
    out = []
    for i, l in enumerate(read_lines(os.path.join(r, "relatorio.md")), 1):
        m = re.match(r"^- \d\d:\d\d:\d\d (.*)", l)
        if m:
            out.append((i, m.group(1)))
    return out


def norm(t):
    t = t.lower()
    t = re.sub(r"/users/[^ )]*|~/[^ )]*", "PATH", t)
    t = re.sub(r"\b0x[0-9a-f]+\b|\b[0-9a-f]{7,}\b", "N", t)
    t = re.sub(r"\d+(?:[.,]\d+)?", "N", t)
    return re.sub(r"\s+", " ", t).strip()


STOP = set("a o e de do da das dos em no na nos nas um uma para por com sem que se the of to and in on for is it as at "
           "by be or an this that with from each not no".split())


def words(t):
    return {w for w in re.findall(r"[a-z0-9_.]+", norm(t)) if len(w) > 2 and w not in STOP}


def same_idea(a, b):
    """True when two ideas are the same in other words: the same file and most words the same."""
    wa, wb = words(a["ideia"] + " " + a.get("mudanca", "")), words(b["ideia"] + " " + b.get("mudanca", ""))
    if not wa or not wb:
        return False
    j = len(wa & wb) / len(wa | wb)
    # the idea alone too: a long change diluted the words, and the idea of M086 came again as M097 (2026-11-04)
    ia, ib = words(a["ideia"]), words(b["ideia"])
    ji = len(ia & ib) / len(ia | ib) if ia and ib else 0
    return j >= 0.7 or ji >= 0.6 or (a.get("arquivo") == b.get("arquivo") and j >= 0.4)


def platform_of(r):
    try:
        return open(os.path.join(r, "plataforma.txt")).read().strip()
    except OSError:
        return ""


def rounds_same_platform():
    plat = platform_of(run)
    rs = sorted(d.rstrip("/") for d in glob.glob(os.path.join(rodadas, "*/")))
    return [r for r in rs if platform_of(r) == plat and r <= run]


def entry(key, ideia, arquivo, evidencia, mudanca, origem):
    return {"chave": key, "ideia": ideia, "arquivo": arquivo, "evidencia": evidencia, "mudanca": mudanca,
            "origem": origem}


# ---- the rules
LAB = [  # (pattern of a report line, file to change, change)
    (r"PAROU: o analista", "classify.py",
     "dar ao analista uma segunda tentativa com outro modelo leve antes de parar a rodada"),
    (r"PAROU: o planejador", "plan.py", "tentar o planejador com o modelo local seguinte antes de parar a rodada"),
    (r"PAROU: o jogo nao rodou|PAROU: a etapa 1 nao pegou|pre-voo", "lib/jogar.sh, etapas/auto.sh",
     "conferir o iPhone (desbloqueado, Wi-Fi, app da base) antes da rodada, e dizer no relatorio qual conferencia falhou"),
    (r"nao aplica", "lib/historico.sh",
     "refazer o contexto do patch (ajusta_contexto) contra a base desta rodada antes de aplicar, e dizer qual hunk falhou"),
    (r"nao compila|build de", "check_compile.py",
     "conferir com o check_compile.py antes do build longo, e dar a primeira linha do erro no relatorio"),
    (r"nao instalou|ficou de fora", "lib/historico.sh",
     "parar a rodada com o motivo quando uma probe ou o app da base fica de fora, em vez de seguir sem ela"),
    (r"PAROU", "etapas/auto.sh", "achar a causa da parada e mudar a etapa para que ela nao pare a rodada por isso"),
]


def rule_lab(rep):
    out = []
    for n, t in rep:
        if not re.search(r"PAROU|nao aplica|nao compila|nao instalou|ficou de fora|build de", t):
            continue
        # a patch that does not apply because the generator gave wrong lines is the generator's: 8a writes it again
        if "o gerador escreve de novo" in t:
            continue
        for pat, f, change in LAB:
            if re.search(pat, t):
                key = "lab:" + norm(re.sub(r"^[0-9a-z]+\. [^:]*: ", "", t))[:70]
                out.append(entry(key, "uma etapa falhou por causa do lab, nao do jogo: %s" % t[:160], f,
                                 "%s:%d" % (rel(os.path.join(run, "relatorio.md")), n), change, "regra lab"))
                break
    return out


def plan_files(r, n=1):
    """The files of the first n places of the plan of a round, in order."""
    try:
        pl = json.load(open(os.path.join(r, "plano.json"))).get("places") or []
        return [x.get("file") for x in pl[:n] if x.get("file")]
    except (OSError, ValueError, AttributeError):
        return []


def plan_first(r):
    f = plan_files(r)
    return f[0] if f else None


def rule_same_plan():
    rs = [r for r in rounds_same_platform() if os.path.exists(os.path.join(r, "plano.json"))][-3:]
    if len(rs) < 3 or rs[-1] != run:
        return []
    # a file in the first two places of each plan: the order of the places changes from plan to plan (2026-11-02: cmd.c
    # and surface.c in 4 rounds of the game-A, in both orders)
    common = set(plan_files(rs[0], 2))
    for r in rs[1:]:
        common &= set(plan_files(r, 2))
    if not common:
        return []
    f = ", ".join(sorted(common))
    # one entry for the failure, with all the files: the same idea for each file is one idea
    return [entry("plano-repetido:" + norm(failure_sig(run))[:60], "tres rodadas seguidas com o mesmo lugar no inicio do plano (%s)" % f,
                  "plan.py", "%s:1 (places[0] e [1] nas rodadas %s)" % (rel(os.path.join(run, "plano.json")),
                                                                       ", ".join(os.path.basename(r) for r in rs)),
                  "dar ao planejador os planos de antes da mesma falha com o veredito de cada um, e pedir um fato novo "
                  "quando o plano volta a um lugar que o jogo ja refutou", "regra plano repetido")]


def patch_files(r):
    out = {}
    for p in glob.glob(os.path.join(r, "patch-*.diff")):
        b = os.path.basename(p)
        if b.startswith(("patch-antes-da-revisao-", "patch-nao-aplica-", "patch-reply")):
            continue
        fs = set(re.findall(r"^\+\+\+ b/(\S+)", open(p, encoding="utf-8", errors="replace").read(), re.M))
        if fs:
            out[b] = fs
    return out


def failure_sig(r):
    try:
        return re.sub(r"\+[0-9a-f]+\b", "", json.load(open(os.path.join(r, "scan.json"))).get("signature") or "")
    except (OSError, ValueError):
        return ""


def rule_patches_off_plan():
    ps = patch_files(run)
    first = plan_first(run)
    if len(ps) < 2 or not first:
        return []
    allf = set().union(*ps.values())
    if len(allf) != 1 or first in allf:
        return []
    f = next(iter(allf))
    return [entry("patches-fora-do-plano:" + f, "todos os patches da rodada mudam so %s, e o plano deu primeiro %s" % (f, first),
                  "gen_patch.py", "%s:1 (e %s)" % (rel(os.path.join(run, "plano.json")), ", ".join(sorted(ps))),
                  "mandar o gerador comecar pelo primeiro lugar do plano, ou fazer o planejador por primeiro o lugar "
                  "onde os geradores mexem", "regra patches fora do plano")]


def rule_reviewer(rep):
    revs = [(n, t) for n, t in rep if re.match(r"7v\. revisor .*, patch do ", t)]
    if len(revs) < 2 or not all(": PROBLEMA" in t for _, t in revs):
        return []
    who = sorted({m.group(1) for _, t in revs if (m := re.search(r"PROBLEMA \(([^)]+)\)", t))})
    return [entry("revisor-recusa-tudo:" + ",".join(who), "o revisor recusou todos os %d patches da rodada (%s)" % (
                  len(revs), ", ".join(who)), "validate_step.py",
                  "%s:%d" % (rel(os.path.join(run, "relatorio.md")), revs[0][0]),
                  "comparar as recusas deste revisor com os vereditos do jogo dos mesmos patches (a fila de candidatos), "
                  "e trocar o revisor ou a pergunta quando ele recusa patches que o jogo aprovou", "regra revisor")]


# UNCLASSIFIED (2026-11-15, the automatic-session plan, part B): the analyst runs the rules only, so a failure that no
# rule matches needs a new rule in classify.py. One entry for each signature
def rule_unclassified():
    try:
        a = json.load(open(os.path.join(run, "analysis.json")))
    except (OSError, ValueError):
        return []
    if a.get("category") != "UNCLASSIFIED":
        return []
    sig = failure_sig(run) or "?"
    return [entry("regra-analista:" + norm(sig)[:60], "nenhuma regra do classify.py classificou a falha: %s" % sig[:140],
                  "classify.py", "%s:1 (category UNCLASSIFIED)" % rel(os.path.join(run, "analysis.json")),
                  "escrever uma regra rule_* para esta falha, pelas linhas do scan.json e do jogo.log, e chamar a "
                  "regra no main antes do rules-only", "regra analista")]


def rule_slow():
    path = os.path.join(HERE, "tempos.tsv")
    rows = [l.split("\t") for l in read_lines(path)]
    if offset is None or offset > len(rows):
        return []
    plat = platform_of(run)
    # the rounds of a Switch 2 pass write their times as TARGET-sw2 (lib/historico.sh painel_tempo, 2026-11-06)
    if "switch2" in os.path.basename(os.path.dirname(os.path.normpath(run))):
        plat += "-sw2"
    out = []
    for i in range(offset, len(rows)):
        r = rows[i]
        if len(r) != 3 or r[0] != plat or not r[2].isdigit():
            continue
        before = [int(x[2]) for x in rows[:offset] if len(x) == 3 and x[0] == plat and x[1] == r[1] and x[2].isdigit()][-20:]
        if len(before) < 3:
            continue
        usual = statistics.median(before)
        secs = int(r[2])
        if secs > 2 * usual and secs - usual >= 60:
            out.append(entry("etapa-lenta:%s:%s" % (plat, r[1]), "a etapa %s levou %d s, mais que o dobro do tempo de "
                             "sempre (%d s, a mediana das ultimas %d)" % (r[1], secs, usual, len(before)), "etapas/auto.sh",
                             "tempos.tsv:%d" % (i + 1), "achar o que a etapa %s esperou nesta rodada (o relatorio e os "
                             ".err da rodada) e dar a ela um limite de tempo ou um aviso" % r[1], "regra etapa lenta"))
    return out


EXP = re.compile(r"^## \d\d:\d\d, experimento (\S+): (\w+)")


def rule_repeat():
    out = []
    lines = []
    d = read_lines(os.path.join(run, ".diario"))
    if d and d[0] and os.path.exists(d[0]):
        lines = [(d[0], n, l) for n, l in enumerate(read_lines(d[0]), 1)]
    lines += [(os.path.join(run, "tentativas.txt"), n, l) for n, l in enumerate(read_lines(os.path.join(run, "tentativas.txt")), 1)]
    seen = {}
    for f, n, l in lines:
        m = EXP.match(l)
        if not m:
            continue
        k = (m.group(1), m.group(2))
        seen.setdefault(k, []).append((f, n))
    for (kv, v), at in seen.items():
        places = {(os.path.realpath(f), n) for f, n in at}
        files = {f for f, _ in places}
        # the same line in the diary and in the tentativas.txt of the round (a copy) is one run
        if len(places) < 2 or (len(files) == 2 and len({n for _, n in places}) == 1):
            continue
        f, n = at[-1]
        out.append(entry("experimento-repetido:" + kv, "o experimento %s rodou de novo com o mesmo resultado (%s)" % (kv, v),
                         "lib/experimentos.sh", "%s:%d" % (rel(f), n),
                         "no experimentos_da_falha, procurar a chave tambem nos diarios das outras assinaturas do mesmo "
                         "jogo e plataforma antes de rodar", "regra experimento repetido"))
    # a probe: the probe lines of this round are the same as those of the round before with the same failure
    def probe_lines(r):
        return sorted({re.sub(r"^\[[^]]*\]\s*", "", l) for l in read_lines(os.path.join(r, "valores.txt")) if "probe:" in l})
    sig = failure_sig
    mine = probe_lines(run)
    if mine:
        for r in reversed(rounds_same_platform()[:-1]):
            if sig(r) == sig(run) and os.path.exists(os.path.join(r, "valores.txt")):
                if probe_lines(r) == mine:
                    out.append(entry("probe-repetida:" + norm(sig(run))[:60], "a medicao (as linhas probe:) deu o mesmo "
                                     "resultado da rodada %s, com a mesma falha" % os.path.basename(r), "etapas/medir.sh",
                                     "%s:1" % rel(os.path.join(run, "valores.txt")),
                                     "na etapa 6, usar os valores da rodada de antes quando a base e a falha sao as mesmas, "
                                     "e rodar so uma probe nova", "regra probe repetida"))
                break
    return out


# ---- the model
SYSTEM = """You read the report of one round of a lab pipeline. The pipeline runs a game on a phone or a Mac, reads the
log, classifies the failure, plans a fix in the runtime, asks models for patches, tests them and runs the game again.
You find improvements of the pipeline itself, not of the game or the runtime. Examples: a step that stops the round for
a reason of the lab, a step that repeats work, a step whose input misses a fact that an earlier step had, a prompt that
leads the models to the same wrong place.
Give all the ideas that you find. For each idea give:
- idea: one sentence, the improvement.
- file: the file of the pipeline to change. Use only a name from the list of files.
- evidence: one line of the report, copied exactly.
- change: what to change in that file, in one to three sentences, so that a programmer can do it.
Do not repeat an idea of the list of existing ideas. Answer in Portuguese."""
SCHEMA = {"type": "object", "properties": {"ideas": {"type": "array", "items": {"type": "object", "properties": {
    "idea": {"type": "string"}, "file": {"type": "string"}, "evidence": {"type": "string"}, "change": {"type": "string"}},
    "required": ["idea", "file", "evidence", "change"]}}}, "required": ["ideas"]}
# Claude Code takes no JSON schema: an example with values goes in the prompt (as in plan.py)
EXAMPLE = '{"ideas": [{"idea": "text", "file": "name.py", "evidence": "text", "change": "text"}]}'


def model_ideas(existing):
    model = os.environ.get("SNX_MELHORIAS_MODELO", "qwen3.8:27b")
    if model == "nenhum":
        return []
    rp = os.path.join(run, "relatorio.md")
    text = "\n".join(read_lines(rp))[-12000:]
    files = sorted(os.path.basename(p) for p in glob.glob(os.path.join(HERE, "*.py")) + glob.glob(os.path.join(HERE, "*.sh")))
    files += sorted("etapas/" + os.path.basename(p) for p in glob.glob(os.path.join(HERE, "etapas", "*.sh")))
    user = "Files of the pipeline: %s\n\nExisting ideas:\n%s\n\nThe report of the round:\n%s" % (
        ", ".join(files), "\n".join("- " + e["ideia"] for e in existing) or "none", text)
    if model.startswith("claude/"):
        # Claude Code (oc.chat, as aplica_melhoria.py): no JSON schema, so the shape goes in the prompt
        import oc, jsonfix
        answer = oc.chat(model, SYSTEM + "\nAnswer with one JSON object and nothing else, in this shape:\n" + EXAMPLE,
                         user, timeout=900)
        ideas = jsonfix.loads(answer).get("ideas") or []
    else:
        # online, then the local model, then Opus (oc.em_cascata). The list of ideas is ~20k tokens: num_ctx 32768
        import oc, jsonfix
        answer, model = oc.em_cascata(model, SYSTEM + "\nAnswer with one JSON object and nothing else, in this shape:\n" +
                                      EXAMPLE, user, check=lambda t: jsonfix.loads(t)["ideas"], timeout=900)
        ideas = (jsonfix.loads(answer).get("ideas") or []) if answer else []
    rep_lines = read_lines(rp)
    out = []
    for x in ideas:
        ev = (x.get("evidence") or "").strip().strip('"')
        f = (x.get("file") or "").strip().replace("\\", "/")
        fb = os.path.basename(f)
        # the evidence must be a line of the report, and the file a file of the pipeline: a model invents both
        n = next((i for i, l in enumerate(rep_lines, 1) if ev and ev in l), None)
        if n is None or (f not in files and fb not in files) or not x.get("idea") or not x.get("change"):
            continue
        out.append(entry("modelo:" + norm(x["idea"])[:70], x["idea"].strip(), f if f in files else fb, "%s:%d" % (rel(rp), n),
                         x["change"].strip(), "modelo %s" % model))
    return out


# ---- the file
ENTRY = re.compile(r"^- \*\*M(\d+)\*\*, (aberta|feita|descartada)(?: \([^)]*\))?: (.*)$")  # "feita (commit X): "


def parse(text):
    """The entries of MELHORIAS.md as dicts with ideia, arquivo, mudanca and chave."""
    out, cur = [], None
    for l in text.split("\n"):
        m = ENTRY.match(l)
        if m:
            cur = {"id": int(m.group(1)), "estado": m.group(2), "ideia": m.group(3)}
            out.append(cur)
        elif cur and (m := re.match(r"^  - (\w+): (.*)$", l)):
            cur[m.group(1)] = m.group(2)
    return out


def triagem(e):
    """The automatic-session plan, part C, item 11 (2026-11-15): a script checks a new entry, with no model. Each file of
    arquivo: exists (a new probe, probes/<dir>/<name>.patch in a dir that exists, too), and each name in backticks of
    mudanca: is in one of these files as a whole word (as grep -w). -> the first name that is not there, with the reason,
    or ""."""
    fs = sorted(files_of(e))
    for f in fs:
        p = os.path.join(HERE, os.path.expanduser(f))
        if not os.path.isfile(p) and not (re.fullmatch(r"probes/[\w.-]+/[\w.-]+\.patch", f) and os.path.isdir(os.path.dirname(p))):
            return "%s nao existe" % f
    textos = []
    for f in fs:
        try:
            textos.append(open(os.path.join(HERE, os.path.expanduser(f)), encoding="utf-8", errors="replace").read())
        except OSError:
            pass
    for n in re.findall(r"`([^`\n]+)`", str(e.get("mudanca") or "")):
        if textos and not any(re.search(r"(?<!\w)%s(?!\w)" % re.escape(n), t) for t in textos):
            return "`%s` nao esta em %s" % (n, ", ".join(fs))
    return ""


def render(i, e):
    # the category (categoria.py, Fernando 2026-11-06): from the idea, the files and the change
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    cat = __import__("categoria").de("\n".join((e["ideia"], e["arquivo"], e["mudanca"])))
    # an entry that fails the triage goes after the others, and the MOVE answer of the applier fixes its file
    tri = triagem(e)
    return ("- **M%03d**, aberta: %s\n  - data: %s\n  - rodada: %s (%s)\n  - arquivo: %s\n  - evidencia: %s\n"
            "  - mudanca: %s\n  - origem: %s\n  - chave: %s\n  - categoria: %s\n%s" % (
                i, e["ideia"], time.strftime("%Y-%m-%d"), os.path.basename(run), platform_of(run) or "?",
                e["arquivo"], e["evidencia"], e["mudanca"], e["origem"], e["chave"], cat,
                "  - prioridade: 2\n  - triagem: %s\n" % tri if tri else ""))


# one function for the ID of every entry (Fernando, 2026-11-14): porta_probes.py and decidir_sem_jogo.py call it too.
# Each one took max(ids)+1 under its own md.lock, and M1004 to M1007 came 2 times with different entries
ID_LOCK = os.path.join(HERE, "testes", ".melhorias-id.lock")
ANY_ID = re.compile(r"^- \*\*M(\d+)\*\*", re.M)
SAME_SYSTEM = """You compare a new entry of a list of improvements of a lab pipeline with the entries of the list that
change the same file. Two entries are the same when they ask for the same change, also in other words.
Answer with the ID of the entry that asks for the same change (for example M123), or NONE when no entry asks for it.
Answer with the ID or NONE and nothing else."""


def files_of(e):
    """The files that an entry gives in its arquivo field. "nenhum (decisao do Fernando)" is no file."""
    out = set()
    for x in str(e.get("arquivo") or "").split(","):
        x = x.strip().split(" ")[0] if x.strip() else ""
        if x and x != "nenhum":
            out.add(x)
    return out


def describe(e):
    return "%s\n  arquivo: %s\n  mudanca: %s" % (e.get("ideia", ""), e.get("arquivo", ""), e.get("mudanca", ""))


def same_change(c, entries):
    """The id of an entry with a file of c that asks for the same change (a question to a model), or None.
    Same model as model_ideas: SNX_MELHORIAS_MODELO, "nenhum" for no question."""
    model = os.environ.get("SNX_MELHORIAS_MODELO", "qwen3.8:27b")
    fs = files_of(c)
    near = [e for e in entries if fs & files_of(e)]
    if model == "nenhum" or not near:
        return None
    ids = {e["id"] for e in near}
    user = "The new entry:\n%s\n\nThe entries that change the same file:\n%s\n\nThe same change? Answer the ID or NONE." % (
        describe(c), "\n\n".join("M%03d (%s): %s" % (e["id"], e["estado"], describe(e)) for e in near))

    def check(t):
        m = re.match(r"\W*(M(\d+)|NONE)\b", (t or "").strip(), re.I)
        if not m or (m.group(2) and int(m.group(2)) not in ids):
            raise ValueError("no ID of the list and no NONE: %s" % (t or "")[:80])
        return int(m.group(2)) if m.group(2) else None
    import oc
    if model.startswith("claude/"):
        return check(oc.chat(model, SAME_SYSTEM, user, timeout=900))
    answer, _ = oc.em_cascata(model, SAME_SYSTEM, user, check=check, timeout=900, num_predict=64)
    return check(answer) if answer else None


def soma_evidencia(text, i, evs):
    """text with evs in the evidencia of the open entry Mi. -> the new text, or None (no open Mi in text)."""
    lines = text.split("\n")
    for k, l in enumerate(lines):
        m = ENTRY.match(l)
        if not m or int(m.group(1)) != i:
            continue
        if m.group(2) != "aberta":
            return None
        j = k + 1
        while j < len(lines) and lines[j].startswith("  ") and not lines[j].startswith("  - evidencia: "):
            j += 1
        if j < len(lines) and lines[j].startswith("  - evidencia: "):
            lines[j] += "".join(" | " + e for e in evs if e not in lines[j])
        else:
            lines.insert(k + 1, "  - evidencia: " + " | ".join(evs))
        return "\n".join(lines)
    return None


def adiciona(md, cands):
    """Write into md the candidates that are new, each with the next ID. A candidate is not new when an entry of md,
    MELHORIAS-DECIDIR.md, FEITAS or DESCARTADAS has its key, or (for an idea of the model) the same idea in other words,
    or when a model says that an entry with the same file asks for the same change: then its evidence goes into that
    entry, if it is open. A candidate with "render" (a function of the ID) gives its own text.
    -> the added candidates, each with its "id"."""
    paths = [md] + arquiva_melhorias.caminhos(md)

    def entries():
        return [e for p in paths if os.path.exists(p) for e in parse(open(p, encoding="utf-8").read())]

    def barred(c, old):
        # two rules compare by their key, and an idea of the model also by its words
        return any(c["chave"] == e.get("chave") or
                   ((c["chave"].startswith("modelo:") or str(e.get("chave", "")).startswith("modelo:")) and same_idea(c, e))
                   for e in old)
    # the model before the locks: one question can take minutes
    before, kept, same = entries(), [], {}
    for c in cands:
        if barred(c, before + kept):
            continue
        try:
            i = same_change(c, before)
        except Exception as ex:   # no answer: the candidate goes in
            errors.append("mesma mudanca: %s" % str(ex)[:120])
            i = None
        if i is None:
            kept.append(c)
        else:
            same.setdefault(i, []).append(c["evidencia"])
    os.makedirs(os.path.dirname(ID_LOCK), exist_ok=True)
    with open(ID_LOCK, "w") as idl, open(md + ".lock", "w") as lock:
        fcntl.flock(idl, fcntl.LOCK_EX)   # every writer of an entry, also of another MELHORIAS.md
        fcntl.flock(lock, fcntl.LOCK_EX)   # two passes (iPhone and Mac) can end a round at the same time
        text = open(md, encoding="utf-8").read() if os.path.exists(md) else HEADER
        existing = parse(text)
        # the feita, descartada and decidir entries live in their own files (arquiva_melhorias.py): they still give the
        # next number and the ideas that must not come again
        old = entries()
        ids = [int(x) for x in ANY_ID.findall(text)] + [int(x) for p in paths[1:] if os.path.exists(p)
                                                         for x in ANY_ID.findall(open(p, encoding="utf-8").read())]
        nxt = max(ids or [0]) + 1
        added = []
        for c in kept:
            if barred(c, old + added):   # an entry that came while the model answered
                continue
            block = c["render"](nxt) if "render" in c else render(nxt, c)
            text = text.rstrip("\n") + ("\n" if existing or added else "\n\n") + block
            c["id"] = nxt
            added.append(c)
            nxt += 1
        changed = bool(added)
        dec = os.path.join(os.path.dirname(os.path.abspath(md)), arquiva_melhorias.ARQUIVOS["decidir"])
        for i, evs in same.items():
            t2 = soma_evidencia(text, i, evs)
            if t2 is not None:
                changed = changed or t2 != text
                text = t2
            elif os.path.exists(dec):
                d = open(dec, encoding="utf-8").read()
                t2 = soma_evidencia(d, i, evs)
                if t2 is not None and t2 != d:
                    arquiva_melhorias.escreve(dec, t2)
        if changed:
            # the night worktree has a link in place of the list (lib/noite-wt.sh): os.replace on the link puts a file there
            real = os.path.realpath(md)
            fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=".melhorias.")
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(text)
            os.replace(tmp, real)
    return added


# Fernando, 2026-11-21: fewer entries. On 2026-11-21 the list had 421 open entries, and 318 of the 432 commits of 7
# days were entries. A candidate of this script becomes an entry only when another round saw it before (VEZES), and
# at most TETO entries come in a night (since SNX_NOITE_INICIO, else in the last 12 h). Both files live in testes/ of
# the tree of MELHORIAS.md (the night worktree has a link there). porta_probes.py and decidir_sem_jogo.py do not pass here
VEZES = int(os.environ.get("SNX_MELHORIAS_VEZES") or 2)
TETO = int(os.environ.get("SNX_MELHORIAS_TETO") or 5)   # 0: no limit


def _estado(nome):
    d = os.path.join(os.path.dirname(os.path.realpath(md)), "testes")
    os.makedirs(d, exist_ok=True)
    return os.path.join(d, nome)


def _linhas(path):
    try:
        return [l.rstrip("\n").split("\t") for l in open(path, encoding="utf-8") if l.strip()]
    except OSError:
        return []


def repetidas(cands):
    """The candidates that another round saw before (VEZES - 1 times or more). Each candidate of this round goes into
    melhorias-vistas.tsv (epoch, key, idea, round)."""
    path, rodada = _estado("melhorias-vistas.tsv"), os.path.basename(run)
    vistas = [v for v in _linhas(path) if len(v) >= 4 and v[3] != rodada]
    out = []
    for c in cands:
        n = sum(1 for v in vistas if v[1] == c["chave"] or
                ((c["chave"].startswith("modelo:") or v[1].startswith("modelo:")) and same_idea(c, {"ideia": v[2]})))
        if n + 1 >= VEZES:
            out.append(c)
    with open(path, "a", encoding="utf-8") as f:
        for c in cands:
            f.write("%d\t%s\t%s\t%s\n" % (time.time(), c["chave"], " ".join(c["ideia"].split())[:300], rodada))
    return out


def vagas():
    """The entries that this night can still get (TETO minus melhorias-novas.tsv lines of the night), or None (no limit)."""
    if TETO <= 0:
        return None
    ini = os.environ.get("SNX_NOITE_INICIO", "")
    desde = int(ini) if ini.isdigit() else time.time() - 12 * 3600
    feitas = sum(1 for v in _linhas(_estado("melhorias-novas.tsv")) if v[0].isdigit() and int(v[0]) >= desde)
    return max(0, TETO - feitas)


def main():
    rep = report(run)
    cands = []
    for name, f in (("lab", lambda: rule_lab(rep)), ("plano", rule_same_plan), ("patches", rule_patches_off_plan),
                    ("revisor", lambda: rule_reviewer(rep)), ("analista", rule_unclassified), ("lenta", rule_slow), ("repetido", rule_repeat)):
        try:
            cands += f()
        except Exception as ex:  # one rule never stops the others
            errors.append("regra %s: %s" % (name, str(ex)[:120]))
    # call the model before the lock: it can take up to 45 min (Fernando, 2026-11-07)
    text_pre = open(md, encoding="utf-8").read() if os.path.exists(md) else HEADER
    existing_pre = parse(text_pre)
    antigas_pre = [e for p in arquiva_melhorias.caminhos(md) if os.path.exists(p)
                   for e in parse(open(p, encoding="utf-8").read())]
    try:
        cands += model_ideas(existing_pre + antigas_pre + cands)
    except Exception as ex:
        errors.append("modelo: %s" % str(ex)[:160])
    vistas = len(cands)
    cands = repetidas_ok = repetidas(cands)
    livres = vagas()
    if livres is not None:
        cands = cands[:livres]
    if len(cands) < vistas:
        print("melhorias: %d candidata(s), %d entra(m): %d vista(s) antes, %s" % (
            vistas, len(cands), len(repetidas_ok), "sem teto" if livres is None else "%d vaga(s) nesta noite" % livres),
            file=sys.stderr)
    added = adiciona(md, cands)
    with open(_estado("melhorias-novas.tsv"), "a", encoding="utf-8") as f:
        for c in added:
            f.write("%d\tM%03d\n" % (time.time(), c["id"]))
    if added:
        arquiva_melhorias.arquiva(md); __import__("subprocess").run([sys.executable, os.path.join(HERE, "sync_melhorias.py"), md])   # a new "decidir" entry goes to MELHORIAS-DECIDIR.md
    for c in added:
        print("M%03d (%s): %s" % (c["id"], c["origem"], c["ideia"][:140]))
    if errors:
        print("melhorias: erro (%s), %d entrada(s) nova(s)" % ("; ".join(errors), len(added)))
        sys.exit(1)


if __name__ == "__main__":
    run, md, rodadas = (os.path.abspath(x) for x in sys.argv[1:4])
    offset = int(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4].isdigit() else None
    try:
        main()
    except Exception as ex:
        print("melhorias: erro: %s" % str(ex)[:200])
        sys.exit(1)
