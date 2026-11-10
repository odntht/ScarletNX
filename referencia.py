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
#   referencia.py --self-test
import json, math, os, re, subprocess, sys, tempfile

W, H = 64, 36
WINDOW = 180   # frames of the video (s) that a capture can move on: the game is slower or faster than the video
MATCH = 0.55   # the correlation of shape of a match
LUMA = 40      # the brightness gap (of 255) that counts as wrong
BAD = 10       # bad captures in a row that make the failure
FLAT = 4.0     # the spread of gray under which an image has no shape (all white or all black)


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


def prepara(video, d):
    os.makedirs(d, exist_ok=True)
    raw = os.path.join(d, "frames.raw")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", video, "-vf", "fps=1,scale=%d:%d:flags=area" % (W, H),
                    "-f", "rawvideo", "-pix_fmt", "rgb24", raw], check=True)
    n = os.path.getsize(raw) // (W * H * 3)
    json.dump({"video": os.path.abspath(video), "fps": 1, "w": W, "h": H, "frames": n}, open(os.path.join(d, "index.json"), "w"))
    print("referencia: %d frames (1 por segundo) em %s" % (n, d))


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


def side_by_side(shot, video, t, png):
    """The capture and the frame of the video at t seconds, each 480x270, side by side as a PNG (ffmpeg)."""
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", shot, "-ss", "%.1f" % t, "-i", video, "-filter_complex",
                    "[0:v]scale=480:270[a];[1:v]scale=480:270[b];[a][b]hstack", "-frames:v", "1", png],
                   capture_output=True)


def compara(scan_path, shot_dir, d, png=None):
    named = sorted((int(m.group(1)), f) for f in os.listdir(shot_dir) if (m := re.match(r".*_(\d+)\.ppm$", f)))
    caps = [t for t in (thumb_ppm(os.path.join(shot_dir, f)) for _, f in named) if t]
    idx, ref = load_ref(d)
    res = align(caps, ref)
    bad = [r[1] is None or abs(r[3] - r[4]) > LUMA for r in res]
    # the longest run of bad captures after the first good one: the boot of the game is not in the video
    first = next((i for i, r in enumerate(res) if r[1] is not None), None)
    run, best_run = (0, 0), (0, 0)
    if first is not None:
        a = None
        for i in range(first, len(res) + 1):
            if i < len(res) and bad[i]:
                a = i if a is None else a
            else:
                if a is not None and i - a > best_run[1] - best_run[0]:
                    best_run = (a, i)
                a = None
    matched = [r for r in res if r[1] is not None]
    gap = sum(r[3] - r[4] for r in matched) / len(matched) if matched else 0.0
    facts = {"capturas": len(res), "casadas": len(matched), "brilho_medio_diferenca": round(gap, 1),
             "ultimo_tempo_casado_s": matched[-1][1] if matched else None}
    d_scan = json.load(open(scan_path))
    d_scan["referencia"] = facts
    a, b = best_run
    if b - a >= BAD and d_scan.get("outcome") == "no failure logged":
        near = next((res[i][1] for i in range(a - 1, -1, -1) if res[i][1] is not None), None)
        r_at = near if near is not None else 0
        what = ("%d capturas seguidas nao casam com o video ou tem o brilho mais de %d fora (%s a %s). O video perto "
                "dali: %d:%02d. Brilho medio do jogo menos o do video nas casadas: %+.0f" % (
                    b - a, LUMA, named[a][1], named[b - 1][1], r_at // 60, r_at % 60, gap))
        d_scan["outcome"] = "image differs"
        d_scan["failure"] = {"kind": "image", "frames": [], "fatal": "image differs from the reference: " + what}
        d_scan["signature"] = "image differs from the reference video"
        # the frame of the video that a capture inside the run should show: the pace of the matches (seconds of video
        # for each capture) from the last match on
        if len(matched) >= 2 and matched[-1][0] > matched[0][0]:
            pace = max(0.2, (matched[-1][1] - matched[0][1]) / (matched[-1][0] - matched[0][0]))
        else:
            pace = 1.0
        i = min(b - 1, a + 3)
        last = max((r for r in matched if r[0] < a), key=lambda r: r[0], default=None)
        t = (last[1] + (i - last[0]) * pace) if last else i * pace
        d_scan["referencia"].update({"captura_comparada": named[i][1], "tempo_esperado_s": round(t, 1),
                                     "segundos_de_video_por_captura": round(pace, 2)})
        video = idx.get("video")
        if png and video and os.path.exists(video):
            side_by_side(os.path.join(shot_dir, named[i][1]), video, t, png)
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
    ok = r["outcome"] == "image differs" and r["referencia"]["casadas"] == 12 and abs(r["referencia"]["brilho_medio_diferenca"]) < 1
    for i in range(12, 24):        # a darker exposure of the right scene: it matches, and the brightness is off
        ppm(i, [tuple(max(0, c - 60) for c in p) for p in ref[6 + (i - 12) // 2]])
    json.dump({"outcome": "no failure logged"}, open(s, "w"))
    compara(s, shots, t)
    r2 = json.load(open(s))
    print("referencia self-test: branco: %s, escuro casa: %s, escuro falha: %s" % (
        ok, r2["referencia"]["casadas"] == 24, r2["outcome"] == "image differs"))


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--self-test"]:
        self_test()
    elif a[:1] == ["prepara"]:
        prepara(a[1], a[2])
    elif a[:1] == ["compara"]:
        compara(a[1], a[2], a[3], a[4] if len(a) > 4 else None)
    else:
        sys.exit("uso: referencia.py prepara VIDEO DIR | compara SCAN_JSON SHOT_DIR DIR [OUT_PNG] | --self-test")
