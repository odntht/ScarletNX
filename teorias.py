#!/usr/bin/env python3
# teorias.py: the theories of option 7 of the Etapas menu (Fernando, 2026-11-05). A theory is teorias/<name>.txt:
#   titulo: the menu line            tipo: ini | recompile
#   variantes: k=v [k=v] | k=v ...   desempenho: 0 | 1 (default 0)     corridas: N (default 5, at least 3)
# The first variant is the base. Commands:
#   teorias.py lista                    name<TAB>titulo of each valid theory, an error on stderr for each bad one
#   teorias.py le NAME                  the fields as shell assignments (TEO_*), for eval
#   teorias.py medidas RUNDIR DESEMP    RUNDIR/medidas.json from RUNDIR/game.log and RUNDIR/game.scan.json
#   teorias.py relatorio DIR            DIR/RELATORIO.md from DIR/teoria.txt, DIR/<variant>/variante.json, r*/medidas.json
# SNX_TEORIAS is the folder of the theories (teorias/ beside this file). SNX_SETTINGS is the settings.txt whose keys a
# variant may use (the one of ~/snx-lab/wt-main).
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
    if t["tipo"] not in ("ini", "recompile"):
        raise ValueError("tipo %r: so ini ou recompile" % t["tipo"])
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


def medidas(rundir, desemp):
    fps, fp, t_fail = [], [], None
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
        linhas.append((v, len(ms), fps, fp, fal, meta))
        if base is None:
            base = (fps, fp)
    out = ["# Teoria: %s" % t["titulo"], "",
           "- tipo: %s, desempenho: %s, corridas por variante: %d" % (t["tipo"], t["desempenho"], t["corridas"]),
           "- a base e a primeira variante. Uma celula so ganha marca com %d corridas boas nos dois lados, faixas que "
           "nao se cruzam e uma diferenca de %d%% no fps ou %d MiB no footprint" % (MIN_BOAS, FPS_PCT, FP_MIB), "",
           "| variante | corridas | fps | vs base | footprint pico (MiB) | vs base | falhas | recompile (s) | codigo (MiB) |",
           "|---|---|---|---|---|---|---|---|---|"]
    for i, (v, n, fps, fp, fal, meta) in enumerate(linhas):
        vf = "base" if i == 0 else marca(base[0], fps, limiar_pct=FPS_PCT)
        vm = "base" if i == 0 else marca(base[1], fp, limiar_abs=FP_MIB)
        if fal:
            ts = sorted({f["t"] for f in fal if f.get("t") is not None})
            falhas = "%d/%d (%s%s)" % (len(fal), n, fal[0]["outcome"], ", aos " + ", ".join("%d s" % x for x in ts) if ts else "")
        else:
            falhas = "0/%d" % n
        out.append("| `%s` | %d (fps em %d) | %s | %s | %s | %s | %s | %s | %s |" % (
            v, n, len(fps), faixa(fps), vf, faixa(fp) if fp else "sem valor", vm, falhas,
            meta.get("recompile_s", "-"), meta.get("tamanho_mib", "-")))
    p = os.path.join(d, "RELATORIO.md")
    open(p, "w").write("\n".join(out) + "\n")
    print(p)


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
        else:
            print(__doc__ or open(__file__).read().split("\nimport")[0], file=sys.stderr)
            return 2
    except (ValueError, OSError) as e:
        print("teorias: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
