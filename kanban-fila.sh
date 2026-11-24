#!/bin/bash
# kanban-fila.sh [--cards N | --cards todos]: the queue of the board cards (plan kanban-fila, revision 2, Fernando,
# 2026-11-23). For each of N cards (default 1), or each card of the Backlog (todos: a whole night), one at a time: the agent of the card implements the entry in a worktree by
# TAREFA.md and commits, a reviewer of the other model family reviews the branch by REVISAO.md, and with an OK and a
# green testa-pipeline.sh the branch goes to main by a fast-forward and the entry is feita. A failure is a tentativas
# line on the entry (the next kanban.py makes it a Sonnet card, and 2 tries send it to decidir). A quota end or the
# daily cap of agy (SNX_AGY_MAX_DIA) stops the queue with no tentativas line. 3 failures in a row stop it too.
# It takes testes/.melhorias-paralelo.lock, so it never runs with melhorias-paralelo.sh. Limit: melhorias-todas.sh
# run alone (snx-etapas.sh) takes no lock, so do not start one during the queue. It refuses to start while a Parallel
# Code task worktree exists (.worktrees/task/) or while main has changes. It never calls Claude Code, never pushes.
# SNX_FILA_WT: another worktree folder (the test). SNX_AGY_BIN: another agy (the test).
set -uo pipefail
unset SNX_CLAUDE
HERE=$(cd "$(dirname "$0")" && pwd)
WT=${SNX_FILA_WT:-$HERE/.worktrees/fila}
IMPL_S=${SNX_FILA_IMPL_S:-2700} REV_S=${SNX_FILA_REV_S:-900}
cards=1
case "${1:-}" in
    --cards) cards=${2:-1} ;;
    "") ;;
    *) echo "uso: kanban-fila.sh [--cards N | --cards todos]"; exit 2 ;;
esac
[ "$cards" = todos ] && cards=100000   # the Backlog, the cap of agy, a quota end or 3 failures in a row end it first
[[ "$cards" =~ ^[1-9][0-9]*$ ]] || { echo "kanban-fila: --cards N (1 ou mais) ou --cards todos"; exit 2; }
. "$HERE/lib/worktree.sh"
export SNX_OC_CHAMADAS=${SNX_OC_CHAMADAS:-$HERE/oc-chamadas.tsv} SNX_OC_ESGOTADOS=${SNX_OC_ESGOTADOS:-$HERE/cota-esgotada.tsv}
g() { git -C "$HERE" "$@"; }
diga() { echo "$(date +%H:%M) kanban-fila: $*"; }
uma_linha() { tr '\n' ' ' | sed 's/ *$//'; }

mkdir -p "$HERE/testes"
exec 9> "$HERE/testes/.melhorias-paralelo.lock"
python3 -I -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)' 2> /dev/null ||
    { diga "outra passada (melhorias-paralelo.sh ou kanban-fila.sh) roda agora, esta sai"; exit 0; }
ls -d "$HERE"/.worktrees/task/*/ > /dev/null 2>&1 &&
    { diga "uma task do Parallel Code esta aberta (.worktrees/task/). Termine ou feche antes"; exit 1; }
[ "$(g branch --show-current)" = main ] || { diga "o checkout do logcls nao esta no main"; exit 1; }
# 2026-11-24: the Melhorias menu runs decidir.py auto before this, and it changes the list with no commit. Only the list
# files changed: commit them under the list lock. Any other change stops the queue
sujos=$(g status --porcelain --untracked-files=no | cut -c4-)
if [ -n "$sujos" ]; then
    grep -qvE '^MELHORIAS[^/]*\.md$' <<< "$sujos" && { diga "o main tem mudancas sem commit: $(uma_linha <<< "$sujos")"; exit 1; }
    (exec 7> "$HERE/MELHORIAS.md.lock"; python3 -I -c 'import fcntl; fcntl.flock(7, fcntl.LOCK_EX)'
     # shellcheck disable=SC2086
     cd "$HERE" && git commit -q -m "melhorias: as mudancas da lista antes da fila" -- $sujos) || { diga "o commit da lista falhou"; exit 1; }
    diga "commit das mudancas da lista ($(uma_linha <<< "$sujos"))"
fi
confere_main kanban-fila || exit 1

pid=""
limpa() {   # the trap: the agy group, a rebase in the middle, the worktree. The locks go with the fds
    [ -n "$pid" ] && kill -TERM "$pid" 2>/dev/null && wait "$pid" 2>/dev/null
    if [ -d "$WT" ]; then
        git -C "$WT" rebase --abort 2>/dev/null
        g worktree remove --force "$WT" 2>/dev/null
    fi
    g worktree prune
}
trap 'diga "parado"; limpa; exit 130' INT TERM
trap limpa EXIT

agy_bg() {   # agy_bg MODEL TIMEOUT PROMPT: fila.py in the background, so that the trap runs during the wait
    python3 -I "$HERE/fila.py" agy "$1" "$WT" "$2" "$3" > "$WT.resposta" 2>> "$WT.err" & pid=$!
    wait "$pid"; local rc=$?; pid=""
    return "$rc"
}

lista_commit() {   # lista_commit MSG FILE...: only the list files, as commit_lista of aplica_melhoria.py
    local msg=$1 f l=(); shift
    for f in "$@"; do [ -e "$HERE/$f" ] && l+=("$f"); done   # an archive file that does not exist yet stays out
    (cd "$HERE" && git add -- "${l[@]}" && git commit -q -m "$msg" -- "${l[@]}")
}

falha() {   # falha ID REASON: a tentativas line, and its commit
    local f
    f=$(python3 -I "$HERE/fila.py" marca "$HERE/MELHORIAS.md" "$1" tentativa "$2") || return 1
    # shellcheck disable=SC2086
    lista_commit "melhorias: $1 kanban-fila: $(cut -c1-60 <<< "$2")" $f
    diga "$1 falhou: $2"
}

confere_commit() {   # confere_commit ID BASE: "" or the reason of a bad result of the implementer
    local id=$1 base=$2 n
    [ "$(g rev-parse main)" = "$base" ] || { echo "commit no main"; return; }
    n=$(git -C "$WT" rev-list --count "main..HEAD")
    [ "$n" -ge 1 ] || { echo "sem commit: $(uma_linha < "$WT.resposta" | cut -c1-200)"; return; }
    local assuntos arquivos   # in variables: with pipefail, a grep -q that ends first gives a SIGPIPE to git
    assuntos=$(git -C "$WT" log --format=%s "main..HEAD") arquivos=$(git -C "$WT" diff --name-only "main...HEAD")
    grep -qv "^\[$id\]" <<< "$assuntos" && { echo "assunto fora de [$id]"; return; }
    grep -qE '^(MELHORIAS[^/]*\.md|KANBAN\.md|\.claude/)' <<< "$arquivos" && { echo "arquivo proibido"; return; }
    # the links of faz_worktree (rodadas*) are untracked on purpose: on 2026-11-24 they failed the 3 first cards
    [ -z "$(git -C "$WT" status --porcelain -- . ':!.claude' ':!rodadas' ':!rodadas-ios' ':!rodadas-sim' ':!rodadas-switch2')" ] ||
        { echo "sobras sem commit: $(git -C "$WT" status --porcelain | head -3 | uma_linha)"; return; }
    echo ""
}

integra() {   # integra ID BRANCH: rebase, test and fast-forward under the integrate lock of the workers
    local id=$1 b=$2 out
    exec 8> "$HERE/testes/.melhorias-integra.lock"
    python3 -I -c 'import fcntl; fcntl.flock(8, fcntl.LOCK_EX)'
    if ! git -C "$WT" rebase -q main > /dev/null 2>&1; then
        git -C "$WT" rebase --abort; exec 8>&-; echo "conflito no rebase sobre o main"; return
    fi
    out=$(cd "$WT" && ./testa-pipeline.sh 2>&1) ||
        { exec 8>&-; echo "testa-pipeline: $(grep -m3 '^FALHOU' <<< "$out" | tr '\n' ' ' | cut -c1-200)"; return; }
    # the list files may change meanwhile (decidir.py, melhorias.py): a card never touches them, so the merge can go on
    [ -z "$(g status --porcelain --untracked-files=no -- . ':!MELHORIAS*.md')" ] || { exec 8>&-; echo "o main ficou com mudancas"; return; }
    g merge -q --ff-only "$b" || { exec 8>&-; echo "merge --ff-only falhou"; return; }
    g rev-parse HEAD > "$HERE/testes/.teste-main-ok"
    exec 8>&-
    echo ""
}

um_card() {   # um_card: 0 merged, 1 failed, 3 stop the queue
    local linha id modelo rev rotulo b base porque h f velha
    python3 -I "$HERE/kanban.py" > /dev/null
    linha=$(python3 -I "$HERE/fila.py" proximo "$HERE/MELHORIAS.md")
    [ -n "$linha" ] || { diga "nenhum card no Backlog"; return 3; }
    read -r id modelo rev rotulo <<< "$linha"
    h=$(g log main --format=%h --grep "^\[$id\]" -1)
    if [ -n "$h" ]; then   # a crash after the merge, before the feita line
        f=$(python3 -I "$HERE/fila.py" marca "$HERE/MELHORIAS.md" "$id" feita "commit $h, kanban-fila") || return 3
        # shellcheck disable=SC2086
        lista_commit "melhorias: $id feita ($h)" $f; diga "$id ja estava no main ($h): feita"; return 0
    fi
    b=fila/$id-$rotulo-$(date +%H%M%S)
    diga "$id com $modelo (revisao $rev), branch $b"
    rm -f "$WT.resposta" "$WT.err"
    faz_worktree "$WT" "$b" || { diga "a worktree falhou"; return 3; }
    base=$(g rev-parse main)
    # a kept branch of this entry with no kanban-fila try on the entry (a failure of the queue itself, then reverted):
    # its commit goes on, with no new implementation
    velha=$(g for-each-ref --sort=-committerdate --format='%(refname:short)' "refs/heads/fila/$id-*" | grep -vx "$b" | head -1)
    if [ -n "$velha" ] && ! python3 -I "$HERE/fila.py" tentou "$HERE/MELHORIAS.md" "$id"; then
        git -C "$WT" reset -q --hard "$velha" && g branch -q -D "$velha" && diga "$id: uso o commit da branch $velha"
    else
        agy_bg "$modelo" "$IMPL_S" "Implement the entry $id of MELHORIAS.md. First read TAREFA.md in this folder, and follow it."
        case $? in 0) ;; 3) diga "sem cota ou no teto do agy: paro a fila"; return 3 ;; 5) diga "$(cat "$WT.resposta")"; return 3 ;;
            4) falha "$id" "implementar: timeout"; return 1 ;;
            *) falha "$id" "implementar: $(tail -c 200 "$WT.resposta")"; return 1 ;; esac
    fi
    porque=$(confere_commit "$id" "$base")
    [ "$porque" = "commit no main" ] && { diga "$id: o agente fez commit no main. Paro a fila: confira o main"; return 3; }
    [ -n "$porque" ] && { falha "$id" "$porque"; return 1; }
    agy_bg "$rev" "$REV_S" "Review the branch $b. First read REVISAO.md in this folder, and follow it. Skip its step 5: the queue runs the tests."
    case $? in 0) ;; 3) diga "sem cota ou no teto do agy: paro a fila"; return 3 ;; 5) diga "$(cat "$WT.resposta")"; return 3 ;;
        *) falha "$id" "revisao: sem resposta: $(tail -c 200 "$WT.err" | uma_linha)"; return 1 ;; esac
    if [ "$(sed -n '/[^[:space:]]/{s/[*#[:space:]]//g;p;q;}' "$WT.resposta")" != OK ]; then
        falha "$id" "revisao ($rev): $(uma_linha < "$WT.resposta" | cut -c1-250)"; return 1
    fi
    porque=$(integra "$id" "$b")
    [ -n "$porque" ] && { falha "$id" "$porque"; return 1; }
    h=$(g rev-parse --short HEAD)
    f=$(python3 -I "$HERE/fila.py" marca "$HERE/MELHORIAS.md" "$id" feita "commit $h, kanban-fila, $modelo, revisao $rev") || return 3
    # shellcheck disable=SC2086
    lista_commit "melhorias: $id feita ($h, kanban-fila)" $f
    g worktree remove --force "$WT"; g branch -q -D "$b"
    diga "$id feita: $h"
    return 0
}

seguidas=0 feitas=0
caffeinate -i -w $$ 2>/dev/null &   # the Mac does not sleep while the queue runs
i=0
while [ "$i" -lt "$cards" ]; do
    i=$((i + 1))
    um_card; rc=$?
    [ -d "$WT" ] && g worktree remove --force "$WT" 2>/dev/null   # a failed card keeps only its branch
    [ "$rc" = 3 ] && break
    if [ "$rc" = 0 ]; then feitas=$((feitas + 1)); seguidas=0; else seguidas=$((seguidas + 1)); fi
    [ "$seguidas" -ge 3 ] && { diga "3 falhas seguidas: paro a fila"; break; }
done
python3 -I "$HERE/kanban.py" > /dev/null
diga "fim: $feitas de $i card(s) feito(s)"
