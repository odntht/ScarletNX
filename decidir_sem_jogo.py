#!/usr/bin/env python3
# decidir_sem_jogo.py MELHORIAS_MD RUN...: M497 (Fernando, 2026-11-07). After 5 rounds in a row of one failure with no
# patch that reached the game, the pass of the game ends, and this writes an "aberta: decidir" entry for Fernando with
# the failure, the places of the plans and what the generators asked for (their SEM_CORRECAO and NONE answers).
# On 2026-11-11/12 the game-A on the Mac made 13 such rounds in one night, rounds 5 to 11 with no patch in the game.
# --tipo fps|imagem (plan explora-60fps, 2026-11-13): SNX_FPS_RODADAS rounds of the fps goal, or 3 rounds of the image
# goal, with no accepted patch. The entry gives the findings: the drops of the base (fps-quedas-resumo.txt) or the scene
# that differs from the reference video (the failure of scan.json).
# --teste: a self-test in a temporary folder.
import fcntl, glob, json, os, re, sys, tempfile


def _text(path, n):
    try:
        return " | ".join(l.strip() for l in open(path, errors="replace").read().split("\n") if l.strip())[:n]
    except OSError:
        return ""


def entry(runs, tipo=""):
    last = runs[-1]
    scan = json.load(open(os.path.join(last, "scan.json"))) if os.path.exists(os.path.join(last, "scan.json")) else {}
    sig = scan.get("signature") or "?"
    if tipo in ("fps", "imagem"):
        return entry_goal(runs, tipo, scan)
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


def entry_goal(runs, tipo, scan):
    last = runs[-1]
    gid = scan.get("title_id") or "?"
    names = ", ".join(os.path.basename(r.rstrip("/")) for r in runs)
    if tipo == "fps":
        title = ("aberta: decidir: %d rodadas seguidas do objetivo fps sem patch aceito (%s). O fps desta passada acabou, "
                 "e a passada seguiu para a imagem" % (len(runs), gid))
        found = _text(os.path.join(last, "fps-quedas-resumo.txt"), 900) or "sem fps-quedas-resumo.txt"
        change = ("decidir o que fazer com as quedas que ficaram: uma feature de features/FPS.txt, um estudo numa sessao "
                  "Claude Code, ou outro piso em fps-alvo/")
    else:
        title = ("aberta: decidir: %d rodadas seguidas do objetivo imagem sem patch aceito (%s). A passada deste jogo "
                 "acabou" % (len(runs), gid))
        f = scan.get("failure") or {}
        found = (f.get("fatal") if isinstance(f, dict) else str(f)) or "sem a falha da imagem no scan.json"
        change = "decidir se a cena e um erro do runtime, da referencia (referencias/<id>/) ou do comparador (referencia.py)"
    return title, ["  - data: %s" % os.path.basename(last)[:10],
                   "  - rodada: %s" % names,
                   "  - arquivo: nenhum (decisao do Fernando)",
                   "  - evidencia: %s" % found,
                   "  - mudanca: %s" % change,
                   "  - origem: plano explora-60fps",
                   "  - chave: %s:%s" % (tipo, gid),
                   "  - categoria: Script"]


def write(md, runs, tipo=""):
    title, lines = entry(runs, tipo)
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        text = open(md, encoding="utf-8").read() if os.path.exists(md) else ""
        if lines[-2].strip() in text:
            return None   # the same failure (or goal of the game) already waits for Fernando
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
    # the goals of plan explora-60fps: fps with the drops of the base, and imagem with the scene
    for r in runs[-3:]:
        json.dump({"title_id": "title-id-B", "failure": {"fatal": "image differs from the reference: 12 capturas"}},
                  open(os.path.join(r, "scan.json"), "w"))
    open(os.path.join(runs[-1], "fps-quedas-resumo.txt"), "w").write("The base has a median of 7 drops\nat 71 s: 3 s under 45 fps\n")
    fps, img, fps2 = write(md, runs[-3:], "fps"), write(md, runs[-3:], "imagem"), write(md, runs[-3:], "fps")
    t = open(md).read()
    ok = ok and fps == "M012" and img == "M013" and fps2 is None and "median of 7 drops | at 71 s" in t \
        and "chave: imagem:title-id-B" in t and "12 capturas" in t
    print("decidir_sem_jogo self-test: %s" % ("ok" if ok else "FALHOU"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--teste"]:
        self_test()
    a = sys.argv[1:]
    kind = ""
    if a[1:2] == ["--tipo"]:
        kind, a = a[2], a[:1] + a[3:]
    print(write(a[0], a[1:], kind) or "ja existe")
