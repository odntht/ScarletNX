# caso fila: kanban-fila.sh (plano kanban-fila, revisao 2, 2026-11-23) num repositorio de rascunho, com um agy falso
# (SNX_AGY_BIN) que implementa com um commit, ou nao, e revisa com OK ou PROBLEM, ou responde sem cota
casos=$((casos + 1))
TM="kanban-fila: o teste do main (H), uns 4 min..."   # confere_main of each new draft repo
(   unset SNX_CLAUDE SNX_TESTA_LIMPO
    export GIT_CONFIG_GLOBAL=/dev/null SNX_AGY=1 SNX_AGY_MAX_DIA=60
    F=$OUT/fila; rm -rf "$F"; mkdir -p "$F"
    cat > "$F/agy" <<AGY
#!/bin/sh
printf '%s\n' "\$*" >> "$F/argv"
case "\$2" in
  Implement*)
    case "\$FAKE_IMPL" in
      cota) echo '{"status":"ERROR","response":"","error":"quota exhausted"}'; exit 1 ;;
      ok) echo x > x.txt; git add x.txt; git commit -q -m "[M10] x" ;;
      meio) echo x > x.txt; git add x.txt; git commit -q -m "[M10] x"; echo "- **M11**, aberta: nova" >> "\$FAKE_R/MELHORIAS.md" ;;
      main) echo y > "\$FAKE_R/y.txt"; git -C "\$FAKE_R" add y.txt; git -C "\$FAKE_R" commit -q -m "[M99] y" ;;
    esac
    echo '{"status":"SUCCESS","response":"feito"}' ;;
  Review*) [ "\$FAKE_REV" = login ] && { echo "Waiting for authentication (timeout 60s)... Error: authentication timed out." >&2; exit 1; }
    echo "{\"status\":\"SUCCESS\",\"response\":\"\$FAKE_REV\"}" ;;
esac
AGY
    chmod +x "$F/agy"
    novo() {   # novo NAME: a draft repo with the queue files and one entry, M10 (1 file, so a Flash card)
        R=$F/$1; mkdir -p "$R/lib" "$R/testes-pipeline" "$R/rodadas"   # rodadas: faz_worktree links it (2026-11-24)
        # each .py of the repo: a card that adds a module to oc.py must not have to edit this case (M1272, 2026-11-24)
        cp "$HERE"/*.py "$HERE/kanban-fila.sh" "$HERE/TAREFA.md" "$HERE/REVISAO.md" "$R/"
        cp "$HERE/lib/worktree.sh" "$R/lib/"
        printf '#!/bin/sh\nexit 0\n' > "$R/testa-pipeline.sh"; chmod +x "$R/testa-pipeline.sh"
        printf '# x\n\n- **M10**, aberta: fazer x\n  - arquivo: x.txt\n  - prioridade: 8\n  - categoria: Script\n' > "$R/MELHORIAS.md"
        printf 'rodadas/\nKANBAN.md\n.worktrees/\ntestes/\n__pycache__/\noc-chamadas.tsv\ncota-esgotada.tsv\n' > "$R/.gitignore"
        git -C "$R" init -q -b main; git -C "$R" config user.name t; git -C "$R" config user.email t@t
        git -C "$R" add -A; git -C "$R" commit -q -m base
    }
    roda() {   # roda NAME IMPL REV: the queue on one card, with the hashes and the times out of the lines
        FAKE_R=$R FAKE_IMPL=$2 FAKE_REV=$3 SNX_AGY_BIN=$F/agy SNX_OC_CHAMADAS=$R/ch.tsv SNX_OC_ESGOTADOS=$R/esg.tsv \
            "$R/kanban-fila.sh" --cards 1 2>&1 | sed -E 's/^[0-9]{2}:[0-9]{2} //; s/[0-9a-f]{7,}/H/g; s/-[0-9]{6}/-T/g; s/20[0-9]{2}-[0-9]{2}-[0-9]{2}/D/g'
    }
    novo ok; echo "== ok"; roda ok ok OK
    echo "x no main: $(git -C "$R" show main:x.txt 2>&1)"; grep -o '\*\*M10\*\*, feita ([^)]*)' "$R/MELHORIAS-FEITAS.md" | sed -E 's/[0-9a-f]{7,}/H/'
    echo "branches fila: $(git -C "$R" branch --list 'fila/*' | wc -l | tr -d ' ')"
    echo "argv implementa: $(grep -c -- '--model gemini-3.8-flash-low --mode auto.*trustedWorkspaces.*--add-dir' "$F/argv")"
    echo "argv revisao: $(grep -c -- '^-p Review.*--model claude-sonnet-5-5-medium' "$F/argv")"
    echo "chamadas: $(cut -f3,5 "$R/ch.tsv" | tr '\n\t' '; ')"
    novo problema; echo "== problema"; roda problema ok PROBLEM
    grep '^  - tentativas' "$R/MELHORIAS.md" | sed -E 's/20[0-9]{2}-[0-9]{2}-[0-9]{2}/D/'
    echo "x no main: $(git -C "$R" show main:x.txt 2>/dev/null || echo nao); branch guardada: $(git -C "$R" branch --list 'fila/*' | wc -l | tr -d ' ')"
    novo semcommit; echo "== sem commit"; roda semcommit nada OK
    novo main; echo "== commit no main"; roda main main OK; grep -c tentativas "$R/MELHORIAS.md"
    novo cota; echo "== cota"; roda cota cota OK; echo "tentativas: $(grep -c tentativas "$R/MELHORIAS.md"), esgotado: $(cut -f2 "$R/esg.tsv")"
    novo trava; echo "== trava"; mkdir -p "$R/testes"
    ( exec 8> "$R/testes/.melhorias-paralelo.lock"; python3 -I -c 'import fcntl; fcntl.flock(8, fcntl.LOCK_EX)'; roda trava ok OK )
    novo task; echo "== task aberta"; mkdir -p "$R/.worktrees/task/t1"; roda task ok OK
    novo reusa; echo "== reusa"; git -C "$R" branch fila/M10-Flash-000000; git -C "$R" checkout -q fila/M10-Flash-000000
    echo x > "$R/x.txt"; git -C "$R" add x.txt; git -C "$R" commit -q -m "[M10] x"; git -C "$R" checkout -q main
    : > "$F/argv"; roda reusa nada OK; echo "implementou: $(grep -c '^-p Implement' "$F/argv"), x no main: $(git -C "$R" show main:x.txt)"
    novo login; echo "== login"; roda login ok login; echo "tentativas: $(grep -c tentativas "$R/MELHORIAS.md")"
    novo lista; echo "== lista suja"; echo "- **M11**, aberta: nova" >> "$R/MELHORIAS.md"; roda lista ok OK | sed -n 1p
    echo "commit da lista: $(git -C "$R" log --format=%s | grep -c 'antes da fila')"
    novo meio; echo "== lista no meio"; roda meio meio OK | grep -E 'feita|falhou'; echo "M11 na lista: $(grep -c 'M11' "$R/MELHORIAS.md")"
    novo volta; echo "== volta"; echo z > "$R/z.txt"; git -C "$R" add z.txt; git -C "$R" commit -q -m "[M10] z"; roda volta nada OK
    echo "worktrees: $(git -C "$R" worktree list | wc -l | tr -d ' ')"
) > "$OUT/fila.txt" 2>&1
printf '%s\n' "== ok" "$TM" "kanban-fila: M10 com gemini-3.8-flash-low (revisao claude-sonnet-5-5-medium), branch fila/M10-Flash-T" \
    "kanban-fila: M10 feita: H" "kanban-fila: fim: 1 de 1 card(s) feito(s)" "x no main: x" \
    "**M10**, feita (commit H, kanban-fila, gemini-3.8-flash-low, revisao claude-sonnet-5-5-medium)" "branches fila: 0" \
    "argv implementa: 1" "argv revisao: 1" "chamadas: agy/gemini-3.8-flash-low ok;agy/claude-sonnet-5-5-medium ok;" \
    "== problema" "$TM" "kanban-fila: M10 com gemini-3.8-flash-low (revisao claude-sonnet-5-5-medium), branch fila/M10-Flash-T" \
    "kanban-fila: M10 falhou: revisao (claude-sonnet-5-5-medium): PROBLEM" "kanban-fila: fim: 0 de 1 card(s) feito(s)" \
    "  - tentativas: 1 (a ultima: kanban-fila D revisao (claude-sonnet-5-5-medium): PROBLEM)" "x no main: nao; branch guardada: 1" \
    "== sem commit" "$TM" "kanban-fila: M10 com gemini-3.8-flash-low (revisao claude-sonnet-5-5-medium), branch fila/M10-Flash-T" \
    "kanban-fila: M10 falhou: sem commit: feito" "kanban-fila: fim: 0 de 1 card(s) feito(s)" \
    "== commit no main" "$TM" "kanban-fila: M10 com gemini-3.8-flash-low (revisao claude-sonnet-5-5-medium), branch fila/M10-Flash-T" \
    "kanban-fila: M10: o agente fez commit no main. Paro a fila: confira o main" "kanban-fila: fim: 0 de 1 card(s) feito(s)" "0" \
    "== cota" "$TM" "kanban-fila: M10 com gemini-3.8-flash-low (revisao claude-sonnet-5-5-medium), branch fila/M10-Flash-T" \
    "kanban-fila: sem cota ou no teto do agy: paro a fila" "kanban-fila: fim: 0 de 1 card(s) feito(s)" "tentativas: 0, esgotado: agy" \
    "== trava" "kanban-fila: outra passada (melhorias-paralelo.sh ou kanban-fila.sh) roda agora, esta sai" \
    "== task aberta" "kanban-fila: uma task do Parallel Code esta aberta (.worktrees/task/). Termine ou feche antes" \
    "== reusa" "$TM" "kanban-fila: M10 com gemini-3.8-flash-low (revisao claude-sonnet-5-5-medium), branch fila/M10-Flash-T" \
    "kanban-fila: M10: uso o commit da branch fila/M10-Flash-T" "kanban-fila: M10 feita: H" "kanban-fila: fim: 1 de 1 card(s) feito(s)" \
    "implementou: 0, x no main: x" \
    "== login" "$TM" "kanban-fila: M10 com gemini-3.8-flash-low (revisao claude-sonnet-5-5-medium), branch fila/M10-Flash-T" \
    "kanban-fila: o agy nao tem login: abra o agy no Terminal uma vez e entre na conta" "kanban-fila: fim: 0 de 1 card(s) feito(s)" "tentativas: 0" \
    "== lista suja" "kanban-fila: commit das mudancas da lista (MELHORIAS.md)" "commit da lista: 1" \
    "== lista no meio" "kanban-fila: M10 feita: H" "M11 na lista: 1" \
    "== volta" "$TM" "kanban-fila: M10 ja estava no main (H): feita" "kanban-fila: fim: 1 de 1 card(s) feito(s)" "worktrees: 1" > "$OUT/fila.esperado"
compara fila "$OUT/fila.txt" "$OUT/fila.esperado" || falhas=$((falhas + 1))
