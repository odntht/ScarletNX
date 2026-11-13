#!/usr/bin/env python3
# referencia.py: a gameplay video as the reference of how a game looks (Fernando, 2026-11-10: the first 30 min of a
# video of the Switch 2 game, in place of a guess from a screenshot).
#   referencia.py prepara VIDEO DIR   one frame each second, as a 64x36 RGB thumbnail, into DIR/frames.raw and
#                                     DIR/index.json (one ffmpeg call). DIR stays out of git: frames of a game.
#   referencia.py compara SCAN_JSON SHOT_DIR DIR [OUT_PNG]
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
#   referencia.py --self-test
import difflib, json, math, os, re, shutil, subprocess, sys, tempfile

W, H = 64, 36
WINDOW = 180   # frames of the video (s) that a capture can move on: the game is slower or faster than the video
MATCH = 0.55   # the correlation of shape of a match
LUMA = 40      # the brightness gap (of 255) that counts as wrong
BAD = 10       # bad captures in a row that make the failure
FLAT = 4.0     # the spread of gray under which an image has no shape (all white or all black)
MAX_PACE = 3   # s of video a capture, at most, between a shape anchor and the anchor before (M880)
WIDE = 30      # s past the expected frame that a capture can match when the 2 s around it miss (M880)
TEXT = 0.6     # the likeness of two lines of dialog that makes an anchor (difflib)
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


def align(caps, ref):
    """-> one (capture index, frame index or None, correlation, gray of the capture, gray of the frame) per capture."""
    rs = [shape(f) for f in ref]
    out, at = [], 0
    for ci, c in enumerate(caps):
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
    return max(whole, difflib.SequenceMatcher(None, x[:n], y[:n]).ratio()) if n >= 6 else whole


def anchors(caps_text, ref_text, shape_matches):
    """The pairs (capture, second of the video) that sync the run: a dialog line of a capture and the second of the
    video with the most alike line, after the anchor before (the text comes first). Then the shape matches that keep the
    order. -> a sorted list of (capture, second, how: "texto: ..." or "forma")."""
    out, at = [], 0
    for ci, txt in enumerate(caps_text):
        if len(txt) < 6:
            continue
        best, bk = 0.0, None
        for k in range(at, min(len(ref_text), at + WINDOW * 2)):
            if ref_text[k]:
                v = alike(txt, ref_text[k])
                if v > best:
                    best, bk = v, k
        if bk is not None and best >= TEXT:
            out.append((ci, bk, "texto: " + txt[:60]))
            at = bk
    for ci, k, _, _, _ in shape_matches:
        if k is None or any(a[0] == ci for a in out):
            continue
        before = [a for a in out if a[0] < ci]
        after = [a for a in out if a[0] > ci]
        # a shape match far ahead of the anchor before is a scene that looks alike, not the run catching up: on
        # 2026-11-12 capture 209 matched the video at 373 s, 28 captures after the anchor at 77 s, and the line between
        # them put capture 191 at 182 s (M880). The game at 15 fps shows about 0.5 s of video a capture
        if before and k - before[-1][1] > MAX_PACE * (ci - before[-1][0]) + 10:
            continue
        if (not before or before[-1][1] <= k) and (not after or k <= after[0][1]):
            out.append((ci, k, "forma"))
            out.sort()
    return out


def expected(anc, ci, pace):
    """The second of the video that capture ci should show: between two anchors, the line between them."""
    if not anc:
        return None
    before = [a for a in anc if a[0] <= ci]
    after = [a for a in anc if a[0] >= ci]
    if before and after:
        a, b = before[-1], after[0]
        return a[1] if b[0] == a[0] else a[1] + (b[1] - a[1]) * (ci - a[0]) / (b[0] - a[0])
    if before:
        return before[-1][1] + (ci - before[-1][0]) * pace
    return max(0.0, after[0][1] - (after[0][0] - ci) * pace)


def side_by_side(shot, video, t, png):
    """The capture and the frame of the video at t seconds, each 480x270, side by side as a PNG (ffmpeg)."""
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", shot, "-ss", "%.1f" % t, "-i", video, "-filter_complex",
                    "[0:v]scale=480:270[a];[1:v]scale=480:270[b];[a][b]hstack", "-frames:v", "1", png],
                   capture_output=True)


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


def captures(shot_dir):
    """-> the captures of the run in order, as (number, name, path of a PPM), and the seconds between two of them (None
    when the names do not give seconds). A .png or .jpg goes to a PPM in a temporary folder through ffmpeg."""
    named, conv = [], None
    for f in os.listdir(shot_dir):
        m = CAP.match(f)
        if not m:
            continue
        path = os.path.join(shot_dir, f)
        if m.group(1) is None:
            if conv is None:
                conv = tempfile.mkdtemp(prefix="snx-ref-ppm-")
            out = os.path.join(conv, f.rsplit(".", 1)[0] + ".ppm")
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, out], capture_output=True)
            path = out
        named.append((int(m.group(1) or m.group(2)), f, path))
    named.sort()
    secs = [n for n, f, _ in named if not f.endswith(".ppm")]
    steps = sorted(b - a for a, b in zip(secs, secs[1:]) if b > a)
    return named, (steps[len(steps) // 2] if steps else None)


def compara(scan_path, shot_dir, d, png=None):
    global MAX_PACE
    found, interval = captures(shot_dir)
    if interval:
        MAX_PACE = 3 * interval
    named = [(n, f, p) for n, f, p in found if thumb_ppm(p)]
    caps = [thumb_ppm(p) for _, _, p in named]
    idx, ref = load_ref(d)
    res = align(caps, ref)
    tp = os.path.join(d, "texto.json")
    ref_text = json.load(open(tp)) if os.path.exists(tp) else []
    ctext = caps_text_paths([p for _, _, p in named]) if ref_text else [""] * len(caps)
    anc = anchors(ctext, ref_text, res)
    matched = [r for r in res if r[1] is not None]
    if len(anc) >= 2 and anc[-1][0] > anc[0][0]:
        pace = max(0.2, (anc[-1][1] - anc[0][1]) / (anc[-1][0] - anc[0][0]))
    else:
        pace = 1.0
    # each capture from the first anchor on against the frame of the video that it should show (the anchors and the line
    # between them), the best of 2 s around it: a capture with no shape where the video has one, a shape that does not
    # match, or a brightness more than LUMA off is bad
    rs = [shape(f) for f in ref]
    first = anc[0][0] if anc else None
    bad, near, gaps = [False] * len(caps), [None] * len(caps), []
    last = None   # the video frame of the last good capture
    lost = [False] * len(caps)   # "scene not found": too few anchors near, or past the end of the reference
    for ci in range(first if first is not None else len(caps), len(caps)):
        e = expected(anc, ci, pace)
        if e >= len(ref) or sum(1 for _, k2, _ in anc if abs(k2 - e) <= NEAR) < ALIGN:
            lost[ci] = True
            continue
        k = int(round(e))
        sc, mc, _ = shape(caps[ci])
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
        good = best[3] and abs(mc - best[2]) <= LUMA
        # M880: between two anchors the estimate drifts. On 2026-11-12 the game-A's captures 188 to 199 showed the
        # video's black cut and the next scene 5 s after the estimate, out of the 2 s above. A frame from the last good
        # one on, up to WIDE s past the estimate, with the same shape (or the same flat image) and brightness, is good
        if not good:
            lo = last if last is not None else max(0, k - WIDE)
            for kk in range(lo, min(len(ref), k + WIDE)):
                sr, mr, _ = rs[kk]
                if (sc is None) == (sr is None) and abs(mc - mr) <= LUMA and (sc is None or corr(sc, sr) >= MATCH):
                    near[ci], best, good = kk, (best[0], kk, mr, True), True
                    break
        if good:
            last = near[ci]
        gaps.append(mc - best[2])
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
    facts = {"capturas": len(caps), "casadas": len(matched), "brilho_medio_diferenca": round(gap, 1),
             "ultimo_tempo_casado_s": matched[-1][1] if matched else None, "segundos_de_video_por_captura": round(pace, 2),
             "ancoras": [{"captura": named[c][1], "video_s": k, "por": how} for c, k, how in anc[:12]],
             "nao_encontradas": sum(lost),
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
                "brilho mais de %d fora. A captura %s deveria mostrar o video em %d:%02d%s. Brilho medio do jogo menos o "
                "do video: %+.0f" % (b - a, named[a][1], named[b - 1][1], LUMA, named[i][1], int(t) // 60, int(t) % 60,
                                    (' (a fala de antes: "%s")' % talk) if talk else "", gap))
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
    print("referencia self-test: branco: %s, escuro casa: %s, escuro falha: %s, texto: %s, png e cenas: %s" % (
        ok, r2["referencia"]["casadas"] == 24, r2["outcome"] == "image differs", txt, png))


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
        compara(a[1], a[2], a[3], a[4] if len(a) > 4 else None)
    else:
        sys.exit("uso: referencia.py prepara VIDEO DIR | compara SCAN_JSON SHOT_DIR DIR [OUT_PNG] | --self-test")
