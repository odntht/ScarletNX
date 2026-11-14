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
TEO_IOS_RT_MARCA=$HERE/rodadas-ios/.teoria-runtime # tipo runtime on the iPhone: the app of a variant is on the phone
# tipo app (2026-11-06): line 1 the base app (rodadas-ios/.app-ios-pasta), line 2 the app on the iPhone now
TEO_APP_MARCA=$HERE/rodadas-ios/.teoria-app
teo_save_sv="${LAB_HOME:-$HOME/snx-lab/home}/Library/Application Support/scarletnx/save"
LC_BUNDLE=com.kdt.livecontainer.${TEAM:-}        # LiveContainer, which runs the static app as a guest

# teo_lc_liga GUEST: phone_put and phone_get go to the guest folder GUEST in the container of LiveContainer, for the
# runs of modo=livecontainer. ~/snx-lab/iphone is read-only, so the two functions get a wrapper here. A read that
# fails takes the HTTP copy of the log (sink_copy), whose name has no guest folder. Nothing when it is already on
teo_lc_liga() {
    declare -F teo_put_orig > /dev/null && return 0
    eval "teo_put_orig() $(declare -f phone_put | tail -n +2)"
    eval "teo_get_orig() $(declare -f phone_get | tail -n +2)"
    TEO_LC_DADOS=$1
    phone_put() { BUNDLE=$LC_BUNDLE teo_put_orig "$1" "$TEO_LC_DADOS/$2"; }
    phone_get() { BUNDLE=$LC_BUNDLE teo_get_orig "$TEO_LC_DADOS/$1" "$2" || sink_copy "$1" "$2"; }
    export SNX_IOS_LC=1 SNX_IOS_LC_DADOS=$1
}
# teo_lc_solta: the two functions of before. Nothing when the redirect is off (also in a new shell after a kill -9)
teo_lc_solta() {
    declare -F teo_put_orig > /dev/null || return 0
    eval "phone_put() $(declare -f teo_put_orig | tail -n +2)"
    eval "phone_get() $(declare -f teo_get_orig | tail -n +2)"
    unset -f teo_put_orig teo_get_orig
    unset SNX_IOS_LC SNX_IOS_LC_DADOS TEO_LC_DADOS
}
# teo_lc_guest: the data folder of the ScarletNX guest in LiveContainer (Documents/Data/Application/<UUID>), the one
# folder there that has Library/scarletnx. Nothing and 1 when there is no such folder or more than one
teo_lc_guest() {
    local d n=0 g=""
    for d in $(limite 60 afcclient $(rede) -u "$UDID" --container "$LC_BUNDLE" -- ls Documents/Data/Application 2> /dev/null |
        grep -E '^[0-9A-Fa-f-]{36}$'); do
        limite 60 afcclient $(rede) -u "$UDID" --container "$LC_BUNDLE" -- ls "Documents/Data/Application/$d/Library/scarletnx" 2> /dev/null |
            grep -q -x -E 'config|state' && { n=$((n + 1)); g=Documents/Data/Application/$d; }
    done
    [ "$n" = 1 ] && printf '%s\n' "$g"
}
teo_marca_app() { printf '%s\n%s\n' "$1" "$2" > "$TEO_APP_MARCA.tmp" && mv "$TEO_APP_MARCA.tmp" "$TEO_APP_MARCA"; }
# teo_instala APP: the signed app folder APP on the iPhone, 300 s at most. The output goes to the pass folder
teo_instala() {
    info "Teoria: instalando $1 no iPhone..."
    printf '== %s %s\n' "$(date +%H:%M:%S)" "$1" >> "${TEO_RES:-$HERE/rodadas-ios}/instalacoes.txt"
    limite 300 xcrun devicectl device install app --device "$UDID" "$1" >> "${TEO_RES:-$HERE/rodadas-ios}/instalacoes.txt" 2>&1
}
# teo_validade APP FIM: 1 when the profile of the signed app folder APP ends before the epoch FIM (a free profile
# lasts 7 days)
teo_validade() {
    local e t
    e=$(security cms -D -i "$1/embedded.mobileprovision" 2> /dev/null | plutil -extract ExpirationDate raw -o - - 2> /dev/null)
    t=$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$e" +%s 2> /dev/null) || { erro "Teoria: nao li a validade de $1."; return 1; }
    [ "$t" -ge "$2" ] || { erro "Teoria: a assinatura de $1 vence em $e, antes do fim da passada. Assine o app de novo."; return 1; }
}
# teo_app_checa GID SEGUNDOS: the checks of a tipo app pass, before the first run. It sets TEO_APP_BASE, TEO_APP_JIT,
# TEO_APP_EST and TEO_LC_GUEST
teo_app_checa() {
    local gid=$1 fim m f
    [ "$TARGET" = ios ] || { erro "Teoria: o tipo app roda so no iPhone, nao em $TARGET."; return 1; }
    TEO_APP_BASE=$(cat "$RODADAS/.app-ios-pasta" 2> /dev/null)
    [ -d "$TEO_APP_BASE" ] || {
        erro "Teoria: nao sei qual app e o da base ($RODADAS/.app-ios-pasta). Uma passada do iPhone escreve o arquivo. Se o app do iPhone e o de JIT mais novo, rode:"
        erro "  ls -1dt ~/snx-lab/ios-signed/*/scarletnx.app | head -1 > $RODADAS/.app-ios-pasta"
        return 1; }
    TEO_APP_JIT=$(ls -1dt "$HOME"/snx-lab/ios-signed/*/scarletnx.app 2> /dev/null | head -1)
    TEO_APP_EST=$(ls -1dt "$HOME"/snx-lab/ios-signed-static/*/scarletnx.app 2> /dev/null | head -1)
    fim=$(( $(date +%s) + ${#TEO_MODOS[@]} * TEO_CORRIDAS * ($2 + 150) + 1800 ))   # the runs, their waits, the installs
    teo_validade "$TEO_APP_BASE" "$fim" || return 1
    for m in "${TEO_MODOS[@]}"; do
        case $m in
        jit) f=$TEO_APP_JIT ;;
        estatico) f=$TEO_APP_EST ;;
        *) continue ;;
        esac
        [ -n "$f" ] && [ -d "$f" ] || { erro "Teoria: sem o app do modo $m (~/snx-lab/ios-signed$([ "$m" = estatico ] && echo -static)/*/scarletnx.app)."; return 1; }
        teo_validade "$f" "$fim" || return 1
    done
    case " ${TEO_MODOS[*]} " in *" livecontainer "*) ;; *) return 0 ;; esac
    limite 60 xcrun devicectl device info apps --device "$UDID" --bundle-id "$LC_BUNDLE" 2> /dev/null | grep -q "$LC_BUNDLE" ||
        { erro "Teoria: o LiveContainer ($LC_BUNDLE) nao esta no iPhone."; return 1; }
    TEO_LC_GUEST=$(teo_lc_guest) ||
        { erro "Teoria: nao achei uma pasta so do ScarletNX dentro do LiveContainer (Documents/Data/Application/*/Library/scarletnx)."; return 1; }
    limite 60 afcclient $(rede) -u "$UDID" --container "$LC_BUNDLE" -- ls "$TEO_LC_GUEST/Documents/recompiled/$gid" 2> /dev/null | grep -q -x "$gid.ini" ||
        { erro "Teoria: o jogo $gid nao esta no ScarletNX do LiveContainer ($TEO_LC_GUEST/Documents/recompiled/$gid)."; return 1; }
}
# teo_app_poe MODO: the app of the mode on the iPhone, and the variables of jogar_com_toques. All modes open with no
# UI driver: with LiveContainer installed, the free profile has no slot for it. The guest is a static app, so it gets
# SNX_IOS_SEM_JIT too (the missed code goes to the hints). 1 when an install fails
teo_app_poe() {
    local app
    unset SNX_IOS_SEM_JIT
    export SNX_IOS_SEM_SENHA=1
    case $1 in
    livecontainer) export SNX_IOS_SEM_JIT=1; teo_lc_liga "$TEO_LC_GUEST"; return 0 ;;
    estatico) export SNX_IOS_SEM_JIT=1; app=$TEO_APP_EST ;;
    *) app=$TEO_APP_JIT ;;
    esac
    [ "$app" = "$(sed -n 2p "$TEO_APP_MARCA" 2> /dev/null)" ] && return 0
    echo teste > "$RODADAS/.app-ios"
    # "?" during the install: after a kill -9 in it, the restore does not know the app, and installs the base
    teo_marca_app "$(sed -n 1p "$TEO_APP_MARCA")" "?"
    teo_instala "$app" || return 1
    teo_marca_app "$(sed -n 1p "$TEO_APP_MARCA")" "$app"
}

# teo_restaura: the base state back, from the markers. The Mac marker on any target (it is local), the iPhone marker
# only on an iPhone pass (it needs the phone)
teo_restaura() {
    local id bk g base atual
    # save: novo puts the lab's save back (the runs' own saves go)
    if [ -n "${teo_save_sv:-}" ] && [ -d "$teo_save_sv.teoria-guardado" ]; then
        rm -rf "$teo_save_sv" && mv "$teo_save_sv.teoria-guardado" "$teo_save_sv"
    fi
    teo_lc_solta   # first: the restores below write to the normal app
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
    # tipo app: the base app back. With .app-ios = base, a later pass of the pipeline installed its own base, and the
    # marker is old. A failed install keeps the marker for the next iPhone pass
    if [ "$TARGET" = ios ] && [ -s "$TEO_APP_MARCA" ]; then
        base=$(sed -n 1p "$TEO_APP_MARCA") atual=$(sed -n 2p "$TEO_APP_MARCA")
        if [ "$(cat "$RODADAS/.app-ios" 2> /dev/null)" = base ]; then
            rm -f "$TEO_APP_MARCA"
        elif [ "$atual" = "$base" ] || teo_instala "$base"; then
            echo base > "$RODADAS/.app-ios"; rm -f "$TEO_APP_MARCA"; info "Teoria: o app da base voltou ao iPhone ($base)."
        else
            teo_marca_app "$base" "?"
            erro "Teoria: o app da base nao voltou ao iPhone ($base). A proxima passada do iPhone tenta de novo."
        fi
    fi
    [ "$TARGET" = ios ] && exp_restaura
    # tipo runtime on the iPhone: the app of the last variant stays on the phone. The mark tells the next pass of the
    # iPhone to install the app of its base (confere_iphone, testar-iphone.sh)
    if [ "$TARGET" = ios ] && [ -n "${TEO_IOS_RT_MARCA:-}" ] && [ -e "$TEO_IOS_RT_MARCA" ]; then
        echo desconhecido > "$RODADAS/.app-ios"
        rm -f "$TEO_IOS_RT_MARCA"
        info "Teoria: o app de uma variante ficou no iPhone. A proxima passada do iPhone instala o da base."
    fi
    # tipo runtime: a wt-test volta limpa, na base (a proxima passada faz o checkout dela)
    [ -n "${TEO_TESTE_SUJO:-}" ] && limpa_teste && TEO_TESTE_SUJO=""
    return 0
}

# teo_build_runtime PASTA ITENS...: tipo runtime, o runtime de macOS da base (SRC) mais os patch:NOME dos ITENS, na
# wt-test desta plataforma (a trava da teoria e a das passadas, entao nenhuma passada usa a wt-test agora). O binario fica
# em PASTA/scarletnx. O ABI do patch tem de ser o do jogo. So um pcs:ENDERECOS recompila o jogo (teo_recompila_pcs)
teo_build_runtime() {
    local pasta=$1 kv abi
    shift
    TEO_TESTE_SUJO=1
    limpa_teste && git -C "$TESTE" checkout -q --detach "${TEO_BASE:-$(git -C "$SRC" rev-parse HEAD)}" ||
        { erro "Teoria: nao pus a wt-test ($TESTE) na base."; return 1; }
    for kv in "$@"; do
        case $kv in
        patch:*)
            git -C "$TESTE" apply --recount "$HERE/teorias/patches/${kv#patch:}.patch" 2>> "$pasta/patch.txt" ||
                { erro "Teoria: o ${kv#patch:}.patch nao aplica na base ($pasta/patch.txt)."; return 1; } ;;
        pcs:*)   # o gancho da etapa 6d: o runtime loga os registradores antes de cada endereco (o recompile vem depois)
            git -C "$TESTE" apply --recount "$(probe_patch pcs-at)" 2>> "$pasta/patch.txt" ||
                { erro "Teoria: o pcs-at.patch nao aplica na base ($pasta/patch.txt)."; return 1; } ;;
        esac
    done
    abi=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TESTE/src/common/cpu/aarch64/cpu.h")
    [ "$abi" = "$abi_src" ] || { erro "Teoria: o patch muda o SNX_ABI ($abi_src para $abi). Isso pede o tipo recompile."; return 1; }
    wait_machine_free
    (cd "$TESTE" && antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/macos" && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" > /dev/null &&
        nice -n 10 cmake --build --preset macos --parallel "$JOBS") > "$pasta/build.txt" 2>&1 < /dev/null ||
        { erro "Teoria: o build de $* falhou ($pasta/build.txt)."; return 1; }
    cp -c "$TESTE/build/macos/scarletnx" "$pasta/scarletnx" || { erro "Teoria: nao guardei o runtime de $*."; return 1; }
}

# teo_diff_ios PASTA ITENS...: tipo runtime on the iPhone (2026-11-06), the patch:NOME of the ITENS on the base
# (TEO_BASE, or the HEAD of SRC), as one diff in PASTA/variante.diff. No build here: each install builds the no-JIT app
# of the diff (teo_app_runtime). A patch that changes the SNX_ABI is refused, because all variants run the same game code
teo_diff_ios() {
    local pasta=$1 kv abi
    shift
    TEO_TESTE_SUJO=1
    limpa_teste && git -C "$TESTE" checkout -q --detach "${TEO_BASE:-$(git -C "$SRC" rev-parse HEAD)}" ||
        { erro "Teoria: nao pus a wt-test ($TESTE) na base."; return 1; }
    abi_src=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TESTE/src/common/cpu/aarch64/cpu.h")
    for kv in "$@"; do
        case $kv in
        patch:*)
            git -C "$TESTE" apply --recount "$HERE/teorias/patches/${kv#patch:}.patch" 2>> "$pasta/patch.txt" ||
                { erro "Teoria: o ${kv#patch:}.patch nao aplica na base ($pasta/patch.txt)."; return 1; } ;;
        esac
    done
    abi=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TESTE/src/common/cpu/aarch64/cpu.h")
    [ "$abi" = "$abi_src" ] || { erro "Teoria: o patch muda o SNX_ABI ($abi_src para $abi). Isso pede o tipo recompile."; return 1; }
    git -C "$TESTE" diff > "$pasta/variante.diff"
    limpa_teste
}
# teo_app_runtime PASTA LOG: the no-JIT app of PASTA/variante.diff on the base, with the probes of the passes, on the
# iPhone (instala_base_ios). The first install recompiles the game with the base, the next ones keep that code
teo_app_runtime() {
    local pasta=$1 log=$2 rc=0
    limpa_teste && git -C "$TESTE" checkout -q --detach "${TEO_BASE:-$(git -C "$SRC" rev-parse HEAD)}" ||
        { erro "Teoria: nao pus a wt-test ($TESTE) na base."; return 1; }
    wait_machine_free
    # SRC=TESTE: check_compile.py reads the generated headers of SRC, and a base newer than the wt-main has other ones
    SNX_IOS_SEM_JIT=1 SNX_IOS_NO_RECOMPILE=${TEO_RT_NOREC:-} SRC=$TESTE instala_base_ios "$TESTE" "$pasta/variante.diff" \
        > "$log" 2>&1 || rc=1
    cp "$RODADAS/base-instalada.txt" "${log%.txt}-base.txt" 2>/dev/null
    : > "$TEO_IOS_RT_MARCA"
    echo desconhecido > "$RODADAS/.app-ios"
    [ $rc -eq 0 ] && TEO_RT_NOREC=1
    return $rc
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

# teo_recompila_pcs PASTA GID ENDERECOS: tipo runtime com pcs: (2026-11-06), o jogo recompilado com o gancho da etapa
# 6d (SNX_PROBE_PCS) a partir da wt-test, que ja tem o pcs-at.patch. O codigo fica em PASTA/code. A base do Mac fica
# antes em $g.teoria-base, com a marca TEO_MAC_MARCA: teo_restaura devolve o codigo sem o gancho no fim
teo_recompila_pcs() {
    local pasta=$1 gid=$2 pcs=$3
    if [ ! -s "$TEO_MAC_MARCA" ]; then
        [ -f "$g/${gid}_code.so" ] || { erro "Teoria: sem o jogo de macOS em $g. Rode o jogo uma vez no Mac antes."; return 1; }
        rm -rf "$g.teoria-base"
        cp -cR "$g" "$g.teoria-base" || { erro "Teoria: nao copiei a base de $g."; return 1; }
        printf '%s %s\n' "$gid" "$g.teoria-base" > "$TEO_MAC_MARCA"
    fi
    wait_machine_free; antes_de_pesar "a recompilacao"
    info "Teoria: recompilando $gid com o gancho em $pcs (de 4 a 60 minutos)..."
    (SRC=$TESTE SNX_PROBE_PCS=$pcs nice -n 10 "$HERE/recompila-mac.sh" "$gid") > "$pasta/recompile.txt" 2>&1 < /dev/null ||
        { erro "Teoria: o recompile com o gancho falhou ($pasta/recompile.txt)."; return 1; }
    grep -q 'SNX_PROBE_PCS has' "$pasta/recompile.txt" || { erro "Teoria: o recompilador nao leu o SNX_PROBE_PCS ($pasta/recompile.txt)."; return 1; }
    rm -rf "$pasta/code"; cp -cR "$g" "$pasta/code" || { erro "Teoria: nao guardei o codigo com o gancho."; return 1; }
}

# etapa_teoria NOME JOGO RES
etapa_teoria() {
    local nome=$1 gid res=$3 i r kv pasta rd dir t0 t_ini tam abi_src abi g="" packs secs lim
    local args=() extra=() TEO_SCREENSHOTS=""
    gid=$(game_id "$2") || { erro "Jogo desconhecido: $2"; return 1; }
    eval "$(python3 -I "$HERE/teorias.py" le "$nome")" || return 1
    case $TARGET in ios | macos) ;; *) erro "Teoria: so iPhone ou macOS, nao $TARGET."; return 1 ;; esac
    # o Switch 2 (2026-11-06): so no Mac, com a base, o home e a trava dele (SNX_SW2=1 do testar-teorias.sh, lib/config.sh)
    is_sw2 "$gid" && [ "$TARGET" != macos ] && { erro "Teoria: o Switch 2 roda so no Mac."; return 1; }
    is_sw2 "$gid" && [ "${SNX_SW2:-0}" != 1 ] && { erro "Teoria: um jogo de Switch 2 pede SNX_SW2=1 (rode pelo testar-teorias.sh)."; return 1; }
    if [ "$TEO_TIPO" = runtime ] && [ "$TARGET" = ios ]; then
        # the iPhone (2026-11-06): base, settings and patch:. No env: (the app has no environment of its own) and no
        # pcs: (the hook needs a recompile of the game with it)
        for kv in "${TEO_VARIANTES[@]}"; do
            case " $kv " in *" env:"* | *" pcs:"*) erro "Teoria: no iPhone, o tipo runtime nao tem env: nem pcs: ($kv)."; return 1 ;; esac
        done
    fi
    [ "$TEO_TIPO" = app ] && [ "$TARGET" != ios ] && { erro "Teoria: o tipo app roda so no iPhone, nao em $TARGET."; return 1; }
    TEO_RES=$res
    mkdir -p "$res"
    cp "$HERE/teorias/$nome.txt" "$res/teoria.txt"
    teo_restaura   # o que uma passada parada deixou
    # these traps replace the one of lib/menu.sh (sair, mata_filhos). So they also stop the background processes of
    # the pass (the carga.txt loop, the game, a build): on 2026-11-09, 8 of them lived 27 h with PPID 1. TEO_PASSADA is
    # the pid of snx-etapas.sh --teoria (the block at the end of this file), empty when testa-pipeline.sh evals this
    trap '[ -n "${TEO_PASSADA:-}" ] && mata_filhos "$TEO_PASSADA"; teo_restaura; exit 130' INT TERM HUP
    trap '[ -n "${TEO_PASSADA:-}" ] && mata_filhos "$TEO_PASSADA"; teo_restaura' EXIT
    secs=60 lim=15
    # SNX_TEO_FPS: the limit of a speed theory, 0 (none) by default. The roteiro counts frames, so with no limit the
    # loading screens pass more frames than at 10 to 30 fps, and its presses land early: on 2026-11-05 the game-A
    # stayed in the hair menu. 30 is the iOS goal, and the roteiro holds at 10, 15 and 30
    [ "$TEO_DESEMPENHO" = 1 ] && secs=90 lim=${SNX_TEO_FPS:-0}
    [ -n "${TEO_SEGUNDOS:-}" ] && secs=$TEO_SEGUNDOS
    export SNX_JOGA=1
    # roteiro: NAME and save: novo (2026-11-06, worcester): the theory's own input, and runs with no save on the Mac
    if [ -n "${TEO_ROTEIRO:-}" ]; then export SNX_ROTEIRO=$HERE/roteiros/$TEO_ROTEIRO.ini; else unset SNX_ROTEIRO; fi
    abi_src=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TOOLS/src/common/cpu/aarch64/cpu.h")
    info "Teoria $nome ($TEO_TITULO): $TARGET, $gid, ${#TEO_VARIANTES[@]} variantes x $TEO_CORRIDAS corridas de $secs s"
    if [ "$TARGET" = ios ]; then
        export SNX_IOS_FPS=10
        [ "$TEO_DESEMPENHO" = 1 ] && SNX_IOS_FPS=$lim
        if [ "$TEO_TIPO" != runtime ] && [ "$(cat "$RODADAS/.app-ios" 2>/dev/null)" != base ]; then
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
        if [ "$TEO_TIPO" = app ]; then
            teo_app_checa "$gid" "$secs" || return 1
            teo_marca_app "$TEO_APP_BASE" "$TEO_APP_BASE"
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
            parar_pedido corrida && break   # Ctrl+Esc (M544): a corrida seguinte para, antes de comecar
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
    # 1b. tipo runtime: um build de cada variante, a base tambem, quando uma variante tem um patch: ou um pcs:. Um pcs:
    # tambem recompila o jogo com o gancho, e as outras variantes rodam com o codigo da base
    local rt_patch="" rt_pcs="" rt pcs
    if [ "$TEO_TIPO" = runtime ]; then
        for i in "${!TEO_VARIANTES[@]}"; do
            case " ${TEO_VARIANTES[$i]} " in *" patch:"* | *" pcs:"*) rt_patch=1 ;; esac
            case " ${TEO_VARIANTES[$i]} " in *" pcs:"*) rt_pcs=1 ;; esac
        done
        # base: (2026-11-06): each variant builds on that commit, also a variant with no patch. Without this, a theory of
        # settings or env: only ran the runtime of SRC, and the base: field changed nothing
        [ -n "${TEO_BASE:-}" ] && rt_patch=1
        [ -n "$rt_pcs" ] && g=$DATA/recompiled/$gid
        if [ "$TARGET" = ios ]; then
            # one diff for each variant, the base too. The apps come in the runs, one install when the variant changes
            export SNX_IOS_SEM_JIT=1 SNX_IOS_SEM_SENHA=1
            TEO_RT_NOREC="" TEO_RT_ATUAL=""
            for i in "${!TEO_VARIANTES[@]}"; do
                pasta=$res/${TEO_PASTAS[$i]}; mkdir -p "$pasta"
                # shellcheck disable=SC2086
                teo_diff_ios "$pasta" ${TEO_VARIANTES[$i]} || return 1
            done
            [ -n "${TEO_TESTE_SUJO:-}" ] && limpa_teste && TEO_TESTE_SUJO=""
        elif [ -n "$rt_patch" ]; then
            for i in "${!TEO_VARIANTES[@]}"; do
                parar_pedido corrida && break
                pasta=$res/${TEO_PASTAS[$i]}; mkdir -p "$pasta"
                info "Teoria: o runtime da variante ${TEO_VARIANTES[$i]} (de 2 a 20 minutos)..."
                t0=$(date +%s)
                # shellcheck disable=SC2086
                teo_build_runtime "$pasta" ${TEO_VARIANTES[$i]} || return 1
                pcs=""; for kv in ${TEO_VARIANTES[$i]}; do case $kv in pcs:*) pcs=${pcs:+$pcs,}${kv#pcs:} ;; esac; done
                [ -z "$pcs" ] || teo_recompila_pcs "$pasta" "$gid" "$pcs" || return 1
                printf '{"recompile_s": "build %d"}\n' $(( $(date +%s) - t0 )) > "$pasta/variante.json"
            done
            [ -n "${TEO_TESTE_SUJO:-}" ] && limpa_teste && TEO_TESTE_SUJO=""
        fi
    fi
    # 2. as corridas, alternadas entre as variantes. O tipo app vai e volta (v0 v1 v2, v2 v1 v0): na virada o mesmo
    # modo roda duas vezes, e o app nao muda. Com corridas par (teorias.py), a posicao media de cada variante e a mesma
    local ordem
    for ((r = 1; r <= TEO_CORRIDAS; r++)); do
        ordem=("${!TEO_VARIANTES[@]}")
        if { [ "$TEO_TIPO" = app ] || { [ "$TEO_TIPO" = runtime ] && [ "$TARGET" = ios ]; }; } && [ $((r % 2)) -eq 0 ]; then
            ordem=(); for ((i = ${#TEO_VARIANTES[@]} - 1; i >= 0; i--)); do ordem+=("$i"); done
        fi
        for i in "${ordem[@]}"; do
            # Ctrl+Esc (M544): as corridas param aqui, e o relatorio sai com as que ja rodaram
            if parar_pedido corrida; then aviso "Ctrl+Esc: paro antes da corrida $r de ${TEO_VARIANTES[$i]}. O relatorio tem as corridas de antes."; break 2; fi
            pasta=$res/${TEO_PASTAS[$i]}; rd=$pasta/r$r; mkdir -p "$rd"
            wait_machine_free
            info "Teoria $nome: corrida $r de $TEO_CORRIDAS, variante ${TEO_VARIANTES[$i]}"
            t_ini=$(date +%s); dir=""
            if [ "$TARGET" = macos ] && [ "${TEO_SAVE:-}" = novo ]; then
                # the lab's save goes aside one time for the pass (teo_restaura puts it back), and each run's own is removed
                case $teo_save_sv in */scarletnx/save) ;; *) erro "Teoria: o caminho do save e estranho: $teo_save_sv"; return 1 ;; esac
                if [ -d "$teo_save_sv" ] && [ ! -e "$teo_save_sv.teoria-guardado" ]; then mv "$teo_save_sv" "$teo_save_sv.teoria-guardado"
                else rm -rf "$teo_save_sv"; fi
            fi
            # carga.txt (off with SNX_TEO_CARGA=0, as testa-pipeline does): the time, the load and the GPU's use in % (IOAccelerator, Apple) every 5 s of the run. It stops with the script: on 2026-11-11 four samplers outlived the sw2-shadows pass by 2 hours
            [ "${SNX_TEO_CARGA:-1}" = 0 ] || ( while kill -0 $$ 2>/dev/null; do echo "$(date +%s) $(sysctl -n vm.loadavg | awk '{print $2}') $(ioreg -r -d 1 -c IOAccelerator 2>/dev/null | grep -o '"Device Utilization %"=[0-9]*' | head -1 | cut -d= -f2)"; sleep 5; done ) > "$rd/carga.txt" 2>/dev/null &
            teo_carga_pid=$!
            if [ "$TARGET" = macos ]; then
                extra=(--fps_limit=$lim)
                # screenshots: N (2026-11-14): a capture every N presents, in the folder of the run (jogar_mac --shot)
                [ -n "${TEO_SCREENSHOTS:-}" ] && extra+=(--shot_every="$TEO_SCREENSHOTS")
                if [ "$TEO_TIPO" = recompile ]; then
                    rm -rf "$g"; cp -cR "$pasta/code" "$g" || { erro "Teoria: nao pus o codigo de ${TEO_VARIANTES[$i]} no lugar."; return 1; }
                    # jogar_mac recompila a base por cima de um codigo de outro ABI: a variante nunca roda assim
                    abi=$(head -1 "$g/$gid.abi" 2>/dev/null)
                    [ "$abi" = "$abi_src" ] || { erro "Teoria: o codigo de ${TEO_VARIANTES[$i]} e do ABI ${abi:-?}, o runtime do $abi_src."; return 1; }
                    jogar_local "$gid" "$secs" "$TOOLS" "${extra[@]}"
                elif [ "$TEO_TIPO" = runtime ]; then
                    # base nada, env:K=V no ambiente desta corrida so (o subshell), patch: no runtime do build 1b
                    local envs=()
                    for kv in ${TEO_VARIANTES[$i]}; do
                        case $kv in base | patch:* | pcs:*) ;; env:*) envs+=("${kv#env:}") ;; *) extra+=("--$kv") ;; esac
                    done
                    if [ -n "$rt_pcs" ]; then   # o codigo com o gancho, ou o da base
                        rm -rf "$g"
                        if [ -d "$pasta/code" ]; then cp -cR "$pasta/code" "$g"; else cp -cR "$g.teoria-base" "$g"; fi ||
                            { erro "Teoria: nao pus o codigo de ${TEO_VARIANTES[$i]} no lugar."; return 1; }
                    fi
                    rt=$TOOLS/build/macos/scarletnx
                    [ -n "$rt_patch" ] && rt=$pasta/scarletnx
                    ( [ ${#envs[@]} -gt 0 ] && export "${envs[@]}"; jogar_mac "$gid" "$secs" "$rt" "${extra[@]}" )
                else
                    for kv in ${TEO_VARIANTES[$i]}; do extra+=("--$kv"); done
                    jogar_local "$gid" "$secs" "$TOOLS" "${extra[@]}"
                fi
                dir=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-mac/ 2>/dev/null | head -1)
            else
                if [ "$TEO_TIPO" = recompile ]; then
                    (PACKS=$L/packs-ios-teorias/$nome/${TEO_PASTAS[$i]} "$L/iphone/push-game-ios.sh" "$gid" --code-only) > "$rd/push.txt" 2>&1 < /dev/null ||
                        { erro "Teoria: o codigo de ${TEO_VARIANTES[$i]} nao foi para o iPhone ($rd/push.txt)."; return 1; }
                    jogar_com_toques "$gid" "$secs"
                elif [ "$TEO_TIPO" = runtime ]; then
                    if [ "$TEO_RT_ATUAL" != "$i" ]; then
                        info "Teoria: o app da variante ${TEO_VARIANTES[$i]} no iPhone (de 3 a 15 minutos)..."
                        teo_app_runtime "$pasta" "$rd/instalacao.txt" ||
                            { erro "Teoria: o app de ${TEO_VARIANTES[$i]} nao foi para o iPhone ($rd/instalacao.txt)."; return 1; }
                        TEO_RT_ATUAL=$i
                        t_ini=$(date +%s)   # the run starts after the install
                    fi
                    local sets=()
                    for kv in ${TEO_VARIANTES[$i]}; do case $kv in base | patch:*) ;; *) sets+=("$kv") ;; esac; done
                    if [ ${#sets[@]} -gt 0 ]; then teo_ini_ios "$gid" "$secs" "${sets[@]}"; else jogar_com_toques "$gid" "$secs"; fi
                elif [ "$TEO_TIPO" = app ]; then
                    teo_app_poe "${TEO_MODOS[$i]}" ||
                        { erro "Teoria: o app do modo ${TEO_MODOS[$i]} nao foi para o iPhone ($res/instalacoes.txt)."; return 1; }
                    jogar_com_toques "$gid" "$secs"
                    # os inis que a run usou (o hospede do LiveContainer tem os dele): o relatorio avisa quando diferem
                    phone_get "Library/scarletnx/config/recompiled/$gid/$gid.ini" "$rd/game.ini" > /dev/null 2>&1 || :
                    phone_get "Library/scarletnx/config/settings.ini" "$rd/settings.ini" > /dev/null 2>&1 || :
                    teo_lc_solta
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
                # screenshots: N: as capturas desta corrida tambem em rN (um clone do APFS, sem espaco a mais)
                [ -n "${TEO_SCREENSHOTS:-}" ] && [ "$TARGET" = macos ] && { cp -c "$dir"/shot_*.ppm "$rd/" 2>/dev/null || :; }
                # o log inteiro do iPhone: o trecho desta corrida no log de console do dia (teorias.py medidas)
                if [ -s "$dir/console.log" ]; then
                    n=$(grep -n '^===== ScarletNX starts' "$dir/console.log" | tail -1 | cut -d: -f1)
                    tail -n +"${n:-1}" "$dir/console.log" > "$rd/console-run.log"
                fi
                grep -m1 'memorystatus: kill' "$dir/syslog.txt" 2>/dev/null > "$rd/morte.txt"
                "$SCAN_BIN" --scan-log "$rd/game.log" > "$rd/game.scan.json" 2>/dev/null
                python3 -I "$HERE/travamento.py" "$rd/game.scan.json" "$rd/game.log" "$dir" > /dev/null 2>&1 || :
                # M836 (2026-11-11): as checagens de imagem da etapa 2 nas capturas desta execucao
                python3 -I "$HERE/imagem.py" "$rd/game.scan.json" "$dir" > /dev/null 2>&1 || :
                python3 -I "$HERE/classify.py" --morte "$rd/game.scan.json" "$rd/game.log" "$dir" > /dev/null 2>&1 || :
            else
                aviso "Teoria: a corrida $r de ${TEO_VARIANTES[$i]} nao deu log novo. Ela conta como sem valor."
            fi
            kill "$teo_carga_pid" 2>/dev/null; wait "$teo_carga_pid" 2>/dev/null
            python3 -I "$HERE/teorias.py" medidas "$rd" "$TEO_DESEMPENHO" "${TEO_SINAL:-}" > /dev/null
        done
    done
    teo_restaura
    python3 -I "$HERE/teorias.py" relatorio "$res"
}

# snx-etapas.sh --teoria NOME JOGO RES: a passada de uma teoria, sem pergunta (o testar-teorias.sh chama assim)
if [ "${1:-}" = --teoria ]; then
    AUTO=1
    TEO_PASSADA=$$   # the EXIT trap of etapa_teoria stops the children of this process
    etapa_teoria "$2" "$3" "$4"
    exit $?
fi
