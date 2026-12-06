# base_main.sh: the bases of the passes. Since 2026-11-16 a pass moves wt-main to origin/main again (atualiza_main), and
# the Apple bases follow the branch apple (APPLE).
#
#   atualiza_main LOG   fetches origin, and moves wt-main to origin/main when it is clean and no other pass lives
#                       (2026-11-16). Else it writes how many commits wt-main is behind. It builds wt-main for macOS when that build is missing or old
#
# To move wt-main by hand: git -C ~/snx-lab/wt-main checkout --detach origin/main, with no pass running.
# The patches that the rounds accepted (logcls/aceitos in wt-commits) stay: snx-etapas.sh puts them on top of wt-main.
# APPLE (Fernando, 2026-11-16): main unified the code of Switch 1 and Switch 2, and one branch, apple, of the workspace
# raleigh, now has all the Apple work. Each base worktree of the iPhone, the simulator, the Mac and Switch 2 follows it,
# each one detached at its commit. The old branches (iphone, macos, simulador, sw2-macos, sw2-ios) are no longer used
APPLE=apple
# limpa_runs LOG [DIR...] (M275, 2026-11-16: iphone/runs tinha 153 GB, e o disco 97%): cada pasta de DIR (por padrao
# iphone/runs e shots) com mais de 7 dias sai inteira, e uma com mais de 1 dia fica so com 3 shot_N.ppm (o primeiro, o do
# meio e o ultimo). Uma run tem uns 200 .ppm de 6 MB, e nenhuma etapa le os shots de uma run de outro dia. Fica a pasta que
# o MELHORIAS.md ou um arquivo de aceitos/ cita. Uma vez por processo: a passada chama atualiza_main ou atualiza_branch
limpa_runs() {
    local log=$1 d p n cit velhas=0 finas=0 kb0 kb1
    shift
    [ -n "${LIMPA_FEITO:-}" ] && return 0
    LIMPA_FEITO=1
    # o teste so limpa as pastas que ele mesmo da: sem DIR, o testa-pipeline.sh nao toca nas runs de verdade
    [ $# -gt 0 ] || { [ -n "${SNX_TESTA_LIMPO:-}" ] && return 0; set -- "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}" "$HOME/snx-lab/shots"; }
    cit=$(cat "$HOME/snx-lab/logcls/MELHORIAS.md" "$HOME/snx-lab/logcls/aceitos/"* 2>/dev/null)
    for d in "$@"; do
        [ -d "$d" ] || continue
        kb0=$(du -sk "$d" | cut -f1)
        while IFS= read -r p; do
            n=${p##*/}
            [ -n "$n" ] && [ "${p%/*}" = "$d" ] || continue   # so uma pasta direto em DIR
            case $cit in *"$n"*) continue ;; esac
            if [ -n "$(find "$p" -maxdepth 0 -mtime +7)" ]; then
                rm -rf -- "$p" && velhas=$((velhas + 1))
            else
                # um glob, nao um laco com < <(...): no bash 3.2 do macOS, cada < <(...) de um laco numa funcao deixa um
                # descritor aberto. Em 2026-11-18, 323 pastas passaram do limite de 256 do Terminal ("Too many open
                # files"), e o fetch da passada falhou. O glob vem em ordem, e sem shot nenhum fica so o padrao (1 item)
                local shots=("$p"/shot_*.ppm) i
                [ ${#shots[@]} -gt 3 ] || continue
                for i in "${!shots[@]}"; do
                    [ "$i" -eq 0 ] || [ "$i" -eq $(( ${#shots[@]} / 2 )) ] || [ "$i" -eq $(( ${#shots[@]} - 1 )) ] || rm -f -- "${shots[$i]}"
                done
                finas=$((finas + 1))
            fi
        done <<< "$(find "$d" -mindepth 1 -maxdepth 1 -type d -mtime +1)"
        kb1=$(du -sk "$d" | cut -f1)
        [ $((velhas + finas)) -gt 0 ] && echo "== $(date +%H:%M) limpeza de $d: $velhas pasta(s) com mais de 7 dias, $finas com so 3 shots, $(( (kb0 - kb1) / 1024 )) MB livres" | tee -a "$log"
        velhas=0 finas=0
    done
    return 0
}
atualiza_main() {
    local log=$1 w=$HOME/snx-lab/wt-main t=$HOME/snx-lab/logcls/testes depois atras
    limpa_runs "$log"
    depois=$(git -C "$w" rev-parse --short=8 HEAD)
    # the fetch only moves origin/main. The checkout moves below, only with no other pass alive
    if git -C "$w" fetch -q origin 2>> "$log"; then
        atras=$(git -C "$w" rev-list --count HEAD..origin/main)
        # 2026-11-16 (Fernando): the Apple bases follow the branch apple, and nobody commits on wt-main now. So the pass
        # moves wt-main to origin/main, when it has no change and no other pass lives (a lock with a live PID that is not
        # this pass). The rule of 2026-11-04 (only a warning) came from the conflicts of the iPhone commits on wt-main
        local d pid outra=""
        for d in "$t"/.lock "$t"/.lock-*; do
            [ -d "$d" ] || continue
            pid=$(grep -oE 'PID [0-9]+' "$d/dono" 2>/dev/null | head -1 | cut -d' ' -f2)
            [ -n "$pid" ] && [ "$pid" != "$$" ] && kill -0 "$pid" 2>/dev/null && outra=${d##*/}
        done
        if [ "$atras" -gt 0 ] && [ -z "$outra" ] && [ -z "$(git -C "$w" status --porcelain --untracked-files=no)" ] &&
            git -C "$w" checkout -q --detach origin/main 2>> "$log"; then
            echo "== $(date +%H:%M) main: a wt-main foi de $depois para a origin/main ($(git -C "$w" rev-parse --short=8 HEAD), $atras commits)" | tee -a "$log"
            depois=$(git -C "$w" rev-parse --short=8 HEAD)
        elif [ "$atras" -gt 0 ]; then
            local porque="tem mudancas sem commit"
            [ -n "$outra" ] && porque="a passada da $outra roda"
            echo "== $(date +%H:%M) AVISO: a wt-main ($depois) esta $atras commits atras da origin/main e fica ($porque). A passada usa a wt-main local" | tee -a "$log"
        else
            echo "== $(date +%H:%M) main: a wt-main ($depois) esta na origin/main de agora" | tee -a "$log"
        fi
    else
        echo "== $(date +%H:%M) main: o fetch falhou (rede?), sem a conta de commits atras. A passada usa a wt-main local ($depois)" | tee -a "$log"
    fi
    porta_probes_de "$log" "$w"
    # a build de macOS da wt-main e o recompilador, o --scan-log e os headers gerados que o check_compile.py le. Velha,
    # ela deu "no member named ir_stats" numa probe sem erro (2026-10-31): a medicao parou sem rodar
    if [ ! -x "$w/build/macos/scarletnx" ] || [ "$(cat "$w/build/macos/.base-main" 2>/dev/null)" != "$depois" ]; then
        echo "== $(date +%H:%M) main: compilando a wt-main de macOS ($depois)..." | tee -a "$log"
        if (cd "$w" && . "$HOME/snx-lab/iphone/common.sh" > /dev/null 2>&1 && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" > /dev/null &&
            nice -n 10 cmake --build --preset macos --parallel "${JOBS:-6}") > "$t/build-wt-main.txt" 2>&1 < /dev/null; then
            printf '%s\n' "$depois" > "$w/build/macos/.base-main"
        else
            echo "== $(date +%H:%M) main: a build da wt-main falhou ($t/build-wt-main.txt)" | tee -a "$log"
            return 1
        fi
    fi
}

# atualiza_branch LOG WT BRANCH: the base worktree WT of a pass (SRC of lib/config.sh) follows BRANCH, the newest branch
# of a workspace. WT stays a worktree of its own, detached at the commit of BRANCH, and is made when it is missing. A
# pass never writes into the workspace, where a person can have work that is not in a commit. A WT with changes stays
# as it is. The macOS build of WT follows when it is missing or old (build/macos/.base-BRANCH)
# porta_probes_de LOG TREE: the probes of the folder of TREE that no longer apply get a port to its HEAD, or an entry of
# MELHORIAS.md (porta_probes.py, M700, 2026-11-10: the move of the sw2-macos to main broke 7 probes at once). Only a
# tree with a probe folder of its own: the others use probes/, which follows the wt-main. For wt-switch2, also the probes
# of probes/ with no copy in probes/switch2 that do not apply (--main): their port goes into probes/switch2
porta_probes_de() {
    local log=$1 w=$2 d c out m="" L=$HOME/snx-lab/logcls
    case $(basename "$w") in
        wt-switch2) d=$L/probes/switch2 c=SW2 m=$L/probes ;;
        wt-switch2-ios) d=$L/probes/switch2-ios c=SW2 ;;
        wt-iphone) d=$L/probes/ios c=iOS ;;
        wt-main) d=$L/probes c=Script ;;
        *) return 0 ;;
    esac
    [ -d "$d" ] || return 0
    out=$(python3 -I "$L/porta_probes.py" "$w" "$d" --categoria "$c" ${m:+--main "$m"} 2>&1) || :
    [ -n "$out" ] || return 0
    printf '%s\n' "$out" | sed "s/^/== $(date +%H:%M) /" | tee -a "$log"
    git -C "$L" add -- "$d" MELHORIAS.md 2> /dev/null &&
        git -C "$L" commit -q -m "probes: porta_probes.py para a $(basename "$w") ($(git -C "$w" rev-parse --short=9 HEAD))" -- "$d" MELHORIAS.md 2> /dev/null || :
}
atualiza_branch() {
    local log=$1 w=$2 b=$3 t=$HOME/snx-lab/logcls/testes n alvo agora
    limpa_runs "$log"
    n=$(basename "$w")
    alvo=$(git -C "$HOME/Documents/ScarletNX" rev-parse --short=9 "$b" 2>/dev/null) || { echo "== $(date +%H:%M) $b: a branch $b nao existe, a passada usa a $n como esta" | tee -a "$log"; return 0; }
    if [ ! -e "$w/.git" ]; then
        git -C "$HOME/Documents/ScarletNX" worktree add -q --detach "$w" "$alvo" 2>> "$log" ||
            { echo "== $(date +%H:%M) $b: nao consegui criar a $n" | tee -a "$log"; return 1; }
        echo "== $(date +%H:%M) $b: a $n nasceu na $b ($alvo)" | tee -a "$log"
    fi
    agora=$(git -C "$w" rev-parse --short=9 HEAD)
    if [ "$agora" != "$alvo" ]; then
        if [ -n "$(git -C "$w" status --porcelain --untracked-files=no)" ]; then
            echo "== $(date +%H:%M) AVISO: a $n tem mudancas sem commit, entao ela fica em $agora e nao vai para a $b ($alvo)" | tee -a "$log"
        elif git -C "$w" checkout -q --detach "$alvo" 2>> "$log"; then
            echo "== $(date +%H:%M) $b: a $n foi de $agora para a $b ($alvo)" | tee -a "$log"
        else
            echo "== $(date +%H:%M) AVISO: a $n nao foi para a $b ($alvo), a passada usa $agora" | tee -a "$log"
        fi
    else
        echo "== $(date +%H:%M) $b: a $n esta na $b ($alvo)" | tee -a "$log"
    fi
    agora=$(git -C "$w" rev-parse --short=9 HEAD)
    porta_probes_de "$log" "$w"
    if [ ! -x "$w/build/macos/scarletnx" ] || [ "$(cat "$w/build/macos/.base-$b" 2>/dev/null)" != "$agora" ]; then
        echo "== $(date +%H:%M) $b: compilando a $n de macOS ($agora)..." | tee -a "$log"
        if (cd "$w" && . "$HOME/snx-lab/iphone/common.sh" > /dev/null 2>&1 && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" > /dev/null &&
            nice -n 10 cmake --build --preset macos --parallel "${JOBS:-6}") > "$t/build-$n.txt" 2>&1 < /dev/null; then
            printf '%s\n' "$agora" > "$w/build/macos/.base-$b"
        else
            echo "== $(date +%H:%M) $b: a build da $n falhou ($t/build-$n.txt)" | tee -a "$log"
            return 1
        fi
    fi
}

# atualiza_sw2 LOG: wt-switch2, the base of the Switch 2 passes on the Mac, follows APPLE
atualiza_sw2() { atualiza_branch "$1" "$HOME/snx-lab/wt-switch2" "$APPLE"; }
# atualiza_sw2_ios LOG: the Switch 2 passes on iOS (option 2 with a Switch 2 game) use wt-switch2-ios, which follows APPLE. It is a worktree
# apart from wt-switch2, so the two passes can run together
atualiza_sw2_ios() { atualiza_branch "$1" "$HOME/snx-lab/wt-switch2-ios" "$APPLE"; }

# atualiza_sim LOG: wt-simulador (SRC of the simulator passes) follows APPLE. wt-main stays the base of the iPhone and the Mac. wt-sim is only where the app compiles
atualiza_sim() { atualiza_branch "$1" "$HOME/snx-lab/wt-simulador" "$APPLE"; }
# the iPhone passes: wt-iphone follows APPLE
atualiza_iphone() { atualiza_branch "$1" "$HOME/snx-lab/wt-iphone" "$APPLE"; }

# atualiza_macos LOG: the base of the macOS passes of Switch 1 games (wt-macos, SRC of lib/config.sh) follows APPLE.
# wt-macos is a worktree of its own, detached at the commit of APPLE, made here when it is missing. A pass never writes
# into the workspace. A wt-macos with changes stays as it is. Its macOS build follows when it is missing or old
# (build/macos/.base-macos). The iPhone passes keep the wt-main
atualiza_macos() {
    local log=$1 w=$HOME/snx-lab/wt-macos t=$HOME/snx-lab/logcls/testes alvo agora
    alvo=$(git -C "$HOME/snx-lab/wt-main" rev-parse --short=9 "$APPLE" 2>/dev/null) ||
        { echo "== $(date +%H:%M) macos: a branch $APPLE nao existe, a passada usa a wt-main" | tee -a "$log"; return 0; }
    if [ ! -d "$w" ]; then
        git -C "$HOME/snx-lab/wt-main" worktree add -q --detach "$w" "$alvo" 2>> "$log" ||
            { echo "== $(date +%H:%M) AVISO: a wt-macos nao foi criada, a passada usa a wt-main" | tee -a "$log"; return 0; }
        echo "== $(date +%H:%M) macos: a wt-macos foi criada na macos ($alvo)" | tee -a "$log"
    fi
    agora=$(git -C "$w" rev-parse --short=9 HEAD)
    if [ "$agora" != "$alvo" ]; then
        if [ -n "$(git -C "$w" status --porcelain --untracked-files=no)" ]; then
            echo "== $(date +%H:%M) AVISO: a wt-macos tem mudancas sem commit, entao ela fica em $agora e nao vai para a macos ($alvo)" | tee -a "$log"
        elif git -C "$w" checkout -q --detach "$alvo" 2>> "$log"; then
            echo "== $(date +%H:%M) macos: a wt-macos foi de $agora para a macos ($alvo)" | tee -a "$log"
        else
            echo "== $(date +%H:%M) AVISO: a wt-macos nao foi para a macos ($alvo), a passada usa $agora" | tee -a "$log"
        fi
    else
        echo "== $(date +%H:%M) macos: a wt-macos esta na macos ($alvo)" | tee -a "$log"
    fi
    agora=$(git -C "$w" rev-parse --short=9 HEAD)
    if [ ! -x "$w/build/macos/scarletnx" ] || [ "$(cat "$w/build/macos/.base-macos" 2>/dev/null)" != "$agora" ]; then
        echo "== $(date +%H:%M) macos: compilando a wt-macos ($agora)..." | tee -a "$log"
        if (cd "$w" && . "$HOME/snx-lab/iphone/common.sh" > /dev/null 2>&1 && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" > /dev/null &&
            nice -n 10 cmake --build --preset macos --parallel "${JOBS:-6}") > "$t/build-wt-macos.txt" 2>&1 < /dev/null; then
            printf '%s\n' "$agora" > "$w/build/macos/.base-macos"
        else
            echo "== $(date +%H:%M) macos: a build da wt-macos falhou ($t/build-wt-macos.txt)" | tee -a "$log"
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
    local src=$1 br=$2 cw=$3 out=$4 log=$5 w=${ACUM:-$HOME/snx-lab/wt-acum} base mb c nome f conf one pr res n=0
    # one temporary worktree for each platform (the ACUM of lib/config.sh), so a pass does not remove the worktree of
    # another pass in the middle of its rebase
    w=${w/wt-acum/wt-rebase-alvo}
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
            echo "== rebase: $nome, conflito em $f: o Claude resolve (Sonnet, depois Opus)" >> "$log"
            # through oc.py (plan part A, item 9, 2026-11-15): Sonnet then Opus, the read tools in the worktree, the
            # secret places closed, and a line in oc-chamadas.tsv. 1800 s: 900 s for each model
            if ! SNX_ETAPA=rebase limite 1800 python3 -I "$HOME/snx-lab/logcls/oc.py" --ask-claude --tools Read,Grep,Glob \
                    --cwd "$w" < "$pr" > "$res" 2>> "$log" || [ ! -s "$res" ]; then
                REBASE_PAROU="$nome ($f: o Claude nao respondeu)"; break 2
            fi
            if grep -qx 'NAO RESOLVE' "$res"; then REBASE_PAROU="$nome ($f: o Claude nao resolve o conflito)"; break 2; fi
            sed -e '1{/^```/d;}' -e '${/^```/d;}' "$res" > "$w/$f"
            if grep -qE '^(<<<<<<< |=======$|>>>>>>> )' "$w/$f"; then
                REBASE_PAROU="$nome ($f: o Claude deixou marcas de conflito)"; break 2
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

# M671: o disco para um jogo. ID, FATOR (quantas vezes o NSP a recompilacao ocupa), EXTRA (GiB fixos), PRONTO (o arquivo que
# prova o jogo ja compilado: so o piso conta). Volta 0 se cabe no piso de 15 GiB. Deixa DISCO_LIVRE e DISCO_PRECISA para a mensagem
disco_ok() {
    local id=$1 fator=$2 extra=$3 pronto=$4 nsp=0
    DISCO_LIVRE=$(( $(df -k "$HOME" | awk 'NR==2{print $4}') / 1048576 ))
    [ -f "$pronto" ] || nsp=$(( $(du -ck "$GAMES"/*"$id"* 2>/dev/null | tail -1 | cut -f1) / 1048576 ))
    [ "$nsp" -eq 0 ] && extra=0
    DISCO_PRECISA=$(( fator * nsp + extra ))
    [ $(( DISCO_LIVRE - DISCO_PRECISA )) -ge 15 ]
}
