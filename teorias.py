#!/usr/bin/env python3
# teorias.py: the theories of option 7 of the Etapas menu (Fernando, 2026-11-05). A theory is teorias/<name>.txt:
#   titulo: the menu line            tipo: ini | recompile | app
#   variantes: k=v [k=v] | k=v ...   desempenho: 0 | 1 (default 0)     corridas: N (default 5, at least 3)
# The first variant is the base. A variant of tipo app is one modo=jit|estatico|livecontainer (2026-11-06), and its
# corridas must be even (the serpentine order of etapas/teoria.sh is balanced only then). Commands:
#   teorias.py lista                    name<TAB>titulo of each valid theory, an error on stderr for each bad one
#   teorias.py le NAME                  the fields as shell assignments (TEO_*), for eval
#   teorias.py medidas RUNDIR DESEMP    RUNDIR/medidas.json from RUNDIR/game.log and RUNDIR/game.scan.json
#   teorias.py relatorio DIR            DIR/RELATORIO.md from DIR/teoria.txt, DIR/<variant>/variante.json, r*/medidas.json
#   teorias.py teste                    the self-test (asserts), silent when it passes
# SNX_TEORIAS is the folder of the theories (teorias/ beside this file). SNX_SETTINGS is the settings.txt whose keys a
# variant may use (the one of ~/snx-lab/wt-main).
import hashlib
import json
import os
import re
import shlex
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DIR = os.environ.get("SNX_TEORIAS") or os.path.join(HERE, "teorias")
SETTINGS = os.environ.get("SNX_SETTINGS") or os.path.expanduser("~/snx-lab/wt-main/src/nx/runtime/settings.txt")
CAMPOS = {"titulo", "tipo", "variantes", "desempenho", "corridas"}
WARMUP_S = 30          # a speed theory skips the perf: lines of the loading screens
FPS_PCT = 5.0          # the noise rule: the smallest difference that the report marks
FP_MIB = 100
MIN_BOAS = 3
TS = re.compile(r"^\[\s*([0-9.]+)\]\s?(.*)")
PERF = re.compile(r"perf: ([0-9.]+) frames a second")
FP = re.compile(r"resources: footprint (\d+) MiB")
FAIL = re.compile(r"FATAL|Crash \(signal|Shutdown: abort")
MEM0 = re.compile(r"available memory before the first allocation: (\d+) MiB")
MODOS = ("jit", "estatico", "livecontainer")


def chaves_validas():
    try:
        return {m.group(1) for m in re.finditer(r"^\s*key\s+(\S+)", open(SETTINGS, encoding="utf-8").read(), re.M)}
    except OSError:
        return None    # no settings.txt: no check of the keys


def pasta(i, variante):
    return "v%d-%s" % (i, re.sub(r"[^A-game-A-z0-9.]+", "_", variante).strip("_")[:40])


def le(path):
    t, chaves = {}, chaves_validas()
    for n, linha in enumerate(open(path, encoding="utf-8"), 1):
        linha = linha.strip()
        if not linha or linha.startswith("#"):
            continue
        k, sep, v = linha.partition(":")
        k, v = k.strip(), v.strip()
        if not sep or k not in CAMPOS:
            raise ValueError("linha %d: campo desconhecido %r" % (n, k))
        t[k] = v
    for k in ("titulo", "tipo", "variantes"):
        if not t.get(k):
            raise ValueError("falta o campo %s" % k)
    if t["tipo"] not in ("ini", "recompile", "app"):
        raise ValueError("tipo %r: so ini, recompile ou app" % t["tipo"])
    t["desempenho"] = t.get("desempenho", "0")
    if t["desempenho"] not in ("0", "1"):
        raise ValueError("desempenho %r: so 0 ou 1" % t["desempenho"])
    c = t.get("corridas", "5")
    if not c.isdigit() or int(c) < MIN_BOAS:
        raise ValueError("corridas %r: pelo menos %d" % (c, MIN_BOAS))
    t["corridas"] = int(c)
    vs = [v.strip() for v in t["variantes"].split("|")]
    if len(vs) < 2 or not all(vs):
        raise ValueError("variantes: pelo menos 2, separadas por ' | '")
    if t["tipo"] == "app":
        if t["corridas"] % 2:
            raise ValueError("corridas %d: o tipo app pede um numero par" % t["corridas"])
        for v in vs:
            k, _, val = v.partition("=")
            if len(v.split()) != 1 or k != "modo" or val not in MODOS:
                raise ValueError("variante %r: o tipo app tem so modo=%s (o NCE nao roda no iOS)" % (v, "|".join(MODOS)))
        t["variantes"] = vs
        return t
    for v in vs:
        for kv in v.split():
            k, sep, val = kv.partition("=")
            if not sep or not k or not val:
                raise ValueError("variante %r: cada item e chave=valor" % v)
            if chaves is not None and k not in chaves:
                raise ValueError("variante %r: a chave %s nao esta no settings.txt" % (v, k))
    t["variantes"] = vs
    return t


def lista():
    for f in sorted(os.listdir(DIR)) if os.path.isdir(DIR) else []:
        if not f.endswith(".txt"):
            continue
        try:
            print("%s\t%s" % (f[:-4], le(os.path.join(DIR, f))["titulo"]))
        except (ValueError, OSError) as e:
            print("teorias: %s: %s" % (f, e), file=sys.stderr)


def le_cmd(nome):
    t = le(os.path.join(DIR, nome + ".txt"))
    q = shlex.quote
    print("TEO_TITULO=%s TEO_TIPO=%s TEO_DESEMPENHO=%s TEO_CORRIDAS=%d" % (
        q(t["titulo"]), t["tipo"], t["desempenho"], t["corridas"]))
    print("TEO_VARIANTES=(%s)" % " ".join(q(v) for v in t["variantes"]))
    print("TEO_PASTAS=(%s)" % " ".join(q(pasta(i, v)) for i, v in enumerate(t["variantes"])))
    if t["tipo"] == "app":
        print("TEO_MODOS=(%s)" % " ".join(v.partition("=")[2] for v in t["variantes"]))


def medidas(rundir, desemp):
    fps, fp, t_fail, mem0 = [], [], None, None
    log = os.path.join(rundir, "game.log")
    for m in map(TS.match, open(log, encoding="utf-8", errors="replace")) if os.path.exists(log) else []:
        if not m:
            continue
        t, text = float(m.group(1)), m.group(2)
        if (p := PERF.search(text)) and (desemp != "1" or t >= WARMUP_S):
            fps.append(float(p.group(1)))
        if (f := FP.search(text)):
            fp.append(int(f.group(1)))
        if t_fail is None and FAIL.search(text):
            t_fail = int(t)
        if mem0 is None and (m0 := MEM0.search(text)):
            mem0 = int(m0.group(1))
    # the iPhone: the game.log read from the container stops after about 50 s, and the whole run is in the day's
    # console log (2026-11-05). console-run.log is its part from the last "ScarletNX starts". Its lines have no time,
    # so a speed theory skips the perf: lines of the loading screens by their frame count (1 shown or fewer)
    con = os.path.join(rundir, "console-run.log")
    if os.path.exists(con):
        cfps, cfp = [], []
        for text in open(con, encoding="utf-8", errors="replace"):
            if (p := PERF.search(text)) and ((s := re.search(r"\((\d+) shown in all\)", text)) is None or desemp != "1" or int(s.group(1)) > 1):
                cfps.append(float(p.group(1)))
            if (f := FP.search(text)):
                cfp.append(int(f.group(1)))
            if mem0 is None and (m0 := MEM0.search(text)):
                mem0 = int(m0.group(1))
        if len(cfps) >= len(fps):
            fps = cfps
        fp += cfp
    scan = {}
    try:
        scan = json.load(open(os.path.join(rundir, "game.scan.json")))
    except (OSError, ValueError):
        pass
    out = scan.get("outcome")
    # the iPhone: a kill by iOS for memory is in the syslog of the run (morte.txt), and the scan of a cut log says hang
    try:
        morte = open(os.path.join(rundir, "morte.txt"), encoding="utf-8", errors="replace").read().strip()
    except OSError:
        morte = ""
    if morte:
        out = "killed by iOS for memory"
        scan["signature"] = morte[:160]
    elif os.path.exists(con) and out == "killed by system":
        out = None   # the iPhone: the lab ends each run, and the scan of the cut log takes that for a kill
    # as t_falha of lib/historico.sh: an app that the system killed failed at the end of its log
    if t_fail is None and out == "killed by system" and scan.get("seconds") is not None and not os.path.exists(con):
        t_fail = int(scan["seconds"])
    falha = None
    if out and out != "no failure logged":
        falha = {"outcome": out, "signature": scan.get("signature") or out, "t": t_fail}
    d = {"fps": round(sum(fps) / len(fps), 1) if fps else None,
         "footprint_pico_mib": max(fp) if fp else None,
         "falha": falha, "sem_log": not os.path.exists(log)}
    # tipo app (2026-11-06): the build and the inis of the run, so that the report can warn about two builds or two inis
    inis = [os.path.join(rundir, n) for n in ("game.ini", "settings.ini") if os.path.exists(os.path.join(rundir, n))]
    if mem0 is not None or scan.get("build") or inis:
        d["memoria_inicio_mib"] = mem0
        d["build"] = scan.get("build")
        d["ini_sha"] = hashlib.sha1(b"".join(open(f, "rb").read() for f in inis)).hexdigest()[:12] if inis else None
    json.dump(d, open(os.path.join(rundir, "medidas.json"), "w"), indent=1)
    return d


def faixa(vals):
    return "%.1f (%.1f-%.1f)" % (sum(vals) / len(vals), min(vals), max(vals)) if vals else "sem valor"


def marca(base, var, limiar_pct=None, limiar_abs=None):
    """The cell of a variant against the base: a mark only with 3 good runs on each side, ranges that do not overlap,
    and a difference past the limit of the measure."""
    if not base and not var:
        return "-"
    if len(base) < MIN_BOAS or len(var) < MIN_BOAS:
        return "poucas corridas"
    mb, mv = sum(base) / len(base), sum(var) / len(var)
    if min(var) <= max(base) and min(base) <= max(var):
        return "dentro do ruido"
    d = mv - mb
    if limiar_pct is not None and (mb == 0 or abs(d) * 100 / mb < limiar_pct):
        return "dentro do ruido"
    if limiar_abs is not None and abs(d) < limiar_abs:
        return "dentro do ruido"
    return "**%s %+.1f**" % ("MAIS ALTO" if d > 0 else "MAIS BAIXO", d)


def relatorio(d):
    t = le(os.path.join(d, "teoria.txt"))
    linhas, base = [], None
    for i, v in enumerate(t["variantes"]):
        pv = os.path.join(d, pasta(i, v))
        runs = sorted(r for r in os.listdir(pv) if re.fullmatch(r"r\d+", r)) if os.path.isdir(pv) else []
        ms = []
        for r in runs:
            try:
                ms.append(json.load(open(os.path.join(pv, r, "medidas.json"))))
            except (OSError, ValueError):
                ms.append({})
        try:
            meta = json.load(open(os.path.join(pv, "variante.json")))
        except (OSError, ValueError):
            meta = {}
        fps = [m["fps"] for m in ms if m.get("fps") is not None]
        fp = [m["footprint_pico_mib"] for m in ms if m.get("footprint_pico_mib") is not None]
        fal = [m["falha"] for m in ms if m.get("falha")]
        linhas.append((v, len(ms), fps, fp, fal, meta, ms))
        if base is None:
            base = (fps, fp)
    out = ["# Teoria: %s" % t["titulo"], "",
           "- tipo: %s, desempenho: %s, corridas por variante: %d" % (t["tipo"], t["desempenho"], t["corridas"]),
           "- a base e a primeira variante. Uma celula so ganha marca com %d corridas boas nos dois lados, faixas que "
           "nao se cruzam e uma diferenca de %d%% no fps ou %d MiB no footprint" % (MIN_BOAS, FPS_PCT, FP_MIB), "",
           "| variante | corridas | fps | vs base | footprint pico (MiB) | vs base | falhas | recompile (s) | codigo (MiB) |",
           "|---|---|---|---|---|---|---|---|---|"]
    app = t["tipo"] == "app"
    if app:
        out[-2] += " build | memoria no inicio (MiB) |"
        out[-1] += "---|---|"
    for i, (v, n, fps, fp, fal, meta, ms) in enumerate(linhas):
        vf = "base" if i == 0 else marca(base[0], fps, limiar_pct=FPS_PCT)
        vm = "base" if i == 0 else marca(base[1], fp, limiar_abs=FP_MIB)
        if fal:
            ts = sorted({f["t"] for f in fal if f.get("t") is not None})
            falhas = "%d/%d (%s%s)" % (len(fal), n, fal[0]["outcome"], ", aos " + ", ".join("%d s" % x for x in ts) if ts else "")
        else:
            falhas = "0/%d" % n
        out.append("| `%s` | %d (fps em %d) | %s | %s | %s | %s | %s | %s | %s |" % (
            v, n, len(fps), faixa(fps), vf, faixa(fp) if fp else "sem valor", vm, falhas,
            meta.get("recompile_s", "-"), meta.get("tamanho_mib", "-")) + (
            " %s | %s |" % (", ".join(sorted({m["build"] for m in ms if m.get("build")})) or "-",
                            faixa([m["memoria_inicio_mib"] for m in ms if m.get("memoria_inicio_mib") is not None]))
            if app else ""))
    if app:
        for campo, texto in (("build", "builds diferentes: a diferenca pode ser do build, nao do modo"),
                             ("ini_sha", "inis diferentes (o ini do jogo ou o settings.ini): a diferenca pode ser do ini, nao do modo")):
            vals = {m[campo] for l in linhas for m in l[6] if m.get(campo)}
            if len(vals) > 1:
                out += ["", "**Aviso:** %s (%d valores: %s)." % (texto, len(vals), ", ".join(sorted(vals)))]
    p = os.path.join(d, "RELATORIO.md")
    open(p, "w").write("\n".join(out) + "\n")
    print(p)


def teste():
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        def teo(texto):
            p = os.path.join(d, "t.txt")
            open(p, "w").write("titulo: t\ntipo: app\n" + texto)
            return le(p)
        t = teo("variantes: modo=jit | modo=estatico | modo=livecontainer\ncorridas: 4\n")
        assert t["variantes"] == ["modo=jit", "modo=estatico", "modo=livecontainer"] and t["corridas"] == 4
        for ruim in ("variantes: modo=jit | modo=nce\ncorridas: 4\n", "variantes: modo=jit | modo=jit opt=3\ncorridas: 4\n",
                     "variantes: modo=jit | fps_limit=0\ncorridas: 4\n", "variantes: modo=jit | modo=estatico\ncorridas: 3\n"):
            try:
                teo(ruim)
            except ValueError:
                continue
            raise AssertionError("aceitou: %r" % ruim)
        os.makedirs(os.path.join(d, "r"))
        open(os.path.join(d, "r", "game.log"), "w").write(
            "[   0.10] available memory before the first allocation: 4088 MiB\n[  40.00] perf: 30.0 frames a second\n")
        json.dump({"outcome": "no failure logged", "build": "ScarletNX x (clang 21)"}, open(os.path.join(d, "r", "game.scan.json"), "w"))
        open(os.path.join(d, "r", "game.ini"), "w").write("fps_limit=0\n")
        m = medidas(os.path.join(d, "r"), "1")
        assert m["memoria_inicio_mib"] == 4088 and m["build"] == "ScarletNX x (clang 21)" and len(m["ini_sha"]) == 12, m
        res = os.path.join(d, "res")
        os.makedirs(res)
        open(os.path.join(res, "teoria.txt"), "w").write("titulo: t\ntipo: app\nvariantes: modo=jit | modo=estatico\ncorridas: 4\n")
        for i, v, b in ((0, "modo=jit", "A"), (1, "modo=estatico", "B")):
            os.makedirs(os.path.join(res, pasta(i, v), "r1"))
            json.dump({"fps": 30.0, "build": b, "memoria_inicio_mib": 4088, "ini_sha": "x"},
                      open(os.path.join(res, pasta(i, v), "r1", "medidas.json"), "w"))
        import contextlib
        import io
        with contextlib.redirect_stdout(io.StringIO()):
            relatorio(res)
        r = open(os.path.join(res, "RELATORIO.md")).read()
        assert "memoria no inicio (MiB) |" in r and "builds diferentes" in r and "inis diferentes" not in r, r
        assert "| `modo=jit` | 1 (fps em 1) | 30.0 (30.0-30.0) | base |" in r and "| A | 4088.0 (4088.0-4088.0) |" in r, r
        tab = [l for l in r.splitlines() if l.startswith("|")]
        assert len({l.count("|") for l in tab}) == 1, tab   # the header, the line under it and the rows: one width


def main(a):
    try:
        if a[:1] == ["lista"]:
            lista()
        elif a[:1] == ["le"] and len(a) == 2:
            le_cmd(a[1])
        elif a[:1] == ["medidas"] and len(a) == 3:
            medidas(a[1], a[2])
        elif a[:1] == ["relatorio"] and len(a) == 2:
            relatorio(a[1])
        elif a == ["teste"]:
            teste()
        else:
            print(__doc__ or open(__file__).read().split("\nimport")[0], file=sys.stderr)
            return 2
    except (ValueError, OSError) as e:
        print("teorias: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
