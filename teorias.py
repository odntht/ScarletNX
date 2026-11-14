#!/usr/bin/env python3
# teorias.py: the theories of option 7 of the Etapas menu (Fernando, 2026-11-05). A theory is teorias/<name>.txt:
#   titulo: the menu line            tipo: ini | recompile | app | runtime
#   variantes: k=v [k=v] | k=v ...   desempenho: 0 | 1 (default 0)     corridas: N (default 5, at least 3)
# The first variant is the base. A variant of tipo app is one modo=jit|estatico|livecontainer (2026-11-06), and its
# corridas must be even (the serpentine order of etapas/teoria.sh is balanced only then). An item of a variant of tipo
# runtime (2026-11-06) is base, a setting k=v, env:NAME=VALUE (the environment of the run) or patch:NAME
# (teorias/patches/NAME.patch, on the runtime source, a build for each variant) or pcs:ADDR[,ADDR] (the hook of
# step 6d: a build with pcs-at.patch and a recompile with SNX_PROBE_PCS, the registers logged before each address).
# Optional fields:
#   segundos: N (the length of a run, 60 or 90 by default)   sinal: REGEX (the lines of game.log that match, for each
#   run: a progress count, such as the new textures of a scene after a loading screen)
#   screenshots: N (2026-11-14, the Mac only): --shot_every=N in each run, the captures in the run folder. Commands:
#   teorias.py lista                    name<TAB>titulo of each valid theory, an error on stderr for each bad one
#   teorias.py le NAME                  the fields as shell assignments (TEO_*), for eval
#   teorias.py medidas RUNDIR DESEMP [SINAL]  RUNDIR/medidas.json from RUNDIR/game.log and RUNDIR/game.scan.json
#   teorias.py relatorio DIR            DIR/RELATORIO.md from DIR/teoria.txt, DIR/<variant>/variante.json, r*/medidas.json
#   teorias.py teste                    the self-test (asserts), silent when it passes
# SNX_TEORIAS is the folder of the theories (teorias/ beside this file). SNX_SETTINGS is the settings.txt whose keys a
# variant may use (those of ~/snx-lab/wt-main and wt-switch2, separated by ':').
import hashlib
import json
import os
import re
import shlex
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DIR = os.environ.get("SNX_TEORIAS") or os.path.join(HERE, "teorias")
# the Switch 2 base (wt-switch2) has its own settings (memory_fit_mode), so a key of either file is valid
SETTINGS = os.environ.get("SNX_SETTINGS") or os.pathsep.join(
    os.path.expanduser("~/snx-lab/%s/src/nx/runtime/settings.txt" % w) for w in ("wt-main", "wt-switch2", "wt-switch2-ios"))
CAMPOS = {"titulo", "tipo", "variantes", "desempenho", "corridas", "segundos", "sinal", "roteiro", "save", "base",
          "screenshots"}
PATCHES = os.path.join(DIR, "patches")
ENV = re.compile(r"[A-Z_][A-Z0-9_]*=\S+")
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
    ks = None
    for f in SETTINGS.split(os.pathsep):
        try:
            ks = (ks or set()) | {m.group(1) for m in re.finditer(r"^\s*key\s+(\S+)", open(f, encoding="utf-8").read(), re.M)}
        except OSError:
            pass
    return ks    # None with no settings.txt: no check of the keys


def chaves_dos_patches(variante):
    """The settings keys that the patch: items of a variant add (lines '+    key NAME' of their settings.txt hunks)."""
    ks = set()
    for kv in variante.split():
        if kv.startswith("patch:"):
            try:
                ks |= set(re.findall(r"^\+\s+key\s+(\S+)", open(os.path.join(PATCHES, kv[6:] + ".patch"), encoding="utf-8").read(), re.M))
            except OSError:
                pass
    return ks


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
    if t["tipo"] not in ("ini", "recompile", "app", "runtime"):
        raise ValueError("tipo %r: so ini, recompile, app ou runtime" % t["tipo"])
    s = t.get("segundos", "")
    if s and (not s.isdigit() or not 20 <= int(s) <= 1800):
        raise ValueError("segundos %r: de 20 a 1800" % s)
    # screenshots: N (2026-11-14): a capture every N presents. The report does not see a broken model (#1306), the
    # captures do
    s = t.get("screenshots", "")
    if s and (not s.isdigit() or int(s) < 1):
        raise ValueError("screenshots %r: um numero de presents, 1 ou mais" % s)
    if t.get("sinal"):
        try:
            re.compile(t["sinal"])
        except re.error as e:
            raise ValueError("sinal %r: %s" % (t["sinal"], e))
    # roteiro: NAME (2026-11-06, worcester): roteiros/NAME.ini in place of the game's own roteiro, for a theory that
    # needs its own input (a cutscene from a new game, a walk through a scene). save: novo: every run starts with no save
    r = t.get("roteiro", "")
    if r and (not re.fullmatch(r"[A-game-A-z0-9._-]+", r) or not os.path.isfile(os.path.join(HERE, "roteiros", r + ".ini"))):
        raise ValueError("roteiro %r: nao ha roteiros/%s.ini" % (r, r))
    # base: REF (2026-11-06, singapore): the commit that the variants build on, in place of the wt-main HEAD. Only the
    # tipo runtime, which builds each variant. The ref must name a commit of the wt-main repo (a fetch gives origin/main)
    if t.get("base"):
        import subprocess
        if t["tipo"] != "runtime":
            raise ValueError("base %r: so no tipo runtime" % t["base"])
        r = subprocess.run(["git", "-C", os.path.expanduser("~/snx-lab/wt-main"), "rev-parse", "--verify", "--quiet",
                            t["base"] + "^{commit}"], capture_output=True, text=True)
        if r.returncode or not re.fullmatch(r"[A-game-A-z0-9._/-]+", t["base"]):
            raise ValueError("base %r: nao e um commit do repo da wt-main" % t["base"])
    if t.get("save", "novo") != "novo":
        raise ValueError("save %r: so novo" % t["save"])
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
            if t["tipo"] == "runtime":
                if kv == "base":
                    continue
                if kv.startswith("env:"):
                    if not ENV.fullmatch(kv[4:]):
                        raise ValueError("variante %r: %s nao e env:NOME=VALOR" % (v, kv))
                    continue
                if kv.startswith("pcs:"):
                    if not re.fullmatch(r"[0-9a-f]+(,[0-9a-f]+)*", kv[4:]):
                        raise ValueError("variante %r: %s nao e pcs:ENDERECO[,ENDERECO] em hex" % (v, kv))
                    continue
                if kv.startswith("patch:"):
                    if not os.path.isfile(os.path.join(PATCHES, kv[6:] + ".patch")):
                        raise ValueError("variante %r: sem o arquivo patches/%s.patch" % (v, kv[6:]))
                    continue
            k, sep, val = kv.partition("=")
            if not sep or not k or not val:
                raise ValueError("variante %r: cada item e chave=valor" % v)
            # a key that one of this variant's own patches adds to settings.txt counts too (2026-11-06, worcester)
            if chaves is not None and k not in chaves and k not in chaves_dos_patches(v):
                raise ValueError("variante %r: a chave %s nao esta no settings.txt" % (v, k))
    t["variantes"] = vs
    return t


def script_longo(t):
    """The bytes of the script= of the theory's roteiro when they pass the runtime's 4095, else 0. Not in le(): plano()
    must still print its report for such a theory."""
    if not t.get("roteiro"):
        return 0
    rot = os.path.join(HERE, "roteiros", t["roteiro"] + ".ini")
    sc = next((l.split("=", 1)[1].strip() for l in open(rot, encoding="utf-8") if l.startswith("script=")), "")
    n = len(sc.encode("utf-8"))
    return n if n > 4095 else 0


def lista():
    for f in sorted(os.listdir(DIR)) if os.path.isdir(DIR) else []:
        if not f.endswith(".txt"):
            continue
        try:
            t = le(os.path.join(DIR, f))
            if (n := script_longo(t)):
                print("teorias: %s: roteiro com script de %d bytes, o runtime ignora acima de 4095" % (f, n), file=sys.stderr)
                continue
            print("%s\t%s" % (f[:-4], t["titulo"]))
        except (ValueError, OSError) as e:
            print("teorias: %s: %s" % (f, e), file=sys.stderr)


def le_cmd(nome):
    t = le(os.path.join(DIR, nome + ".txt"))
    if (n := script_longo(t)):
        print("teorias: %s.txt: roteiro com script de %d bytes, o runtime ignora acima de 4095" % (nome, n), file=sys.stderr)
        sys.exit(1)
    q = shlex.quote
    print("TEO_TITULO=%s TEO_TIPO=%s TEO_DESEMPENHO=%s TEO_CORRIDAS=%d TEO_SEGUNDOS=%s TEO_SINAL=%s" % (
        q(t["titulo"]), t["tipo"], t["desempenho"], t["corridas"], t.get("segundos", ""), q(t.get("sinal", ""))))
    print("TEO_ROTEIRO=%s TEO_SAVE=%s TEO_BASE=%s" % (q(t.get("roteiro", "")), q(t.get("save", "")), q(t.get("base", ""))))
    if t.get("screenshots"):
        print("TEO_SCREENSHOTS=%s" % t["screenshots"])
    print("TEO_VARIANTES=(%s)" % " ".join(q(v) for v in t["variantes"]))
    print("TEO_PASTAS=(%s)" % " ".join(q(pasta(i, v)) for i, v in enumerate(t["variantes"])))
    if t["tipo"] == "app":
        print("TEO_MODOS=(%s)" % " ".join(v.partition("=")[2] for v in t["variantes"]))


def medidas(rundir, desemp, sinal=""):
    fps, fp, t_fail, mem0, nsinal = [], [], None, None, 0
    rs = re.compile(sinal) if sinal else None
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
        if rs and rs.search(text):
            nsinal += 1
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
    if rs:
        d["sinal"] = nsinal
    try:
        ls = [l.split() for l in open(os.path.join(rundir, "carga.txt"))]
        cs = [float(x[1]) for x in ls if len(x) >= 2]
        gs = [float(x[2]) for x in ls if len(x) >= 3]
        if cs:
            d["carga"] = round(sum(cs) / len(cs), 1)
        if gs:
            d["gpu_pct"] = round(sum(gs) / len(gs))
    except (OSError, ValueError):
        pass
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
            base = (fps, fp, [m["sinal"] for m in ms if m.get("sinal") is not None])
    out = ["# Teoria: %s" % t["titulo"], "",
           "- tipo: %s, desempenho: %s, corridas por variante: %d" % (t["tipo"], t["desempenho"], t["corridas"]),
           "- a base e a primeira variante. Uma celula so ganha marca com %d corridas boas nos dois lados, faixas que "
           "nao se cruzam e uma diferenca de %d%% no fps ou %d MiB no footprint" % (MIN_BOAS, FPS_PCT, FP_MIB), "",
           "| variante | corridas | fps | vs base | footprint pico (MiB) | vs base | falhas | recompile (s) | codigo (MiB) | carga |",
           "|---|---|---|---|---|---|---|---|---|---|"]
    app = t["tipo"] == "app"
    if app:
        out[-2] += " build | memoria no inicio (MiB) |"
        out[-1] += "---|---|"
    sinal = bool(t.get("sinal"))
    if sinal:
        out.insert(-2, "- sinal: as linhas do game.log que casam com `%s`, por corrida (a marca pede uma diferenca de 1 "
                       "linha ou mais)" % t["sinal"])
        out.insert(-2, "")
        out[-2] += " sinal | vs base |"
        out[-1] += "---|---|"
    for i, (v, n, fps, fp, fal, meta, ms) in enumerate(linhas):
        vf = "base" if i == 0 else marca(base[0], fps, limiar_pct=FPS_PCT)
        vm = "base" if i == 0 else marca(base[1], fp, limiar_abs=FP_MIB)
        if fal:
            ts = sorted({f["t"] for f in fal if f.get("t") is not None})
            falhas = "%d/%d (%s%s)" % (len(fal), n, fal[0]["outcome"], ", aos " + ", ".join("%d s" % x for x in ts) if ts else "")
        else:
            falhas = "0/%d" % n
        cg = [m["carga"] for m in ms if m.get("carga") is not None]
        out.append("| `%s` | %d (fps em %d) | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            v, n, len(fps), faixa(fps), vf, faixa(fp) if fp else "sem valor", vm, falhas,
            meta.get("recompile_s", "-"), meta.get("tamanho_mib", "-"), (faixa(cg) if cg else "-") + (" (GPU %s%%)" % faixa(gp) if (gp := [m["gpu_pct"] for m in ms if m.get("gpu_pct") is not None]) else "")) + (
            " %s | %s |" % (", ".join(sorted({m["build"] for m in ms if m.get("build")})) or "-",
                            faixa([m["memoria_inicio_mib"] for m in ms if m.get("memoria_inicio_mib") is not None]))
            if app else "") + (
            " %s | %s |" % (faixa(sv), "base" if i == 0 else marca(base[2], sv, limiar_abs=1))
            if sinal and (sv := [m["sinal"] for m in ms if m.get("sinal") is not None]) is not None else ""))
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
        # tipo runtime (2026-11-06): base, env:, patch: and settings in one variant, segundos and sinal
        global PATCHES
        PATCHES = os.path.join(d, "patches")
        os.makedirs(PATCHES)
        open(os.path.join(PATCHES, "p1.patch"), "w").write("")
        def teo_rt(texto):
            p = os.path.join(d, "t.txt")
            open(p, "w").write("titulo: t\ntipo: runtime\n" + texto)
            return le(p)
        t = teo_rt("variantes: base | patch:p1 env:SDL_AUDIO_DRIVER=dummy\nsegundos: 180\nsinal: texture of format\n")
        assert t["variantes"] == ["base", "patch:p1 env:SDL_AUDIO_DRIVER=dummy"] and t["segundos"] == "180", t
        # base: (2026-11-06): a commit of the wt-main repo, only in the tipo runtime
        t = teo_rt("variantes: base | patch:p1\nbase: HEAD\n")
        assert t["base"] == "HEAD", t
        for ruim in ("variantes: base | patch:p1\nbase: nao-e-um-commit\n", "variantes: base | patch:p1\nbase: HEAD;ls\n"):
            try:
                teo_rt(ruim)
                raise AssertionError("aceitou " + ruim)
            except ValueError:
                pass
        assert teo_rt("variantes: base | pcs:9f0e2a4,87f97f0\n")["variantes"][1] == "pcs:9f0e2a4,87f97f0"
        for ruim in ("variantes: base | patch:nada\n", "variantes: base | pcs:0x9f0e2a4\n", "variantes: base | env:x\n", "variantes: base | env:A=1\nsegundos: 5\n",
                     "variantes: base | env:A=1\nsinal: (\n"):
            try:
                teo_rt(ruim)
            except ValueError:
                continue
            raise AssertionError("aceitou: %r" % ruim)
        open(os.path.join(d, "r", "game.log"), "a").write("[  50.00] nvn: the first texture of format 3\n[  51.00] nvn: the first texture of format 9\n")
        assert medidas(os.path.join(d, "r"), "0", "texture of format")["sinal"] == 2
        assert "sinal" not in medidas(os.path.join(d, "r"), "0")
        res2 = os.path.join(d, "res2")
        os.makedirs(res2)
        open(os.path.join(res2, "teoria.txt"), "w").write("titulo: t\ntipo: runtime\nvariantes: base | env:A=1\nsinal: x\n")
        for i, v, ns in ((0, "base", (3, 3, 4)), (1, "env:A=1", (9, 10, 9))):
            for k, n in enumerate(ns):
                os.makedirs(os.path.join(res2, pasta(i, v), "r%d" % k))
                json.dump({"sinal": n}, open(os.path.join(res2, pasta(i, v), "r%d" % k, "medidas.json"), "w"))
        with contextlib.redirect_stdout(io.StringIO()):
            relatorio(res2)
        r = open(os.path.join(res2, "RELATORIO.md")).read()
        assert "| codigo (MiB) | carga | sinal | vs base |" in r and "**MAIS ALTO +6.0** |" in r, r
        # roteiro, save and carga (2026-11-06, worcester)
        rot = [f[:-4] for f in os.listdir(os.path.join(HERE, "roteiros")) if f.endswith(".ini")]
        if rot:
            t = teo_rt("variantes: base | env:A=1\nroteiro: %s\nsave: novo\n" % rot[0])
            assert t.get("roteiro") == rot[0] and t.get("save") == "novo", t
        for ruim in ("variantes: base | env:A=1\nroteiro: nao-existe\n", "variantes: base | env:A=1\nsave: velho\n"):
            try:
                teo_rt(ruim)
                raise AssertionError("aceitou: %r" % ruim)
            except ValueError:
                pass
        os.makedirs(os.path.join(d, "rc"), exist_ok=True)
        open(os.path.join(d, "rc", "carga.txt"), "w").write("1 4.0 50\n2 6.0 70\n")
        mc = medidas(os.path.join(d, "rc"), "0")
        assert mc.get("carga") == 5.0 and mc.get("gpu_pct") == 60, mc


def plano(nome, base=None):
    """The dry run of a theory (2026-11-06, worcester): what each variant would do, with no build and no game. It checks
    that each variant's patches apply in order on the base tree (git apply --check on a scratch copy of the index), that
    its settings keys exist, and that its roteiro fits the runtime's 4095 bytes of script. Returns the number of problems."""
    import subprocess, tempfile
    t = le(os.path.join(DIR, nome + ".txt"))
    base = base or os.path.expanduser("~/snx-lab/wt-main")
    ref = t.get("base") or "HEAD"   # the base: field, or the tree's HEAD
    head = subprocess.run(["git", "-C", base, "log", "-1", "--format=%h %cs", ref], capture_output=True, text=True).stdout.strip()
    print("# %s (%s): %s, %d corridas por variante, %s s" % (nome, t["tipo"], t["titulo"], t["corridas"],
                                                             t.get("segundos") or ("90" if t["desempenho"] == "1" else "60")))
    print("- base do build: %s%s (%s)" % (base, " em " + ref if ref != "HEAD" else "", head or "nao e um repo git"))
    erros = 0
    if t.get("roteiro"):
        rot = os.path.join(HERE, "roteiros", t["roteiro"] + ".ini")
        sc = next((l.split("=", 1)[1].strip() for l in open(rot, encoding="utf-8") if l.startswith("script=")), "")
        ok = 0 < len(sc) <= 4095
        erros += not ok
        print("- roteiro: %s, script de %d bytes (%s)" % (rot, len(sc), "cabe" if ok else "PASSA DE 4095: o runtime ignora"))
    else:
        print("- roteiro: o do jogo (roteiros/<title ID>.ini)")
    print("- save: %s" % ("novo em cada corrida (o save do lab fica de lado na passada)" if t.get("save") else "o do lab"))
    if t.get("sinal"):
        print("- sinal: %s" % t["sinal"])
    for i, v in enumerate(t["variantes"]):
        items = v.split()
        pats = [x[6:] for x in items if x.startswith("patch:")]
        envs = [x[4:] for x in items if x.startswith("env:")]
        sets = ["--" + x for x in items if "=" in x and not x.startswith(("env:", "patch:", "pcs:"))]
        print("\n## v%d: `%s`%s" % (i, v, " (base)" if i == 0 else ""))
        print("- runtime: %s" % ("build da wt-test com %s" % ", ".join(pats) if pats else "o da base"))
        print("- settings: %s" % (" ".join(sets) or "nenhum"))
        print("- ambiente: %s" % (" ".join(envs) or "nenhum"))
        if pats:
            with tempfile.TemporaryDirectory() as td:
                idx = os.path.join(td, "index")
                env = dict(os.environ, GIT_INDEX_FILE=idx)
                subprocess.run(["git", "-C", base, "read-tree", ref], env=env, capture_output=True)
                for pn in pats:
                    pf = os.path.join(PATCHES, pn + ".patch")
                    r = subprocess.run(["git", "-C", base, "apply", "--cached", pf], env=env, capture_output=True, text=True)
                    if r.returncode:
                        erros += 1
                        why = (r.stderr.strip().splitlines() or ["?"])[0]
                        print("- patch %s: NAO APLICA na base (%s)" % (pn, why))
                        break
                    print("- patch %s: aplica" % pn)
    print("\n%s" % ("Pronta para rodar." if not erros else "%d problema(s): a passada para nisso." % erros))
    return erros


def main(a):
    try:
        if a[:1] == ["lista"]:
            lista()
        elif a[:1] == ["le"] and len(a) == 2:
            le_cmd(a[1])
        elif a[:1] == ["medidas"] and len(a) in (3, 4):
            medidas(*a[1:])
        elif a[:1] == ["relatorio"] and len(a) == 2:
            relatorio(a[1])
        elif a[:1] == ["plano"] and len(a) in (2, 3):
            return 1 if plano(*a[1:]) else 0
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
