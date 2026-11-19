#!/usr/bin/env python3
# veredito.py RUN OBJ ALVO FPS_BEFORE FPS_AFTER [GAME_RUN_DIR [DROPS_BEFORE DROPS_AFTER]]: the verdict of step 10 (MELHOROU, MUDOU, PIOROU, IGUAL),
# from RUN/scan.json (the run without the patch) and RUN/jogo-com-patch.scan.json and .log (the run with it).
# GAME_RUN_DIR is the folder of the run with the patch (~/snx-lab/iphone/runs/<data>-<id>), for its screenshots.
# Prints the verdict on one line. Writes the shader counts and the brightness to RUN/tela.txt.
# Env: HERE (the logcls folder, for silences.py), TARGET (ios, macos, sim).
# A run can pass the old failure because the game draws nothing: shaders that MoltenVK does not compile ("Shader
# library compile failed" in the app console), failed pipelines, a black screen. A game that draws nothing allocates
# less, so a GPU out-of-memory goes away, and the verdict from the log alone said MELHOROU. Now such a run is MUDOU
# with the reason (2026-11-02).
# The same failure is also judged by a measure (2026-11-03): the peak footprint of the probe lines in the 10 s before the
# death of the base, in the same window of each run. 100 MiB less is MELHOROU and 100 MiB more is PIOROU, even if the
# game still dies. A night of rounds died near the iOS limit of about 4 GiB, and the time of the death was noise.
# SNX_LOGS_EXTRA has the logs of the 2 more runs ("?" for a run with no log), as SNX_TEMPOS_EXTRA has their times.
# SNX_REPETE=1: the caller runs the game 2 more times for a verdict "numa run". Without it, the measure of one run only
# goes to tela.txt (a caller of before 2026-11-03 took a verdict of one run as final)
import json, os, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from memoria import burst_peak, footprint_at, peak_footprint, scene  # noqa: E402
OUT = []
PICOS = []   # the peaks, for tela.txt and from it the diary


def say(s):
    OUT.append(s)


r, obj, alvo, fa, fb = sys.argv[1:6]
game_dir = sys.argv[6] if len(sys.argv) > 6 else ""
# the fps goal (plan explora-60fps 1.4, 2026-11-13): the median drops of 3 runs on each side, the seconds under the floor
qa, qb = (sys.argv[7:9] + ["", ""])[:2]
a = json.load(open(os.path.join(r, "scan.json"))); b = json.load(open(os.path.join(r, "jogo-com-patch.scan.json")))
sa, sb = a.get("signature") or a.get("outcome"), b.get("signature") or b.get("outcome")
# the offset of a crash changes from run to run (three offsets in one function of the Mac's game-A, 2026-10-29): a crash
# compares by its kind and module, always. An unstable signature (instavel.txt) does the same for any failure
if os.path.exists(os.path.join(r, "instavel.txt")) or (a.get("outcome") or "").startswith("crash"):
    import re
    sa, sb = (re.sub(r"\+[0-9a-f]+\b", "", x or "") for x in (sa, sb))
# a death by memory has more than one signature (2026-11-03: the base died with "host abort() ... out of memory", the
# patch with "killed by system", and the verdict said MUDOU with no 2 more runs). Two failures of this family compare
# by their time, as one signature
import re
MEM = re.compile(r"host abort\(\).*out of memory|killed by system|GPU device was lost|VK_ERROR_OUT_OF_(DEVICE|HOST)_MEMORY",
                 re.I)
mem = bool(sa and sb and MEM.search(sa) and MEM.search(sb))
# an image failure has two signatures (2026-11-13, rodada 010501: the base "image wrong: almost all white", the patch
# "image differs from the reference video", and the verdict said MUDOU to a patch of 3 LOG_LIMIT lines). The outcomes
# "image wrong" and "image differs" are one family, as IMAGE_WRONG of classify.py. MUDOU only when the range of bad
# captures falls under half the range of the base: image.count of imagem.py, the longest scene of referencia.py
IMG = ("image wrong", "image differs")


def bad_range(s):
    if s.get("outcome") == "image wrong":
        return (s.get("image") or {}).get("count")
    j = (s.get("referencia") or {}).get("juiz") or {}
    if j.get("rodou") and "image judge" in ((s.get("failure") or {}).get("fatal") or ""):
        return j.get("sim")   # the YES pairs of the image judge (referencia.py --juiz)
    ref = s.get("referencia") or {}
    if "capturas comparadas iguais" in ((s.get("failure") or {}).get("fatal") or ""):
        return ref.get("diferentes")   # the % rule (IGUAIS_MIN): the bad captures of the whole run
    return max((c.get("capturas") or 0 for c in ref.get("cenas") or []), default=None)


img = a.get("outcome") in IMG and b.get("outcome") in IMG
ra, rb = (bad_range(a), bad_range(b)) if img else (None, None)
img_down = bool(img and ra and rb is not None and rb < ra / 2)


# the address and the lr of a code fatal, before the numbers become N (2026-11-16: the text with N hid a patch that moved
# the fatal to another address). Two fatals of the same text are MUDOU when the address or the lr differ. The lr is
# compared only when both fatals have it
def fatal_at(s):
    txt = (s.get("failure") or {}).get("fatal") or ""
    m = re.search(r"reached code at (?:0x)?([0-9a-f]+)", txt, re.I)
    if not m:
        return None
    lr = re.search(r"\(lr (?:0x)?([0-9a-f]+)\)", txt, re.I)
    return int(m.group(1), 16), int(lr.group(1), 16) if lr else None


_fa, _fb = fatal_at(a), fatal_at(b)
fatal_moved = bool(_fa and _fb and (_fa[0] != _fb[0] or (_fa[1] is not None and _fb[1] is not None and _fa[1] != _fb[1])))


# the scan.json of the mini has "seconds": null (2026-11-04, the 7 verdicts said "None s de jogo"). The seconds of game
# are then the sum of the "over 5.0 s" of the "perf: N frames a second over 5.0 s" lines of the game log
def perf_seconds(log):
    if not os.path.isfile(log):
        return None
    tot = None
    for line in open(log, encoding="utf-8", errors="replace"):
        m = re.search(r"perf: [0-9.]+ frames a second over ([0-9.]+) s", line)
        if m:
            tot = (tot or 0.0) + float(m.group(1))
    return round(tot, 1) if tot is not None else None


for s_, log_ in ((a, "jogo.log"), (b, "jogo-com-patch.log")):
    if s_.get("seconds") is None:
        s_["seconds"] = perf_seconds(os.path.join(r, log_))
# the fps of a run with less than half the seconds of the other does not compare: the verdict says so
sec_a, sec_b = a.get("seconds"), b.get("seconds")
curto = (isinstance(sec_a, (int, float)) and isinstance(sec_b, (int, float))
         and min(sec_a, sec_b) < max(sec_a, sec_b) / 2)
# INVALIDA (2026-11-11): a run that does not test the patch. It does not count as a refuted attempt, and the round
# stops with the reason. That night the game with the patch got 6011 MiB (the base 10240) and exited at 5.7 s, and the
# probe build failed, and each run said IGUAL
def told_mib(log):
    if not os.path.isfile(log):
        return None
    for line in open(log, encoding="utf-8", errors="replace"):
        m = re.search(r"the game is told (\d+) MiB", line)
        if m:
            return int(m.group(1))
    return None


# the fps goal runs at one resolution (SNX_RESOLUCAO, 1: plan explora-60fps 1.2, 2026-11-13). The "settings:" line of the
# log gives the values that differ from the default, so a log with no resolution there ran at 1. On the iPhone the
# global settings.ini wins over the game ini, and its resolution=0.25 of 2026-11-12 measured another load
def run_resolution(log):
    if not os.path.isfile(log):
        return None
    for line in open(log, encoding="utf-8", errors="replace"):
        if "] settings: " in line:
            m = re.search(r"(?<![\w])resolution=([0-9.]+)", line)
            return float(m.group(1)) if m else 1.0
    return 1.0


def invalid_reasons(r):
    out = []
    want = os.environ.get("SNX_RESOLUCAO")
    if want:
        import glob
        for lg in [os.path.join(r, "jogo-com-patch.log")] + [p for p in os.environ.get("SNX_LOGS_EXTRA", "").split() if p != "?"] + \
                sorted(glob.glob(os.path.join(r, "fps-base-[0-9].log"))):
            got = run_resolution(lg)
            if got is not None and abs(got - float(want)) > 1e-6:
                out.append("a run %s rodou com resolution=%g, e o objetivo fps pede %s (o settings.ini global do iPhone "
                           "vence o ini do jogo)" % (os.path.basename(lg), got, want))
    ma, mb = told_mib(os.path.join(r, "jogo.log")), told_mib(os.path.join(r, "jogo-com-patch.log"))
    if ma and mb and ma != mb:
        out.append("o jogo com o patch recebeu %d MiB, e a base %d MiB" % (mb, ma))
    # the image judge (plan juiz-imagem v2, 2026-11-18): a base that the judge failed, and a patch run that it did not
    # judge, do not test the patch. With no judge, the patch run has no image failure to lose
    ja = (a.get("referencia") or {}).get("juiz") or {}
    jb = (b.get("referencia") or {}).get("juiz")
    if ja.get("rodou") and (ja.get("sim") or 0) >= 2 and (jb is None or not jb.get("rodou")):
        out.append("o juiz de imagem nao julgou a run com o patch: %s" % ((jb or {}).get("causa") or "sem --juiz"))
    if os.path.exists(os.path.join(r, "probes-jogo-falhou.txt")):
        out.append("o build com as probes falhou (build-jogo.txt)")
    pj, lg = os.path.join(r, "probes-jogo.txt"), os.path.join(r, "jogo-com-patch.log")
    if os.path.isfile(pj) and open(pj).read().split() and os.path.isfile(lg) and \
            not any("probe:" in l for l in open(lg, encoding="utf-8", errors="replace")):
        out.append("as probes (%s) estavam no build, e o log nao tem nenhuma linha probe:" % " ".join(open(pj).read().split()))
    return out


_inv = invalid_reasons(r)
if _inv:
    print("INVALIDA: " + "; ".join(_inv))
    sys.exit(0)
if obj == "aviso":
    # "area kind what" and the message of each item: the goal of a short "what" is in that form (2026-10-30)
    texts = "\n".join("%s %s %s %s" % (x.get("area", ""), x.get("kind", ""), x.get("what", ""), x.get("message", ""))
                      for x in b.get("missed", []) + b.get("warnings", []))
    if b.get("outcome") != "no failure logged":
        say("PIOROU: o patch fez o jogo falhar (%s)" % sb)
    elif (sil := subprocess.run([sys.executable, "-I", os.path.join(os.environ["HERE"], "silences.py"), r],
                                capture_output=True, text=True)).returncode:
        say("REJEITADO: %s" % sil.stdout.strip() if "rejected patch" in sil.stdout else
              "ESCONDE: o patch so tira a linha do aviso, o que o aviso descreve continua")
    elif alvo and alvo not in texts:
        # o aviso sumiu, mas um aviso novo e sinal de estrago: em 2026-10-30 um patch fez um cabecalho do pushbuffer
        # comer a palavra seguinte, e "gpu class 0" apareceu duas vezes. O juiz tinha dito MELHOROU
        # a host pointer ("image 0x10fa38500") changes from run to run: on 2026-10-30 the same warning of the
        # simulator, 4 times in each run before the patch, counted as new. Guest values (no 0x, "handle 00000130") stay
        import re
        def key(x):
            return (x.get("area"), x.get("kind"),
                    re.sub(r"\b0x[0-9a-f]{6,}\b", "0xADDR", str(x.get("what") or x.get("message") or "")))
        antes = {key(x) for x in a.get("missed", []) + a.get("warnings", [])}
        novos = [k for k in {key(x) for x in b.get("missed", []) + b.get("warnings", [])} - antes if alvo not in k[2]]
        if novos:
            say("PIOROU: o aviso \"%s\" sumiu, mas apareceu %s" % (alvo, "; ".join("%s %s %s" % k for k in novos[:3])))
        else:
            say("MELHOROU: o aviso \"%s\" sumiu" % alvo)
    else:
        say("IGUAL: o aviso \"%s\" continua" % alvo)
elif obj == "fps":
    if b.get("outcome") != "no failure logged":
        say("PIOROU: o patch fez o jogo falhar (%s)" % sb)
    elif fa and fb and not curto and float(fb) > float(fa) * 1.05:
        say("MELHOROU: %s fps para %s fps" % (fa, fb))
    elif curto:
        say("IGUAL: %s fps para %s fps" % (fa or "?", fb or "?"))
    elif qa.isdigit() and qb.isdigit() and fa and fb:
        # fewer drops is the goal, and the mean may fall by 2% at most. More drops is worse whatever the mean does
        na, nb, ma, mb = int(qa), int(qb), float(fa), float(fb)
        txt = "%d para %d quedas (a mediana de 3 runs), media de %s para %s fps" % (na, nb, fa, fb)
        if nb < na and mb >= ma * 0.98:
            say("MELHOROU: " + txt)
        elif nb > na:
            say("PIOROU: " + txt)
        elif nb == na and abs(mb - ma) <= ma * 0.02:
            say("IGUAL: " + txt)
        else:
            say("MUDOU: " + txt)
    else:
        say("IGUAL: %s fps para %s fps (menos de 5%%)" % (fa or "?", fb or "?"))
elif img_down:
    say("MUDOU: a faixa de capturas ruins caiu de %d para %d (antes %s, com o patch %s, %s s)" % (
        ra, rb, sa, sb, b.get("seconds")))
elif sb == sa and fatal_moved and not mem and not img:
    say("MUDOU: o fatal esta em outro endereco ou lr (base %s lr %s, com o patch %s lr %s): %s" % (
        "%x" % _fa[0], "%x" % _fa[1] if _fa[1] is not None else "?",
        "%x" % _fb[0], "%x" % _fb[1] if _fb[1] is not None else "?", sb))
elif sb == sa or mem or img:
    # the measure first: the peak footprint in the 10 s before the death of the base. One run gives a verdict "numa run",
    # and the caller runs the game 2 more times (M032): then 2 of the 3 runs must agree
    lim = float(os.environ.get("SNX_PICO_MIB", "100"))
    pa, end = peak_footprint(os.path.join(r, "jogo.log"))
    logs = [os.path.join(r, "jogo-com-patch.log")] + os.environ.get("SNX_LOGS_EXTRA", "").split()
    peaks = [peak_footprint(p, end)[0] if os.path.isfile(p) else None for p in logs]
    # the peak in the burst of the scene when the base has one: a run with no burst did not reach the scene and does
    # not count ("?"), and a window by time no longer takes the peak before a burst that came later
    ba, _ = burst_peak(os.path.join(r, "jogo.log"))
    if ba is not None:
        pa = ba
        peaks = [burst_peak(p)[0] if os.path.isfile(p) else None for p in logs]
    medida = ""
    if pa is not None and peaks[0] is not None:
        lista = ", ".join("%d MiB" % p if p is not None else "?" for p in peaks)
        PICOS.append("the peak footprint in the 10 s before the death of the base (%.2f to %.2f s): %d MiB in the base "
                     "run, %s in the run%s with the change" % (max(0.0, end - 10), end, pa, lista, "s" if len(peaks) > 1 else ""))
        down = [p for p in peaks if p is not None and p <= pa - lim]
        up = [p for p in peaks if p is not None and p >= pa + lim]
        if os.environ.get("SNX_TEMPOS_EXTRA") is None:
            if os.environ.get("SNX_REPETE") != "1":
                down = up = []
            if down:
                medida = "MELHOROU: o pico do footprint caiu de %d para %d MiB (%+d MiB) nos 10 s antes da morte da base, numa run: %s" % (
                    pa, peaks[0], peaks[0] - pa, sb)
            elif up:
                medida = "PIOROU: o pico do footprint subiu de %d para %d MiB (%+d MiB) nos 10 s antes da morte da base, numa run: %s" % (
                    pa, peaks[0], peaks[0] - pa, sb)
        elif len(down) >= 2:
            medida = "MELHOROU: o pico do footprint caiu %d MiB ou mais em %d de %d runs (%s, contra %d MiB): %s" % (
                lim, len(down), len(peaks), lista, pa, sb)
        elif len(up) >= 2:
            medida = "PIOROU: o pico do footprint subiu %d MiB ou mais em %d de %d runs (%s, contra %d MiB): %s" % (
                lim, len(up), len(peaks), lista, pa, sb)
    # the scene measure of a death by memory: the seconds that each run lives after its footprint reaches 3000 MiB, and
    # its footprint at the moment after the start where the base died. The peak sits at the kill in each run, and a run
    # that lived 30 s more in the scene was only 1.14 times the base in total, so IGUAL took it (2026-11-04)
    if not medida and mem:
        sa_ = scene(os.path.join(r, "jogo.log"))
        if sa_:
            base_live = sa_[1] - sa_[0]
            base_fp = footprint_at(sa_[2], sa_[1])
            runs = [scene(p) if os.path.isfile(p) else None for p in logs]
            lives = [x[1] - x[0] if x else None for x in runs]
            fps = [footprint_at(x[2], x[0] + base_live) if x else None for x in runs]
            longer = sum(1 for v in lives if v is not None and v >= base_live + 10)
            lower = sum(1 for f in fps if f is not None and base_fp is not None and f <= base_fp - 150)
            shorter = sum(1 for v in lives if v is not None and v <= base_live - 10)
            lista = ", ".join("%.1f s" % v if v is not None else "?" for v in lives)
            PICOS.append("the scene (footprint from %d MiB): the base lived %.1f s in it, the run%s with the change %s"
                         % (3000, base_live, "s" if len(lives) > 1 else "", lista))
            three = os.environ.get("SNX_TEMPOS_EXTRA") is not None
            if not three and os.environ.get("SNX_REPETE") == "1" and (longer or lower):
                # one run: snx-etapas.sh sees "numa run" (uma_run) and runs the game 2 more times
                medida = "MUDOU: na cena, %s contra %.1f s da base, numa run: %s" % (lista, base_live, sb)
            elif three and longer >= 2:
                medida = "MELHOROU: o jogo viveu na cena 10 s ou mais alem da base em %d de %d runs (%s, contra %.1f s): %s" % (
                    longer, len(lives), lista, base_live, sb)
            elif three and lower >= 2:
                medida = "MELHOROU: o footprint caiu 150 MiB ou mais no mesmo ponto da cena em %d de %d runs (contra %d MiB): %s" % (
                    lower, len(fps), base_fp, sb)
            elif three and shorter >= 2 and base_live >= 12:
                medida = "PIOROU: o jogo viveu na cena 10 s ou menos que a base em %d de %d runs (%s, contra %.1f s): %s" % (
                    shorter, len(lives), lista, base_live, sb)
    # the same failure much later is a change (2026-11-02: a patch moved a death by memory from 72 s to 181 s, and the
    # verdict IGUAL dropped it). MUDOU sends it to the review, and the next round starts from it
    ta, tb = a.get("seconds"), b.get("seconds")
    if medida:
        say(medida)
    # a death before 2 s has no 1.5 times rule: a difference of tenths of a second is noise
    elif isinstance(ta, (int, float)) and isinstance(tb, (int, float)) and ta >= 2 and tb >= ta * 1.5:
        # one run is not enough (2026-11-03: the same key lived 141 s in one run and 78 s in another, and the base died
        # between 70 and 84 s). SNX_TEMPOS_EXTRA has the "seconds" of 2 more runs with the same patch or key ("?" for a
        # run with no log). MUDOU only when at least 2 of the 3 runs pass 1.5 times the base
        extra = os.environ.get("SNX_TEMPOS_EXTRA")
        if extra is None:
            say("MUDOU: a mesma falha bem mais tarde (%s s contra %s s): %s" % (tb, ta, sb))
        else:
            def num(x):
                try:
                    return float(x)
                except ValueError:
                    return None
            ts = [tb] + [num(x) for x in extra.split()]
            n = sum(1 for t in ts if t is not None and t >= ta * 1.5)
            lista = ", ".join("%g s" % t if t is not None else "? s" for t in ts)
            if n >= 2:
                say("MUDOU: a mesma falha bem mais tarde em %d de %d runs (%s, contra %s s): %s" % (n, len(ts), lista, ta, sb))
            else:
                say("IGUAL: a mesma falha, so %d de %d runs passou de 1,5 vezes o tempo da base (%s, contra %s s): %s"
                    % (n, len(ts), lista, ta, sb))
    else:
        say("IGUAL: a mesma falha com o patch (%s, %s s)" % (sb, tb))
elif b.get("outcome") == "no failure logged" and a.get("outcome") in ("image wrong", "image differs"):
    # 2026-11-11 (white scene): the base of an image failure runs to the end of the run, so its time is the length of the
    # run, not a death. The rule below said "IGUAL: lived only 207 s and the base failed at 207 s" to each game-A patch,
    # also to one that made the image right. With most of the time of the base and no image failure, it is MELHOROU
    if isinstance(sec_a, (int, float)) and isinstance(sec_b, (int, float)) and sec_b < 0.9 * sec_a:
        # PIOROU, not IGUAL: an early stop does not test the image, so it must not count as a refuted place
        say("PIOROU: o jogo com o patch parou aos %s s, antes do fim da base (%s s): a imagem nao foi vista" % (sec_b, sec_a))
    else:
        say("MELHOROU: a imagem ficou certa com o patch (antes: %s, %s s de jogo)" % (sa, b.get("seconds")))
elif b.get("outcome") == "no failure logged":
    if isinstance(sec_a, (int, float)) and isinstance(sec_b, (int, float)) and sec_b < 1.2 * sec_a:
        say("IGUAL: o jogo com o patch viveu so %s s e a base falhou aos %s s" % (sec_b, sec_a))
    else:
        say("MELHOROU: sem falha no log com o patch (%s s de jogo)" % b.get("seconds"))
else:
    say("MUDOU: antes %s, com o patch %s (%s s)" % (sa, sb, b.get("seconds")))


# ---- the screen and the shaders (2026-11-02): an improvement that draws nothing is a change, not an improvement
def pipeline_failures(log):
    """(console "Shader library compile failed" lines, log "vkCreateGraphicsPipelines(...) failed" lines)."""
    sl = gp = 0
    if os.path.exists(log):
        for line in open(log, encoding="utf-8", errors="replace"):
            if line.startswith("[console]") and "Shader library compile failed" in line:
                sl += 1
            elif "vkCreateGraphicsPipelines(" in line and "failed" in line:
                gp += 1
    return sl, gp


def last_shot(d):
    import glob
    if not d:
        return None
    shots = sorted(p for p in glob.glob(os.path.join(d, "shots", "*.png")) if not os.path.basename(p).startswith("menu-"))
    # the Mac writes one picture, shot.ppm (--shot)
    shots = shots or sorted(glob.glob(os.path.join(d, "shot*.png")) + glob.glob(os.path.join(d, "shot*.ppm")),
                            key=os.path.getmtime)
    return shots[-1] if shots else None


def brightness(png):
    """The mean luma (0 to 255) of the picture, from a 32x32 BMP that sips makes (macOS has no PIL). A binary PPM (P6,
    8 bits) is read directly, with one pixel of each 64."""
    import tempfile
    if png.endswith(".ppm"):
        import re
        data = open(png, "rb").read()
        m = re.match(rb"P6\s+(?:#[^\n]*\s+)*(\d+)\s+(\d+)\s+(\d+)\s", data)
        if not m or int(m.group(3)) > 255:
            return None
        px = data[m.end():]
        tot = n = 0
        for i in range(0, len(px) - 2, 3 * 64):
            tot += 0.2126 * px[i] + 0.7152 * px[i + 1] + 0.0722 * px[i + 2]
            n += 1
        return tot / n if n else None
    with tempfile.TemporaryDirectory() as t:
        out = os.path.join(t, "s.bmp")
        if subprocess.run(["sips", "-z", "32", "32", "-s", "format", "bmp", png, "--out", out],
                          capture_output=True).returncode or not os.path.exists(out):
            return None
        b = open(out, "rb").read()
    off = int.from_bytes(b[10:14], "little")
    w = int.from_bytes(b[18:22], "little", signed=True)
    h = abs(int.from_bytes(b[22:26], "little", signed=True))
    step = int.from_bytes(b[28:30], "little") // 8
    if step < 3 or w <= 0:
        return None
    row = (w * step + 3) & ~3
    tot = n = 0
    for y in range(h):
        px = b[off + y * row: off + y * row + w * step]
        for x in range(0, len(px) - 2, step):
            tot += 0.0722 * px[x] + 0.7152 * px[x + 1] + 0.2126 * px[x + 2]
            n += 1
    return tot / n if n else None


# a black game screen with the touch controls of the iPhone gives 12 to 13, a scene of the game-A 27 to 47 (2026-11-02)
DARK = float(os.environ.get("SNX_TELA_PRETA", "20"))
MANY = int(os.environ.get("SNX_PIPELINES_FALHAS", "5"))
verdict = OUT[0] if OUT else ""
sl, gp = pipeline_failures(os.path.join(r, "jogo-com-patch.log"))
sl0, gp0 = pipeline_failures(os.path.join(r, "jogo.log"))
shot = last_shot(game_dir)
lum = brightness(shot) if shot and os.environ.get("TARGET") != "sim" else None   # the simulator draws black (Metal)
extra = list(PICOS)
if sl or gp:
    extra.append("%d shader libraries and %d graphics pipelines failed with the patch (%d and %d without it)" % (sl, gp, sl0, gp0))
if lum is not None:
    extra.append("the last screenshot (%s) has a mean brightness of %.0f of 255" % (os.path.basename(shot), lum))
if verdict.startswith("MELHOROU"):
    why = []
    if lum is not None and lum < DARK:
        why.append("a tela esta preta (brilho %.0f, abaixo de %.0f)" % (lum, DARK))
    if sl + gp >= MANY:
        why.append("%d bibliotecas de shader e %d pipelines graficos falharam (%d e %d sem o patch)" % (sl, gp, sl0, gp0))
    if why:
        verdict = "MUDOU: o jogo passou da falha de antes, mas %s. Antes: %s" % ("; ".join(why), verdict.split(": ", 1)[-1])
if verdict and curto and (fa or fb):
    verdict += " (o fps nao compara: %g s de jogo sem o patch e %g s com ele, um lado tem menos da metade do outro)" % (
        sec_a, sec_b)
# one line on stdout: the callers keep it as the verdict (jogo.txt, the diary, the commit). The counts go to tela.txt
print(verdict)
with open(os.path.join(r, "tela.txt"), "w") as f:
    f.write("".join("- %s\n" % e for e in extra))
