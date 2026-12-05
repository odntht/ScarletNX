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
