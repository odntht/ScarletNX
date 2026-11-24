#!/usr/bin/env python3
# kanban.py [--min N] [--teste]: writes KANBAN.md, the board of Parallel Code, from each open entry of MELHORIAS.md
# (each category) with a priority of N or more (default: all), highest first (Fernando, 2026-11-23). An entry with no
# priority goes last. Each card names one entry, and TAREFA.md gives the rules of the task (a task that needs an install
# or a device asks Fernando). The cards in "In progress", "Review" and "Done" stay as they are. Backlog gets the entries
# that are in no other column, and a checked card there stays as it is. Each entry has 1 card: the implementation
# (TAREFA.md). The implementation waits (depends:) for the part before it ("parte: K de N"), of each entry of its
# "depende:" line, and of the last higher entry that changes one of its files (Fernando, 2026-11-24: never start a card
# on top of a change that is not done).
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ESGOTADOS = os.environ.get("SNX_OC_ESGOTADOS") or os.path.join(HERE, "cota-esgotada.tsv")
COLUNAS = ["Backlog", "In progress", "Review", "Done"]


def sonnet_esgotado(caminho=None):
    """True when agy Sonnet is marked in cota-esgotada.tsv."""
    import time
    p = caminho or ESGOTADOS
    if not os.path.exists(p):
        return False
    agora, hoje = time.time(), time.strftime("%Y-%m-%d")
    try:
        for line in open(p, encoding="utf-8", errors="ignore"):
            c = line.rstrip("\n").split("\t")
            if len(c) >= 2 and any(k in c[1] for k in ("claude-sonnet", "agy/claude")):
                if len(c) > 3 and agora < float(c[3]):
                    return True
                if c[0] == hoje:
                    return True
    except OSError:
        pass
    return False

def pede_instalacao(e_txt, titulo):
    """M1289: True when an entry asks to install a program/plugin or modifies files outside repo (~/.config)."""
    t = titulo.lower()
    dec = re.search(r"^  - decisao.*?: (.*)$", e_txt, re.M)
    d = dec.group(1).lower() if dec else ""
    if t.startswith("instalar") or d.startswith("instalar"):
        return True
    arq = re.search(r"^  - arquivo: (.*)$", e_txt, re.M)
    if arq and ("~/.config" in arq.group(1) or "/.config" in arq.group(1)):
        return True
    return False

def entradas(texto, minimo):
    """The open entries with priority >= minimo (no priority = -1), as (id, prioridade, titulo, parte, ids, categoria,
    agente, arquivos, depende)."""
    res = []
    for e in re.split(r"\n(?=- \*\*M\d+\*\*)", texto):
        m = re.match(r"- \*\*(M\d+)\*\*, aberta: (.*)", e)
        if not m:
            continue
        cat = re.search(r"^  - categoria: (.+?)\s*$", e, re.M)
        p = re.search(r"^  - prioridade: (\d+)", e, re.M)
        prio = int(p.group(1)) if p else -1
        titulo = m.group(2).strip()
        if prio < minimo or titulo.lower().startswith("decidir") or pede_instalacao(e, titulo):
            continue
        parte = re.search(r"^  - parte: (\d+) de \d+, junto com (.*)$", e, re.M)
        res.append((m.group(1), prio, titulo, int(parte.group(1)) if parte else 0,
                    re.findall(r"M\d+", parte.group(2)) if parte else [], cat.group(1) if cat else "sem categoria",
                    agente(e, titulo, parte, sonnet_esgotado()), arquivos(e), depende(e)))
    return sorted(res, key=lambda r: (-r[1], int(r[0][1:])))


def arquivos(e_txt):
    arq = re.search(r"^  - arquivo: (.*)$", e_txt, re.M)
    return re.findall(r"[\w./-]+\.(?:sh|py|c|h|md|txt|json)\b", arq.group(1)) if arq else []


def depende(e_txt):
    d = re.search(r"^  - depende: (.*)$", e_txt, re.M)
    return re.findall(r"M\d+", d.group(1)) if d else []


def espera(e, por_id):
    """The open entries that e needs done first: the part before it, and its depende line."""
    antes = [j for j in e[4] if j in por_id and por_id[j][3] == e[3] - 1] if e[3] > 1 else []
    return [j for j in dict.fromkeys(antes + e[8]) if j in por_id and j != e[0]]


def agente(e_txt, titulo, parte, sem_sonnet=False):
    """The cheapest agent that fits (Fernando, 2026-11-23: Sonnet level at most, the cheap ones first). agy Sonnet for an
    entry that failed before, a split entry or 3 files or more. agy Flash for a doc entry, or 1 file with no test.
    agy Flash High for the rest. When Sonnet is out of quota, Flash High takes its place."""
    n_arq = len(arquivos(e_txt))
    falhas = len(re.findall(r"^  - (?:tentativas|externa|reaberta)", e_txt, re.M))
    if falhas or parte or n_arq >= 3:
        return "agy Flash High" if sem_sonnet else "agy Sonnet"
    if titulo.lower().startswith("a documentacao") or (n_arq <= 1 and "  - teste:" not in e_txt):
        return "agy Flash"
    return "agy Flash High"


def titulo_card(eid, titulo, ag, revisao=False):
    """The agent goes first in the title: Fernando picks it in the New Task form, and the task cannot change its own model.
    The reviewer is of the other family, as revisor() of fila.py: Sonnet for a Gemini card, Flash High for a Sonnet one."""
    curto = titulo if len(titulo) <= 80 else titulo[:77].rstrip() + "..."
    if revisao:
        ag = "Flash High" if ag == "agy Sonnet" else "Sonnet"
    return "[%s] %s%s: %s" % (ag.replace("agy ", ""), "Review " if revisao else "", eid, curto.replace("`", "'"))


def chave(linha):
    """The key of a card line: M<n> for an implementation, R M<n> for a review, None for another card."""
    m = re.match(r"^- \[[ xX]\] (?:\[[^]]*\] )?(Review )?(M\d+):", linha)
    return ("R " if m.group(1) else "") + m.group(2) if m else None


def colunas(board):
    """The cards of each column of an existing board, as the raw lines of each card."""
    cols, atual, card = {c: [] for c in COLUNAS}, None, None
    for linha in board.splitlines():
        h = re.match(r"^## (.*?)\s*$", linha)
        if h:
            atual = h.group(1) if h.group(1) in cols else None
            card = None
            continue
        if atual is None:
            continue
        if re.match(r"^- \[[ xX]\] ", linha):
            # Ignore review cards
            if re.match(r"^- \[[ xX]\] (?:\[[^]]*\] )?Review ", linha):
                card = None
                continue
            card = [linha]
            cols[atual].append(card)
        elif card is not None and (linha.startswith("  ") or not linha.strip()):
            card.append(linha)
    return cols


def titulos(cols):
    """The title on the board of each card key, in each column. A depends line must name the title as it is."""
    res = {}
    for c in COLUNAS:
        for linhas in cols[c]:
            k = chave(linhas[0])
            if k:
                res[k] = re.sub(r"^- \[[ xX]\] ", "", linhas[0]).strip()
    return res


def ultimos_por_arquivo(lista):
    """For each entry, the higher entries that last changed each of its files (lista is highest first)."""
    ultimo, res = {}, {}
    for e in lista:
        res[e[0]] = [ultimo[f] for f in dict.fromkeys(e[7]) if f in ultimo]
        for f in e[7]:
            ultimo[f] = e[0]
    return res


def cards(e, por_id, antes, tit):
    """The implementation card of e, as raw lines."""
    eid, prio, titulo, cat, ag = e[0], e[1], e[2], e[5], e[6]
    grupo = "  group: " + ("prioridade %d" % prio if prio >= 0 else "sem prioridade")
    impl = ["- [ ] " + titulo_card(eid, titulo, ag),
            "  Category: %s. Implement the entry %s of MELHORIAS.md. First read TAREFA.md in this folder, and follow it." % (cat, eid),
            grupo]
    for j in dict.fromkeys(espera(e, por_id) + antes):
        impl.append("  depends: " + tit.get(j, titulo_card(j, por_id[j][2], por_id[j][6])))
    return [impl]


def monta(texto, board, minimo):
    cols = colunas(board)
    tit = titulos(cols)
    fora = {chave(c[0]) for n in COLUNAS[1:] for c in cols[n]}
    marcados = {chave(c[0]): c for c in cols["Backlog"] if re.match(r"^- \[[xX]\]", c[0]) and chave(c[0])}
    lista = entradas(texto, minimo)
    por_id = {e[0]: e for e in lista}
    antes = ultimos_por_arquivo(lista)
    out = ["# Kanban", "", "Made by kanban.py from MELHORIAS.md, highest priority first. Each card starts a Parallel Code task.", ""]
    for c in COLUNAS:
        out += ["## " + c, ""]
        if c == "Backlog":
            for e in lista:
                for k, linhas in zip([e[0]], cards(e, por_id, antes[e[0]], tit)):
                    if k in marcados:
                        out += [l for l in marcados[k] if l.strip()] + [""]
                    elif k not in fora:
                        out += linhas + [""]
        else:
            for linhas in cols[c]:
                out += [l for l in linhas if l.strip()] + [""]
    return "\n".join(out).rstrip() + "\n"


def teste():
    texto = "\n".join([
        "# x", "",
        "- **M10**, aberta: fazer a", "  - prioridade: 8", "  - categoria: Script",
        "- **M11**, aberta: decidir b", "  - prioridade: 9", "  - categoria: Script",
        "- **M12**, aberta: instalar o plugin c", "  - prioridade: 9", "  - categoria: Script",
        "- **M13**, aberta: parte 2", "  - prioridade: 9", "  - categoria: Script", "  - parte: 2 de 2, junto com M14",
        "- **M14**, aberta: parte 1", "  - prioridade: 9", "  - categoria: Script", "  - parte: 1 de 2, junto com M13",
        "- **M15**, aberta: so iOS", "  - prioridade: 9", "  - categoria: iOS",
        "- **M16**, aberta: baixa", "  - prioridade: 6", "  - categoria: Script",
        "- **M17**, feita: pronta", "  - prioridade: 9", "  - categoria: Script"])
    board = "## In progress\n\n- [ ] [Flash] M10: fazer a\n  Implement M10.\n\n## Done\n\n- [x] M99: velha\n"
    b = monta(texto, board, 7)
    back = b.split("## Backlog")[1].split("## In progress")[0]
    assert re.findall(r"^- \[ \] \[[^]]*\] (M\d+)", back, re.M) == ["M13", "M14", "M15"], back
    assert pede_instalacao("- **M12**, aberta: instalar o plugin c", "instalar o plugin c")
    assert not pede_instalacao("- **M10**, aberta: fazer a", "fazer a")
    todos = monta(texto + "\n- **M18**, aberta: sem prio\n  - categoria: Script", "", -1).split("## In progress")[0]
    assert re.findall(r"^- \[ \] \[[^]]*\] (M\d+)", todos, re.M) == ["M13", "M14", "M15", "M10", "M16", "M18"], todos
    assert "group: sem prioridade" in todos and "Category: iOS" in todos, todos
    assert agente("  - arquivo: a.sh", "x", 0) == "agy Flash"
    assert agente("  - arquivo: a.sh\n  - teste: um caso", "x", 0) == "agy Flash High"
    assert agente("  - arquivo: a.sh, b.py, c.sh", "x", 0) == "agy Sonnet"
    assert agente("  - arquivo: a.sh\n  - externa: 2", "x", 0) == "agy Sonnet"
    assert agente("", "x", 2) == "agy Sonnet"
    assert "depends: [Sonnet] M14: parte 1" in back, back
    assert "Review" not in back, back
    # files: M21 waits for M20 (a.sh), M22 for M21 (b.py) and for its depende line, M23 for nothing
    arq = "\n".join([
        "- **M20**, aberta: um", "  - prioridade: 9", "  - categoria: Script", "  - arquivo: a.sh",
        "- **M21**, aberta: dois", "  - prioridade: 8", "  - categoria: Script", "  - arquivo: a.sh, b.py",
        "- **M22**, aberta: tres", "  - prioridade: 7", "  - categoria: Script", "  - arquivo: b.py", "  - depende: M23",
        "- **M23**, aberta: quatro", "  - prioridade: 6", "  - categoria: Script", "  - arquivo: c.sh"])
    b2 = monta(arq, "", -1)
    dep = {}
    for bloco in b2.split("\n- [ ] ")[1:]:
        dep[chave("- [ ] " + bloco)] = re.findall(r"depends: .*?(M\d+):", bloco)
    assert dep == {"M20": [], "M21": ["M20"], "M22": ["M23", "M21"], "M23": []}, dep
    marcado = "## Backlog\n\n- [x] [Flash] M20: um\n  feito a mao\n"
    assert "- [x] [Flash] M20: um\n  feito a mao" in monta(arq, marcado, -1), "a checked Backlog card stays"
    assert "[Flash] M10: fazer a" in b.split("## In progress")[1].split("## Review")[0], b
    assert "- [x] M99: velha" in b.split("## Done")[1], b
    assert "group: prioridade 9" in back, back
        # M1294: test with agy/claude-sonnet in cota-esgotada.tsv
    import tempfile
    with tempfile.NamedTemporaryFile("w+", encoding="utf-8") as tf:
        tf.write("2026-11-24\tagy/claude-sonnet\t1795556000\n")
        tf.flush()
        assert sonnet_esgotado(tf.name)
        assert agente("  - arquivo: a.sh, b.py, c.sh", "x", 0, sem_sonnet=True) == "agy Flash High"
        # M1293: an entry that becomes decidir disappears from Backlog in next KANBAN.md
    t_m1293 = "- **M30**, aberta: tarefa normal\n  - prioridade: 9\n  - categoria: Script\n"
    b_m1293 = monta(t_m1293, "", -1)
    assert "M30" in b_m1293
    t_m1293_dec = "- **M30**, aberta: decidir: tarefa normal\n  - prioridade: 9\n  - categoria: Script\n"
    b_m1293_dec = monta(t_m1293_dec, b_m1293, -1)
    assert "M30" not in b_m1293_dec
    print("kanban.py: teste ok")



def main(argv):
    if "--teste" in argv:
        return teste()
    minimo = int(argv[argv.index("--min") + 1]) if "--min" in argv else -1
    alvo = os.path.join(HERE, "KANBAN.md")
    with open(os.path.join(HERE, "MELHORIAS.md"), encoding="utf-8") as f:
        texto = f.read()
    board = open(alvo, encoding="utf-8").read() if os.path.exists(alvo) else ""
    novo = monta(texto, board, minimo)
    with open(alvo + ".tmp", "w", encoding="utf-8") as f:
        f.write(novo)
    os.replace(alvo + ".tmp", alvo)
    print("kanban.py: %d card(s) no Backlog em %s" % (novo.split("## In progress")[0].count("\n- [ ] "), alvo))


if __name__ == "__main__":
    main(sys.argv[1:])
