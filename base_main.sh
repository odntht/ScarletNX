# base_main.sh: each pass starts from the newest main (Fernando, 2026-10-31). Source it after the pass takes its lock.
#
#   atualiza_main LOG   fetches origin and moves wt-main to origin/main, when no other pass runs. One line in LOG
#
# wt-main is the base of every pass (Mac, simulator, iPhone). A pass that runs reads its HEAD at step 8, so the move
# waits for a time when no other pass holds testes/.lock, testes/.lock-ios or testes/.pesado. The patches that the
# rounds accepted (logcls/aceitos in wt-commits) stay: snx-etapas.sh puts them on top of the new main.
atualiza_main() {
    local log=$1 w=$HOME/snx-lab/wt-main t=$HOME/snx-lab/logcls/testes l antes depois outro=""
    for l in "$t/.lock" "$t/.lock-ios"; do
        [ -d "$l" ] || continue
        grep -q "PID $$," "$l/dono" 2>/dev/null && continue
        outro="$outro $(basename "$l")"
    done
    [ -d "$t/.pesado" ] && outro="$outro .pesado"
    antes=$(git -C "$w" rev-parse --short=8 HEAD)
    if [ -n "$outro" ]; then
        echo "== $(date +%H:%M) main: outra passada roda ($outro), a wt-main fica em $antes" | tee -a "$log"
        return 0
    fi
    if [ -n "$(git -C "$w" status --porcelain --untracked-files=no)" ]; then
        echo "== $(date +%H:%M) main: a wt-main tem mudancas, fica em $antes (git -C $w diff)" | tee -a "$log"
        return 0
    fi
    if ! git -C "$w" fetch -q origin 2>> "$log"; then
        echo "== $(date +%H:%M) main: o fetch falhou (rede?), a wt-main fica em $antes" | tee -a "$log"
        return 0
    fi
    git -C "$w" checkout -q --detach origin/main
    depois=$(git -C "$w" rev-parse --short=8 HEAD)
    if [ "$antes" = "$depois" ]; then
        echo "== $(date +%H:%M) main: a wt-main ja esta na main de agora ($depois)" | tee -a "$log"
    else
        echo "== $(date +%H:%M) main: a wt-main foi de $antes para $depois ($(git -C "$w" rev-list --count "$antes..$depois") commits)" | tee -a "$log"
    fi
    # a build de macOS da wt-main e o recompilador, o --scan-log e os headers gerados que o check_compile.py le. Velha,
    # ela deu "no member named ir_stats" numa probe sem erro (2026-10-31): a medicao parou sem rodar
    if [ ! -x "$w/build/macos/scarletnx" ] || [ "$(cat "$w/build/macos/.base-main" 2>/dev/null)" != "$depois" ]; then
        echo "== $(date +%H:%M) main: compilando a wt-main de macOS ($depois)..." | tee -a "$log"
        if (cd "$w" && . "$HOME/snx-lab/iphone/common.sh" > /dev/null 2>&1 && nice -n 10 cmake --build --preset macos --parallel "${JOBS:-6}") \
            > "$t/build-wt-main.txt" 2>&1 < /dev/null; then
            printf '%s\n' "$depois" > "$w/build/macos/.base-main"
        else
            echo "== $(date +%H:%M) main: a build da wt-main falhou ($t/build-wt-main.txt)" | tee -a "$log"
            return 1
        fi
    fi
}

# rebase_alvo SRC BRANCH WT OUT LOG: the commits of BRANCH (worktree WT) on top of the HEAD of SRC, one at a time, in a
# temporary worktree. Each commit goes into the index, with no commit (no signature). A conflict goes to the Opus: the
# file with the markers, with the main code around them. Then check_compile.py and the macOS build. OUT gets the diff of
# all the commits on SRC. On 2026-11-03 main moved 123 commits, 7 of 9 iPhone commits did not apply, and the base without
# the vk_desc_pools fix did not compile. 1 on a conflict that the Opus does not resolve, or on a failed check.
# REBASE_PAROU then has the name of the commit. The worktree stays for a person to look at
rebase_alvo() {
    local src=$1 br=$2 cw=$3 out=$4 log=$5 w=$HOME/snx-lab/wt-rebase-alvo base mb c nome f conf one pr res n=0
    REBASE_PAROU=""
    base=$(git -C "$src" rev-parse HEAD)
    mb=$(git -C "$cw" merge-base "$br" "$base") || { REBASE_PAROU="sem merge-base entre $br e a main"; return 1; }
    printf '== %s rebase de %s na main %s\n' "$(date +%H:%M)" "$br" "${base:0:8}" > "$log"
    [ -e "$w" ] && git -C "$cw" worktree remove --force "$w" >> "$log" 2>&1
    git -C "$cw" worktree prune
    git -C "$cw" worktree add -q --detach "$w" "$base" >> "$log" 2>&1 || { REBASE_PAROU="o worktree $w nao foi criado"; return 1; }
    one=$(mktemp); pr=$(mktemp); res=$(mktemp)
    for c in $(git -C "$cw" rev-list --reverse "$mb..$br"); do
        nome=$(git -C "$cw" log -1 --format='%h %s' "$c")
        git -C "$cw" show --format= "$c" -- src tests cmake dist CMakeLists.txt > "$one"
        [ -s "$one" ] || continue
        n=$((n + 1))
        echo "== rebase: $nome" >> "$log"
        git -C "$w" apply --3way --recount "$one" >> "$log" 2>&1 && continue
        conf=$(git -C "$w" diff --name-only --diff-filter=U)
        [ -n "$conf" ] || { REBASE_PAROU="$nome (nao aplica nem com --3way)"; break; }
        for f in $conf; do
            [ -f "$w/$f" ] || { REBASE_PAROU="$nome ($f: o conflito nao e de conteudo)"; break 2; }
            {   printf 'You resolve one git conflict. The commit below comes from the branch %s.\n' "$br"
                printf 'It does not apply on the newest main. Give the full new content of the file %s.\n' "$f"
                printf 'Keep the code of the main. Add the change of the commit to it.\n'
                printf 'Give only the file content. Do not write conflict markers. Do not write prose.\n'
                printf 'If you cannot resolve the conflict with certainty, give only the line NAO RESOLVE.\n\n'
                printf 'The commit message:\n'; git -C "$cw" log -1 --format=%B "$c"
                printf '\nThe diff of the commit:\n'; cat "$one"
                printf '\nThe file %s with the conflict markers ("<<<<<<< ours" is the main, ">>>>>>> theirs" is the commit):\n' "$f"
                cat "$w/$f"; } > "$pr"
            echo "== rebase: $nome, conflito em $f: o Opus resolve" >> "$log"
            if ! limite 900 claude -p --model claude-opus-5-5 < "$pr" > "$res" 2>> "$log" || [ ! -s "$res" ]; then
                REBASE_PAROU="$nome ($f: o Opus nao respondeu)"; break 2
            fi
            if grep -qx 'NAO RESOLVE' "$res"; then REBASE_PAROU="$nome ($f: o Opus nao resolve o conflito)"; break 2; fi
            sed -e '1{/^```/d;}' -e '${/^```/d;}' "$res" > "$w/$f"
            if grep -qE '^(<<<<<<< |=======$|>>>>>>> )' "$w/$f"; then
                REBASE_PAROU="$nome ($f: o Opus deixou marcas de conflito)"; break 2
            fi
            git -C "$w" add -- "$f"
        done
    done
    rm -f "$one" "$pr" "$res"
    [ -z "$REBASE_PAROU" ] || return 1
    if ! python3 -I "$HOME/snx-lab/logcls/check_compile.py" "$w" >> "$log" 2>&1; then
        REBASE_PAROU="o check_compile.py falhou com os $n commits do rebase ($w)"; return 1
    fi
    echo "== $(date +%H:%M) rebase: compilando o worktree de macOS..." >> "$log"
    if ! (cd "$w" && . "$HOME/snx-lab/iphone/common.sh" > /dev/null 2>&1 && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" > /dev/null &&
          nice -n 10 cmake --build --preset macos --parallel "${JOBS:-6}") >> "$log" 2>&1 < /dev/null; then
        REBASE_PAROU="o build de macOS falhou com os $n commits do rebase ($w)"; return 1
    fi
    git -C "$w" diff --cached > "$out"
    [ -s "$out" ] || { REBASE_PAROU="o rebase nao deu diff ($w)"; return 1; }
    git -C "$cw" worktree remove --force "$w" >> "$log" 2>&1 || :
    echo "== $(date +%H:%M) rebase: $n commits de $br na main ${base:0:8}, check_compile.py e build OK" >> "$log"
}
