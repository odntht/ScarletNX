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
