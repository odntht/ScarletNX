#!/bin/bash
# testar-simulador.sh JOGO...: o modo automatico do snx-etapas.sh com TARGET=sim, jogo por jogo, no simulador de iOS
# deste Mac (o iPhone 14 Pro do lab, em ~/snx-lab/sims). Sem aparelho, sem StikDebug e sem toques: o app do lab abre
# o jogo do autorun.txt. A mesma escala de modelos dos outros scripts (locais, online gratis, Claude Code).
# O simulador mostra falhas e avisos do log. A imagem pode ficar preta (o Metal do simulador nao desenha drawIndexed
# com base vertex diferente de 0), e o fps e a memoria nao sao os de um aparelho.
# O caffeinate deixa o Mac acordado. Cada passada fica em testes/<data>-sim/. Nada entra no git, fora o commit local
# de um patch aceito (commit_patch.py).
set -uo pipefail
# Fernando, 2026-11-21: o script nunca chama o Claude Code. So uma sessao liga o SNX_CLAUDE, quando ele pede no chat
unset SNX_CLAUDE
HERE=$(cd "$(dirname "$0")" && pwd)
# o plano da sessao automatica, decisao D6 (2026-11-15): toda passada exploratoria roda da worktree logcls-noite, tambem a
# do menu. O aplicador faz commits no main durante a passada, e uma passada do main misturava duas versoes dos scripts
. "$HERE/lib/noite-wt.sh"; noite_entra "$0" "$@"
. "$HOME/snx-lab/iphone/common.sh"
PACKS=$L/packs-sim   # o mesmo de lib/config.sh, para a conta de disco
caffeinate -dimsu -w $$ &
[ $# -gt 0 ] || { echo "testar-simulador.sh: diga o jogo (game-A ou um title ID)"; exit 2; }
# o que o simulador precisa e o lab ja tem: sem uma dessas partes, a passada para antes de qualquer build
falta=""
xcrun simctl --set "$HOME/snx-lab/sims" list devices 2>/dev/null | grep -q "${SIMDEV:-FD136049-3EC7-4BED-8B54-58D0ECD39AD7}" ||
    falta="$falta o simulador do lab (~/snx-lab/sims);"
[ -d "$L/lab/mvk-sim-framework/MoltenVK.framework" ] || falta="$falta o MoltenVK do simulador (~/snx-lab/build-mvk-sim.sh);"
[ -d "$L/apple-llvm/iossim/lib/cmake/llvm" ] || falta="$falta o LLVM do simulador (scripts/apple-llvm.sh iossim);"
if [ -n "$falta" ]; then echo "PAROU: falta$falta"; exit 1; fi
# so uma passada do simulador por vez: ela acha a rodada pela pasta mais nova de rodadas-sim/. O lock, as rodadas, as
# worktrees e o packs-sim sao so dele, e ele roda junto com o iPhone, o macOS e o Switch 2 (Fernando, 2026-11-05)
mkdir -p "$HERE/testes"
espera_lock() {
    # mostra quem esta com o lock e ha quanto tempo, a cada 5 min (o app do Dock ficava em silencio, 2026-10-30)
    local n=0 dono
    while ! mkdir "$HERE/testes/.lock-sim" 2>/dev/null; do
        # uma trava cujo dono morreu (kill -9, travamento: o trap EXIT nao roda) fica para sempre. A pasta sem o PID vivo,
        # ou sem dono por mais de 2 min, e velha: sai, e a passada a pega (Fernando, 2026-11-02)
        local pid
        pid=$(grep -oE 'PID [0-9]+' "$HERE/testes/.lock-sim/dono" 2>/dev/null | head -1 | cut -d' ' -f2)
        if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } ||
            { [ -z "$pid" ] && [ $(( $(date +%s) - $(stat -f %m "$HERE/testes/.lock-sim" 2>/dev/null || date +%s) )) -gt 120 ]; }; then
            echo "$(date +%H:%M) a trava testes/.lock-sim era de uma passada que morreu ($([ -n "$pid" ] && echo "PID $pid" || echo "sem dono")): tirei"
            rm -f "$HERE/testes/.lock-sim/dono"; rmdir "$HERE/testes/.lock-sim" 2>/dev/null
            continue
        fi
        if [ $((n % 10)) -eq 0 ]; then
            dono=$(cat "$HERE/testes/.lock-sim/dono" 2>/dev/null || echo "outra passada")
            echo "$(date +%H:%M) esperando: $dono esta rodando (testes/.lock-sim). Comeco quando ela terminar."
        fi
        n=$((n + 1)); sleep 30
    done
    printf '%s, PID %s, desde %s\n' "$(basename "$0") $*" "$$" "$(date +%H:%M)" > "$HERE/testes/.lock-sim/dono"
}
espera_lock "$@"
trap 'rm -f "$HERE/testes/.lock-sim/dono"; rmdir "$HERE/testes/.lock-sim" 2>/dev/null; xcrun simctl --set "$HOME/snx-lab/sims" shutdown all >/dev/null 2>&1' EXIT
passada=$HERE/testes/$(date +%Y-%m-%d_%H%M)-sim
mkdir -p "$passada"
echo "passada simulador: $#: $*" | tee "$passada/passada.log"
# a base do simulador (wt-simulador) segue a branch simulador do workspace seattle (Fernando, 2026-11-06, base_main.sh)
. "$HERE/base_main.sh"
. "$HERE/lib/parar.sh"
parar_vigia etapa="no fim da etapa" rodada="no fim da rodada"
atualiza_sim "$passada/passada.log" || exit 1
for g in "$@"; do
    parar_pedido && { echo "== $(date +%H:%M) PAROU pelo Ctrl+Esc: os jogos que faltam ficam para outra passada" | tee -a "$passada/passada.log"; break; }
    id=$(game_id "$g")
    # D6: o main de agora antes de cada jogo (os commits do aplicador da rodada de antes). Fora da logcls-noite, nada
    noite_avanca "$passada/passada.log"
    wait_machine_free
    # o plano da sessao automatica, parte D, item 6: o simulador do lab responde antes de cada jogo (o -b liga um
    # simulador desligado). Uma noite sem pessoa nao tem quem veja um simulador que nao liga
    limite 120 xcrun simctl --set "$HOME/snx-lab/sims" bootstatus "${SIMDEV:-FD136049-3EC7-4BED-8B54-58D0ECD39AD7}" -b > /dev/null 2>&1 ||
        { echo "== $(date +%H:%M) PAROU: o simulador do lab nao ligou em 120 s (xcrun simctl bootstatus)" | tee -a "$passada/passada.log"; exit 1; }
    # disco: sem o pack de iOS, a recompilacao ocupa uns 4 vezes o NSP (como no Mac), e a copia no simulador mais 1
    livre=$(( $(df -k "$HOME" | awk 'NR==2{print $4}') / 1048576 ))
    nsp=0
    [ -f "$PACKS/$id/${id}_code.snxobj" ] || nsp=$(( $(du -ck "$GAMES"/*"$id"* 2>/dev/null | tail -1 | cut -f1) / 1048576 ))
    if [ $(( livre - 5 * nsp )) -lt 15 ]; then
        echo "== $(date +%H:%M) $id PULADO: $livre GiB livres, o jogo pede uns $(( 5 * nsp )) GiB e o piso e 15" | tee -a "$passada/passada.log"
        continue
    fi
    echo "== $(date +%H:%M) $id" | tee -a "$passada/passada.log"
    # na tela e no arquivo: quem roda pelo app do Dock ve cada etapa (2026-10-30)
    touch "$passada/.inicio-$id"   # so uma rodada desta passada vai ao relatorio (2026-10-31)
    TARGET=sim "$HERE/snx-etapas.sh" --auto "$id" 2>&1 | tee >(perl "$HERE/lib/hora.pl" > "$passada/$id.txt")
    rc=${PIPESTATUS[0]}
    # o TARGET=ios grava em rodadas-ios/: o RELATORIO.md do iPhone lia a rodada do simulador (2026-10-31)
    run=$(ls -1dt "$HERE"/rodadas-sim/*/ | head -1)
    # sem rodada nova (parou antes da rodada 1), a mais nova e de outra passada: em 2026-10-31 o print mostrou
    # o PAROU das 22:09 numa passada das 22:26
    [ -n "$run" ] && [ "${run%/}" -nt "$passada/.inicio-$id" ] || { echo "== $(date +%H:%M) $id: nenhuma rodada nova nesta passada" | tee -a "$passada/passada.log"; run=/nenhuma/; }
    { printf '\n## %s (%s)\n\n' "$id" "$(basename "$run")"; cat "${run}relatorio.md" 2>/dev/null; } >> "$passada/RELATORIO.md"
    grep -E '^- .* (FIM|PAROU|PROXIMA)' "${run}relatorio.md" 2>/dev/null | tail -1 | tee -a "$passada/passada.log"
    # uma quebra do snx-etapas.sh nao deixava linha nenhuma no passada.log (2026-10-31)
    [ "$rc" -eq 0 ] || echo "== $(date +%H:%M) $id PAROU: snx-etapas.sh saiu com $rc" | tee -a "$passada/passada.log"
done
echo "== $(date +%H:%M) fim da passada" | tee -a "$passada/passada.log"
