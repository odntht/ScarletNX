# lib/trava.sh: the pass lock of a platform, shared by testar-prs.sh and testar-teorias.sh (2026-11-05). Source it.
# toma_trava TARGET DONO: waits for testes/.lock (macos), .lock-ios, .lock-sim, .lock-mini or .lock-sw2 (sw2), takes it and writes DONO
# with the PID into its file dono. A lock whose PID is gone is stale, and it goes. Sets LOCK. The caller frees it in its
# EXIT trap: rm -f "$LOCK/dono"; rmdir "$LOCK"
toma_trava() {
    local n=0 pid
    LOCK=$HERE/testes/.lock
    [ "$1" = ios ] && LOCK=$HERE/testes/.lock-ios
    [ "$1" = sim ] && LOCK=$HERE/testes/.lock-sim
    [ "$1" = mini ] && LOCK=$HERE/testes/.lock-mini
    [ "$1" = sw2 ] && LOCK=$HERE/testes/.lock-sw2
    mkdir -p "$HERE/testes"
    while ! mkdir "$LOCK" 2>/dev/null; do
        pid=$(grep -oE 'PID [0-9]+' "$LOCK/dono" 2>/dev/null | head -1 | cut -d' ' -f2)
        if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
            echo "$(date +%H:%M) a trava $(basename "$LOCK") era de uma passada que morreu (PID $pid): tirei"
            rm -f "$LOCK/dono"; rmdir "$LOCK" 2>/dev/null; continue
        fi
        [ $((n % 10)) -eq 0 ] && echo "$(date +%H:%M) esperando: $(cat "$LOCK/dono" 2>/dev/null || echo "outra passada") esta rodando. Comeco quando ela terminar."
        n=$((n + 1)); sleep 30
    done
    printf '%s, PID %s, desde %s\n' "$2" "$$" "$(date +%H:%M)" > "$LOCK/dono"
}
