#!/bin/bash
# melhorias-todas.sh: run aplica_melhoria.py again and again until no open entry is left for the pipeline (Fernando,
# 2026-11-03: "pode rodar as melhorias ... que nao precisam do iphone"). Each run commits one entry or counts one try,
# so the loop ends. It also stops on a run that changes nothing (an entry with changes that are not in a commit).
# The lines of each run: melhorias-todas.log.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
log=$HERE/melhorias-todas.log
n=0
while :; do
    pega=$(python3 -I "$HERE/aplica_melhoria.py" "$HERE/MELHORIAS.md" --escolhe)
    case $pega in aplica_melhoria:*) echo "$(date +%H:%M:%S) fim: $pega" >> "$log"; break ;; esac
    n=$((n + 1))
    linha=$(caffeinate -ims python3 -I "$HERE/aplica_melhoria.py" "$HERE/MELHORIAS.md" 2>&1 | tail -1)
    echo "$(date +%H:%M:%S) $n $pega: $linha" >> "$log"
    case $linha in *"fica para depois"*) echo "$(date +%H:%M:%S) parou: sem progresso" >> "$log"; break ;; esac
done
