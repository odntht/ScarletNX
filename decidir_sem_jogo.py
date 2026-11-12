#!/usr/bin/env python3
# decidir_sem_jogo.py MELHORIAS_MD RUN...: M497 (Fernando, 2026-11-07). After 5 rounds in a row of one failure with no
# patch that reached the game, the pass of the game ends, and this writes an "aberta: decidir" entry for Fernando with
# the failure, the places of the plans and what the generators asked for (their SEM_CORRECAO and NONE answers).
# On 2026-11-11/12 the game-A on the Mac made 13 such rounds in one night, rounds 5 to 11 with no patch in the game.
# --teste: a self-test in a temporary folder.
import fcntl, glob, json, os, re, sys, tempfile


def entry(runs):
    last = runs[-1]
    scan = json.load(open(os.path.join(last, "scan.json"))) if os.path.exists(os.path.join(last, "scan.json")) else {}
    sig = scan.get("signature") or "?"
    places, asks = [], []
    for r in runs:
        try:
            plan = json.load(open(os.path.join(r, "plano.json")))
        except (OSError, ValueError):
            plan = {}
        for p in plan.get("places") or []:
            if isinstance(p, dict) and p.get("file"):
                k = "%s:%s" % (p["file"], p.get("first", "?"))
                if k not in places:
                    places.append(k)
        for f in sorted(glob.glob(os.path.join(r, "patch-reply-*.md"))):
            t = " ".join(open(f, errors="replace").read().split())
            if re.match(r"(SEM_CORRECAO|NONE)\b", t) and t[:200] not in asks:
                asks.append(t[:200])
    names = ", ".join(os.path.basename(r.rstrip("/")) for r in runs)
    return ("aberta: decidir: %d rodadas seguidas da mesma falha sem patch testado no jogo (%s). A passada deste jogo "
            "acabou (M497)" % (len(runs), sig),
            ["  - data: %s" % os.path.basename(last)[:10],
             "  - rodada: %s" % names,
             "  - arquivo: nenhum (decisao do Fernando)",
             "  - evidencia: os relatorio.md dessas rodadas. Lugares dos planos: %s" % (", ".join(places[:8]) or "nenhum"),
             "  - pedidos dos geradores: %s" % (" | ".join(asks[:4]) or "nenhum SEM_CORRECAO nem NONE"),
             "  - mudanca: decidir se a falha e do runtime (sdk-scout, uma sessao Claude Code), da medida ou do "
             "comparador, e se a passada deste jogo volta",
             "  - origem: regra M497",
             "  - chave: sem-jogo:%s" % sig[:80],
             "  - categoria: Script"])


def write(md, runs):
    title, lines = entry(runs)
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        text = open(md, encoding="utf-8").read() if os.path.exists(md) else ""
        if ("chave: sem-jogo:%s" % lines[-2].split("sem-jogo:", 1)[1]) in text:
            return None   # the same failure already waits for Fernando
        ids = []
        for p in [md] + [os.path.join(os.path.dirname(md), f) for f in
                         ("MELHORIAS-FEITAS.md", "MELHORIAS-DESCARTADAS.md", "MELHORIAS-DECIDIR.md")]:
            if os.path.exists(p):
                ids += [int(x) for x in re.findall(r"^- \*\*M(\d+)\*\*", open(p, encoding="utf-8").read(), re.M)]
        n = max(ids or [0]) + 1
        if text and not text.endswith("\n"):
            text += "\n"
        open(md, "w", encoding="utf-8").write(text + "- **M%03d**, %s\n%s\n" % (n, title, "\n".join(lines)))
    return "M%03d" % n


def self_test():
    d = tempfile.mkdtemp(prefix="snx-m497-")
    md = os.path.join(d, "MELHORIAS.md")
    open(md, "w").write("- **M010**, aberta: x\n")
    runs = []
    for i in range(5):
        r = os.path.join(d, "2026-11-12_00000%d" % i)
        os.makedirs(r)
        json.dump({"signature": "image differs"}, open(os.path.join(r, "scan.json"), "w"))
        json.dump({"places": [{"file": "src/a.c", "first": 10 + i % 2}]}, open(os.path.join(r, "plano.json"), "w"))
        open(os.path.join(r, "patch-reply-x.md"), "w").write("SEM_CORRECAO: the files do not show it")
        runs.append(r)
    first = write(md, runs)
    again = write(md, runs)
    t = open(md).read()
    ok = (first == "M011" and again is None and "aberta: decidir:" in t and "src/a.c:10, src/a.c:11" in t
          and t.count("SEM_CORRECAO") == 1)
    print("decidir_sem_jogo self-test: %s" % ("ok" if ok else "FALHOU"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--teste"]:
        self_test()
    print(write(sys.argv[1], sys.argv[2:]) or "ja existe")
