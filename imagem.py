#!/usr/bin/env python3
# imagem.py SCAN_JSON SHOT_DIR: a run whose image is almost all white or all black for a long time is a failure
# (M697, Fernando, 2026-11-10): the Switch 2 game showed a white scene for 14 s, and the summary said "no failure
# logged", so the round went to a feature with no link to it. It reads the captures NAME_NNNN.ppm of SHOT_DIR (the
# --shot_every of the run) in order. A capture is white or black when at least SHARE of its pixels are (luma at least
# WHITE, or at most BLACK). Only the captures after the first one with content count: the boot is black. RUN captures in
# a row of one kind write outcome "image wrong" into SCAN_JSON, with the range, and print the failure. Else nothing.
# Calibration (the roteiro of the game, 2026-11-10): the white scene has 84% to 100% white in 14 captures in a row, a
# fade to black has 9, and the menus have at most 46%.
# 2026-11-11 (white scene): it also replaces a "loading stuck" of travamento.py. The Switch 2 game was in gameplay (a tutorial
# over a white 3D scene) and polled hid and audio each frame with no file read, so travamento.py said "loading stuck"
# for 22 rounds and this never ran. A load screen has content (the old ones gave no run here), a white scene has none.
# imagem.py --self-test checks it on small images.
import json, os, re, sys, tempfile

WHITE, BLACK, SHARE, RUN = 235, 20, 0.80, 10
SAMPLES = 20000   # pixels read of each capture


def kind(path):
    """-> "white", "black", or None (a capture with content). None also for a file that is not a P6 PPM."""
    d = open(path, "rb").read()
    m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+(\d+)\s", d)
    if not m:
        return None
    px = d[m.end():]
    n = min(len(px) // 3, int(m.group(1)) * int(m.group(2)))
    if not n:
        return None
    step, w, b, k = max(1, n // SAMPLES), 0, 0, 0
    for i in range(0, n * 3, 3 * step):
        y = (px[i] * 3 + px[i + 1] * 6 + px[i + 2]) // 10
        k += 1
        w += y >= WHITE
        b += y <= BLACK
    return "white" if w >= SHARE * k else "black" if b >= SHARE * k else None


def grid(path, n=4):
    """M808 (2026-11-11): what a capture shows, as text for the planner, which reads no image: the share of white or
    black pixels in each cell of an n x n grid, row by row ("w" 80% or more white, "b" 80% or more black, "c" content).
    The white scene of the Switch 2 game had content only in the cells of its tutorial box and button hints."""
    d = open(path, "rb").read()
    m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+(\d+)\s", d)
    if not m:
        return None
    w, h, px = int(m.group(1)), int(m.group(2)), d[m.end():]
    rows = []
    for gy in range(n):
        row = ""
        for gx in range(n):
            k = wh = bl = 0
            for y in range(gy * h // n, (gy + 1) * h // n, max(1, h // (n * 12))):
                for x in range(gx * w // n, (gx + 1) * w // n, max(1, w // (n * 12))):
                    i = (y * w + x) * 3
                    if i + 2 >= len(px):
                        continue
                    lum = (px[i] * 3 + px[i + 1] * 6 + px[i + 2]) // 10
                    k += 1
                    wh += lum >= WHITE
                    bl += lum <= BLACK
            row += "w" if k and wh >= SHARE * k else "b" if k and bl >= SHARE * k else "c"
        rows.append(row)
    return "/".join(rows)


def shots(d):
    named = [(int(m.group(1)), f) for f in os.listdir(d) if (m := re.match(r".*_(\d+)\.ppm$", f))]
    return [os.path.join(d, f) for _, f in sorted(named)]


def find(paths):
    """-> (kind, first, last) of the first run of RUN captures of one kind after the first with content, or None."""
    kinds = [kind(p) for p in paths]
    start = next((i for i, k in enumerate(kinds) if k is None), None)
    if start is None:
        return None
    i = start
    while i < len(kinds):
        if kinds[i] is None:
            i += 1
            continue
        j = i
        while j + 1 < len(kinds) and kinds[j + 1] == kinds[i]:
            j += 1
        if j - i + 1 >= RUN:
            return kinds[i], i, j
        i = j + 1
    return None


def main(scan_path, shot_dir):
    d = json.load(open(scan_path))
    if d.get("outcome") not in ("no failure logged", "loading stuck") or not os.path.isdir(shot_dir):   # 2026-11-11: white beats a poll
        return
    paths = shots(shot_dir)
    r = find(paths)
    if not r:
        return
    k, a, b = r
    d["outcome"] = "image wrong"
    d["failure"] = {"kind": "image", "frames": [],
                    "fatal": "image wrong: %d captures in a row almost all %s (%s to %s, of %d), no failure in the log" % (
                        b - a + 1, k, os.path.basename(paths[a]), os.path.basename(paths[b]), len(paths))}
    d["signature"] = "image wrong: almost all %s" % k
    d["image"] = {"kind": k, "first": os.path.basename(paths[a]), "last": os.path.basename(paths[b]), "count": b - a + 1,
                  "grid": grid(paths[(a + b) // 2])}
    json.dump(d, open(scan_path, "w"), ensure_ascii=False)
    print(d["failure"]["fatal"])


def self_test():
    t = tempfile.mkdtemp(prefix="snx-imagem-")

    def ppm(name, rgb, mixed=False):
        px = bytearray()
        for i in range(100):
            px += bytes((120, 60, 200) if mixed and i % 2 else rgb)
        open(os.path.join(t, name), "wb").write(b"P6\n10 10\n255\n" + bytes(px))

    def scene(seq, outcome="no failure logged"):   # seq: a letter for each capture, b black, w white, c content
        for f in os.listdir(t):
            os.remove(os.path.join(t, f))
        for i, c in enumerate(seq):
            ppm("shot_%04d.ppm" % i, {"b": (0, 0, 0), "w": (250, 250, 250), "c": (0, 0, 0)}[c], mixed=c == "c")
        s = os.path.join(t, "scan.json")
        json.dump({"outcome": outcome}, open(s, "w"))
        main(s, t)
        return json.load(open(s))

    boot = scene("bbbbbbbbbbbbcc")             # a black boot of 12, then content
    white = scene("bbcc" + "w" * 10 + "c")     # 10 white after content
    short = scene("cc" + "b" * 9 + "c")        # a fade of 9
    assert scene("cc" + "w" * 10, "loading stuck")["outcome"] == "image wrong", "white beats loading stuck"
    assert scene("cc" + "w" * 10, "hang")["outcome"] == "hang", "a hang stays"
    assert white["image"]["grid"] == "wwww/wwww/wwww/wwww", white["image"]
    print("imagem self-test: boot preto: %s, branco: %s, fade curto: %s" % (
        boot["outcome"], white.get("signature"), short["outcome"]))


if __name__ == "__main__":
    if sys.argv[1:2] == ["--self-test"]:
        self_test()
    else:
        main(sys.argv[1], sys.argv[2])
