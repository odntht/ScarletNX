#!/bin/bash
# commita-pendentes.sh: makes the commits that stayed PENDENTE (the 1Password was locked), in the order of the rounds.
# Run it with Fernando at the Mac: each commit asks the 1Password for the signature. A commit that works removes its
# pair from pendentes/<branch>/ (the passes stop putting it in the base, because the branch has it now).
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
n=0 ok=0
for cmd in "$HERE"/pendentes/*/*.cmd; do
    [ -f "$cmd" ] || continue
    n=$((n + 1))
    out=$(bash "$cmd" 2>&1 | tail -1)
    echo "$(basename "${cmd%.cmd}"): $out"
    case $out in COMMIT*)
        rm -f "$cmd" "${cmd%.cmd}.diff"
        ok=$((ok + 1)) ;;
    esac
done
echo "$ok de $n commits feitos."
