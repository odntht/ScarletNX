#!/usr/bin/env python3
# kanban.py [--min N] [--teste]: writes KANBAN.md, the board of Parallel Code, from each open entry of MELHORIAS.md
# (each category) with a priority of N or more (default: all), highest first (Fernando, 2026-11-23). An entry with no
# priority goes last. Each card names one entry, and TAREFA.md gives the rules of the task (a task that needs an install
# or a device asks Fernando). The cards in "In progress", "Review" and "Done" stay as they are. Backlog gets the entries
# that are in no other column. A "parte: K de N, junto com ..." entry depends on the card of the part before it.
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
COLUNAS = ["Backlog", "In progress", "Review", "Done"]


def entradas(texto, minimo):
    """The open entries with priority >= minimo (no priority = -1), as (id, prioridade, titulo, parte, ids, categoria)."""
    res = []
    for e in re.split(r"\n(?=- \*\*M\d+\*\*)", texto):
        m = re.match(r"- \*\*(M\d+)\*\*, aberta: (.*)", e)
        if not m:
            continue
        cat = re.search(r"^  - categoria: (.+?)\s*$", e, re.M)
        p = re.search(r"^  - prioridade: (\d+)", e, re.M)
        prio = int(p.group(1)) if p else -1
        titulo = m.group(2).strip()
        if prio < minimo or titulo.lower().startswith("decidir"):
            continue
        parte = re.search(r"^  - parte: (\d+) de \d+, junto com (.*)$", e, re.M)
        res.append((m.group(1), prio, titulo, int(parte.group(1)) if parte else 0,
                    re.findall(r"M\d+", parte.group(2)) if parte else [], cat.group(1) if cat else "sem categoria",
                    agente(e, titulo, parte)))
    return sorted(res, key=lambda r: (-r[1], int(r[0][1:])))


def agente(e_txt, titulo, parte):
    """The cheapest agent that fits (Fernando, 2026-11-23: Sonnet level at most, the cheap ones first). agy Sonnet for an
    entry that failed before, a split entry or 3 files or more. agy Flash for a doc entry, or 1 file with no test.
    agy Flash High for the rest."""
    arq = re.search(r"^  - arquivo: (.*)$", e_txt, re.M)
    n_arq = len(re.findall(r"[\w./-]+\.(?:sh|py|c|h|md|txt|json)\b", arq.group(1))) if arq else 0
    falhas = len(re.findall(r"^  - (?:tentativas|externa|reaberta)", e_txt, re.M))
    if falhas or parte or n_arq >= 3:
        return "agy Sonnet"
    if titulo.lower().startswith("a documentacao") or (n_arq <= 1 and "  - teste:" not in e_txt):
        return "agy Flash"
    return "agy Flash High"


def titulo_card(eid, titulo, ag):
    """The agent goes first in the title: Fernando picks it in the New Task form, and the task cannot change its own model."""
    curto = titulo if len(titulo) <= 80 else titulo[:77].rstrip() + "..."
    return "[%s] %s: %s" % (ag.replace("agy ", ""), eid, curto.replace("`", "'"))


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
            card = [linha]
            cols[atual].append(card)
        elif card is not None and (linha.startswith("  ") or not linha.strip()):
            card.append(linha)
    return cols


def ids_do_board(cols, nomes):
    ids = set()
    for c in nomes:
        for card in cols[c]:
            m = re.match(r"^- \[[ xX]\] (?:\[[^]]*\] )?(M\d+):", card[0])
            if m:
                ids.add(m.group(1))
    return ids


def card(e, por_id):
    eid, prio, titulo, parte, junto, cat, ag = e
    linhas = ["- [ ] " + titulo_card(eid, titulo, ag),
              "  Category: %s. Implement the entry %s of MELHORIAS.md. First read TAREFA.md in this folder, and follow it." % (cat, eid),
              "  group: " + ("prioridade %d" % prio if prio >= 0 else "sem prioridade")]
    if parte > 1:
        antes = [j for j in junto if j in por_id and por_id[j][3] == parte - 1]
        if antes:
            linhas.append("  depends: " + titulo_card(antes[0], por_id[antes[0]][2], por_id[antes[0]][6]))
    return linhas


def monta(texto, board, minimo):
    cols = colunas(board)
    outros = ids_do_board(cols, COLUNAS[1:])
    lista = entradas(texto, minimo)
    por_id = {e[0]: e for e in lista}
    out = ["# Kanban", "", "Made by kanban.py from MELHORIAS.md, highest priority first. Each card starts a Parallel Code task.", ""]
    for c in COLUNAS:
        out += ["## " + c, ""]
        if c == "Backlog":
            for e in lista:
                if e[0] not in outros:
                    out += card(e, por_id) + [""]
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
    assert re.findall(r"^- \[ \] \[[^]]*\] (M\d+)", back, re.M) == ["M12", "M13", "M14", "M15"], back
    todos = monta(texto + "\n- **M18**, aberta: sem prio\n  - categoria: Script", "", -1).split("## In progress")[0]
    assert re.findall(r"^- \[ \] \[[^]]*\] (M\d+)", todos, re.M) == ["M12", "M13", "M14", "M15", "M10", "M16", "M18"], todos
    assert "group: sem prioridade" in todos and "Category: iOS" in todos, todos
    assert agente("  - arquivo: a.sh", "x", 0) == "agy Flash"
    assert agente("  - arquivo: a.sh\n  - teste: um caso", "x", 0) == "agy Flash High"
    assert agente("  - arquivo: a.sh, b.py, c.sh", "x", 0) == "agy Sonnet"
    assert agente("  - arquivo: a.sh\n  - externa: 2", "x", 0) == "agy Sonnet"
    assert agente("", "x", 2) == "agy Sonnet"
    assert "depends: [Sonnet] M14: parte 1" in back, back
    assert "[Flash] M10: fazer a" in b.split("## In progress")[1].split("## Review")[0], b
    assert "- [x] M99: velha" in b.split("## Done")[1], b
    assert "group: prioridade 9" in back, back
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
