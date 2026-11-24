#!/usr/bin/env python3
# fila.py: the Python half of kanban-fila.sh (plan kanban-fila, revision 2, Fernando, 2026-11-23).
#   fila.py proximo MD           -> "M<n> <model> <reviewer> <label>" of the first board entry, or nothing
#   fila.py agy MODEL DIR TIMEOUT PROMPT -> the answer on stdout. Exit 0 ok, 3 stop the queue (quota or the daily cap),
#                                   4 timeout, 5 stop: agy has no login, 1 another error. Each call is a row of oc-chamadas.tsv (agy/<model>)
#   fila.py marca MD M<n> feita NOTE | tentativa REASON -> the list files to commit, one in each line
#   fila.py tentou MD M<n>            -> exit 0 when the entry has a tentativas line of kanban-fila
#   fila.py --teste
# The queue calls the agy binary directly (auto mode, in the worktree of the card), not agy.ask_agy (plan mode, an
# empty folder). The quota and the cap are the ones of agy.py, so the cascade and the queue share them.
import fcntl, json, os, re, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import agy, arquiva_melhorias, kanban, oc   # noqa: E402

MODELOS = {"agy Flash": "gemini-3.8-flash-low", "agy Flash High": "gemini-3.8-flash-high",
           "agy Sonnet": "claude-sonnet-5-5-medium"}
LOGIN = re.compile(r"authenticat|not logged in|authorization code|sign.?in", re.I)
MAX_TENTATIVAS = 2   # then the entry goes to decidir, as para_decidir of aplica_melhoria.py


def revisor(modelo):
    """The reviewer is of the other model family: Claude for a Gemini implementer, Gemini for a Claude one."""
    return "gemini-3.8-flash-high" if modelo.startswith("claude") else "claude-sonnet-5-5-medium"


def proximo(md, hoje=None):
    hoje = hoje or time.strftime("%Y-%m-%d")
    texto = open(md, encoding="utf-8").read()
    lista = kanban.entradas(texto, -1)
    por_id = {e[0]: e for e in lista}
    for e in lista:
        if kanban.espera(e, por_id):
            continue   # the part before it or its depende line is still open
        bloco = re.search(r"^- \*\*%s\*\*.*?(?=^- \*\*M|\Z)" % e[0], texto, re.M | re.S).group(0)
        if re.search(r"^  - tentativas: .*kanban-fila %s" % hoje, bloco, re.M):
            continue   # it failed in the queue today: Fernando reads the reason first
        modelo = MODELOS[e[6]]
        return "%s %s %s %s" % (e[0], modelo, revisor(modelo), e[6].replace("agy ", "").replace(" ", "-"))
    return ""


def roda_agy(modelo, pasta, timeout, prompt):
    why = agy.disponivel(oc)
    if why:
        print("fila: agy pulado (%s)" % why, file=sys.stderr)
        return 3, ""
    quem, t0 = "agy/" + modelo, time.time()
    git = subprocess.run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], cwd=pasta,
                         capture_output=True, text=True).stdout.strip()
    cmd = [agy.AGY_BIN, "-p", prompt, "--model", modelo, "--mode", "auto", "--output-format", "json",
           "--print-timeout", "%ds" % timeout, "--settings", json.dumps({"trustedWorkspaces": [pasta]})]
    cmd += ["--add-dir", git] if git else []
    try:
        r = oc._run(cmd, timeout=timeout + 60, cwd=pasta)   # a new session: the timeout kills the whole group
    except subprocess.TimeoutExpired:
        oc.registra(quem, t0, "timeout")
        return 4, ""
    d = agy._json(r.stdout) or {}
    text, status = str(d.get("response") or "").strip(), str(d.get("status") or "")
    if status == "SUCCESS" and not oc.cota_na_resposta(text):
        oc.registra(quem, t0, "ok")
        return 0, text
    err = " ".join((status + " " + str(d.get("error") or d.get("message") or "") + " " + r.stderr).split())
    if LOGIN.search(err + " " + r.stdout):   # 2026-11-24: agy logged out, and each review failed "sem resposta"
        oc.registra(quem, t0, "erro")
        return 5, "o agy nao tem login: abra o agy no Terminal uma vez e entre na conta"
    if agy.QUOTA.search(err) or oc.cota_na_resposta(text):
        oc._esgota(quem, err)
        oc.registra(quem, t0, "cota")
        return 3, err
    oc.registra(quem, t0, "erro")
    return 1, (err or text)[-300:]


def marca(md, eid, estado, nota):
    """Under MELHORIAS.md.lock: the title line gets "feita (NOTE)", or the tentativas line gets one more try with the
    reason (the format of mark() of aplica_melhoria.py). At MAX_TENTATIVAS the entry goes to decidir."""
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        lines = open(md, encoding="utf-8").read().split("\n")
        n = next(i for i, l in enumerate(lines) if l.startswith("- **%s**, aberta" % eid))
        if estado == "feita":
            lines[n] = re.sub(r"\*\*, aberta(.*?): ", "**, feita (%s): " % nota, lines[n], count=1)
        else:
            k, conta = n + 1, 1
            while k < len(lines) and lines[k].startswith("  - "):
                m = re.match(r"  - tentativas: (\d+)", lines[k])
                if m:
                    conta = int(m.group(1)) + 1
                    del lines[k]
                    break
                k += 1
            k = n + 1
            while k < len(lines) and lines[k].startswith("  - "):
                k += 1
            lines.insert(k, "  - tentativas: %d (a ultima: kanban-fila %s %s)" % (
                conta, time.strftime("%Y-%m-%d"), " ".join(nota.split())[:300]))
            if conta >= MAX_TENTATIVAS:
                lines[n] = re.sub(r"\*\*, aberta: ", "**, aberta: decidir (%d tentativas na fila): " % conta, lines[n],
                                  count=1)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.realpath(md)), prefix=".melhorias.")
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("\n".join(lines))
        os.replace(tmp, os.path.realpath(md))
        arquiva_melhorias.arquiva(md, travado=True)
    return [md] + arquiva_melhorias.caminhos(md)


def teste():
    d = tempfile.mkdtemp(prefix="fila-teste-")
    md = os.path.join(d, "MELHORIAS.md")
    open(md, "w").write("# x\n\n- **M10**, aberta: fazer a\n  - arquivo: a.sh\n  - prioridade: 8\n  - categoria: Script\n"
                        "- **M11**, aberta: fazer b\n  - arquivo: a.sh, b.py, c.sh\n  - prioridade: 7\n"
                        "  - categoria: Script\n")
    assert proximo(md) == "M10 gemini-3.8-flash-low claude-sonnet-5-5-medium Flash", proximo(md)
    marca(md, "M10", "tentativa", "revisao: PROBLEM x")
    t = open(md).read()
    assert "  - tentativas: 1 (a ultima: kanban-fila %s revisao: PROBLEM x)" % time.strftime("%Y-%m-%d") in t, t
    assert proximo(md) == "M11 claude-sonnet-5-5-medium gemini-3.8-flash-high Sonnet", proximo(md)
    assert proximo(md, "2000-01-01").startswith("M10 claude-sonnet-5-5-medium"), "a failed entry comes back as Sonnet"
    marca(md, "M10", "tentativa", "sem commit")
    assert "**M10**, aberta: decidir (2 tentativas na fila): " in open(os.path.join(d, "MELHORIAS-DECIDIR.md")).read()
    assert proximo(md, "2000-01-01").startswith("M11 "), "decidir leaves the board"
    marca(md, "M11", "feita", "commit abc, kanban-fila")
    assert "**M11**" not in open(md).read() and "**M11**, feita (commit abc, kanban-fila)" in open(
        os.path.join(d, "MELHORIAS-FEITAS.md")).read()
    open(md, "w").write("- **M12**, aberta: c\n  - prioridade: 9\n  - depende: M13\n- **M13**, aberta: d\n  - prioridade: 1\n")
    assert proximo(md).startswith("M13 "), "M12 waits for its depende line"
    assert revisor("gemini-3.8-flash-low").startswith("claude") and revisor("claude-x").startswith("gemini")
    print("fila.py: teste ok")


def main(a):
    if a[:1] == ["--teste"]:
        return teste()
    if a[:1] == ["proximo"]:
        print(proximo(a[1]))
        return 0
    if a[:1] == ["tentou"]:   # exit 0 when the entry has a tentativas line of kanban-fila
        texto = open(a[1], encoding="utf-8").read()
        m = re.search(r"^- \*\*%s\*\*.*?(?=^- \*\*M|\Z)" % a[2], texto, re.M | re.S)
        return 0 if m and re.search(r"^  - tentativas: .*kanban-fila", m.group(0), re.M) else 1
    if a[:1] == ["agy"]:
        rc, text = roda_agy(a[1], os.path.abspath(a[2]), int(a[3]), a[4])
        print(text)
        return rc
    if a[:1] == ["marca"]:
        print("\n".join(os.path.relpath(p, os.path.dirname(os.path.abspath(a[1]))) for p in marca(a[1], a[2], a[3], a[4])))
        return 0
    print(__doc__ or "uso: fila.py proximo|agy|marca|--teste", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
