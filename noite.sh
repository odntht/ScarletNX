#!/bin/bash
# noite.sh [HH:MM|sempre] [JOGO]: the exploratory iPhone pass in a loop until HH:MM (default 08:00 of the next morning) or until a FIM with no warning left to try, with
# no person (Fernando, 2026-11-02: "rodando a exploratoria ate, pelo menos, as 8 horas"). When a pass ends before
# that time, the loop waits 1 min, removes a lock whose owner is gone, and starts the next pass. caffeinate keeps the
# Mac awake while it runs. The log of each pass: noites/<data>/passada-N.out, and the loop's own lines: noite.log.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ate=${1:-08:00} jogo=${2:-game-A}
if [ "$ate" = sempre ]; then   # until a person stops it (Fernando, 2026-11-03: "segue")
    fim=$(( $(date +%s) + 365 * 86400 ))
else
    fim=$(date -j -f "%H:%M" "$ate" +%s)
    [ "$fim" -le "$(date +%s)" ] && fim=$((fim + 86400))   # 08:00 already past today: the one of tomorrow
fi
dir=$HERE/noites/$(date +%Y-%m-%d_%H%M)
mkdir -p "$dir"
say() { printf '== %s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$dir/noite.log"; }
say "ate $(date -r "$fim" '+%d/%m %H:%M'), jogo $jogo"
n=0
while [ "$(date +%s)" -lt "$fim" ]; do
    n=$((n + 1))
    lock=$HERE/testes/.lock-ios
    if [ -d "$lock" ]; then
        dono=$(grep -o 'PID [0-9]*' "$lock/dono" 2>/dev/null | cut -d' ' -f2)
        if [ -n "$dono" ] && kill -0 "$dono" 2>/dev/null; then
            say "a trava e de uma passada viva (PID $dono): espero 5 min"; sleep 300; continue
        fi
        say "trava sem dono vivo (PID ${dono:-?}): vai para a Lixeira"
        trash "$lock" || { say "PAROU: nao consegui tirar a trava $lock"; exit 1; }
    fi
    say "passada $n"
    (cd "$HERE" && SNX_ATE_CORRIGIR=1 SNX_EXPLORA=1 SNX_JOGA=1 SNX_IOS_SEM_SENHA=1 SNX_IOS_SEM_JIT=1 \
        caffeinate -dims ./testar-iphone.sh "$jogo") > "$dir/passada-$n.out" 2>&1
    say "passada $n acabou (rc=$?): $(grep -a '== auto:' "$dir/passada-$n.out" | tail -1 | cut -c1-160)"
    # a FIM with no warning left to try and no fps goal for ios: the same pass again finds the same thing (rodadas-ios/
    # 2026-11-05_084049/relatorio.md:8). The game goes to concluidos.txt and the loop stops: noite.sh has only one game.
    # The text comes in the middle of the line (rel prints "\e[1m== auto: FIM: ...", testar-iphone.sh prints "- HH:MM:SS FIM: ...")
    if grep -aq 'FIM: nenhum aviso para tentar .*ainda nao e objetivo' "$dir/passada-$n.out"; then
        printf '%s\n' "$jogo" >> "$dir/concluidos.txt"
        say "$jogo concluido no ios (FIM sem aviso para tentar, concluidos.txt): sem outra passada"; break
    fi
    [ "$(date +%s)" -lt "$fim" ] && sleep 60
done
say "fim: $n passada(s)"
