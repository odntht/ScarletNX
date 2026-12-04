#!/usr/bin/env python3
# referencia.py: a gameplay video as the reference of how a game looks (Fernando, 2026-11-10: the first 30 min of a
# video of the Switch 2 game, in place of a guess from a screenshot).
#   referencia.py prepara VIDEO DIR   one frame each second, as a 64x36 RGB thumbnail, into DIR/frames.raw and
#                                     DIR/index.json (one ffmpeg call). DIR stays out of git: frames of a game.
#   referencia.py compara SCAN_JSON SHOT_DIR DIR [OUT_PNG] [--estaveis] [--juiz]
#                                     each capture of the run (NAME_NNNN.ppm) against the video, in order: the frame
#                                     of the video with the most alike shape (gray, less its mean, over its spread, so
#                                     that a wrong exposure still finds its scene), not before the frame of the capture
#                                     before. The brightness goes apart. With no failure in SCAN_JSON, BAD captures in a
#                                     row that do not match (or match with a brightness more than LUMA off) make the
#                                     outcome "image differs", with the times of the video. OUT_PNG: the capture and its
#                                     frame side by side, for the worst one. Prints the failure, or nothing.
#   The dialog lines sync the captures with the video (Fernando, 2026-11-10): the OCR of macOS (ocr.swift, build it
#   with swiftc -O ocr.swift -o bin/ocr) reads the bottom third of each second of the video (DIR/texto.json) and of
#   each capture. A line of a capture finds its second, and the captures between two such anchors get the line
#   between them. Without bin/ocr, only the shape makes anchors.
#   referencia.py prepara ID DIR     the same, from the video that DIR/fonte.txt names (plan explora-60fps 1.5,
#                                     2026-11-13): one line "URL START END" in seconds. When DIR has no frames of that
#                                     source, yt-dlp downloads that part (720p at most, the cookies of the browser of
#                                     this Mac, SNX_REF_BROWSER, brave by default) into DIR/video.mp4.
#   The captures can be NAME_NNNN.ppm (the Mac, --shot_every), or .png and .jpg named NNNs or NAME-NNNs (the 1 s
#   devicectl loop of the iPhone): a .png or .jpg goes to PPM through ffmpeg first. The interval between captures sets
#   MAX_PACE (3 s of video for each second between two captures).
#   A scene is judged only inside an aligned part (plan explora-60fps 1.5, Fernando: "many captures for each scene"):
#   at least ALIGN anchors within NEAR s of video of the second the capture should show. A capture with fewer, or past
#   the end of the reference, is "scene not found", not a difference. The failure lists each scene of BAD bad captures
#   in a row, not only the longest.
#   --juiz (the image goal and its patch runs, plan juiz-imagem v2, 2026-11-18): with no failure after the thumbnails, a
#   local vision model (SNX_JUIZ_MODELO, gemma4:31b) gets pairs of a capture and its second of the video (the text
#   anchors), side by side in one PNG. Two YES in a row make "image differs". DIR/juiz.txt adds text to the question.
#   referencia.juiz in SCAN_JSON has each answer, and "rodou" false with the cause when the judge did not run.
#   referencia.py --self-test
import bisect, difflib, json, math, os, re, shlex, shutil, subprocess, sys, tempfile, time

W, H = 64, 36
WINDOW = 180   # frames of the video (s) that a capture can move on: the game is slower or faster than the video
MATCH = 0.55   # the correlation of shape of a match
LUMA = 40      # the brightness gap (of 255) that counts as wrong
SAT = 60       # the saturation gap (HSV, of 255) that counts as wrong (M1166: a red scene drawn dark red and gray)
SAT_LUMA = 48  # a pixel darker than this (its brightest channel) has no saturation that counts: noise
HUE = 40       # the hue gap (HSV, of 255, circular) that counts as wrong (M1166: wrong color)
BAD = 10       # bad captures in a row that make the failure
FLAT = 4.0     # the spread of gray under which an image has no shape (all white or all black)
MAX_PACE = 3   # s of video a capture, at most, between a shape anchor and the anchor before (M880)
WIDE = 30      # s past the expected frame that a capture can match when the 2 s around it miss (M880)
TEXT = 0.6     # the likeness of two lines of dialog that makes an anchor (difflib)
JUMP = 0.9     # the likeness of a text anchor that jumps ahead of the pace (MAX_PACE)
IGUAIS_MIN = 95   # % of the judged captures that must match the video (Fernando, 2026-11-19: 24 game-B runs gave 98.8 to
                  # 100 for a right image, and 63.6 to 91.7 for a wrong one)
JULGADAS_MIN = 30 # judged captures, at least, for the % to count
JUIZ_MAX = 20  # pairs of the image judge, at most (9 s a pair with gemma4:31b)
JUIZ_BUCKET = 10   # s of video for each pair, at most one
JUIZ_PROMPT = ("This image has two halves. The LEFT half comes from an emulator. The RIGHT half is the same moment of "
               "the game on real hardware. The camera zoom and the pose can differ a little. Ignore those. Is a character "
               "or an object in the LEFT half drawn wrong compared to the RIGHT half: a missing body, a part that floats "
               "apart, a wrong shape? Answer on the first line with only YES or NO. Then give one sentence.")
ALIGN = 3      # anchors near the second a capture should show, for the capture to be judged
NEAR = 30      # s of video around that second where its anchors must be
HERE = os.path.dirname(os.path.abspath(__file__))
OCR = os.path.join(HERE, "bin", "ocr")   # ocr.swift, the OCR of macOS on the bottom third of an image


def thumb_ppm(path):
    """A capture as a W x H RGB list (box mean), or None."""
    d = open(path, "rb").read()
    m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+(\d+)\s", d)
    if not m:
        return None
    w, h, px = int(m.group(1)), int(m.group(2)), d[m.end():]
    out = []
    for ty in range(H):
        y0, y1 = ty * h // H, max(ty * h // H + 1, (ty + 1) * h // H)
        for tx in range(W):
            x0, x1 = tx * w // W, max(tx * w // W + 1, (tx + 1) * w // W)
            r = g = b = n = 0
            for y in range(y0, y1, max(1, (y1 - y0) // 3)):
                row = y * w * 3
                for x in range(x0, x1, max(1, (x1 - x0) // 3)):
                    i = row + x * 3
                    r += px[i]; g += px[i + 1]; b += px[i + 2]; n += 1
            out.append((r // n, g // n, b // n))
    return out


def gray(t):
    return [(r * 3 + g * 6 + b) / 10 for r, g, b in t]


def shape(t):
    """-> (normalized gray, mean, spread)."""
    g = gray(t)
    m = sum(g) / len(g)
    s = math.sqrt(sum((v - m) ** 2 for v in g) / len(g))
    return ([(v - m) / s for v in g] if s >= FLAT else None), m, s


def sat(t):
    """The mean HSV saturation (0 to 255) of the pixels of a thumbnail that are not dark, or None when all are dark."""
    v = [(max(p) - min(p)) * 255 // max(p) for p in t if max(p) >= SAT_LUMA]
    return sum(v) / len(v) if v else None


def sat_off(a, b):
    """True when two saturations (sat()) are more than SAT apart. A dark image (None) has no saturation to compare."""
    return a is not None and b is not None and abs(a - b) > SAT

def hue(t):
    """The circular mean HSV hue (0 to 255) of the pixels of a thumbnail that are not dark, or None when all are dark."""
    import math
    cx = cy = 0.0
    n = 0
    for p in t:
        mx = max(p)
        if mx < SAT_LUMA:
            continue
        mn = min(p)
        if mx == mn:
            continue
        # HSV hue, 0..360, then to 0..255
        if mx == p[0]:
            h = (p[1] - p[2]) / (mx - mn)
        elif mx == p[1]:
            h = 2 + (p[2] - p[0]) / (mx - mn)
        else:
            h = 4 + (p[0] - p[1]) / (mx - mn)
        h = (h / 6.0) % 1.0 * 255.0
        ang = h * 2.0 * math.pi / 255.0
        cx += math.cos(ang)
        cy += math.sin(ang)
        n += 1
    if n == 0:
        return None
    ang = math.atan2(cy / n, cx / n)
    if ang < 0:
        ang += 2.0 * math.pi
    return int(round(ang * 255.0 / (2.0 * math.pi))) % 256


def hue_off(a, b):
    """True when two hues (hue()) are more than HUE apart (circular). A dark image (None) has no hue to compare."""
    if a is None or b is None:
        return False
    d = abs(a - b)
    d = min(d, 256 - d)
    return d > HUE


def corr(a, b):
    return sum(x * y for x, y in zip(a, b)) / len(a)


def load_ref(d):
    idx = json.load(open(os.path.join(d, "index.json")))
    raw = open(os.path.join(d, "frames.raw"), "rb").read()
    size, frames = W * H * 3, []
    for k in range(len(raw) // size):
        b = raw[k * size:(k + 1) * size]
        frames.append([(b[i], b[i + 1], b[i + 2]) for i in range(0, size, 3)])
    return idx, frames


def clean(t):
    """The words of a dialog line: no watermark of the video (a word of 5 or more capitals) and no symbol."""
    return " ".join(w for w in re.sub(r"[^\w!?.,'’-]+", " ", t).split() if not (len(w) >= 5 and w.isupper())).strip()


def ocr(paths):
    """-> {path: clean text}. Empty when bin/ocr is missing (build it: swiftc -O ocr.swift -o bin/ocr)."""
    if not paths or not os.path.exists(OCR):
        return {}
    out = {}
    for k in range(0, len(paths), 200):
        r = subprocess.run([OCR] + paths[k:k + 200], capture_output=True, text=True)
        for line in r.stdout.splitlines():
            d = json.loads(line)
            out[d["path"]] = clean(d["text"])
    return out


def fonte(d):
    """DIR/fonte.txt as (url, start, end), or None."""
    try:
        url, a, b = open(os.path.join(d, "fonte.txt")).read().split()[:3]
        return url, int(a), int(b)
    except (OSError, ValueError):
        return None


def prepara_fonte(d):
    """prepara ID DIR: the frames of the part of the video that DIR/fonte.txt names, downloaded when DIR has no frames
    of that source. -> the path of the video."""
    src = fonte(d)
    if not src:
        sys.exit("referencia: %s/fonte.txt falta (uma linha: URL INICIO FIM, em segundos)" % d)
    url, a, b = src
    video = os.path.join(d, "video.mp4")
    try:
        idx = json.load(open(os.path.join(d, "index.json")))
    except (OSError, ValueError):
        idx = {}
    if idx.get("fonte") == "%s %d %d" % src and os.path.exists(os.path.join(d, "frames.raw")):
        print("referencia: %s ja tem os frames de %s" % (d, url))
        return None
    if not os.path.exists(video) or idx.get("fonte") != "%s %d %d" % src:
        os.makedirs(d, exist_ok=True)
        r = subprocess.run(["yt-dlp", "--no-warnings", "--cookies-from-browser", os.environ.get("SNX_REF_BROWSER", "brave"),
                            "-f", "bv*[height<=720]+ba/b[height<=720]", "--merge-output-format", "mp4",
                            "--download-sections", "*%d-%d" % (a, b), "--force-keyframes-at-cuts", "-o", video, url],
                           capture_output=True, text=True)
        if r.returncode or not os.path.exists(video):
            sys.exit("referencia: o yt-dlp nao baixou %s: %s" % (url, (r.stderr.strip().split("\n") or ["?"])[-1][:200]))
    return video


def prepara(video, d):
    os.makedirs(d, exist_ok=True)
    raw = os.path.join(d, "frames.raw")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", video, "-vf", "fps=1,scale=%d:%d:flags=area" % (W, H),
                    "-f", "rawvideo", "-pix_fmt", "rgb24", raw], check=True)
    n = os.path.getsize(raw) // (W * H * 3)
    # the dialog lines of each second (Fernando, 2026-11-10: "sync the frames by the subtitles"): the OCR of a frame of
    # 960 px a second, then the frames go
    t = tempfile.mkdtemp(prefix="snx-ref-txt-")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", video, "-vf", "fps=1,scale=960:-1", "-start_number", "0",
                    os.path.join(t, "t_%05d.png")], check=True)
    names = sorted(os.listdir(t))
    texts = ocr([os.path.join(t, f) for f in names])
    lines = [texts.get(os.path.join(t, f), "") for f in names]
    shutil.rmtree(t)
    json.dump(lines, open(os.path.join(d, "texto.json"), "w"), ensure_ascii=False)
    src = fonte(d)
    json.dump({"video": os.path.abspath(video), "fps": 1, "w": W, "h": H, "frames": n,
               "fonte": ("%s %d %d" % src) if src else None}, open(os.path.join(d, "index.json"), "w"))
    print("referencia: %d frames (1 por segundo) em %s, %d com texto" % (n, d, sum(1 for x in lines if x)))


def align(caps, ref, rs=None, prefix=()):
    """-> one (capture index, frame index or None, correlation, gray of the capture, gray of the frame) per capture.
    rs: the shapes of ref, when the caller has them. prefix: the (frame index or None, correlation) of the first captures
    from an earlier call on the same captures. The search goes in order and only forward, so the result of a capture
    depends only on the captures before it: the prefix stays valid when new captures come after it (the cache)."""
    rs = rs if rs is not None else [shape(f) for f in ref]
    out, at = [], 0
    for ci, (bk, best) in enumerate(prefix):
        mc = shape(caps[ci])[1]
        if bk is not None:
            at = bk
            out.append((ci, bk, best, mc, rs[bk][1]))
        else:
            out.append((ci, None, best, mc, None))
    for ci in range(len(prefix), len(caps)):
        c = caps[ci]
        sc, mc, _ = shape(c)
        best, bk = -2.0, None
        for k in range(at, min(len(ref), at + WINDOW)):
            if sc is None or rs[k][0] is None:
                continue
            v = corr(sc, rs[k][0])
            if v > best:
                best, bk = v, k
        if bk is not None and best >= MATCH:
            at = bk
            out.append((ci, bk, best, mc, rs[bk][1]))
        else:
            out.append((ci, None, best, mc, None))
    return out


def alike(x, y):
    """The likeness of two dialog lines. A dialog box shows its line a letter at a time, so a capture and a frame can
    hold two lengths of one line: the start of the longer one counts too."""
    x, y = x.lower(), y.lower()
    n = min(len(x), len(y))
    whole = difflib.SequenceMatcher(None, x, y).ratio()
    # the start counts only with 2 words or more: a frame that shows only the name of the speaker ("Tangrowth", before
    # its text comes) matched the start of each of its lines, and 8 lines anchored to one second (2026-11-18)
    short = x if len(x) <= len(y) else y
    return max(whole, difflib.SequenceMatcher(None, x[:n], y[:n]).ratio()) if n >= 6 and len(short.split()) >= 2 else whole


def anchors(caps_text, ref_text, shape_matches, state=None):
    """The pairs (capture, second of the video) that sync the run: a dialog line of a capture and the second of the
    video with the most alike line, after the anchor before (the text comes first). Then the shape matches that keep the
    order. -> a sorted list of (capture, second, how: "texto: ..." or "forma").
    state (the cache of compara): [n, text anchors, at] of the first n captures goes in, and the same of all comes out.
    The text anchors of a capture depend only on the captures before it, so a new call starts at capture n."""
    n0, out, at = state[:3] if state and state[0] <= len(caps_text) else (0, [], 0)
    out = [tuple(a) for a in out]
    for ci in range(n0, len(caps_text)):
        txt = caps_text[ci]
        if len(txt) < 6:
            continue
        best, bk = 0.0, None
        for k in range(at, min(len(ref_text), at + WINDOW * 2)):
            if ref_text[k]:
                v = alike(txt, ref_text[k])
                if v > best:
                    best, bk = v, k
        if bk is None or best < TEXT:
            continue
        # a jump ahead of the pace needs a line that is almost the same: after one wrong anchor far ahead, the search
        # starts there and loses each line behind it (2026-11-18, captures 75 to 95 of a 600 s run). The rule of the
        # shape anchors (M880)
        if out and bk - out[-1][1] > MAX_PACE * (ci - out[-1][0]) + 10 and best < JUMP:
            continue
        out.append((ci, bk, "texto: " + txt[:60]))
        at = bk
    if state is not None:
        state[:] = [len(caps_text), list(out), at]
    for ci, k, _, _, _ in shape_matches:
        i = bisect.bisect_left([a[0] for a in out], ci)   # out stays sorted by capture. No key=: /usr/bin/python3 is 3.9
        if k is None or (i < len(out) and out[i][0] == ci):
            continue
        before, after = out[i - 1:i], out[i:i + 1]
        # a shape match far ahead of the anchor before is a scene that looks alike, not the run catching up: on
        # 2026-11-12 capture 209 matched the video at 373 s, 28 captures after the anchor at 77 s, and the line between
        # them put capture 191 at 182 s (M880). The game at 15 fps shows about 0.5 s of video a capture
        if before and k - before[-1][1] > MAX_PACE * (ci - before[-1][0]) + 10:
            continue
        if (not before or before[-1][1] <= k) and (not after or k <= after[0][1]):
            out.insert(i, (ci, k, "forma"))
    return out


def expected(anc, ci, pace):
    """The second of the video that capture ci should show: between two anchors, the line between them."""
    if not anc:
        return None
    cs = [a[0] for a in anc]   # no key= of bisect: the pass can run /usr/bin/python3, 3.9 (2026-11-19)
    i, j = bisect.bisect_right(cs, ci), bisect.bisect_left(cs, ci)
    before, after = anc[i - 1:i], anc[j:j + 1]   # anc is sorted by capture: the last at or before ci, the first at or after
    if before and after:
        a, b = before[-1], after[0]
        return a[1] if b[0] == a[0] else a[1] + (b[1] - a[1]) * (ci - a[0]) / (b[0] - a[0])
    if before:
        return before[-1][1] + (ci - before[-1][0]) * pace
    return max(0.0, after[0][1] - (after[0][0] - ci) * pace)


def side_by_side(shot, video, t, png, size=(480, 270), bar=0):
    """The capture and the frame of the video at t seconds, each of size, side by side as a PNG (ffmpeg). bar: a white
    bar of that many pixels between them (the image judge: one image, because Ollama can join two images of one size)."""
    w, h = size
    f = "[0:v]scale=%d:%d[a];[1:v]scale=%d:%d[b];" % (w, h, w, h)
    f += ("[a]pad=iw+%d:ih:0:0:white[c];[c][b]hstack" % bar) if bar else "[a][b]hstack"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", shot, "-ss", "%.1f" % t, "-i", video, "-filter_complex", f,
                    "-frames:v", "1", png], capture_output=True)


def pares(anc, limite=JUIZ_MAX):
    """The pairs (capture index, second of the video) of the image judge, from the text anchors: the last capture of
    each second of the video (a line of dialog grows a letter at a time), the last pair of each JUIZ_BUCKET s, and at most
    limite pairs, spread evenly over the run."""
    last = {}
    for c, k, how in anc:
        if how.startswith("texto"):
            last[k] = c
    buckets = {}
    for k in sorted(last):
        buckets[k // JUIZ_BUCKET] = (last[k], k)
    out = sorted(buckets.values())
    if len(out) > limite:
        out = [out[round(i * (len(out) - 1) / (limite - 1))] for i in range(limite)]
    return out


def sim_de(resposta):
    """True when the first word of the answer is YES (any case, with no symbols). Any other answer is NO."""
    w = re.findall(r"[A-game-A-z]+", resposta or "")
    return bool(w) and w[0].upper() == "YES"


# The free online vision models before the local one (Fernando, 2026-11-19: the local gemma4:31b takes about 19 GB).
# Test of 2026-11-19 with referencia-hm-are-you.png: the 4 saw the image, 7 to 13 s. llmtr and regolo run the same
# gemma-4-31b as the local judge, so they go first. SNX_JUIZ_SO_LOCAL=1: only the local model, as before
JUIZ_ONLINE = os.environ.get("SNX_JUIZ_ONLINE", "regolo/gemma4-31b,"
                             "kafox/nvidia/nemotron-3.5-super-vl-120b-a12b (free),ovh-free/Qwen3.5-397B-A17B").split(",")


def _sim_ou_nao(resposta):
    w = re.findall(r"[A-game-A-z]+", resposta or "")
    return bool(w) and w[0].upper() in ("YES", "NO")


def pergunta(png, model, prompt):
    """The answer of the judge for one pair PNG, and the model that gave it. SNX_JUIZ_CMD (the tests): a command that
    gets the PNG path and prints the answer. Else the online vision models (JUIZ_ONLINE), then one call of the local
    model through oc.pede_local. Raises on a failure."""
    cmd = os.environ.get("SNX_JUIZ_CMD")
    if cmd:
        r = subprocess.run(shlex.split(cmd) + [png], capture_output=True, text=True, timeout=300)
        if r.returncode:
            raise RuntimeError("exit %d: %s" % (r.returncode, r.stderr.strip()[:120]))
        return r.stdout, "cmd"
    import base64, oc
    if os.environ.get("SNX_JUIZ_SO_LOCAL") != "1":
        for m in oc.ordena(JUIZ_ONLINE):
            text, _ = oc.ask(prompt, [m], timeout=90, arquivos=[png])
            if _sim_ou_nao(text):
                return text, m
            if text:
                oc.registra(m, time.time(), "sem-uso")
    body = {"model": model, "stream": False, "think": False, "options": {"temperature": 0},
            "messages": [{"role": "user", "content": prompt, "images": [base64.b64encode(open(png, "rb").read()).decode()]}]}
    return oc.pede_local(body, timeout=300)["message"]["content"], model


def juiz(named, anc, video, d, png):
    """The image judge (plan juiz-imagem v2, 2026-11-18): a local vision model gets each pair (the capture and the video
    at the second of its text anchor, side by side) and tells if the capture draws a character or an object wrong.
    -> (the facts of referencia.juiz, the first pair of 2 YES in a row or None). The pair PNGs go to OUT_PNG less .png,
    plus -juiz/."""
    model = os.environ.get("SNX_JUIZ_MODELO", "gemma4:31b")
    out = {"rodou": False, "causa": None, "modelo": model, "sim": 0, "pares": [], "s_total": 0.0}
    t0 = time.time()
    ps = pares(anc)
    if not ps:
        out["causa"] = "sem ancoras de texto"
        return out, None
    if not video or not os.path.exists(video):
        out["causa"] = "sem video"
        return out, None
    pasta = (png[:-4] if png.endswith(".png") else png) + "-juiz"
    os.makedirs(pasta, exist_ok=True)
    prompt = JUIZ_PROMPT
    extra = os.path.join(d, "juiz.txt")   # what the game allows: another look of the player than in the video
    if os.path.exists(extra):
        prompt += " " + open(extra, encoding="utf-8").read().strip()
    falha = [None]

    def roda():
        for i, (c, k) in enumerate(ps):
            p = os.path.join(pasta, "%s-%ds.png" % (named[c][1].rsplit(".", 1)[0], k))
            side_by_side(named[c][2], video, k, p, (640, 360), 16)
            t = time.time()
            try:
                if not os.path.exists(p):
                    raise RuntimeError("ffmpeg nao fez o par")
                resp, quem = pergunta(p, model, prompt)
            except Exception as e:
                out["causa"] = "erro na chamada %d: %s" % (i + 1, str(e)[:120])
                return
            sim = sim_de(resp)
            out["pares"].append({"captura": named[c][1], "video_s": k, "png": p, "resposta": resp.strip()[:300],
                                 "sim": sim, "s": round(time.time() - t, 1), "modelo": quem})
            print("juiz: %s contra o video em %d s: %s (%s)" % (named[c][1], k, "SIM" if sim else "NAO", quem), file=sys.stderr)
            if sim:
                out["sim"] += 1
                if len(out["pares"]) >= 2 and out["pares"][-2]["sim"]:
                    falha[0] = out["pares"][-2]
                    break
        out["rodou"] = True

    if os.environ.get("SNX_JUIZ_CMD"):
        roda()
    else:
        sys.path.insert(0, HERE)   # python3 -I leaves this folder out
        import memoria_mac, oc
        try:
            info = memoria_mac.modelo(model)
        except Exception:
            info, out["causa"] = None, "sem ollama"
        if out["causa"] is None and info is None:
            out["causa"] = "sem o modelo"
        if out["causa"] is None:
            with oc.um_local(model):
                if not memoria_mac.espera(model, memoria_mac.MAX_JANELAS):
                    out["causa"] = "sem memoria em %d janelas" % memoria_mac.MAX_JANELAS
                else:
                    try:
                        roda()
                    finally:   # the 19 GB go before the next game
                        try:
                            import urllib.request
                            urllib.request.urlopen(urllib.request.Request(
                                "http://localhost:11434/api/generate", json.dumps({"model": model, "keep_alive": 0}).encode(),
                                {"Content-Type": "application/json"}), timeout=30).read()
                        except Exception:
                            pass
    out["s_total"] = round(time.time() - t0, 1)
    return out, falha[0]


def caps_text(shot_dir, names):
    """The dialog line of each capture (ocr.swift), '' where there is none or no OCR."""
    return caps_text_paths([os.path.join(shot_dir, f) for f in names])


def caps_text_paths(paths):
    if not os.path.exists(OCR):
        return [""] * len(paths)
    t = tempfile.mkdtemp(prefix="snx-ref-cap-")
    pngs = []
    for i, f in enumerate(paths):
        out = os.path.join(t, "%05d.png" % i)
        subprocess.run(["sips", "-s", "format", "png", f, "--out", out], capture_output=True)
        pngs.append(out)
    texts = ocr([p for p in pngs if os.path.exists(p)])
    shutil.rmtree(t)
    return [texts.get(p, "") for p in pngs]


CAP = re.compile(r"^(?:.*_(\d+)\.ppm|(?:.*-)?(\d+)s\.(?:png|jpg))$")


def captures(shot_dir, estaveis=False):
    """-> the captures of the run in order, as (number, name, path of the file), and the seconds between two of them
    (None when the names do not give seconds). estaveis (the watcher, while the game runs): without the newest capture
    and the ones younger than 2 s, which the game can still write."""
    named = []
    for f in os.listdir(shot_dir):
        m = CAP.match(f)
        if m:
            named.append((int(m.group(1) or m.group(2)), f, os.path.join(shot_dir, f)))
    named.sort()
    if estaveis and named:
        agora = time.time()
        named = [c for c in named[:-1] if agora - os.path.getmtime(c[2]) >= 2]
    secs = [n for n, f, _ in named if not f.endswith(".ppm")]
    steps = sorted(b - a for a, b in zip(secs, secs[1:]) if b > a)
    return named, (steps[len(steps) // 2] if steps else None)


# The cache of compara (plan vigia-fps-imagem, 2026-11-18): the watcher of mode "Ate o erro" runs compara every 30 s on
# the captures so far. 202 captures took 31 s, 80% of it the OCR and 11% the alignment. SHOT_DIR/.referencia-cache.json
# keeps, for each capture file (by name, size and mtime), its thumbnail and its OCR line, and the alignment of the
# captures in order. A new version (W, H, the mtime of bin/ocr) empties it
CACHE = ".referencia-cache.json"


def cache_versao():
    return [3, W, H, int(os.path.getmtime(OCR)) if os.path.exists(OCR) else 0]


def cache_le(shot_dir):
    try:
        c = json.load(open(os.path.join(shot_dir, CACHE)))
        if c.get("v") == cache_versao():
            return c
    except (OSError, ValueError):
        pass
    return {"v": cache_versao(), "caps": {}, "al": {}}


def cache_grava(shot_dir, c):
    """A new file and a rename: a watcher and etapa 2 can read it at the same time."""
    tmp = os.path.join(shot_dir, CACHE + ".%d" % os.getpid())
    try:
        json.dump(c, open(tmp, "w"))
        os.replace(tmp, os.path.join(shot_dir, CACHE))
    except OSError:
        pass


def chave(path):
    st = os.stat(path)
    return [st.st_size, st.st_mtime_ns]


def thumb_de(path, conv):
    """The thumbnail of a capture file. A .png or .jpg goes to a PPM in the folder conv first (ffmpeg). None for a file
    that is not an image yet (the game still writes it)."""
    if not path.endswith(".ppm"):
        out = os.path.join(conv, os.path.basename(path).rsplit(".", 1)[0] + ".ppm")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, out], capture_output=True)
        path = out
    try:
        return thumb_ppm(path)
    except (OSError, IndexError):
        return None


def compara(scan_path, shot_dir, d, png=None, estaveis=False, com_juiz=False):
    global MAX_PACE
    # M1187: when the reference directory does not exist, the image goal is indeterminate, not done
    try:
        _scan = json.load(open(scan_path))
    except (OSError, ValueError):
        _scan = {"outcome": "no failure logged"}
    if not os.path.isdir(d):
        _scan["outcome"] = "indeterminado"
        _scan["referencia"] = {"motivo": "sem referencias em %s" % d}
        json.dump(_scan, open(scan_path, "w"), ensure_ascii=False)
        print("indeterminado: sem referencias em %s" % d)
        return
    found, interval = captures(shot_dir, estaveis)
    if interval:
        MAX_PACE = 3 * interval
    cache, conv = cache_le(shot_dir), tempfile.mkdtemp(prefix="snx-ref-ppm-")
    named, caps, keys, novo = [], [], [], False
    for n, f, p in found:
        k, e = chave(p), cache["caps"].get(f)
        if e and e.get("k") == k:
            b = bytes.fromhex(e["t"])   # hex: json reads and writes a string much faster than a list of 3000 numbers
            t = [tuple(b[i:i + 3]) for i in range(0, len(b), 3)]
        else:
            t = thumb_de(p, conv)
            if t is None:   # not cached: the next call reads the file again
                continue
            cache["caps"][f] = e = {"k": k, "t": bytes(v for px in t for v in px).hex()}
            novo = True
        named.append((n, f, p)); caps.append(t); keys.append([f] + k)
    shutil.rmtree(conv, ignore_errors=True)
    idx, ref = load_ref(d)
    rs = [shape(f) for f in ref]
    ss = [sat(f) for f in ref]
    hs = [hue(f) for f in ref]
    al = cache["al"] if cache["al"].get("ref") == os.path.abspath(d) else {}
    pre = 0
    while pre < min(len(keys), len(al.get("keys", []))) and al["keys"][pre] == keys[pre]:
        pre += 1
    res = align(caps, ref, rs, [tuple(x) for x in al.get("res", [])[:pre]])
    novo = novo or pre != len(keys) or len(al.get("keys", [])) != len(keys)
    st = al.get("anc") if al.get("anc") and al["anc"][0] <= pre else None
    tp = os.path.join(d, "texto.json")
    ref_text = json.load(open(tp)) if os.path.exists(tp) else []
    ctext = [""] * len(caps)
    if ref_text and os.path.exists(OCR):
        falta = [i for i, (_, f, _) in enumerate(named) if "o" not in cache["caps"][f]]
        for i, t in zip(falta, caps_text_paths([named[i][2] for i in falta])):
            cache["caps"][named[i][1]]["o"] = t
            novo = True
        ctext = [cache["caps"][f]["o"] for _, f, _ in named]
    st = list(st) if st else None
    anc = anchors(ctext, ref_text, res, st if st is not None else (st := []))
    if novo:
        cache["al"] = {"ref": os.path.abspath(d), "keys": keys, "res": [[r[1], r[2]] for r in res], "anc": st}
        cache_grava(shot_dir, cache)
    matched = [r for r in res if r[1] is not None]
    if len(anc) >= 2 and anc[-1][0] > anc[0][0]:
        pace = max(0.2, (anc[-1][1] - anc[0][1]) / (anc[-1][0] - anc[0][0]))
    else:
        pace = 1.0
    # each capture from the first anchor on against the frame of the video that it should show (the anchors and the line
    # between them), the best of 2 s around it: a capture with no shape where the video has one, a shape that does not
    # match, or a brightness more than LUMA off is bad
    first = anc[0][0] if anc else None
    bad, near, gaps, sat_gaps, hue_gaps = [False] * len(caps), [None] * len(caps), [], [], []
    last = None   # the video frame of the last good capture
    lost = [False] * len(caps)   # "scene not found": too few anchors near, or past the end of the reference
    for ci in range(first if first is not None else len(caps), len(caps)):
        e = expected(anc, ci, pace)
        if e >= len(ref) or sum(1 for _, k2, _ in anc if abs(k2 - e) <= NEAR) < ALIGN:
            lost[ci] = True
            continue
        k = int(round(e))
        sc, mc, _ = shape(caps[ci])
        sat_c = sat(caps[ci])
        hue_c = hue(caps[ci])
        best = None
        for kk in range(max(0, k - 2), min(len(ref), k + 3)):
            sr, mr, _ = rs[kk]
            ok_shape = (sc is None) == (sr is None) and (sc is None or corr(sc, sr) >= 0.3)
            score = (ok_shape, -abs(mc - mr))
            if best is None or score > best[0]:
                best = (score, kk, mr, ok_shape)
        if best is None:
            continue
        near[ci] = best[1]
        good = (best[3] and abs(mc - best[2]) <= LUMA and not sat_off(sat_c, ss[best[1]])
                and not hue_off(hue_c, hs[best[1]]))
        # M880: between two anchors the estimate drifts. On 2026-11-12 the game-A's captures 188 to 199 showed the
        # video's black cut and the next scene 5 s after the estimate, out of the 2 s above. A frame from the last good
        # one on, up to WIDE s past the estimate, with the same shape (or the same flat image) and brightness, is good
        if not good:
            lo = last if last is not None else max(0, k - WIDE)
            for kk in range(lo, min(len(ref), k + WIDE)):
                sr, mr, _ = rs[kk]
                if ((sc is None) == (sr is None) and abs(mc - mr) <= LUMA and (sc is None or corr(sc, sr) >= MATCH)
                        and not sat_off(sat_c, ss[kk]) and not hue_off(hue_c, hs[kk])):
                    near[ci], best, good = kk, (best[0], kk, mr, True), True
                    break
        if good:
            last = near[ci]
        gaps.append(mc - best[2])
        if sat_c is not None and ss[best[1]] is not None:
            sat_gaps.append(sat_c - ss[best[1]])
        if hue_c is not None and hs[best[1]] is not None:
            hue_gaps.append(hue_c - hs[best[1]])
        bad[ci] = not good
    runs, a = [], None   # each run of bad captures, in order
    for i in range(len(caps) + 1):
        if i < len(caps) and bad[i]:
            a = i if a is None else a
        else:
            if a is not None:
                runs.append((a, i))
            a = None
    scenes = [r for r in runs if r[1] - r[0] >= BAD]
    best_run = max(runs, key=lambda r: r[1] - r[0]) if runs else (0, 0)
    gap = sum(gaps) / len(gaps) if gaps else 0.0
    julgadas = sum(1 for x in near if x is not None)
    iguais_pct = round(100.0 * (julgadas - sum(bad)) / max(1, julgadas), 1)
    facts = {"capturas": len(caps), "casadas": len(matched), "brilho_medio_diferenca": round(gap, 1),
             "saturacao_media_diferenca": round(sum(sat_gaps) / len(sat_gaps), 1) if sat_gaps else None,
             "matiz_media_diferenca": round(sum(hue_gaps) / len(hue_gaps), 1) if hue_gaps else None,
             "ultimo_tempo_casado_s": matched[-1][1] if matched else None, "segundos_de_video_por_captura": round(pace, 2),
             "ancoras": [{"captura": named[c][1], "video_s": k, "por": how} for c, k, how in anc[:12]],
             "nao_encontradas": sum(lost),
             "julgadas": julgadas, "diferentes": sum(bad), "iguais_pct": iguais_pct,
             "cenas": [{"de": named[x][1], "ate": named[y - 1][1], "capturas": y - x,
                        "video_s": round(expected(anc, min(y - 1, x + 3), pace) or 0.0, 1),
                        "ancoras_perto": sum(1 for _, k2, _ in anc
                                             if abs(k2 - (expected(anc, min(y - 1, x + 3), pace) or 0.0)) <= NEAR)}
                       for x, y in scenes]}
    d_scan = json.load(open(scan_path))
    d_scan["referencia"] = facts
    a, b = best_run
    if b - a >= BAD and d_scan.get("outcome") == "no failure logged":
        i = min(b - 1, a + 3)
        t = expected(anc, i, pace) or 0.0
        talk = next((how[7:] for c, k, how in reversed(anc) if c <= i and how.startswith("texto")), "")
        what = ("%d capturas seguidas diferentes do video no tempo esperado (%s a %s): sem a forma do video, ou com o "
                "brilho mais de %d fora, ou com a saturacao mais de %d fora, ou com o matiz mais de %d fora. A captura %s deveria mostrar o video em "
                "%d:%02d%s. Brilho medio do jogo menos o do video: %+.0f" % (
                    b - a, named[a][1], named[b - 1][1], LUMA, SAT, HUE, named[i][1], int(t) // 60, int(t) % 60,
                    (' (a fala de antes: "%s")' % talk) if talk else "", gap))
        if facts["saturacao_media_diferenca"] is not None:
            what += ". Saturacao media do jogo menos a do video: %+.0f" % facts["saturacao_media_diferenca"]
        if facts["matiz_media_diferenca"] is not None:
            what += ". Matiz media do jogo menos a do video: %+.0f" % facts["matiz_media_diferenca"]
        if len(scenes) > 1:
            what += ". %d cenas diferentes ao todo: %s" % (len(scenes), "; ".join(
                "%s a %s (%d capturas, video %d:%02d)" % (c["de"], c["ate"], c["capturas"], int(c["video_s"]) // 60,
                                                          int(c["video_s"]) % 60) for c in facts["cenas"]))
        d_scan["outcome"] = "image differs"
        d_scan["failure"] = {"kind": "image", "frames": [], "fatal": "image differs from the reference: " + what}
        d_scan["signature"] = "image differs from the reference video"
        d_scan["referencia"].update({"captura_comparada": named[i][1], "tempo_esperado_s": round(t, 1)})
        video = idx.get("video")
        if png and video and os.path.exists(video):
            side_by_side(named[i][2], video, t, png)
            d_scan["referencia"]["lado_a_lado"] = png
        print(d_scan["failure"]["fatal"])
    elif julgadas >= JULGADAS_MIN and iguais_pct < IGUAIS_MIN and d_scan.get("outcome") == "no failure logged":
        # the bad captures do not come BAD in a row, but too many of them differ (2026-11-19: a dark scene was 64% equal)
        first_bad = next(i for i in range(len(caps)) if bad[i])
        t = expected(anc, first_bad, pace) or 0.0
        what = ("%.1f%% das %d capturas comparadas iguais ao video, e o minimo e %d%% (%d diferentes, a primeira %s, que "
                "deveria mostrar o video em %d:%02d)" % (iguais_pct, julgadas, IGUAIS_MIN, sum(bad), named[first_bad][1],
                                                        int(t) // 60, int(t) % 60))
        d_scan["outcome"] = "image differs"
        d_scan["failure"] = {"kind": "image", "frames": [], "fatal": "image differs from the reference: " + what}
        d_scan["signature"] = "image differs from the reference video"
        d_scan["referencia"].update({"captura_comparada": named[first_bad][1], "tempo_esperado_s": round(t, 1)})
        video = idx.get("video")
        if png and video and os.path.exists(video):
            side_by_side(named[first_bad][2], video, t, png)
            d_scan["referencia"]["lado_a_lado"] = png
        print(d_scan["failure"]["fatal"])
    # the image judge (--juiz, the image goal and its patch runs): a character or an object that the game draws wrong is
    # a few pixels of a thumbnail (2026-11-18: a player with no hair and a hat that floats, in a scene that matched)
    if com_juiz and d_scan.get("outcome") == "no failure logged":
        if png:
            j, par = juiz(named, anc, idx.get("video"), d, png)
        else:
            j, par = {"rodou": False, "causa": "sem OUT_PNG"}, None
        d_scan["referencia"]["juiz"] = j
        if par:
            ans = par["resposta"].split("\n", 1)
            why = (ans[1] if len(ans) > 1 else re.sub(r"^\W*yes\W*", "", ans[0], flags=re.I)).strip()
            k = par["video_s"]
            d_scan["outcome"] = "image differs"
            d_scan["failure"] = {"kind": "image", "frames": [], "fatal": (
                "image differs from the reference: the image judge (%s) saw a wrong drawing in 2 pairs in a row. Capture "
                "%s against the video at %d:%02d: %s" % (j["modelo"], par["captura"], k // 60, k % 60, why))}
            d_scan["signature"] = "image differs from the reference video"
            shutil.copy(par["png"], png)
            d_scan["referencia"]["lado_a_lado"] = png
            print(d_scan["failure"]["fatal"])
    json.dump(d_scan, open(scan_path, "w"), ensure_ascii=False)


def self_test():
    t = tempfile.mkdtemp(prefix="snx-ref-")
    ref = []
    for k in range(40):   # a video of 40 s: a bar that moves to the right, one column a second
        ref.append([(200, 200, 200) if (x // 4) == k % 16 else (30, 60, 90) for y in range(H) for x in range(W)])
    open(os.path.join(t, "frames.raw"), "wb").write(b"".join(bytes(c) for f in ref for p in f for c in [p]))
    json.dump({"frames": len(ref)}, open(os.path.join(t, "index.json"), "w"))
    shots = os.path.join(t, "s")
    os.makedirs(shots)

    def ppm(i, img):
        open(os.path.join(shots, "shot_%04d.ppm" % i), "wb").write(
            b"P6\n%d %d\n255\n" % (W, H) + b"".join(bytes(p) for p in img))

    for i in range(12):            # the run follows the video at half speed, right for 12 captures
        ppm(i, ref[i // 2])
    for i in range(12, 24):        # then 12 captures all white: no shape
        ppm(i, [(252, 252, 252)] * (W * H))
    s = os.path.join(t, "scan.json")
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t)
    r = json.load(open(s))
    ok = r["outcome"] == "image differs" and r["referencia"]["casadas"] == 12 and r["referencia"]["brilho_medio_diferenca"] > 40
    for i in range(12, 24):        # a darker exposure of the right scene: it matches, and the brightness is off
        ppm(i, [tuple(max(0, c - 60) for c in p) for p in ref[6 + (i - 12) // 2]])
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t)
    r2 = json.load(open(s))
    # the dialog lines: a line of a capture finds its second in the video (the watermark out), in order
    rt = [""] * 30 + ["Rise and shine!"] * 2 + [""] * 14 + ["Oho! A Pokédex-and this model comes with a camera!"] * 2
    an = anchors(["", clean("Rise and shine! SHIRRAKO"), "", "Oho! A Pokéde"], rt, [])
    txt = [(c, k) for c, k, _ in an] == [(1, 30), (3, 46)] and expected(an, 2, 1.0) == 38
    # 2026-11-18: a frame with only the name of the speaker does not anchor a longer line, and a jump far ahead of the
    # pace with a likeness under JUMP is no anchor
    rt2 = [""] * 10 + ["Tangrowth"] * 5 + [""] * 5 + ["Tangrowth Hohoho! I'm sure you and your Trainer"] * 3 + [""] * 200
    rt2[150] = "Tangrowth Hohoho! I'm sure we will be fine"
    an2 = anchors(["Tangrowth Hohoho! I'm sure you", "Tangrowth Hohoho! I'm sure your"], rt2, [])
    txt = txt and [(c, k) for c, k, _ in an2] == [(0, 20), (1, 20)]
    rt3 = [""] * 5 + ["Rise and shine, my friend"] + [""] * 200
    caps3 = ["Rise and shine, my friend", "Good morning to all of you"]
    rt3[150] = "Good evening to all of them"   # 0.77 alike, 145 s ahead: no anchor
    txt = txt and [(c, k) for c, k, _ in anchors(caps3, rt3, [])] == [(0, 5)]
    rt3[150] = "Good morning to all of you"    # the same line: the jump is real
    txt = txt and [(c, k) for c, k, _ in anchors(caps3, rt3, [])] == [(0, 5), (1, 150)]
    # plan explora-60fps 1.5: the iPhone names (NNNs.png, 1 s apart), a capture past the end of the reference is "not
    # found", and the failure lists each scene of BAD bad captures in a row
    p2 = os.path.join(t, "p")
    os.makedirs(p2)
    for f in os.listdir(shots):
        os.remove(os.path.join(shots, f))
    for i in range(12):
        ppm(i, ref[i])
    for i in range(12, 24):        # 12 white captures
        ppm(i, [(252, 252, 252)] * (W * H))
    for i in range(24, 30):        # 6 good ones
        ppm(i, ref[i])
    for i in range(30, 40):        # 10 white captures again
        ppm(i, [(252, 252, 252)] * (W * H))
    for i in range(40, 70):        # the run goes on past the end of the video of 40 s
        ppm(i, ref[i % 40])
    for f in sorted(os.listdir(shots)):
        n = int(f[5:9])
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", os.path.join(shots, f), os.path.join(p2, "%03d-%ds.png" % (n, n))],
                       capture_output=True)
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, p2, t)
    r3 = json.load(open(s))
    f3 = r3.get("referencia", {})
    png = (r3["outcome"] == "image differs" and len(f3.get("cenas", [])) >= 2 and f3.get("nao_encontradas", 0) >= 1
           and MAX_PACE == 3)
    # the image judge (plan juiz-imagem v2): the pairs, the parse, and the rule with a fake judge (SNX_JUIZ_CMD)
    an4 = [(0, 5, "texto: a"), (1, 5, "texto: ab"), (2, 7, "forma"), (3, 8, "texto: c"), (4, 12, "texto: d"),
           (5, 14, "texto: e"), (6, 31, "texto: f")]
    jz = pares(an4) == [(3, 8), (5, 14), (6, 31)] and len(pares([(i, i * 10, "texto") for i in range(50)])) == JUIZ_MAX
    jz = jz and pares([(i, i * 10, "texto") for i in range(50)])[-1] == (49, 490)
    jz = jz and sim_de("Yes, the hat floats") and not sim_de("**NO**") and not sim_de("I cannot tell") and sim_de("**YES**\nx")
    vid = os.path.join(t, "v.mp4")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=1", "-t", "40", vid],
                   capture_output=True)
    resp, calls = os.path.join(t, "respostas.txt"), os.path.join(t, "chamadas.txt")
    fake = os.path.join(t, "juiz_fake.py")
    open(fake, "w").write("import sys\nr = open(%r).read().split('\\n')\nopen(%r, 'a').write('x')\n"
                          "open(%r, 'w').write('\\n'.join(r[1:]))\nif r[0] == 'ERRO':\n    sys.exit(1)\n"
                          "print(r[0] + '\\nThe hat floats.')\n" % (resp, calls, resp))
    old_cmd = os.environ.get("SNX_JUIZ_CMD")
    os.environ["SNX_JUIZ_CMD"] = "%s -I %s" % (sys.executable, fake)
    nm = [(i, "shot_%04d.ppm" % i, os.path.join(shots, "shot_%04d.ppm" % i)) for i in range(5)]
    an5 = [(i, 3 + i * 10, "texto: x") for i in range(4)]
    out_png = os.path.join(t, "ref.png")

    def judge(answers):
        open(resp, "w").write("\n".join(answers))
        return juiz(nm, an5, vid, t, out_png)
    j1, p1 = judge(["NO", "YES", "YES", "YES"])
    jz = jz and j1["rodou"] and j1["sim"] == 2 and p1 and p1["captura"] == "shot_0001.ppm" and len(j1["pares"]) == 3
    jz = jz and os.path.exists(p1["png"]) and os.path.dirname(p1["png"]) == os.path.join(t, "ref-juiz")
    j2, p2 = judge(["YES", "NO", "YES", "NO"])
    jz = jz and j2["rodou"] and j2["sim"] == 2 and p2 is None
    j3, p3 = judge(["NO", "ERRO"])
    jz = jz and not j3["rodou"] and j3["causa"].startswith("erro na chamada 2") and p3 is None and len(j3["pares"]) == 1
    j4, _ = juiz(nm, [(0, 3, "forma")], vid, t, out_png)
    jz = jz and j4["causa"] == "sem ancoras de texto"
    j5, _ = juiz(nm, an5, os.path.join(t, "nada.mp4"), t, out_png)
    jz = jz and j5["causa"] == "sem video"
    # compara: a failure of the thumbnails asks the judge nothing, and a scan with no text anchors says why
    open(calls, "w").write("")
    for f in os.listdir(shots):
        os.remove(os.path.join(shots, f))
    for i in range(12):
        ppm(i, ref[i // 2])
    for i in range(12, 24):
        ppm(i, [(252, 252, 252)] * (W * H))
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t, out_png, com_juiz=True)
    r6 = json.load(open(s))
    jz = jz and r6["outcome"] == "image differs" and "juiz" not in r6["referencia"] and open(calls).read() == ""
    for i in range(12, 24):
        ppm(i, ref[i // 2])
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t, out_png, com_juiz=True)
    r7 = json.load(open(s))
    jz = jz and r7["outcome"] == "no failure logged" and r7["referencia"]["juiz"]["causa"] == "sem ancoras de texto"
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t, out_png)
    jz = jz and "juiz" not in json.load(open(s))["referencia"]
    if old_cmd is None:
        del os.environ["SNX_JUIZ_CMD"]
    else:
        os.environ["SNX_JUIZ_CMD"] = old_cmd
    # the % rule (IGUAIS_MIN, 2026-11-19): 40 captures that follow the video, and 8 of them white, never 10 in a row
    for f in os.listdir(shots):
        os.remove(os.path.join(shots, f))
    for i in range(40):
        ppm(i, [(252, 252, 252)] * (W * H) if i % 5 == 4 else ref[i // 2])
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t)
    r8 = json.load(open(s))
    pct = (r8["outcome"] == "image differs" and "capturas comparadas iguais" in r8["failure"]["fatal"]
           and r8["referencia"]["iguais_pct"] < IGUAIS_MIN and r8["referencia"]["julgadas"] >= JULGADAS_MIN)
    for i in range(40):
        ppm(i, ref[i // 2])
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t)
    pct = pct and json.load(open(s))["outcome"] == "no failure logged"
    # M1166: the right shape and brightness in gray (the same luma, no color) is a wrong image. The right colors pass
    for i in range(40):
        ppm(i, ref[i // 2] if i < 12 else [(int(gray([p])[0]),) * 3 for p in ref[i // 2]])
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t)
    r9 = json.load(open(s))
    cor = (r9["outcome"] == "image differs" and "saturacao" in r9["failure"]["fatal"]
           and r9["referencia"]["saturacao_media_diferenca"] < -SAT and r9["referencia"]["brilho_medio_diferenca"] > -LUMA
           and sat([(10, 0, 0)]) is None and sat([(200, 100, 100)]) == 127 and not sat_off(None, 200))
    print("referencia self-test: branco: %s, escuro casa: %s, escuro falha: %s, texto: %s, png e cenas: %s, juiz: %s, porcentagem: %s, saturacao: %s" % (
        ok, r2["referencia"]["casadas"] == 24, r2["outcome"] == "image differs", txt, png, jz, pct, cor))


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--self-test"]:
        self_test()
    elif a[:1] == ["prepara"] and len(a) > 2 and not os.path.exists(a[1]):
        v = prepara_fonte(a[2])   # prepara ID DIR: the video of DIR/fonte.txt
        if v:
            prepara(v, a[2])
    elif a[:1] == ["prepara"]:
        prepara(a[1], a[2])
    elif a[:1] == ["compara"]:
        est = "--estaveis" in a   # the watcher: without the captures that the game can still write
        jz = "--juiz" in a        # the image judge: the image goal and its patch runs
        a = [x for x in a if x not in ("--estaveis", "--juiz")]
        compara(a[1], a[2], a[3], a[4] if len(a) > 4 else None, est, jz)
    else:
        sys.exit("uso: referencia.py prepara VIDEO DIR | compara SCAN_JSON SHOT_DIR DIR [OUT_PNG] [--estaveis] [--juiz] | --self-test")
