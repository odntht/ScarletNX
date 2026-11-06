#!/bin/bash
# melhorias-todas.sh [--categoria X] [N | MNNN...]: run aplica_melhoria.py again and again (Fernando, 2026-11-03: "pode rodar as
# melhorias ... que nao precisam do iphone"). Option 8 of the Etapas menu calls it (2026-11-06).
#   no argument   every open entry, until none is left for the pipeline
#   N             at most N entries, in the order of aplica_melhoria.py
#   MNNN...       these entries, in this order (aplica_melhoria.py --id), also after 2 tries
#   --categoria X only the entries of category X (iOS, MacOS, SW2, Simulador, Mini, Script; categoria.py)
# Each run commits one entry or counts one try, so the loop ends. It stops:
#   - after 10 different entries in a row fail in a way that can come from the system and not from the entry: the
#     self-test, an error of the model call (timeout, quota, network) or a failed commit (tipo_falha). A person must look.
#     A failure of the entry itself does not count: a PROBLEM of the reviewer, a patch out of the entry or that does
#     not apply, another place, a discard. That entry keeps its count of tries, and after 2 tries the pipeline leaves
#     it for a person (Fernando, 2026-11-06: before, 2 tries of one bad entry stopped the whole loop)
#   - on a run that changes nothing (an entry with changes that are not in a commit, or another application runs)
#   - when the disk has less than 2 GiB free (testa-pipeline.sh and the model's tools write files)
# Before each run it waits, for at most 30 min, while another session has changes in a tracked file of logcls. The
# commits of the loop must not take or break the work of that session. MELHORIAS.md is not counted: a failed try
# writes its count there with no commit.
# The lines of each run: melhorias-todas.log. Each line goes to stdout too.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
log=$HERE/melhorias-todas.log
diga() { echo "$(date +%H:%M:%S) $*" | tee -a "$log"; }
max=0 ids=() cat=()
[ "${1:-}" = --categoria ] && { [ -n "${2:-}" ] || { echo "uso: melhorias-todas.sh [--categoria X] [N | MNNN...]"; exit 2; }; cat=(--categoria "$2"); shift 2; }
for a in "$@"; do
    case $a in
    [Mm][0-9]*) ids+=("${a#[Mm]}") ;;
    *[!0-9]* | "") echo "uso: melhorias-todas.sh [--categoria X] [N | MNNN...]"; exit 2 ;;
    *) max=$a ;;
    esac
done
tipo_falha() {   # tipo_falha LINHA: ok, entrada (a falha e da entrada) or sistema (it can be the same for each entry)
    case $1 in
    *" feita pelo pipeline"*) echo ok ;;
    *testa-pipeline* | *"o commit falhou"*) echo sistema ;;
    *"sem patch, o modelo apontou"* | *"sem patch, o lugar certo"*) echo entrada ;;
    *"sem patch, "*) echo sistema ;;
    *) echo entrada ;;
    esac
}
outros() { git -C "$HERE" status --porcelain --untracked-files=no | grep -v ' MELHORIAS.md$'; }
espera_outros() {
    local t=0
    while [ -n "$(outros)" ]; do
        [ $t -eq 0 ] && diga "esperando: outra sessao tem mudancas sem commit ($(outros | awk '{print $2}' | tr '\n' ' '))"
        [ $t -ge 1800 ] && { diga "parou: as mudancas de outra sessao continuam depois de 30 min"; return 1; }
        sleep 60; t=$((t + 60))
    done
}
n=0 k=0 falhas=" "   # falhas: the ids of the entries with a sistema failure since the last commit
while :; do
    [ "$max" -gt 0 ] && [ "$n" -ge "$max" ] && { diga "fim: $n entrada(s), o limite pedido"; break; }
    if [ ${#ids[@]} -gt 0 ]; then
        [ "$k" -ge ${#ids[@]} ] && { diga "fim: as ${#ids[@]} entrada(s) pedidas"; break; }
        extra=(--id "${ids[$k]}"); k=$((k + 1))
    else
        extra=(${cat[@]+"${cat[@]}"})
    fi
    pega=$(python3 -I "$HERE/aplica_melhoria.py" "$HERE/MELHORIAS.md" --escolhe ${extra[@]+"${extra[@]}"})
    case $pega in
    aplica_melhoria:*)
        [ "${extra[0]:-}" = --id ] && { diga "pulada: M${extra[1]} nao esta aberta, e decisao ou nao tem arquivo"; continue; }
        diga "fim: $pega"; break ;;
    esac
    livre=$(df -k "$HERE" | awk 'NR == 2 {print int($4 / 1048576)}')
    [ "${livre:-0}" -lt 2 ] && { diga "parou: so ${livre:-0} GiB livres no disco"; break; }
    espera_outros || break
    n=$((n + 1))
    linha=$(caffeinate -ims python3 -I "$HERE/aplica_melhoria.py" "$HERE/MELHORIAS.md" ${extra[@]+"${extra[@]}"} 2>&1 | tail -1)
    diga "$n $pega: $linha"
    case $linha in
    *"fica para depois"*) diga "parou: sem progresso"; break ;;
    esac
    case $(tipo_falha "$linha") in
    ok) falhas=" " ;;
    sistema) case $falhas in *" ${pega%% *} "*) ;; *) falhas="$falhas${pega%% *} " ;; esac ;;
    esac
    [ $(echo $falhas | wc -w) -ge 10 ] && { diga "parou: 10 entradas seguidas com falha que pode ser do sistema ($falhas), a ultima: $linha"; break; }
done
