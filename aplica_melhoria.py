#!/usr/bin/env python3
# aplica_melhoria.py MELHORIAS_MD [--escolhe] [--id N] [--categoria X] [--pula N,...]: after melhorias.py, the pipeline implements one open entry by itself
# (Fernando, 2026-11-02: "deixa o script mesmo implementar as melhorias"). It takes the oldest open entry, asks a model
# for a unified diff of the files that the entry names, applies it, checks the syntax, runs testa-pipeline.sh, and
# commits only when every case passes. Otherwise it restores the files and counts the try in the entry: after 2 tries
# the entry waits for a person. An entry whose idea starts with "decidir" is a decision of Fernando, never a patch.
# --escolhe: print the entry that a run would take, and change nothing (for testa-pipeline.sh).
# --categoria X: only the entries of category X (iOS, MacOS, SW2, Simulador, Mini, Script; categoria.py).
# --id N: take entry MN (open, not a decision, with files), also after 2 tries (option 8 of the menu, 2026-11-06).
# An entry with more than 3 files is split into entries of 1 to 3 files, and the run ends there (divide, 2026-11-13).
# --pula N,N...: do not take these entries (melhorias-todas.sh: their files have changes of another session).
# When the model answers that the change belongs in other files of the folder (MOVE:), the entry gets those files and
# the model is asked again with them (M124). Before, 7 entries of 2026-11-06 were discarded for that reason.
# One run at a time: testes/.aplica-melhoria.lock (a round and option 8 can start it together).
# The patch and the review: the order of the other steps (Fernando, 2026-11-06, oc.em_cascata). First the free online
# models of opencode, then LOCAL, with only the text of the files. Claude is the last one (Sonnet, then Opus, oc.CLAUDE),
# with its tools in the folder.
# Before 2026-11-06 only Opus answered (Fernando, 2026-11-04: "sempre o Opus").
# A SKIP or a MOVE comes only from Claude: from the other models it is no answer, and the next model answers.
# Env: SNX_MELHORIA_PATCH (a diff file in place of the model),
# SNX_MELHORIA_RESPOSTA (a file with the blocks of an answer, in place of the model).
# Worker mode (melhorias-paralelo.sh, plan melhorias-3workers, 2026-11-13): SNX_MELHORIA_WORKER names the worker, and this
# file runs in its git worktree. SNX_MELHORIA_MAIN is the main tree, with the claims (testes/claims). The pick takes only
# an entry whose files no other worker holds. Its commit goes to the main tree by a fast-forward, one worker at a time
# (testes/.melhorias-integra.lock), and only after testa-pipeline.sh passed on top of the main tree of that moment.
# Then the list of the main tree gets its commit there.
# The judge (the automatic-session plan, part C, decision D3 of 2026-11-15): the GATE files, this file, a .md file and a
# file outside logcls (FORA_OK) change only by a patch of Claude (juiz_ok). Such an entry goes to Claude directly, and
# Sonnet reviews a judge change of Opus, Opus one of Sonnet. A change to testa-pipeline.sh also runs the cases of the
# base commit (testes_antigos). Env: SNX_MELHORIA_QUEM, the model of SNX_MELHORIA_RESPOSTA (the self-test).
# Prints one line, which the caller puts in the round report. It never stops the round.
import contextlib, fcntl, glob, hashlib, os, re, shutil, signal, subprocess, sys, tempfile, time, traceback

HERE = os.path.dirname(os.path.abspath(__file__))
LOCAL = os.environ.get("SNX_MELHORIA_LOCAL", "qwen3.8:27b")
sys.path.insert(0, HERE)
import arquiva_melhorias  # noqa: E402
# M1039: "aplica_melhoria.py --escolhe" took the option as the list and made the lock "--escolhe.lock" in the cwd
if len(sys.argv) < 2 or sys.argv[1].startswith("-") or not os.path.isfile(sys.argv[1]):
    sys.exit("uso: aplica_melhoria.py MELHORIAS_MD [--escolhe] [--id N] [--categoria X] [--pula N,...]")
md = os.path.abspath(sys.argv[1])
only_pick = "--escolhe" in sys.argv[2:]
_ida = sys.argv.index("--id") if "--id" in sys.argv else -1
only_id = int(sys.argv[_ida + 1].lstrip("Mm")) if _ida > 0 and len(sys.argv) > _ida + 1 else None
_ica = sys.argv.index("--categoria") if "--categoria" in sys.argv else -1
only_cat = sys.argv[_ica + 1].lower() if _ica > 0 and len(sys.argv) > _ica + 1 else None
_ipu = sys.argv.index("--pula") if "--pula" in sys.argv else -1
pula = {int(x.lstrip("Mm")) for x in sys.argv[_ipu + 1].split(",") if x} if _ipu > 0 and len(sys.argv) > _ipu + 1 else set()
MAX_TRIES = 2
MAX_TRIES_CASO = 3   # Fernando, 2026-11-20: an entry whose last try failed on the new case (step 4) gets one try more
CASO_FALHOU = re.compile(r"a ultima: .*(o caso nao tem a forma|caso novo)")


# M1255: o resto do aplicador esta em aplica/parte-NN.py. Cada parte roda aqui no mesmo namespace,
# entao as variaveis globais e o 'global BASE' funcionam como antes.
for _parte in sorted(glob.glob(os.path.join(HERE, "aplica", "parte-*.py"))):
    with open(_parte, encoding="utf-8") as _f:
        exec(compile(_f.read(), _parte, "exec"), globals())

def main():
    global BASE
    os.makedirs(os.path.join(HERE, "testes"), exist_ok=True)
    # not in the test modes: testa-pipeline.sh runs inside an application (checks), and its cases call this file again
    if not (only_pick or os.environ.get("SNX_MELHORIA_RESPOSTA") or os.environ.get("SNX_MELHORIA_PATCH")):
        one = open(os.path.join(HERE, "testes", ".aplica-melhoria.lock"), "w")
        try:
            fcntl.flock(one, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            print("aplica_melhoria: outra aplicacao de melhoria roda agora, fica para depois")
            return
        # Fernando, 2026-11-13: an entry that went to MELHORIAS-DECIDIR.md comes back with its recommended approach
        # (decidir.auto), so that no entry waits for a choice that a model can make. Not in the test modes
        if not (os.environ.get("SNX_MELHORIA_DIVISAO") or EXTERNA or EXTERNA_PROMPT):
            import decidir
            decidir.auto(md)   # it prints each entry on stderr
    with open(md + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        lines = open(md, encoding="utf-8").read().split("\n")
        # plan part C, item 9: a file outside logcls that is read-only stays, and the entry gets a falta: line, once
        faltas = [x for x in parse(lines) if x["estado"] == "aberta" and not x.get("falta") and so_leitura(x)]
        for x in reversed(faltas):
            k = x["at"] + 1
            while k < len(lines) and lines[k].startswith("  - "):
                k += 1
            lines.insert(k, "  - falta: %s is read-only" % ", ".join(so_leitura(x)))
        if faltas and not only_pick:
            write(lines)
            lines = open(md, encoding="utf-8").read().split("\n")
        # an open entry with only files that Fernando opens is never picked: it goes to decidir now (para_decidir)
        if (EXTERNA or EXTERNA_PROMPT) and only_id is not None and not any(x["id"] == only_id for x in parse(lines)):
            lines = de_volta_do_decidir(lines, only_id)
        travadas = [x for x in parse(lines) if x["estado"] == "aberta" and para_decidir(x, None)
                    and not ((EXTERNA or EXTERNA_PROMPT) and x["id"] == only_id)]
        if travadas and not only_pick:
            for x in travadas:
                lines[x["at"]] = re.sub(r"\*\*, aberta: ", "**, aberta: decidir (%s): " % para_decidir(x, None), lines[x["at"]], count=1)
                print("aplica_melhoria: M%03d vai para o Decidir melhorias (%s)" % (x["id"], para_decidir(x, None)))
            write(lines)
            arquiva_melhorias.arquiva(md, travado=True)
            lines = open(md, encoding="utf-8").read().split("\n")
        e, tries = pick(parse(lines))   # under the lock of the list: the pick and the claim of a worker are atomic
    if not e:
        print("aplica_melhoria: nenhuma entrada aberta para o pipeline")
        return
    TRIES[0] = tries
    files = files_of(e)
    if only_pick:
        print("M%03d %s" % (e["id"], " ".join(valid_files(e.get("arquivo", ""), None) if e.get("dividir") else files)))
        return
    if EXTERNA or EXTERNA_PROMPT:
        recusa = externa_recusa(e, files)
        if recusa:
            print("aplica_melhoria: M%03d: %s" % (e["id"], recusa))
            return
        tries = int((re.match(r"(\d+)", e.get("externa", "0")) or ["", "0"])[1])
        TRIES[0] = tries
    if e.get("dividir"):
        parts, who = divide(e)
        with integra():
            novos = split_entry(e, parts, who)
            if novos:
                commit_lista("melhorias: M%03d dividida em %d partes" % (e["id"], len(novos)))
        print("aplica_melhoria: M%03d dividida em %s (mais de 3 arquivos, divisao de %s)" % (
            e["id"], ", ".join("M%03d" % n for n in novos) or "nada, ja nao estava aberta", who))
        return
    if WORKER:   # the worktree of a worker starts each entry at the HEAD of the main tree
        BASE = git("rev-parse", "HEAD", d=MAIN).stdout.strip()
        git("reset", "-q", "--hard", BASE)
    # testes-pipeline too (M367): a failed try sets it back with checkout, and that took the work of a person
    if git("status", "--porcelain", "--", *files, "testes-pipeline").stdout.strip():
        print("aplica_melhoria: M%03d: %s tem mudancas sem commit, fica para depois" % (e["id"], " ".join(files)))
        return
    caso = caso_de(e)
    com_caso = lambda fs: fs + [caso] if caso else fs   # not in claim: one file for each entry, no other worker writes it
    if EXTERNA_PROMPT:
        os.makedirs(externa_dir(e["id"]), exist_ok=True)
    if EXTERNA:
        bp = os.path.join(externa_dir(e["id"]), "base.txt")
        if not os.path.exists(bp) or open(bp, encoding="utf-8").read() != externa_base(e, com_caso(files)):
            print("aplica_melhoria: M%03d: os arquivos mudaram, gere outro prompt" % e["id"])
            return
    LIMPA[:] = com_caso(files)
    try:
        try:
            # M124: the right files, then the model again with them. 2026-11-13 (Fernando): up to MAX_MOVES places in one
            # try, while each one is new. Before, the second MOVE ended the try: the cut to 3 files took etapas/medir.sh
            # out of the first MOVE of M967, and the second MOVE asked for it again
            vistos = [files]
            while True:
                try:
                    diff = diff_of(e, com_caso(files))
                    break
                except Move as mv:
                    novos = valid_files(str(mv), None)   # a GATE file too since 2026-11-15: juiz_ok protects it
                    if not novos or (novos == files and len(vistos) == 1):
                        raise RuntimeError("o modelo apontou outro lugar que nao existe aqui: %s" % str(mv)[:120])
                    if novos in vistos:
                        raise Move("o modelo apontou de novo um lugar que ja veio: %s" % " ".join(novos))
                    if len(vistos) > MAX_MOVES:
                        raise Move("o modelo apontou outro lugar %d vezes: %s" % (len(vistos), " ".join(novos)))
                    if len(novos) > 3:   # the next pick splits the entry (divide), and this try does not count
                        desfaz()
                        save_files(e["id"], e["ideia"], novos)
                        print("aplica_melhoria: M%03d: o lugar certo tem %d arquivos (%s), a proxima vez divide a entrada"
                              % (e["id"], len(novos), " ".join(novos)))
                        return
                    if git("status", "--porcelain", "--", *novos).stdout.strip():
                        raise RuntimeError("o lugar certo (%s) tem mudancas sem commit" % " ".join(novos))
                    if not claim(novos):
                        raise Busy("o lugar certo (%s) esta com outro worker" % " ".join(novos))
                    LIMPA.extend(novos)
                    save_files(e["id"], e["ideia"], novos)
                    e["arquivo"] = ", ".join(novos)
                    print("aplica_melhoria: M%03d: o lugar certo e %s, e nao %s" % (e["id"], " ".join(novos), " ".join(files)), flush=True)
                    files = novos
                    vistos.append(novos)
        except ValueError as ex:   # a block that does not apply: one more try with the reason
            diff = diff_of(e, com_caso(files), str(ex))
        # plan part C, item 3 (decision D3): only a patch of Claude changes the judge, a .md file or a file outside
        # logcls. Another model's patch goes once more to the ladder, with Claude directly
        if not juiz_ok(diff, QUEM[0]):
            print("# aplica_melhoria: o juiz so muda pelo Claude, e o patch veio de %s: pergunta o Claude" % QUEM[0],
                  file=sys.stderr)
            diff = diff_of(e, com_caso(files), claude=True)
            if not juiz_ok(diff, QUEM[0]):
                raise RuntimeError("o juiz so muda pelo Claude (o patch veio de %s)" % QUEM[0])
    except Move as ex:
        why = str(ex)[:160] if str(ex).startswith("o modelo apontou") else "o modelo apontou outro lugar: %s" % str(ex)[:120]
        save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, why), e["ideia"])
        desfaz()
        print("aplica_melhoria: M%03d: sem patch, %s" % (e["id"], why))
        return
    except Need as ex:   # the entry stays open, and a new entry of high priority asks for what the model lacks
        desfaz()
        n = need_entry(e, str(ex))
        if isinstance(n, str):   # need:MX went out: MX waits for Fernando (para_decidir reads "decisao:")
            save(e["id"], None, "%d (a ultima: decisao: a need:M%03d saiu, %s)" % (tries + 1, e["id"], n), e["ideia"])
            print("aplica_melhoria: M%03d: vai para decidir, a need:M%03d saiu: %s" % (e["id"], e["id"], n))
            return
        save(e["id"], None, "%d (a ultima: o modelo precisa de: %s%s)" % (tries + 1, str(ex)[:120],
                                                                       ", M%d aberta" % n if n else ""), e["ideia"])
        print("aplica_melhoria: M%03d: fica aberta, o pipeline precisa de: %s%s" % (e["id"], ex, " (M%d)" % n if n else ""))
        return
    except Busy as ex:
        desfaz()
        print("aplica_melhoria: M%03d: %s, fica para outra passada" % (e["id"], ex))
        return
    except Prompt as ex:
        desfaz()
        open(os.path.join(externa_dir(e["id"]), "base.txt"), "w", encoding="utf-8").write(externa_base(e, com_caso(files)))
        print("aplica_melhoria: M%03d: prompt em %s" % (e["id"], ex))
        return
    except Externa as ex:
        desfaz()
        print("aplica_melhoria: M%03d: a IA externa respondeu: %s" % (e["id"], ex))
        return
    except Done as ex:   # M1041: an old entry whose change is already in the code, with the place as its proof
        desfaz()
        with integra():
            save(e["id"], "descartada", "pelo pipeline, o codigo ja faz o que ela pede: %s" % ex, e["ideia"])
            commit_lista("melhorias: M%03d descartada, o codigo ja faz" % e["id"])
        print("aplica_melhoria: M%03d: descartada, o codigo ja faz o que ela pede: %s" % (e["id"], ex))
        return
    except Skip as ex:   # a person can open the entry again with a clearer change
        desfaz()
        if not QUEM[0].startswith("claude/"):   # Fernando, 2026-11-20: a SKIP counts only from Claude. With Claude off,
            # 79 entries in one night went out on "file not found" from free models that did not read the file. As a
            # try, it still went out after 2 decisions (M1194). So no try counts: the next pass asks again
            print("aplica_melhoria: M%03d: SKIP de %s, que nao e o Claude (%s), fica para outra passada" % (
                e["id"], QUEM[0] or "?", str(ex)[:120]))
            return
        if e.get("decisao"):   # 2026-11-16: 16 entries with a good idea went out as vague. With the approach of
            # Fernando, a SKIP is one try, and the entry stays open with the reason for the next try
            save(e["id"], None, "%d (a ultima: SKIP com a abordagem do Fernando: %s)" % (tries + 1, str(ex)[:120]), e["ideia"])
            print("aplica_melhoria: M%03d: fica aberta, SKIP com a abordagem do Fernando: %s" % (e["id"], ex))
            return
        with integra():
            save(e["id"], "descartada", "pelo pipeline, o modelo nao achou como mudar sem adivinhar: %s" % ex, e["ideia"])
            commit_lista("melhorias: M%03d descartada pelo modelo" % e["id"])
        print("aplica_melhoria: M%03d: descartada pelo modelo, %s" % (e["id"], ex))
        return
    except Exception as ex:
        if sem_cota():   # plan part C, item 10: no answer for the Claude limit is not a try of the entry
            desfaz()
            print("aplica_melhoria: M%03d: o Claude esta sem cota (%s), fica para outra passada" % (e["id"], sem_cota()))
            return
        fim = sem_modelo_com_cota()
        if fim:   # M1265: no provider has quota, so the try is not the fault of the entry; melhorias-todas.sh stops
            desfaz()
            print("aplica_melhoria: M%03d: parar a passada: %s" % (e["id"], fim))
            return
        why = " ".join(str(ex).split())[:160]
        save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, why), e["ideia"])
        desfaz()
        print("aplica_melhoria: M%03d: sem patch, %s" % (e["id"], why))
        return
    pf = os.path.join(tempfile.mkdtemp(prefix="snx-melhoria-"), "m.diff")
    open(pf, "w", encoding="utf-8").write(diff)
    # a diff of a model often has a context line that is not exact (2026-11-03, M032): less context, then one more try
    # of the model with the error of git
    ctx = []
    if git("apply", "--check", "--recount", pf).returncode:
        ctx = ["-C1"]
        err = git("apply", "--check", "--recount", *ctx, pf).stderr.strip()
        if err and not os.environ.get("SNX_MELHORIA_PATCH"):
            try:
                diff = diff_of(e, com_caso(files), err)
                open(pf, "w", encoding="utf-8").write(diff)
                ctx = [] if not git("apply", "--check", "--recount", pf).returncode else ["-C1"]
            except Exception:
                pass
    # the files outside logcls (plan part C, item 9) are in BODIES only, with their absolute path
    fora_t = [f for f in BODIES if os.path.isabs(f)]
    touched = [l[6:].strip() for l in diff.split("\n") if l.startswith("+++ b/")] + fora_t
    why, cota = None, ""
    if not touched or any(t not in com_caso(files) for t in touched):
        why = "o patch muda arquivos fora da entrada (%s)" % " ".join(touched)[:120]
    elif caso and caso not in touched:   # plan autonomia, step 4: the test first
        why = "o patch nao tem o caso novo (%s)" % caso
    elif caso and len(touched) < 2:
        why = "o patch so tem o caso novo, sem a mudanca"
    elif not juiz_ok(diff, QUEM[0]):   # also after the second answer for git apply, above
        why = "o juiz so muda pelo Claude (o patch veio de %s)" % QUEM[0]
    elif "testa-pipeline.sh" in touched and len(touched) > 1:   # M368: the patch cannot change the test that judges it
        why = "o patch muda o testa-pipeline.sh junto com outro arquivo (%s)" % " ".join(touched)[:120]
    elif git("apply", "--check", "--recount", *ctx, pf).returncode and not BODIES:
        why = "o patch nao aplica: %s" % git("apply", "--check", "--recount", *ctx, pf).stderr.strip()[:140]
    else:
        for f in fora_t:   # a copy first, which the undo puts back and a commit keeps (<file>.antes-MNNN)
            COPIAS[f] = "%s.antes-M%03d" % (f, e["id"])
            shutil.copy2(f, COPIAS[f])
            open(f, "w", encoding="utf-8").write(BODIES[f])
        if git("apply", "--check", "--recount", *ctx, pf).returncode:
            for f, body in BODIES.items():   # the blocks applied in memory: their text goes in, the checks decide
                if not os.path.isabs(f):
                    open(os.path.join(HERE, f), "w", encoding="utf-8").write(body)
        else:
            git("apply", "--recount", *ctx, pf)
        why = (confere_caso(caso, e) if caso else None) or checks(touched)
        # an entry can name the self-test cases that it changes ("  - esperados: cruzado"), and only a person or a
        # Claude Code session writes that field: then the expected results of those cases, and of no other, follow the
        # change (2026-11-03: M055 made the case cruzado right, and the old expected result undid it)
        allowed = [c for c in re.split(r"[,\s]+", e.get("esperados", "")) if c]
        # M368 (2026-11-07): no more "new section" rule. A patch to testa-pipeline.sh alone changed its own judge
        if why and why.startswith("testa-pipeline") and allowed:
            subprocess.run([os.path.join(HERE, "testa-pipeline.sh"), "--atualiza"], capture_output=True, text=True,
                           timeout=900)
            moved = [x for x in git("diff", "--name-only", "--", "testes-pipeline").stdout.split() if x]
            if moved and all(any(c in x for c in allowed) for x in moved):
                why = checks(touched)
                touched += moved
            else:
                git("checkout", "--", "testes-pipeline")
                why = "testa-pipeline: mudou o esperado de casos fora de esperados: %s" % " ".join(moved)[:120]
        if not why and not os.environ.get("SNX_MELHORIA_RESPOSTA") and not os.environ.get("SNX_MELHORIA_PATCH"):
            why = review(e, touched)
            cota = why == "revisao: sem resposta do revisor" and sem_cota()
        if why:
            for t in touched:   # M837: a new probe has no HEAD version. Also a new case (step 4)
                if novo(t) and os.path.isfile(os.path.join(HERE, t)):
                    os.remove(os.path.join(HERE, t))
            git("checkout", "--", *[t for t in touched if not t.startswith("testes-pipeline") and git("ls-files", "--", t).stdout.strip()])
            git("checkout", "--", "testes-pipeline")   # the files had no change before the patch (checked above)
            devolve_fora()
    if why and EXTERNA and why.startswith("revisao: sem resposta"):   # R7: no try, the same answer runs again later
        print("aplica_melhoria: M%03d: nenhum revisor respondeu, rode a mesma resposta de novo depois" % e["id"])
        return
    if why and cota:   # plan part C, item 10: no review for the Claude limit is not a try of the entry
        print("aplica_melhoria: M%03d: o Claude esta sem cota (%s), fica para outra passada" % (e["id"], cota))
        return
    if why:
        why = " ".join(why.split())   # one line in MELHORIAS.md
        save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, why), e["ideia"])
        print("aplica_melhoria: M%03d: desfeito, %s" % (e["id"], why))
        return
    dentro = [t for t in touched if not os.path.isabs(t)]   # git has only the files of logcls
    if dentro:
        git("add", "--", *dentro)
        c = git("commit", "-q", "-m", "melhorias: M%03d by %s, %s" % (e["id"], autor(), e["ideia"][:70]), "--", *dentro)
        if c.returncode:
            git("reset", "-q", "--", *dentro)
            git("checkout", "--", *dentro)
            devolve_fora()
            print("aplica_melhoria: M%03d: o commit falhou (%s), desfeito" % (e["id"], c.stderr.strip()[:120]))
            return
    copias = dict(COPIAS)
    COPIAS.clear()   # the change stays: the copies stay too, and the undo of an error below does not take them
    with integra():
        falha = no_main(dentro) if WORKER and dentro else None
        if falha:
            COPIAS.update(copias)   # the change did not reach the main tree: each file outside logcls gets its old text back
            devolve_fora()
            kind, why = falha
            if kind == "tentativa":
                save(e["id"], None, "%d (a ultima: %s)" % (tries + 1, " ".join(why.split())), e["ideia"])
                print("aplica_melhoria: M%03d: desfeito, %s" % (e["id"], why))
            elif kind == "passada":
                print("aplica_melhoria: M%03d: %s, fica para outra passada" % (e["id"], why))
            else:
                print("aplica_melhoria: M%03d: o commit falhou (%s), desfeito" % (e["id"], why))
            return
        h = git("log", "-1", "--format=%h").stdout.strip() if dentro else "nenhum"   # worker mode: as the main tree has it
        docs = doc_entries(e, h)
        save(e["id"], "feita", "commit %s, %s%s" % (h, "por " + QUEM[0] if EXTERNA else "pelo pipeline", "".join(", fora do logcls: %s (a copia: %s)" % (f, c)
                                                                       for f, c in copias.items())), e["ideia"])
        commit_lista("melhorias: M%03d feita (%s)" % (e["id"], h))
    print("aplica_melhoria: M%03d feita %s, commit %s (%s)%s" % (e["id"], "por " + QUEM[0] if EXTERNA else "pelo pipeline", h, " ".join(touched),
          "".join(", doc desatualizada: M%03d" % i for i in docs)))


# 2026-11-08: a closed Terminal window (SIGHUP) killed a try with no undo, and left the patch of M174 in
# lib/experimentos.sh. As an exception, the signal goes through desfaz() below
def _sinal(n, _frame):
    raise SystemExit(128 + n)


for _s in (signal.SIGHUP, signal.SIGTERM):
    signal.signal(_s, _sinal)
try:
    main()
except BaseException as ex:   # also a timeout of checks() and a Ctrl+C (M364)
    desfaz()
    if isinstance(ex, KeyboardInterrupt):   # a Ctrl+C: one line, not a traceback (2026-11-08)
        print("aplica_melhoria: parado com Ctrl+C, o patch foi desfeito")
        sys.exit(130)
    if not isinstance(ex, Exception):
        raise
    # M1263: the file and the line of the error, so that the next "embedded null byte" names its call
    _tb = traceback.extract_tb(ex.__traceback__)
    print("aplica_melhoria: erro: %s%s" % (str(ex)[:200], " (%s:%d)" % (os.path.basename(_tb[-1].filename), _tb[-1].lineno)
                                             if _tb else ""))
