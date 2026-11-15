# lib/noite-wt.sh: the worktree of logcls that an exploratory pass runs from (the automatic-session plan, decision D6,
# 2026-11-15). The applier commits to main at the end of each exploratory round (etapas/auto.sh). A pass that runs from
# the main tree then mixes two versions of its scripts in one game. From ~/snx-lab/logcls-noite (SNX_NOITE_WT), the pass
# takes the commits of main only before each game, with a fast-forward. Each exploratory pass uses it, from the menu
# and from noite.sh. It is not a program: testar-macos.sh, testar-iphone.sh and testar-simulador.sh source it.
#   noite_entra SCRIPT ARGS...   with SNX_EXPLORA: SCRIPT again from the worktree (exec). It makes the worktree one time
#   noite_avanca [LOG]           in the worktree, before each game: merge --ff-only main, and the links again
# The files that a pass writes stay in the main tree. The worktree has a link for each file and folder of the main tree
# that git does not track (rodadas*, testes/, noites/, oc-chamadas.tsv, tempos.tsv, the jogo.log files, bin/ocr). The
# tracked files that a pass writes (NOITE_FORA) are out of the sparse checkout of the worktree, and a link takes their
# place. sparse.expectFilesOutsideOfPatterns keeps these links out of the way of the fast-forward.
NOITE_WT=${SNX_NOITE_WT:-$HOME/snx-lab/logcls-noite}
NOITE_FORA=(/MELHORIAS.md /MELHORIAS-DECIDIR.md /MELHORIAS-DESCARTADAS.md /MELHORIAS-FEITAS.md /PATCHES.md /probes/)
noite_principal() { git -C "$HERE" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p'; }
noite_aqui() { [ "$(cd "$HERE" && pwd -P)" = "$(cd "$NOITE_WT" 2>/dev/null && pwd -P)" ]; }
noite_sincroniza() {   # noite_sincroniza [LOG]: the links out, merge --ff-only main, the links again
    local m w=$NOITE_WT p
    m=$(noite_principal)
    # a link can stand at a path that a new commit of main tracks, and stop the fast-forward. A file of an earlier game,
    # at a path that the main tree did not have then (R6 of the plan), goes to the main tree, and a link takes its place
    git -C "$w" ls-files -o --directory -z | while IFS= read -r -d '' p; do
        p=${p%/}
        case $p in __pycache__ | */__pycache__ | .DS_Store | */.DS_Store) continue ;; esac
        if [ -L "$w/$p" ]; then rm "$w/$p"; elif [ ! -e "$m/$p" ]; then mkdir -p "$m/$(dirname "$p")" && mv "$w/$p" "$m/$p"; fi
    done
    git -C "$w" merge --ff-only -q main > /dev/null 2>&1 ||
        echo "== $(date +%H:%M) AVISO: o fast-forward da $w para o main falhou, a passada segue no $(git -C "$w" rev-parse --short HEAD)" |
        tee -a "${1:-/dev/null}"
    for p in rodadas rodadas-ios rodadas-sim rodadas-switch2 rodadas-ios-switch2 testes noites; do mkdir -p "$m/$p"; done
    [ -e "$m/oc-chamadas.tsv" ] || : > "$m/oc-chamadas.tsv"
    { for p in "${NOITE_FORA[@]}"; do p=${p#/}; printf '%s\0' "${p%/}"; done; git -C "$m" ls-files -o --directory -z; } |
        while IFS= read -r -d '' p; do
            p=${p%/}
            case $p in __pycache__ | */__pycache__ | .DS_Store | */.DS_Store) continue ;; esac
            [ -e "$m/$p" ] && [ -d "$w/$(dirname "$p")" ] && [ ! -e "$w/$p" ] && [ ! -L "$w/$p" ] && ln -s "$m/$p" "$w/$p"
        done
    return 0
}
noite_prepara() {   # the worktree on main, made one time, then noite_sincroniza
    local m p f=()
    m=$(noite_principal)
    [ -n "$m" ] || return 1
    if [ ! -e "$NOITE_WT/.git" ]; then
        for p in "${NOITE_FORA[@]}"; do f+=("!$p"); done
        git -C "$m" worktree prune
        git -C "$m" worktree add -q --no-checkout -B noite "$NOITE_WT" main &&
            git -C "$NOITE_WT" config extensions.worktreeConfig true &&
            git -C "$NOITE_WT" config --worktree sparse.expectFilesOutsideOfPatterns true &&
            git -C "$NOITE_WT" sparse-checkout set --no-cone '/*' "${f[@]}" &&
            git -C "$NOITE_WT" checkout -q || return 1
    fi
    noite_sincroniza
}
noite_entra() {
    [ -n "${SNX_EXPLORA:-}" ] || return 0
    noite_aqui && return 0
    local s
    s=$(basename "$1"); shift
    if noite_prepara; then
        echo "== $(date +%H:%M) o exploratorio roda da worktree $NOITE_WT (o main so muda antes de cada jogo)"
        exec bash "$NOITE_WT/$s" "$@"
    fi
    echo "== $(date +%H:%M) AVISO: a worktree $NOITE_WT falhou: a passada roda do $HERE, e um commit do aplicador muda os scripts dela"
}
noite_avanca() { noite_aqui || return 0; noite_sincroniza "${1:-}"; }
