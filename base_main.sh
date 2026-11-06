# base_main.sh: the passes use the local wt-main as it is. Fernando, 2026-11-04: main moves too much, and each move gave
# conflicts in the iPhone commits, so a pass no longer moves wt-main to origin/main. It only says how far behind it is.
#
#   atualiza_main LOG   fetches origin, and writes one line in LOG with the number of commits that wt-main is behind
#                       origin/main. It never moves wt-main. It builds wt-main for macOS when that build is missing or old
#
# To move wt-main by hand: git -C ~/snx-lab/wt-main checkout --detach origin/main, with no pass running.
# The patches that the rounds accepted (logcls/aceitos in wt-commits) stay: snx-etapas.sh puts them on top of wt-main.
atualiza_main() {
    local log=$1 w=$HOME/snx-lab/wt-main t=$HOME/snx-lab/logcls/testes depois atras
    depois=$(git -C "$w" rev-parse --short=8 HEAD)
    # a fetch only moves origin/main, not the checkout, so it is safe while another pass runs
    if git -C "$w" fetch -q origin 2>> "$log"; then
        atras=$(git -C "$w" rev-list --count HEAD..origin/main)
        if [ "$atras" -gt 0 ]; then
            echo "== $(date +%H:%M) AVISO: a wt-main ($depois) esta $atras commits atras da origin/main. A passada usa a wt-main local" | tee -a "$log"
        else
            echo "== $(date +%H:%M) main: a wt-main ($depois) esta na origin/main de agora" | tee -a "$log"
        fi
    else
        echo "== $(date +%H:%M) main: o fetch falhou (rede?), sem a conta de commits atras. A passada usa a wt-main local ($depois)" | tee -a "$log"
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

# atualiza_sw2 LOG: the base of the Switch 2 passes (wt-switch2, SRC of lib/config.sh) follows the branch sw2, the
# newest Switch 2 branch (Fernando, 2026-11-06: main, feat/ounce, ounce/game-B and the other Switch 2 branches, in the
# workspace nukualofa). wt-switch2 stays a worktree of its own, detached at the commit of sw2. A pass never writes into
# the workspace, where a person can have work that is not in a commit. A wt-switch2 with changes stays as it is. The
# macOS build of wt-switch2 follows when it is missing or old (build/macos/.base-sw2)
atualiza_sw2() {
    local log=$1 w=$HOME/snx-lab/wt-switch2 t=$HOME/snx-lab/logcls/testes alvo agora
    alvo=$(git -C "$w" rev-parse --short=9 sw2 2>/dev/null) || { echo "== $(date +%H:%M) sw2: a branch sw2 nao existe, a passada usa a wt-switch2 como esta" | tee -a "$log"; return 0; }
    agora=$(git -C "$w" rev-parse --short=9 HEAD)
    if [ "$agora" != "$alvo" ]; then
        if [ -n "$(git -C "$w" status --porcelain --untracked-files=no)" ]; then
            echo "== $(date +%H:%M) AVISO: a wt-switch2 tem mudancas sem commit, entao ela fica em $agora e nao vai para a sw2 ($alvo)" | tee -a "$log"
        elif git -C "$w" checkout -q --detach "$alvo" 2>> "$log"; then
            echo "== $(date +%H:%M) sw2: a wt-switch2 foi de $agora para a sw2 ($alvo)" | tee -a "$log"
        else
            echo "== $(date +%H:%M) AVISO: a wt-switch2 nao foi para a sw2 ($alvo), a passada usa $agora" | tee -a "$log"
        fi
    else
        echo "== $(date +%H:%M) sw2: a wt-switch2 esta na sw2 ($alvo)" | tee -a "$log"
    fi
    agora=$(git -C "$w" rev-parse --short=9 HEAD)
    if [ ! -x "$w/build/macos/scarletnx" ] || [ "$(cat "$w/build/macos/.base-sw2" 2>/dev/null)" != "$agora" ]; then
        echo "== $(date +%H:%M) sw2: compilando a wt-switch2 de macOS ($agora)..." | tee -a "$log"
        if (cd "$w" && . "$HOME/snx-lab/iphone/common.sh" > /dev/null 2>&1 && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" > /dev/null &&
            nice -n 10 cmake --build --preset macos --parallel "${JOBS:-6}") > "$t/build-wt-switch2.txt" 2>&1 < /dev/null; then
            printf '%s\n' "$agora" > "$w/build/macos/.base-sw2"
        else
            echo "== $(date +%H:%M) sw2: a build da wt-switch2 falhou ($t/build-wt-switch2.txt)" | tee -a "$log"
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
            if ! limite 900 claude -p --model claude-opus-5-5 --setting-sources project < "$pr" > "$res" 2>> "$log" || [ ! -s "$res" ]; then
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
