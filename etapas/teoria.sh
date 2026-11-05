# etapas/teoria.sh: the theory pass of option 7 (Fernando, 2026-11-05). snx-etapas.sh sources this file after
# etapas/pr.sh. It is not a program: run testar-teorias.sh, which takes the pass lock and calls
#   snx-etapas.sh --teoria NOME JOGO RES
# Each variant of teorias/NOME.txt (teorias.py) runs on TARGET (ios or macos), with the runs alternated (v0 v1 v2 v0 v1
# v2...), so that the heat and the battery do not favor the first variants. Each run gets RES/<variant>/rN/medidas.json,
# and the end writes RES/RELATORIO.md. A recompile theory recompiles each variant one time, the base too, at the start.
# The base state (the game code of the Mac, the code and the ini of the game on the iPhone) always comes back: the EXIT
# and signal traps here, and pendencias() at the start of the next pass after a kill -9 (the markers below).
TEO_MAC_MARCA=$HERE/testes/.teoria-mac           # "<id> <the copy of the base folder>"
TEO_IOS_MARCA=$HERE/rodadas-ios/.teoria-pendente # "<id> <the folder with the code and the ini of the phone>"

# teo_restaura: the base state back, from the markers. The Mac marker on any target (it is local), the iPhone marker
# only on an iPhone pass (it needs the phone)
teo_restaura() {
    local id bk g
    if [ -s "$TEO_MAC_MARCA" ]; then
        read -r id bk < "$TEO_MAC_MARCA"
        g=$DATA/recompiled/$id
        if [ -d "$bk" ]; then
            rm -rf "$g.teoria-variante"
            { [ ! -d "$g" ] || mv "$g" "$g.teoria-variante"; } && mv "$bk" "$g" && rm -f "$TEO_MAC_MARCA" &&
                rm -rf "$g.teoria-variante" && info "Teoria: o codigo de $id no Mac voltou ao da base."
        else
            erro "Teoria: a copia da base de $id ($bk) sumiu. O codigo do Mac pode ser o de uma variante: recompile o jogo."
            rm -f "$TEO_MAC_MARCA"
        fi
    fi
    if [ "$TARGET" = ios ] && [ -s "$TEO_IOS_MARCA" ]; then
        read -r id bk < "$TEO_IOS_MARCA"
        if phone_put "$bk/code.snxobj" "Documents/recompiled/$id/${id}_code.snxobj" &&
            phone_put "$bk/game.ini" "Documents/recompiled/$id/$id.ini"; then
            rm -f "$TEO_IOS_MARCA"; info "Teoria: o codigo e o ini de $id no iPhone voltaram aos de antes."
        else
            erro "Teoria: o codigo de $id no iPhone ainda e o de uma variante. A proxima passada do iPhone tenta de novo ($bk)."
        fi
    fi
    [ "$TARGET" = ios ] && exp_restaura
    return 0
}

# teo_ini_ios GID SEGUNDOS KV...: one iPhone run with the keys in the game ini, and the ini of before after it
# (exp_joga_ios). The dated backup and the warning about the global settings.ini, as experimentos_da_falha does
teo_ini_ios() {
    local gid=$1 secs=$2 remoto tmp bk kv filtro="" chave
    shift 2
    remoto="Library/scarletnx/config/recompiled/$gid/$gid.ini"
    tmp=$(mktemp -d)
    phone_get "$remoto" "$tmp/orig" || { erro "Nao li o ini do jogo no iPhone ($remoto)."; rm -rf "$tmp"; return 1; }
    mkdir -p "$HOME/snx-lab/iphone/ini-backups"
    bk=$HOME/snx-lab/iphone/ini-backups/$(date +%Y-%m-%d_%H%M%S)-$gid-teoria.ini
    cp "$tmp/orig" "$bk"
    for kv in "$@"; do filtro="$filtro|${kv%%=*}"; done
    { grep -v -E "^[[:space:]]*(${filtro#|})[[:space:]]*=" "$tmp/orig"; printf '%s\n' "$@"; } > "$tmp/novo"
    if phone_get "Library/scarletnx/config/settings.ini" "$tmp/global" 2>/dev/null; then
        for kv in "$@"; do
            chave=${kv%%=*}
            grep -qE "^[[:space:]]*$chave[[:space:]]*=" "$tmp/global" &&
                printf -- '- o settings.ini global tambem tem %s, e ele vence o ini do jogo\n' "$chave" >> "$TEO_RES/avisos.txt"
        done
    fi
    exp_joga_ios "$remoto" "$tmp/novo" "$bk" "$gid" "$secs"
    rm -rf "$tmp"
}

# etapa_teoria NOME JOGO RES
etapa_teoria() {
    local nome=$1 gid res=$3 i r kv pasta rd dir t0 t_ini tam abi_src abi g="" packs secs lim
    local args=() extra=()
    gid=$(game_id "$2") || { erro "Jogo desconhecido: $2"; return 1; }
    eval "$(python3 -I "$HERE/teorias.py" le "$nome")" || return 1
    case $TARGET in ios | macos) ;; *) erro "Teoria: so iPhone ou macOS na versao 1, nao $TARGET."; return 1 ;; esac
    is_sw2 "$gid" && { erro "Teoria: o Switch 2 fica fora da versao 1."; return 1; }
    TEO_RES=$res
    mkdir -p "$res"
    cp "$HERE/teorias/$nome.txt" "$res/teoria.txt"
    teo_restaura   # o que uma passada parada deixou
    trap 'teo_restaura; exit 130' INT TERM HUP
    trap 'teo_restaura' EXIT
    secs=60 lim=15
    # SNX_TEO_FPS: the limit of a speed theory, 0 (none) by default. The roteiro counts frames, so with no limit the
    # loading screens pass more frames than at 10 to 30 fps, and its presses land early: on 2026-11-05 the game-A
    # stayed in the hair menu. 30 is the iOS goal, and the roteiro holds at 10, 15 and 30
    [ "$TEO_DESEMPENHO" = 1 ] && secs=90 lim=${SNX_TEO_FPS:-0}
    export SNX_JOGA=1
    abi_src=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TOOLS/src/common/cpu/aarch64/cpu.h")
    info "Teoria $nome ($TEO_TITULO): $TARGET, $gid, ${#TEO_VARIANTES[@]} variantes x $TEO_CORRIDAS corridas de $secs s"
    if [ "$TARGET" = ios ]; then
        export SNX_IOS_FPS=10
        [ "$TEO_DESEMPENHO" = 1 ] && SNX_IOS_FPS=$lim
        if [ "$(cat "$RODADAS/.app-ios" 2>/dev/null)" != base ]; then
            erro "Teoria: o app do iPhone nao e o da base ($(cat "$RODADAS/.app-ios" 2>/dev/null || echo 'sem marca')). Rode uma passada do iPhone antes."
            return 1
        fi
        if [ "$TEO_TIPO" = recompile ]; then
            mkdir -p "$res/base-iphone"
            phone_get "Documents/recompiled/$gid/${gid}_code.snxobj" "$res/base-iphone/code.snxobj" &&
                phone_get "Documents/recompiled/$gid/$gid.ini" "$res/base-iphone/game.ini" ||
                { erro "Teoria: nao li o codigo ou o ini de $gid no iPhone."; return 1; }
            printf '%s %s\n' "$gid" "$res/base-iphone" > "$TEO_IOS_MARCA"
        fi
    elif [ "$TEO_TIPO" = recompile ]; then
        g=$DATA/recompiled/$gid
        [ -f "$g/${gid}_code.so" ] || { erro "Teoria: sem o jogo de macOS em $g. Rode o jogo uma vez no Mac antes."; return 1; }
        rm -rf "$g.teoria-base"
        cp -cR "$g" "$g.teoria-base" || { erro "Teoria: nao copiei a base de $g."; return 1; }
        printf '%s %s\n' "$gid" "$g.teoria-base" > "$TEO_MAC_MARCA"
    fi
    # 1. o recompile de cada variante, a base tambem (o mesmo commit para todas)
    if [ "$TEO_TIPO" = recompile ]; then
        for i in "${!TEO_VARIANTES[@]}"; do
            pasta=$res/${TEO_PASTAS[$i]}; mkdir -p "$pasta"
            args=(); for kv in ${TEO_VARIANTES[$i]}; do args+=("--$kv"); done
            wait_machine_free; antes_de_pesar "a recompilacao"
            info "Teoria: recompilando a variante ${TEO_VARIANTES[$i]} (de 4 a 60 minutos)..."
            t0=$(date +%s)
            if [ "$TARGET" = ios ]; then
                packs=$L/packs-ios-teorias/$nome/${TEO_PASTAS[$i]}
                (PACKS=$packs SRC=$TOOLS nice -n 10 "$L/iphone/recompile-ios.sh" "$gid" "${args[@]}") > "$pasta/recompile.txt" 2>&1 < /dev/null ||
                    { erro "Teoria: o recompile de ${TEO_VARIANTES[$i]} falhou ($pasta/recompile.txt)."; return 1; }
                tam=$(du -k "$packs/$gid/${gid}_code.snxobj" | cut -f1)
            else
                (SRC=$TOOLS nice -n 10 "$HERE/recompila-mac.sh" "$gid" "${args[@]}") > "$pasta/recompile.txt" 2>&1 < /dev/null ||
                    { erro "Teoria: o recompile de ${TEO_VARIANTES[$i]} falhou ($pasta/recompile.txt)."; return 1; }
                tam=$(du -k "$g/${gid}_code.so" | cut -f1)
                rm -rf "$pasta/code"; cp -cR "$g" "$pasta/code" || { erro "Teoria: nao guardei o codigo de ${TEO_VARIANTES[$i]}."; return 1; }
            fi
            printf '{"recompile_s": %d, "tamanho_mib": %s}\n' $(( $(date +%s) - t0 )) "$(awk -v k="$tam" 'BEGIN{printf "%.1f", k/1024}')" > "$pasta/variante.json"
        done
    fi
    # 2. as corridas, alternadas entre as variantes
    for ((r = 1; r <= TEO_CORRIDAS; r++)); do
        for i in "${!TEO_VARIANTES[@]}"; do
            pasta=$res/${TEO_PASTAS[$i]}; rd=$pasta/r$r; mkdir -p "$rd"
            wait_machine_free
            info "Teoria $nome: corrida $r de $TEO_CORRIDAS, variante ${TEO_VARIANTES[$i]}"
            t_ini=$(date +%s); dir=""
            if [ "$TARGET" = macos ]; then
                extra=(--fps_limit=$lim)
                if [ "$TEO_TIPO" = recompile ]; then
                    rm -rf "$g"; cp -cR "$pasta/code" "$g" || { erro "Teoria: nao pus o codigo de ${TEO_VARIANTES[$i]} no lugar."; return 1; }
                    # jogar_mac recompila a base por cima de um codigo de outro ABI: a variante nunca roda assim
                    abi=$(head -1 "$g/$gid.abi" 2>/dev/null)
                    [ "$abi" = "$abi_src" ] || { erro "Teoria: o codigo de ${TEO_VARIANTES[$i]} e do ABI ${abi:-?}, o runtime do $abi_src."; return 1; }
                else
                    for kv in ${TEO_VARIANTES[$i]}; do extra+=("--$kv"); done
                fi
                jogar_local "$gid" "$secs" "$TOOLS" "${extra[@]}"
                dir=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-mac/ 2>/dev/null | head -1)
            else
                if [ "$TEO_TIPO" = recompile ]; then
                    (PACKS=$L/packs-ios-teorias/$nome/${TEO_PASTAS[$i]} "$L/iphone/push-game-ios.sh" "$gid" --code-only) > "$rd/push.txt" 2>&1 < /dev/null ||
                        { erro "Teoria: o codigo de ${TEO_VARIANTES[$i]} nao foi para o iPhone ($rd/push.txt)."; return 1; }
                    jogar_com_toques "$gid" "$secs"
                else
                    # shellcheck disable=SC2086
                    teo_ini_ios "$gid" "$secs" ${TEO_VARIANTES[$i]}
                fi
                dir=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1)
            fi
            dir=${dir%/}
            if [ -n "$dir" ] && [ -s "$dir/game.log" ] && [ "$(stat -f %m "$dir/game.log")" -ge "$t_ini" ]; then
                cp "$dir/game.log" "$rd/game.log"
                printf '%s\n' "$dir" > "$rd/pasta-da-run.txt"   # as capturas ficam la
                # o log inteiro do iPhone: o trecho desta corrida no log de console do dia (teorias.py medidas)
                if [ -s "$dir/console.log" ]; then
                    n=$(grep -n '^===== ScarletNX starts' "$dir/console.log" | tail -1 | cut -d: -f1)
                    tail -n +"${n:-1}" "$dir/console.log" > "$rd/console-run.log"
                fi
                grep -m1 'memorystatus: kill' "$dir/syslog.txt" 2>/dev/null > "$rd/morte.txt"
                "$SCAN_BIN" --scan-log "$rd/game.log" > "$rd/game.scan.json" 2>/dev/null
                python3 -I "$HERE/travamento.py" "$rd/game.scan.json" "$rd/game.log" > /dev/null 2>&1 || :
                python3 -I "$HERE/classify.py" --morte "$rd/game.scan.json" "$rd/game.log" "$dir" > /dev/null 2>&1 || :
            else
                aviso "Teoria: a corrida $r de ${TEO_VARIANTES[$i]} nao deu log novo. Ela conta como sem valor."
            fi
            python3 -I "$HERE/teorias.py" medidas "$rd" "$TEO_DESEMPENHO" > /dev/null
        done
    done
    teo_restaura
    python3 -I "$HERE/teorias.py" relatorio "$res"
}

# snx-etapas.sh --teoria NOME JOGO RES: a passada de uma teoria, sem pergunta (o testar-teorias.sh chama assim)
if [ "${1:-}" = --teoria ]; then
    AUTO=1
    etapa_teoria "$2" "$3" "$4"
    exit $?
fi
