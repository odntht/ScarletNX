#!/usr/bin/env python3
# pr_relatorio.py RUN TARGET: the report of one pull request test (snx-etapas.sh --pr), from the files of RUN: pr.json,
# scan.json (the base, main), teste.txt and build.txt (step 8), jogo.txt and jogo-com-patch.scan.json (step 10),
# fps-antes.txt and fps-depois.txt, pulado.txt. Writes RUN/RELATORIO.md (Portuguese, for Fernando) and
# RUN/comentario.md (English, a draft for the PR). Nothing goes to GitHub: Fernando reads the draft and posts it.
import json, os, re, sys

run, target = sys.argv[1], sys.argv[2]


def txt(name):
    p = os.path.join(run, name)
    return open(p, errors="replace").read().strip() if os.path.exists(p) else ""


def js(name):
    p = os.path.join(run, name)
    try:
        return json.load(open(p))
    except Exception:
        return {}


pr, a, b = js("pr.json"), js("scan.json"), js("jogo-com-patch.scan.json")
teste, jogo, pulado = txt("teste.txt"), txt("jogo.txt"), txt("pulado.txt")
fa, fb = txt("fps-antes.txt"), txt("fps-depois.txt")
base = re.search(r"base ([0-9a-f]{8})", teste)
base = base.group(1) if base else txt("base-sha.txt")
head = (pr.get("headRefOid") or "")[:8]
plat = {"ios": "an iPhone", "sim": "the iOS simulator", "macos": "macOS", "mini": "Linux"}.get(target, target)
hw = ", ".join(x for x in (a.get("system"), a.get("gpu")) if x)
title = a.get("title") or "the game"


def result(s):
    return (s.get("signature") or s.get("outcome") or "?") if s else "?"


# step 8 in English: the first line of teste.txt is "PASSOU (...)" or "FALHOU (motivo)"
first = teste.split("\n")[0] if teste else ""
if not first:
    build_en = "Not tested: %s." % (pulado or "step 8 did not run")
elif first.startswith("PASSOU"):
    build_en = "The build and the tests pass."
    if "so falhas que ja existem no main" in first:
        build_en += " Some tests fail, but they also fail on main."
elif "nao aplicou" in first:
    om = re.search(r"origin/main ([0-9a-f]{8})", teste)
    if om:
        build_en = "The PR does not apply on main %s or on origin/main %s. It needs a rebase." % (base, om.group(1))
    else:
        build_en = "The PR does not apply on main %s. It needs a rebase." % base
elif "build falhou" in first or "build da main falhou" in first:
    err = re.search(r"^.*error:.*$", txt("build.txt"), re.M)
    build_en = "The %s build fails%s" % ({"mini": "Linux"}.get(target, "macOS"), ": `%s`" % err.group(0).strip()[:200] if err else ".")
elif "quebrou" in first:
    build_en = "These tests fail with the PR and pass on main:%s" % first.split("quebrou:", 1)[1].rstrip(")")
else:
    build_en = "The test did not finish on this machine. Do not post this comment: see RELATORIO.md."

verdict = jogo.split("\n")[0] if jogo else ""
word = verdict.split(":")[0]
game_en = {
    "MELHOROU": "The game does better with the PR.",
    "PIOROU": "The game does worse with the PR.",
    "IGUAL": "No change in the game.",
    "MUDOU": "The game changed with the PR, but not clearly for the better.",
    "REJEITADO": "The verdict script rejected the run.",
    "ESCONDE": "The warning line is gone, but its cause seems to stay.",
}.get(word, "")
# M102: 3 runs on each side, and a failure in only some of them gives no verdict
_n = re.search(r"main (\d+)/(\d+), PR (\d+)/(\d+) runs", verdict)
if word == "INCERTO":
    game_en = "Not clear. The failure is intermittent on this machine (%s)." % (
        "it shows in %s of %s runs on main and %s of %s with the PR" % _n.groups() if _n else "the runs do not agree")
elif _n and game_en:
    game_en += " (The failure shows in %s of %s runs on main and %s of %s with the PR.)" % _n.groups()

en = ["Tested on %s%s with %s, PR head `%s` on main `%s`, from the start of the game." % (
    plat, " (%s)" % hw if hw else "", title, head or "?", base or "?"), "", "- Build and ctest: %s" % build_en]
if pulado and first.startswith("PASSOU") and not pulado.startswith("o PR nao muda codigo"):
    en.append("- Game: not run (%s)." % {"o PR muda o SNX_ABI": "the PR changes SNX_ABI, so the game code needs a recompile"}.get(
        pulado.split(",")[0], pulado))
if b:
    # veredito.py says "o fps nao compara" when one run has less than half the seconds of game of the other
    nofps = "o fps nao compara" in verdict
    # with 3 runs on each side (M102) the scan and the fps are of the first run only: say so, or a clean first run
    # reads as the result when 2 of 3 runs failed (pr1141, 2026-11-04)
    first_of = ", run 1 of %s" % _n.group(2) if _n else ""
    en += ["- Before (main)%s: %s%s." % (first_of, result(a), ", %s fps" % fa if fa and not nofps else ""),
           "- With the PR%s: %s%s." % (", run 1 of %s" % _n.group(4) if _n else "", result(b),
                                       ", %s fps" % fb if fb and not nofps else "")]
    if game_en:
        en.append("- Result: %s" % game_en)
# mini-pr.sh: the patch fails on the wt-main but applies on origin/main, so the PR has no fault and gets no comment
atras = "a wt-main do Mac esta atras" in pulado
if not atras:
    open(os.path.join(run, "comentario.md"), "w").write("\n".join(en) + "\n")

pt = ["# PR #%s: %s" % (pr.get("number", "?"), pr.get("title", "?")), "",
      "- autor: %s, %s" % ((pr.get("author") or {}).get("login", "?"), pr.get("url", "")),
      "- plataforma: %s (%s), jogo: %s" % (target, hw or "?", title),
      "- PR `%s` sobre a main `%s`" % (head or "?", base or "?"),
      "- etapa 8 (build e ctest): %s" % (first or "nao rodou")]
if pulado:
    pt.append("- ficou de fora: %s" % pulado)
regras = txt("regras.txt")
if regras and regras != "OK":
    pt.append("- regras.py (so aviso num PR): %s" % regras.replace("\n", "; ")[:300])
if b:
    pt += ["- antes (main): %s, %s fps" % (result(a), fa or "?"),
           "- com o PR: %s, %s fps" % (result(b), fb or "?"),
           "- veredito: %s" % verdict]
if atras:
    pt += ["", "Sem comentario: a wt-main esta atras da origin/main, e o PR nao conta como testado."]
else:
    pt += ["", "Rascunho do comentario (comentario.md). Leia antes de postar:", "", "```", *en, "```"]
open(os.path.join(run, "RELATORIO.md"), "w").write("\n".join(pt) + "\n")
print(verdict or first or pulado)
