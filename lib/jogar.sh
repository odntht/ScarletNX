# lib/jogar.sh: the game runs on the iPhone, the simulator and the Mac, with the touches. snx-etapas.sh sources this file at this place, so its code runs in the same order as before the split
# (2026-11-04). It is not a program: run snx-etapas.sh.
# jogar_mac TITLE_ID SEGUNDOS RUNTIME [--k=v...]: roda o jogo neste Mac com o runtime RUNTIME (o build/macos/scarletnx
# do main ou da wt-test) e devolve o runtime de antes no fim. Um codigo de jogo de outro SNX_ABI e recompilado antes
# (recompile-macos.sh). O log vai para uma pasta nova de ~/snx-lab/iphone/runs/<data>-<id>-mac/game.log.
# Sem relacao com desempenho: fps_limit=15, porque o jogo e o LLM local juntos travam o Mac (Fernando, 2026-10-30). O alvo de desempenho roda sem limite, --fps_limit=0 (Fernando, 2026-10-30).
# jogar_local TITLE_ID SEGUNDOS RAIZ [--k=v...]: o jogo neste Mac (TARGET=macos, o runtime RAIZ/build/macos) ou no
# simulador de iOS (TARGET=sim, o app compilado da RAIZ)
# JOGO_DIR: jogar_mac, jogar_sim e jogar_com_toques exportam a pasta da run que criaram, ou vazio quando pararam antes
# dela. Quem chama le a pasta dali, e nao pela mais nova de runs/ (o macOS e o Switch 2 usam o mesmo sufixo -mac)
# M1305 (Fernando, 2026-11-25: "sempre rode com o ABI mais recente"): o codigo do jogo e velho quando os arquivos do
# ABI mudaram desde o commit de onde ele saiu, tambem com o mesmo SNX_ABI. O CLAUDE.md diz que o runtime roda esse
# codigo velho sem aviso. Os arquivos sao os do CLAUDE.md (codegen.c, o decoder, loader.c, o backend e aarch64/), e
# as mudancas sem commit neles contam (os patches da base): o sha delas fica em built-diff.txt, ao lado do
# built-from.txt, que outros scripts leem como uma linha so
CODIGO_ARQS=(src/common/cpu src/nx/loader)
# codigo_carimba PASTA ARVORE: grava em PASTA de qual commit e de quais mudancas sem commit da ARVORE o codigo saiu
codigo_carimba() {
    git -C "$2" rev-parse HEAD > "$1/built-from.txt" &&
        git -C "$2" diff HEAD -- "${CODIGO_ARQS[@]}" | shasum | cut -c1-40 > "$1/built-diff.txt"
}
# codigo_velho PASTA ARVORE: 0 quando o codigo de PASTA nao e o dos arquivos do ABI da ARVORE agora (sem carimbo, um
# commit que o git nao conhece, ou um arquivo do ABI diferente)
codigo_velho() {
    local from dif
    from=$(head -1 "$1/built-from.txt" 2>/dev/null)
    [ -n "$from" ] || return 0
    git -C "$2" diff --quiet "$from" HEAD -- "${CODIGO_ARQS[@]}" 2>/dev/null || return 0
    dif=$(git -C "$2" diff HEAD -- "${CODIGO_ARQS[@]}" | shasum | cut -c1-40)
    # sem built-diff.txt (um pack do recompile-ios.sh, que grava so o commit): o codigo saiu de uma arvore sem mudancas
    [ "$dif" = "$(cat "$1/built-diff.txt" 2>/dev/null || printf '' | shasum | cut -c1-40)" ] && return 1
    return 0
}
# sem_save ID: o exploratorio comeca sempre sem save (Fernando, 2026-11-10). Os saves do jogo na pasta de dados (o
# layout global, save/user.*/ID, e o de cada jogo, recompiled/ID/ID_data/save) vao para save-explora/ID/<data e hora>/.
# Ficam o primeiro guardado (o save de antes do exploratorio) e os 3 mais novos. Os outros sao saves do proprio
# exploratorio, e saem
sem_save() {
    local id=$1 base=$DATA/save-explora/$1 dest s n=0 d keep
    dest=$base/$(date +%Y-%m-%d_%H%M%S)
    while [ -e "$dest" ]; do n=$((n + 1)); dest=$base/$(date +%Y-%m-%d_%H%M%S)_$n; done   # 2 execucoes num segundo
    n=0
    for s in "$DATA"/save/user.*/"$id" "$DATA"/save/user.*/"$id".version "$DATA/recompiled/$id/${id}_data/save"; do
        [ -e "$s" ] || continue
        [ -d "$s" ] && [ -z "$(ls -A "$s" 2>/dev/null)" ] && continue   # uma pasta vazia nao e save
        mkdir -p "$dest/$(basename "$(dirname "$s")")" && mv "$s" "$dest/$(basename "$(dirname "$s")")/" && n=$((n + 1))
    done
    [ "$n" -gt 0 ] && info "Exploratorio: o jogo comeca sem save. Os saves de $id foram para $dest"
    [ -d "$base" ] || return 0
    keep=" $(ls -1 "$base" | head -1) $(ls -1 "$base" | tail -3 | tr '\n' ' ')"
    for d in $(ls -1 "$base"); do
        case $keep in *" $d "*) ;; *) [ -n "$d" ] && rm -rf "${base:?}/$d" ;; esac
    done
}
jogar_local() {
    local gid=$1 secs=$2 raiz=$3
    shift 3
    if [ "$TARGET" = sim ]; then jogar_sim "$gid" "$secs" "$raiz"
    else jogar_mac "$gid" "$secs" "$raiz/build/macos/scarletnx" "$@"; fi
}
# jogar_sim TITLE_ID SEGUNDOS RAIZ: o jogo no simulador de iOS do lab (~/snx-lab/sims, um iPhone 14 Pro), com o app
# compilado do commit da RAIZ mais o diff dela (wt-main, ou a wt-test com o patch e os diagnosticos). O app e
# compilado em ~/snx-lab/wt-sim, com o _autorun-ios.patch: o jogo abre sozinho. O jogo vem do pack de iOS
# (recompile-ios.sh, em ~/snx-lab/packs-ios), copiado para o app do simulador. Limites do simulador (2026-10): o Metal
# nao desenha drawIndexed com base vertex diferente de 0 (tela preta) e os_proc_available_memory() devolve 0. O log
# vale para falhas e avisos, nao para a imagem nem para o fps
SIMSET=$HOME/snx-lab/sims
SIMDEV=${SIMDEV:-FD136049-3EC7-4BED-8B54-58D0ECD39AD7}
SIMAPP_ID=org.scarletnx
WTSIM=$HOME/snx-lab/wt-sim
simlab() { xcrun simctl ${SIMSET:+--set "$SIMSET"} "$@"; }
# o simulador dos toques (2026-11-01): o snx-iPhone14Pro do conjunto padrao do Xcode. O xcodebuild (e o XCUITest que
# toca na tela) nao enxerga o conjunto do lab (~/snx-lab/sims)
SIMPLAY_DEV=${SIMPLAY_DEV:-18ECF6D7-933C-4C6A-A5F6-C45FE19CC16D}
UITEST=$HOME/snx-lab/lab/ios-ui
# espera_enter TEXTO CAPTURA: o modo "Eu jogo" espera o Enter da pessoa. A cada 5 s roda CAPTURA (um comando com eval,
# que ve $n, o numero da captura, e $dir/shots). O Ctrl+Esc nao le este Enter (parar_pausa)
espera_enter() {
    local n=0 rc
    mkdir -p "$dir/shots"
    { : < /dev/tty; } 2>/dev/null || { aviso "Sem terminal para o Enter: a execucao acaba agora."; return 0; }
    info "$1"
    parar_pausa
    while true; do
        read -r -t 5 _ < /dev/tty; rc=$?
        [ "$rc" -gt 128 ] || break   # mais de 128: os 5 s passaram. 0 e o Enter, 1 e o fim da entrada (Ctrl+D)
        eval "$2" >/dev/null 2>&1 || :
        n=$((n + 1))
    done
    parar_volta
}
jogar_sim() {
    local gid=$1 secs=$2 raiz=$3 dir app cont head mo d2 lpid tipo=""
    export JOGO_DIR=""
    # com roteiros/<id>.toques, um jogador toca na tela (XCUITest) no simulador do conjunto padrao, sem script= e sem a
    # probe do nome (Fernando, 2026-11-01: "clicar na tela e fazer tudo como se tivesse jogando")
    local toques=$HERE/roteiros/$gid.toques upid="" SIMSET=$SIMSET SIMDEV=$SIMDEV
    [ "${SNX_JOGA:-}" = 0 ] && toques=/nenhum   # o exploratorio sem jogar sozinho: sem os toques do roteiro
    [ "${SNX_BASE_MODO:-}" = manual ] && toques=/nenhum   # o modo "Eu jogo": a pessoa joga no simulador
    if [ -s "$toques" ]; then
        SIMSET=""; SIMDEV=$SIMPLAY_DEV
        xcrun simctl --set "$HOME/snx-lab/sims" shutdown all >/dev/null 2>&1   # um simulador ligado so: o Mac divide com os modelos
    else toques=""; fi
    head=$(git -C "$raiz" rev-parse HEAD) || { erro "$raiz nao e um checkout."; return 1; }
    # 1. o app: wt-sim no commit da raiz, com o diff dela e o autorun do lab
    if [ ! -e "$WTSIM/.git" ]; then
        git -C "$TOOLS" worktree add --detach "$WTSIM" "$head" > "$RODADAS/wt-sim.txt" 2>&1 ||
            { erro "Nao consegui criar a $WTSIM ($RODADAS/wt-sim.txt)."; return 1; }
    fi
    git -C "$WTSIM" checkout -q -- . && git -C "$WTSIM" checkout -q --detach "$head" ||
        { erro "Nao consegui por a $WTSIM no commit $head."; return 1; }
    git -C "$raiz" diff HEAD > "$RODADAS/.sim.diff"
    # o build do simulador so com uma chave nova (Fernando, 2026-11-07): o commit, o diff da raiz e o probes_hash. Com a
    # mesma chave, o app do build de antes serve
    local chave
    chave="$head $(shasum -a 256 < "$RODADAS/.sim.diff" | cut -c1-16) $(probes_hash)"
    if [ -d "$WTSIM/build/stage-sim/scarletnx.app" ] && [ "$(cat "$WTSIM/build/.sim-chave" 2>/dev/null)" = "$chave" ]; then
        info "O app do simulador ja e do commit ${head:0:8}, do mesmo diff e das mesmas probes: sem build."
    else
    rm -f "$WTSIM/build/.sim-chave"
    if [ -s "$RODADAS/.sim.diff" ] && ! git -C "$WTSIM" apply --recount "$RODADAS/.sim.diff"; then
        erro "O diff de $raiz nao aplica na $WTSIM."; return 1
    fi
    # aplica_lab (etapas/medir.sh) tenta de novo com -C1: numa base nova, 8 probes so aplicam assim (singapore, 2026-11-06)
    aplica_lab "$WTSIM" "$HERE/probes/_autorun-ios.patch" || { erro "O _autorun-ios.patch nao aplica na $WTSIM."; return 1; }
    # as outras probes de lab com "_" (o _vkcaps, 2026-10-31): sem uma delas, a rodada segue
    local pl postas=""   # as probes aplicadas, menos o _autorun-ios: as que podem sair se nao compilam
    for pl in "$HERE"/probes/_*.patch; do
        case $(basename "$pl") in _autorun-ios.patch) continue ;; esac
        if aplica_lab "$WTSIM" "$pl"; then postas="$postas $pl"
        else aviso "$(basename "$pl") nao aplica na $WTSIM: ficou de fora"; fi
    done
    # as probes sempre ligadas tambem no simulador (Fernando, 2026-11-01): o log da etapa 1 ja traz os valores. Nenhuma
    # mensagem delas tem as palavras que o resumo conta como aviso (warning_word do logscan.c), conferido no mesmo dia
    for pl in $(probes_sempre); do
        if aplica_lab "$WTSIM" "$(probe_patch "$pl")"; then postas="$postas $(probe_patch "$pl")"
        else aviso "$pl (sempre ligada) nao aplica na $WTSIM: ficou de fora"; fi
    done
    # uma probe que aplica mas nao compila nesta base sai sozinha, como no instala_base_ios (M967, 2026-11-13: as probes
    # de memoria usavam VmaBudget e vmaGetHeapBudgets, que a main trocou pelo devmem, e o build quebrava)
    local cc f p ruins=""
    if ! cc=$(python3 -I "$HERE/check_compile.py" "$WTSIM" 2>&1); then
        printf '%s\n' "$cc" > "$RODADAS/sim-compila.txt"
        for f in $(printf '%s\n' "$cc" | sed -n 's/^\(src\/[^ ]*\) .*does not compile.*/\1/p' | sort -u); do
            for p in $postas; do
                grep -q "^+++ b/$f\$" "$p" 2>/dev/null && case " $ruins " in *" $p "*) ;; *) ruins="$ruins $p" ;; esac
            done
        done
        for p in $ruins; do tira_lab "$WTSIM" "$p"; done
        [ -n "$ruins" ] && aviso "Nao compilam na $WTSIM, ficaram de fora:$(for p in $ruins; do printf ' %s' "$(basename "$p")"; done) ($RODADAS/sim-compila.txt)"
    fi
    info "Compilando o app do simulador (a primeira vez demora mais)..."
    if ! (cd "$WTSIM" && antes_de_pesar "o build" && stale_sdk_fix "$WTSIM/build/ios-simulator" &&
          cmake --preset ios-simulator -DLLVM_DIR="$L/apple-llvm/iossim/lib/cmake/llvm" >/dev/null &&
          nice -n 10 cmake --build --preset ios-simulator --parallel "$JOBS" &&
          rm -rf build/stage-sim && cmake --install build/ios-simulator --prefix build/stage-sim >/dev/null) \
          > "$RODADAS/build-sim.txt" 2>&1 < /dev/null; then
        git -C "$WTSIM" checkout -q -- .
        erro "O build do simulador falhou ($RODADAS/build-sim.txt)."; return 1
    fi
    git -C "$WTSIM" checkout -q -- .
    printf '%s\n' "$chave" > "$WTSIM/build/.sim-chave"
    fi
    app=$WTSIM/build/stage-sim/scarletnx.app
    # o MoltenVK do simulador (lab/mvk-sim-framework, do build-mvk-sim.sh): o do pacote e o do aparelho
    mkdir -p "$app/Frameworks" && rm -rf "$app/Frameworks/MoltenVK.framework" &&
        cp -R "$L/lab/mvk-sim-framework/MoltenVK.framework" "$app/Frameworks/" &&
        codesign -f -s - "$app/Frameworks/MoltenVK.framework" >/dev/null 2>&1 &&
        codesign -f -s - "$app" >/dev/null 2>&1 || { erro "Nao consegui por o MoltenVK do simulador no app."; return 1; }
    # 2. o jogo: o pack de iOS do mesmo commit (o app recusa um pack de outra versao)
    if [ ! -f "$PACKS/$gid/${gid}_code.snxobj" ] || [ "$(cat "$PACKS/$gid/built-from.txt" 2>/dev/null)" != "$head" ]; then
        info "Sem o pack de iOS de $gid do commit ${head:0:8}: recompilando do NSP (de 4 a 60 minutos)..."
        SRC=$TOOLS nice -n 10 "$HOME/snx-lab/iphone/recompile-ios.sh" "$gid" > "$RODADAS/recompile-ios-$gid.txt" 2>&1 ||
            { erro "A recompilacao de iOS falhou ($RODADAS/recompile-ios-$gid.txt)."; return 1; }
    fi
    # 3. o simulador: ligado, com o app novo e o jogo
    simlab boot "$SIMDEV" >/dev/null 2>&1 || :
    limite 180 simlab bootstatus "$SIMDEV" -b >/dev/null 2>&1 || { erro "O simulador $SIMDEV nao ligou."; printf '%s\n' "o simulador $SIMDEV nao ligou em 180 s" > "$RUNS_DIR/.parou"; return 1; }
    simlab terminate "$SIMDEV" "$SIMAPP_ID" >/dev/null 2>&1 || :
    simlab install "$SIMDEV" "$app" > "$RODADAS/sim-install.txt" 2>&1 ||
        { erro "Nao consegui instalar o app no simulador ($RODADAS/sim-install.txt)."; return 1; }
    cont=$(simlab get_app_container "$SIMDEV" "$SIMAPP_ID" data) && [ -d "$cont" ] ||
        { erro "O app do simulador nao tem pasta de dados."; return 1; }
    mkdir -p "$cont/Documents/recompiled/$gid" "$cont/Library/scarletnx/state/recompiled/$gid"
    info "Copiando o pack de $gid para o simulador ($(du -sh "$PACKS/$gid" | cut -f1))..."
    rsync -a --delete --exclude built-from.txt "$PACKS/$gid/" "$cont/Documents/recompiled/$gid/" ||
        { erro "Nao consegui copiar o pack para o simulador."; return 1; }
    : > "$cont/Library/scarletnx/state/recompiled/$gid/$gid.log"
    # 15 fps no simulador, como no iPhone e no Mac: o simulador e os modelos locais dividem o Mac (2026-10-30)
    # os dois inis do jogo: o de Documents/recompiled/<id>/ (o do pack) e o de Library/scarletnx/config/recompiled/<id>/
    # (SNX_USER_CONFIG de snx_game_files, o que o runtime le e reescreve 3 s depois de abrir). Em 2026-11-01 o roteiro
    # so no de Documents nao chegou ao jogo: o game-A ficou na escolha de idioma. Depois do rsync --delete
    local rot=$HERE/roteiros/$gid.ini sini
    [ "${SNX_BASE_MODO:-}" = manual ] && rot=/nenhum
    for sini in "$cont/Documents/recompiled/$gid/$gid.ini" "$cont/Library/scarletnx/config/recompiled/$gid/$gid.ini"; do
        mkdir -p "${sini%/*}"
        if grep -q '^fps_limit=' "$sini" 2>/dev/null; then sed -i '' 's/^fps_limit=.*/fps_limit=15/' "$sini"
        else printf '\n[Performance]\nfps_limit=15\n' >> "$sini"; fi
        # o roteiro do jogo (roteiros/<id>.ini, Fernando 2026-11-01): script= e press_len= no topo, fora de secao, como
        # o runtime le as chaves da execucao sem pessoa
        if [ -s "$rot" ]; then
            { grep -vE '^[[:space:]]*(#|$)|^tipo=' "$rot"
              grep -vE '^(script|press_len|swkbd_text)=' "$sini"; } > "$sini.tmp" && mv "$sini.tmp" "$sini"
        fi
    done
    info "Simulador: fps_limit=15 nos dois inis de $gid"
    if [ -n "$toques" ] || [ "${SNX_BASE_MODO:-}" = manual ]; then
        # os toques no lugar do script=, ou o modo "Eu jogo": os inis ficam sem ele
        for sini in "$cont/Documents/recompiled/$gid/$gid.ini" "$cont/Library/scarletnx/config/recompiled/$gid/$gid.ini"; do
            grep -vE '^(script|press_len|swkbd_text)=' "$sini" > "$sini.tmp" && mv "$sini.tmp" "$sini"
        done
        [ -n "$toques" ] && [ "$secs" -lt "${SNX_SIM_TOQUES_SECS:-180}" ] && secs=${SNX_SIM_TOQUES_SECS:-180}
        [ -n "$toques" ] && info "Simulador: os toques de $(basename "$toques") no $SIMDEV, $secs s de jogo"
    elif [ -s "$rot" ]; then
        # o roteiro passa dos 60 s (o game-A-bench vai a 87 s): a execucao dura SNX_SIM_ROTEIRO_SECS, 130 s por padrao. No modo
        # "Ate o erro", o roteiro todo (secs_roteiro, a 15 fps), e o vigia para o jogo antes
        [ "$secs" -lt "${SNX_SIM_ROTEIRO_SECS:-130}" ] && secs=${SNX_SIM_ROTEIRO_SECS:-130}
        [ "${SNX_BASE_MODO:-}" = erro ] && secs=$(secs_roteiro "$(sed -n 's/^script=//p' "$rot" | head -1)" "$secs" 15)
        # tipo=: o nome que a probe _lab-type digita na caixa de texto do runtime e confirma, como um jogador (2026-11-01)
        tipo=$(sed -n 's/^tipo=//p' "$rot" | head -1)
        info "Simulador: o roteiro $(basename "$rot") nos dois inis de $gid ($(grep -cE '^[a-z_]+=' "$rot") chaves), $secs s de jogo"
    fi
    [ "${SNX_BASE_MODO:-}" = minutos ] && secs=$2   # o modo "Por X minutos": o tempo que a pessoa deu, sem os pisos
    for d2 in Documents Library/scarletnx Library/scarletnx/state; do printf '%s' "$gid" > "$cont/$d2/autorun.txt"; done
    # 4. o jogo roda SEGUNDOS, com um print no fim
    antes_de_pesar "o jogo"
    dir=$RUNS_DIR/$(date +%Y-%m-%d_%H%M%S)-$gid-sim
    mkdir -p "$dir"
    export JOGO_DIR=$dir
    info "Rodando $gid no simulador por $secs s com o app de $raiz..."
    SIMCTL_CHILD_SNX_LAB_TYPE=$tipo simlab launch --console-pty --terminate-running-process "$SIMDEV" "$SIMAPP_ID" --no-setup > "$dir/run.log" 2>&1 &
    lpid=$!
    if [ -n "$toques" ]; then
        # a sessao de toques, junto com o jogo: um passo por linha do arquivo, "s" e o app
        local steps xt
        steps=$(grep -vE '^[[:space:]]*(#|$)' "$toques" | sed "s/|s|/|$SIMAPP_ID|/" | paste -sd ';' -)
        xt=$(ls -t "$UITEST"/build-sim/Build/Products/*.xctestrun 2>/dev/null | head -1)
        if [ -n "$xt" ]; then
            (cd "$UITEST" && TEST_RUNNER_STEPS="$steps" xcodebuild test-without-building -xctestrun "$xt" \
                -destination "platform=iOS Simulator,id=$SIMDEV" -only-testing:Driver/Driver/testSession) > "$dir/toques.log" 2>&1 &
            upid=$!
        else
            aviso "Sem o executor de toques ($UITEST/build-sim): o jogo roda sem toques"
        fi
    fi
    # o modo "Eu jogo": ate o Enter, com uma captura a cada 5 s (shots/, como no iPhone). O modo "Ate o erro": o vigia le o
    # log a cada 10 s, e o primeiro problema acaba a execucao. Os outros: SECS
    local glog=$cont/Library/scarletnx/state/recompiled/$gid/$gid.log motivo t0=$SECONDS
    if [ "${SNX_BASE_MODO:-}" = manual ]; then
        espera_enter "Jogue no simulador. Aperte Enter quando terminar." \
            'simlab io "$SIMDEV" screenshot "$dir/shots/$(printf %03d $n)-$((SECONDS - t0))s.png"'
    else
        while [ $((SECONDS - t0)) -lt "$secs" ]; do
            sleep $(( secs - (SECONDS - t0) < 10 ? secs - (SECONDS - t0) : 10 ))
            [ "${SNX_BASE_MODO:-}" = erro ] || continue
            motivo=$(vigia_jogo "$dir" "$glog") && continue
            vigia_para "$motivo" "$dir"
            break
        done
    fi
    simlab io "$SIMDEV" screenshot "$dir/shot.png" >/dev/null 2>&1 || :
    simlab terminate "$SIMDEV" "$SIMAPP_ID" >/dev/null 2>&1 || :
    wait "$lpid" 2>/dev/null || :
    if [ -n "$upid" ]; then
        kill "$upid" 2>/dev/null; wait "$upid" 2>/dev/null
        info "Simulador: $(grep -c '^SESSION' "$dir/toques.log") passos de toque feitos ($dir/toques.log)"
    fi
    cp "$cont/Library/scarletnx/state/recompiled/$gid/$gid.log" "$dir/game.log" 2>/dev/null || :
    [ -s "$dir/game.log" ] || cp "$dir/run.log" "$dir/game.log"
    info "Resultado no simulador: $(grep -c . "$dir/game.log") linhas de log (pasta $dir)"
    # os marcos dos toques (roteiros/<id>.marcos, 2026-11-01): os toques sao por tempo, e um A cedo demais deixa o jogo
    # num menu sem que a rodada saiba. A rodada diz ate qual marco o jogo chegou
    local marcos=$HERE/roteiros/$gid.marcos mn mr ok="" falta=""
    if [ -n "$toques" ] && [ -s "$marcos" ]; then
        while IFS='|' read -r mn mr; do
            case $mn in '#'* | '') continue ;; esac
            if [ -z "$falta" ] && grep -aqE "$mr" "$dir/game.log"; then ok=$mn; else falta=${falta:-$mn}; fi
        done < "$marcos"
        printf 'chegou: %s\nfaltou: %s\n' "${ok:-nenhum}" "${falta:-nenhum}" > "$dir/marcos.txt"
        if [ -n "$falta" ]; then aviso "Simulador: os toques nao chegaram em \"$falta\" (o ultimo marco: ${ok:-nenhum})"
        else info "Simulador: os toques chegaram ao ultimo marco (\"$ok\")"; fi
        [ -n "${RUN:-}" ] && [ -d "$RUN" ] && type rel >/dev/null 2>&1 && [ -n "$falta" ] &&
            rel "AVISO: os toques nao chegaram em \"$falta\" ($dir/marcos.txt). O log desta execucao pode ser de um menu"
    fi
    return 0
}
# base_modo VOLTA: o SNX_BASE_MODO da run da base na rodada VOLTA (plano modos-de-teste). O modo "Eu jogo" so na 1a
# rodada: nas outras, a base toca a entrada gravada (Mac) ou o roteiro (iPhone, simulador), sem pedir outra partida
base_modo() { [ "${SNX_MODO:-}" = manual ] && [ "$1" != 1 ] && return 0; printf '%s\n' "${SNX_MODO:-}"; }
# secs_base SECS: o tempo da run da base. O modo "Por X minutos": SNX_MINUTOS * 60. Os outros: SECS
secs_base() { if [ "${SNX_MODO:-}" = minutos ]; then echo $((${SNX_MINUTOS:-1} * 60)); else echo "$1"; fi; }
# secs_roteiro SCRIPT SECS FPS: o tempo de uma execucao com o script= SCRIPT. Um script em frames (Nf) dura o roteiro todo:
# o ultimo frame dividido por FPS (o fps_limit da execucao) mais 20 s de boot, se for maior que SECS. Com roteiro, um
# jogo vai ate 15 min (Fernando, 2026-11-10). O roteiro do game-A vai ao frame 13000 (13000 / 15 fps + 20 s = 887 s): o
# teto sobe para 900 s (2026-11-16). Outro script: SECS
secs_roteiro() {
    local s=$2 nf
    if [[ "$1" == *f:* ]]; then
        nf=$(printf '%s' "$1" | grep -oE '[0-9]+f:' | tr -d 'f:' | tail -1)
        [ $((nf / $3 + 20)) -gt "$s" ] && s=$((nf / $3 + 20))
        [ "$s" -gt 900 ] && s=900
    fi
    printf '%s\n' "$s"
}
jogar_mac() {
    # SNX_TOQUES=1: o botao A (bit 0 da mascara do npad) a cada 3 s, dos 6 s ate 3 s antes do fim. Sem entrada, 60 s
    # mostram so os menus (o game-W e o game-E ficaram limpos ali, 2026-10-30). Cada rodada usa a mesma entrada
    local toques="" t nome="" press=300
    export JOGO_DIR=""
    if [ "${SNX_TOQUES:-0}" = 1 ]; then
        for ((t = 6000; t < ${2:-60} * 1000 - 3000; t += 3000)); do toques="${toques:+$toques,}$t:1"; done
    fi
    # SNX_JOGA=1 (o exploratorio jogando sozinho): o roteiro do jogo, os botoes e o nome, como no iPhone (2026-11-02)
    # SNX_ROTEIRO (a theory's roteiro: field, 2026-11-06): that file in place of the game's own
    # SNX_KOSMIC=1: the game runs on KosmicKrisp in place of MoltenVK, set by environment variables only, no build.
    local rot=${SNX_ROTEIRO:-$HERE/roteiros/$1.ini}
    if [ "${SNX_JOGA:-}" = 1 ] && [ -s "$rot" ]; then
        toques=$(grep -m1 '^script=' "$rot" | cut -d= -f2-)
        nome=$(grep -m1 '^tipo=' "$rot" | cut -d= -f2-)
        press=$(grep -m1 '^press=' "$rot" | cut -d= -f2-)
        press=${press:-300}
    fi
    # SNX_BASE_MODO=manual (o modo "Eu jogo", so a run da base): sem roteiro e sem nome, a pessoa joga. As outras runs desse
    # modo (o patch, o fps, a imagem) tocam a entrada gravada da run manual, quando ela existe (plano modos-de-teste)
    local replay=""
    [ "${SNX_MODO:-}" = manual ] && [ -z "${SNX_BASE_MODO:-}" ] && [ -s "$DATA/recompiled/$1/tas/$1.9.snxtas" ] && replay=1
    # sem a gravacao da pessoa, o modo "Eu jogo" nao toca o roteiro no lugar dela (2026-11-19: a run manual nao abriu, e
    # a run da imagem tocou o roteiro, como se fosse o jogo dela)
    if [ "${SNX_MODO:-}" = manual ] && [ -z "${SNX_BASE_MODO:-}" ] && [ -z "$replay" ]; then
        erro "Modo Eu jogo: sem a gravacao $DATA/recompiled/$1/tas/$1.9.snxtas. Jogue a run da base primeiro."
        printf '%s\n' "modo Eu jogo sem a gravacao da run da base" > "$RUNS_DIR/.parou"
        return 1
    fi
    if [ "${SNX_BASE_MODO:-}" = manual ] || [ -n "$replay" ]; then toques="" nome=""; fi
    local gid=$1 secs=$2 rt=$3 g dir abi_game abi_src a
    shift 3
    # o objetivo fps: --fps_limit=0 vira o teto do alvo, SNX_FPS_ALVO (120, testar-macos.sh), e --vsync=0, para a tela de
    # 60 Hz nao ser o teto (Fernando, 2026-11-13). Sem SNX_FPS_ALVO, o jogo roda sem limite (plano explora-60fps 1.2)
    # 2026-11-16: o Switch 2 segue a regra do Switch 1 (o fps_limit, o tempo, as capturas e a qualidade). So o jogo diz
    # qual console ele e
    local fpsrun="" lim
    case " $* " in *" --fps_limit=0 "*) fpsrun=1 ;; esac
    if [ -n "$fpsrun" ] && [ -n "${SNX_FPS_ALVO:-}" ]; then
        local s1=()
        lim=$SNX_FPS_ALVO
        for a in "$@"; do case $a in --fps_limit=0) s1+=("--fps_limit=$lim" --vsync=0) ;; *) s1+=("$a") ;; esac; done
        set -- "${s1[@]}"
    fi
    # um jogo de Switch 2: memory_fit_mode=1 (Off), como no iPhone (ios_fps). Com Auto, o jogo ve so a memoria livre do Mac.
    # Em 2026-11-11 o jogo teve 6011 MiB e nao 10240, e saiu aos 5.7 s. log=2: o maximo de logs do Switch 2 (Fernando,
    # 2026-11-06). Uma chave que quem chama da (uma variante de teoria) vence esta
    if is_sw2 "$gid"; then
        for a in --memory_fit_mode=1 --log=2; do case " $* " in *" ${a%%=*}="*) ;; *) set -- "$@" "$a" ;; esac; done
    fi
    # o roteiro com script= em frames (Nf): a execucao dura o roteiro todo, nao os 60 s padrao. O ultimo frame dividido
    # pelo fps_limit da execucao (lim, 15 por padrao) mais 20 s de boot, se for maior que o secs dado
    # o modo "Por X minutos" (SNX_BASE_MODO=minutos): o tempo e o que a pessoa deu, nao o do roteiro
    [ "${SNX_BASE_MODO:-}" != minutos ] && secs=$(secs_roteiro "$toques" "$secs" "${lim:-15}")
    # o exploratorio compara as capturas com um video de gameplay (referencia.py, etapa 2): uma captura a cada 15
    # presents (1 s a 15 fps), nos jogos de Switch 1 e de Switch 2
    if [ -n "${SNX_EXPLORA:-}" ] && [ -z "${SNX_SEM_CAPTURAS:-}" ] && [[ " $* " != *" --shot_every="* ]]; then
        set -- "$@" --shot_every=15
    fi
    g=$DATA/recompiled/$gid
    [ -n "${SNX_EXPLORA:-}" ] && sem_save "$gid"
    abi_game=$(head -1 "$g/$gid.abi" 2>/dev/null)
    abi_src=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TOOLS/src/common/cpu/aarch64/cpu.h")
    local porque=""
    if [ ! -x "$g/$gid" ] || [ ! -f "$g/${gid}_code.so" ]; then porque="sem o jogo de macOS em $g"
    elif [ "$abi_game" != "$abi_src" ]; then porque="o codigo do jogo e do ABI $abi_game e o runtime e do $abi_src"
    elif codigo_velho "$g" "${SRC:-$TOOLS}"; then
        porque="os arquivos do ABI mudaram desde o codigo do jogo ($(head -1 "$g/built-from.txt" 2>/dev/null | cut -c1-9 | grep . || echo sem carimbo))"
    fi
    if [ -n "$porque" ]; then
        info "$porque: recompilando (de 4 a 60 minutos)..."
        nice -n 10 "$HERE/recompila-mac.sh" "$gid" > "$RODADAS/recompile-$gid.txt" 2>&1 ||
            { erro "A recompilacao falhou ($RODADAS/recompile-$gid.txt)."; return 1; }
        codigo_carimba "$g" "${SRC:-$TOOLS}"
    fi
    # SNX_KOSMIC=1: the game runs on KosmicKrisp in place of MoltenVK, set by environment variables only, no build. It
    # tells a MoltenVK bug from a bug of the runtime when an image fails (investigacoes/2026-11-13-game-A-paredes-moltenvk.md)
    local vk_lib=$L/lab/mvk-macos/libMoltenVK.dylib vk_dyld=$L/lab/mvk-macos vk_icd="" vk_nome=MoltenVK
    if [ "${SNX_KOSMIC:-}" = 1 ]; then
        vk_dyld=$HOME/VulkanSDK/1.4.363.0/macOS/lib
        vk_lib=$vk_dyld/libvulkan.1.dylib
        vk_icd=$HOME/VulkanSDK/1.4.363.0/macOS/share/vulkan/icd.d/libkosmickrisp_icd.json
        vk_nome=KosmicKrisp
        [ -f "$vk_lib" ] && [ -f "$vk_icd" ] || { erro "Sem o KosmicKrisp em $vk_dyld."; return 1; }
    fi
    dir=$RUNS_DIR/$(date +%Y-%m-%d_%H%M%S)-$gid-mac
    mkdir -p "$dir"
    export JOGO_DIR=$dir
    # uma copia so, sobrescrita: uma copia de 88 MB por rodada encheu 4,9 GiB em uma noite (2026-10-30)
    # com a marca deste jogo e a copia la, uma run parada no meio deixou o runtime trocado em $g/$gid: a copia de antes fica
    if [ "$(cat "$RODADAS/.runtime-trocado" 2>/dev/null)" != "$gid" ] || [ ! -f "$HOME/snx-lab/iphone/runtime-de-antes-$gid" ]; then
        cp -p "$g/$gid" "$HOME/snx-lab/iphone/runtime-de-antes-$gid"
    fi
    printf '%s\n' "$gid" > "$RODADAS/.runtime-trocado"   # sair() devolve o runtime de antes se a passada parar aqui
    # um arquivo novo e um mv, nunca um cp por cima: o macOS guarda a assinatura do executavel pelo vnode, e um cp no
    # mesmo inode logo depois de outro deu "Killed: 9" na 2a execucao da etapa 1 (2026-11-04 23:19, 2026-11-05 08:05)
    cp "$rt" "$g/$gid.novo" && mv -f "$g/$gid.novo" "$g/$gid" ||
        { erro 'A copia do runtime falhou'; rm -f "$g/$gid.novo" "$RODADAS/.runtime-trocado"; return 1; }
    : > "$DATA/state/recompiled/$gid/$gid.log" 2>/dev/null || :
    # os modelos do Ollama saem da memoria antes do jogo: eles ocupam de 12 a 24 GB da memoria unificada, e o
    # orcamento de memoria do runtime pode depender do que o Mac tem livre (2026-10-29, um MapPhysicalMemory com
    # LimitReached no game-A). O jogo roda com a memoria de um uso normal. O Ollama carrega de novo quando precisa
    # o fps quer o Mac livre (Q1 do plano explora-60fps): sem outro build nem recompile, e sem os modelos locais
    [ -n "$fpsrun" ] && wait_machine_free
    antes_de_pesar "o jogo"
    # o modo "Eu jogo": sem tempo (--seconds=0), ate a pessoa fechar a janela, com a entrada gravada no slot 9
    # (tas/<id>.9.snxtas na pasta do jogo). As outras runs do modo tocam essa entrada. Um dia de teto no limite
    local segs=$secs teto=$((secs + 120)) rec=() sa=()
    if [ "${SNX_BASE_MODO:-}" = manual ]; then
        segs=0 teto=86400 rec=(--input_record=9)
        info "Jogue no Mac. Feche a janela do jogo quando terminar."
    elif [ -n "$replay" ]; then
        rec=(--input_replay=9)
    fi
    # sem --seconds, a run nao tem limite: o runtime recusa --seconds=0 ("requires a positive number", 2026-11-19)
    [ "$segs" = 0 ] || sa=(--seconds="$segs")
    info "Rodando $gid no Mac por $([ "$segs" = 0 ] && echo "quanto voce jogar" || echo "$secs s") com $rt..."
    # o modo "Ate o erro" (SNX_BASE_MODO=erro): o vigia roda em segundo plano, e o jogo na frente (o Ctrl+C chega a ele)
    local vpid=""
    if [ "${SNX_BASE_MODO:-}" = erro ]; then vigia_mac "$dir" "$gid" "$DATA/state/recompiled/$gid/$gid.log" & vpid=$!; fi
    ( cd "$g" && { [ -z "$vk_icd" ] || export VK_DRIVER_FILES=$vk_icd; } &&
        HOME=$LAB_HOME SDL_VULKAN_LIBRARY=$vk_lib DYLD_LIBRARY_PATH=$vk_dyld \
        limite "$teto" nice -n 10 "./$gid" ${sa[@]+"${sa[@]}"} --shot="$dir/shot" --stats=2 ${toques:+--script="$toques"} ${toques:+--press_len=$press} \
            ${nome:+--swkbd_text="$nome"} ${rec[@]+"${rec[@]}"} "$@" > "$dir/run.log" 2>&1 ) || { local rc_j=$?; [ -s "$dir/vigia.txt" ]; } || {
        # 142 = o SIGALRM do limite. Outro codigo e o jogo que saiu sozinho (um crash em 0,4 s dizia "estourou o limite")
        local por="estourou o limite de $teto s"; [ "$rc_j" = 142 ] || por="saiu com o codigo $rc_j"
        erro "O jogo $por no Mac"
        printf '%s\n' "o jogo $por no Mac" > "$RUNS_DIR/.parou"
    }
    if [ -n "$vpid" ]; then kill "$vpid" 2>/dev/null; wait "$vpid" 2>/dev/null; fi
    cp -p "$HOME/snx-lab/iphone/runtime-de-antes-$gid" "$g/$gid.novo" && mv -f "$g/$gid.novo" "$g/$gid"   # o runtime de antes volta sempre
    rm -f "$RODADAS/.runtime-trocado"
    cp "$DATA/state/recompiled/$gid/$gid.log" "$dir/game.log" 2>/dev/null || :
    [ -s "$dir/game.log" ] || cp "$dir/run.log" "$dir/game.log"
    [ "$vk_nome" = KosmicKrisp ] && printf 'the driver that runs: %s\n' "$vk_nome" >> "$dir/game.log"
    info "Resultado no Mac: $(grep -c . "$dir/game.log") linhas de log (pasta $dir)"
    return 0
}
# o objetivo de uma rodada no Mac, do resumo: falha (o jogo caiu), aviso (o log tem missed ou warnings), fps ou imagem.
# No exploratorio a ordem e falha, aviso, fps, imagem (plano explora-60fps, Fernando, 2026-11-13). Uma cena de 20 ou
# mais capturas erradas seguidas vem antes do fps (2026-11-17): o "image differs" da
# comparacao com o video (referencia.py, etapa 2) espera o objetivo imagem, e ate la o resumo volta a "no failure
# logged" (imagem_adia). O fps acaba com o arquivo de fps_feito, e so entao vem a imagem
objetivo() {
    local o r
    o=$(python3 -I - "$RUN/scan.json" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1]))
if d.get("outcome") == "image differs" and os.environ.get("SNX_EXPLORA"):
    # Fernando, 2026-11-17: a scene of LONGA bad captures in a row goes before the fps (the game-B's dark Pokedex, 20
    # captures, waited behind an fps goal that never ended)
    cenas = (d.get("referencia") or {}).get("cenas") or []
    print("imagem!" if max([c.get("capturas", 0) for c in cenas] or [0]) >= 20 else "imagem?")
elif d.get("outcome") != "no failure logged":
    print("falha")
else:
    print("aviso?")
PY
)
    # the same list as alvo_aviso, with the warnings given up (desistidos/<id>-<TARGET>.txt) left out. The etapa 2 calls
    # this before historico exports DESISTIDOS, so the path comes from the log of this run. On 2026-11-13 the game-A of the
    # Mac had its 2 warnings in desistidos: this saw them and said "aviso", alvo_aviso then gave "", and 9 rounds tried to
    # remove the first line of the log
    local id
    id=$(grep -m1 -oE '0[14][0-9A-F]{11}000' "$RUN/jogo.log" 2>/dev/null | head -1)
    # a imagem antes do fps (Fernando, 2026-11-18, plano vigia-fps-imagem): um jogo que desenha errado roda mais rapido
    # (uma tela preta, um draw pulado), e o fps de uma imagem errada mede a coisa errada. No exploratorio: aviso, imagem
    # (ate imagem_feito), fps (ate fps_feito), e depois fim. Fora dele, o fps como antes
    if [ "$o" = "aviso?" ] || [ "$o" = "imagem?" ] || [ "$o" = "imagem!" ]; then
        if [ -n "$(DESISTIDOS=$HERE/desistidos/$id-$TARGET.txt alvo_aviso "$RUN/scan.json")" ]; then r=aviso
        elif [ -z "${SNX_EXPLORA:-}" ]; then r=fps
        # o simulador fica sem o objetivo imagem: o Metal dele desenha preto num drawIndexed com base vertex (jogar_sim)
        elif [ "${TARGET:-}" != sim ] && [ ! -e "$(imagem_feito_arq "${AUTO_JOGO:-}")" ]; then r=imagem
        elif [ ! -e "$(fps_feito_arq "${AUTO_JOGO:-}")" ]; then r=fps
        else r=fim; fi
        case $o in imagem?|imagem!) [ "$r" != imagem ] && imagem_adia "$RUN/scan.json" ;; esac
        o=$r
    fi
    printf '%s\n' "$o"
}
# imagem_feito_arq ID: o arquivo que marca o objetivo imagem como feito nesta passada exploratoria (sem diferenca, ou
# SNX_SEM_PATCH rodadas sem patch aceito). Depois dele vem o fps
imagem_feito_arq() { printf '%s/.imagem-feita-%s-%s\n' "$RODADAS" "$1" "$TARGET"; }
# imagem_feito ID MOTIVO: o objetivo imagem acabou, e a passada segue para o fps
imagem_feito() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M')" "$2" > "$(imagem_feito_arq "$1")"
    rel "PROXIMA: o objetivo imagem esta feito ($2). A rodada seguinte parte para o fps ($(imagem_feito_arq "$1"))."
}
# fps_feito_arq ID: o arquivo que marca o objetivo fps como feito nesta passada exploratoria (rodadas*/.fps-feito-<id>-<alvo>)
fps_feito_arq() { printf '%s/.fps-feito-%s-%s\n' "$RODADAS" "$1" "$TARGET"; }
# fps_feito ID MOTIVO: o objetivo fps acabou (a meta, ou SNX_FPS_RODADAS rodadas sem patch). Ele vem depois da imagem
# (2026-11-18): com os dois feitos, o objetivo e fim
fps_feito() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M')" "$2" > "$(fps_feito_arq "$1")"
    rel "PROXIMA: o objetivo fps esta feito ($2). A imagem ja estava feita: a rodada seguinte acaba o jogo ($(fps_feito_arq "$1"))."
}
# imagem_adia SCAN: o "image differs" de SCAN espera o objetivo imagem. O resumo volta a "no failure logged", e a falha da
# imagem fica em referencia.adiada: o veredito do aviso e do fps nao a conta como uma falha do patch
imagem_adia() {
    python3 -I - "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
if d.get("outcome") == "image differs":
    d.setdefault("referencia", {})["adiada"] = {k: d.get(k) for k in ("outcome", "failure", "signature")}
    d.update(outcome="no failure logged", failure=None, signature=None)
    json.dump(d, open(sys.argv[1], "w"), ensure_ascii=False)
PY
}
# imagem_sem_juiz SCAN: a causa, quando o juiz de imagem (referencia.py --juiz) nao rodou e o resumo nao tem falha de
# imagem. Vazio quando o juiz rodou, quando ha falha, ou quando o jogo nao tem video de referencia (sem referencia.juiz)
imagem_sem_juiz() {
    python3 -I -c "import json,sys
d=json.load(open(sys.argv[1]))
j=(d.get('referencia') or {}).get('juiz')
print(j.get('causa') or 'sem causa' if j is not None and not j.get('rodou') and d.get('outcome') not in ('image differs', 'image wrong') else '')" "$1" 2>/dev/null
}
# o alvo de um aviso: o primeiro "missed" ou "warning" do resumo, o texto que tem de sumir
alvo_aviso() {
    python3 -I - "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
# an MME macro that runs in the interpreter runs correctly: the line is a hint for speed, not a defect. The local
# models gave no native macro in 2 runs of 3 generators (2026-10-29, 2026-10-30), so it is no goal here
def skip(x):  # the scan gives such a line as {"area": "mme", "kind": "macro", "what": <hash>}
    return (x.get("area"), x.get("kind")) == ("mme", "macro") or "interpreted" in str(x.get("message", ""))
# a short "what" ("0" for "gpu class 0", 2026-10-30) matches any line: the goal is then "area kind what"
def name(x):
    t = str(x.get("what", ""))
    return t if len(t) >= 6 else "%s %s %s" % (x.get("area", ""), x.get("kind", ""), t)
# a warning that 3 generators could not remove is given up (desistidos/<id>-<TARGET>.txt, written at the round's end): on
# 2026-10-30 the Mac's game-A stopped twice at the FP64 warning, and the warnings after it got no round
# a host pointer ("image 0x11f9ba080") changes from run to run: the goal is the text before it. On 2026-10-31 the
# storage image warning was in desistidos 9 times, each with a new pointer, and took 8 of 10 rounds. The prefix also
# keeps "alvo in texts" of the verdict true while the warning stays (the full text with the old pointer never matched)
import os, re
def cut(t):
    t = str(t).strip()
    h = re.search(r"\b0x[0-9a-f]{6,}\b", t)
    return (t[:h.start()].rstrip() if h else t) or t
_d = os.environ.get("DESISTIDOS", "")
# M210: a blank line of desistidos is no warning (a "" there came from a round whose goal was the empty warning)
gone = set(cut(l) for l in open(_d) if l.strip()) if _d and os.path.exists(_d) else set()
# a warning that the Vulkan device of the platform explains (probe _vkcaps in jogo.log) is no goal: no patch of the code
# gives the device the feature. On 2026-11-01 the 3 levels spent 50 min on "subgroup ballot/shuffle unavailable", and
# the simulator GPU had only the basic subgroup operation (ops 0x1)
_caps = ""
_log = os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "jogo.log")
if os.path.exists(_log):
    _m = re.search(r"probe: vkcaps .*", open(_log, encoding="utf-8", errors="replace").read())
    _caps = _m.group(0) if _m else ""
def _cap(rx):
    m = re.search(rx, _caps)
    return int(m.group(1), 0) if m else None
_device = []   # (part of the warning, why the device explains it)
if _caps:
    if _cap(r"translator subgroup stages (0x[0-9a-f]+)") == 0:
        _device.append(("subgroup ballot/shuffle unavailable", "the device gives no subgroup stage with ballot, shuffle and arithmetic"))
    if (_cap(r"translator subgroup stages (0x[0-9a-f]+)") or 0) & 0x10 == 0:
        _device.append(("fragment derivative convergence unavailable", "the device gives no subgroup operations in the fragment stage"))
    if _cap(r"infnan64 (\d)") == 0:
        _device.append(("FP64 float controls unavailable", "the device does not preserve inf and NaN in 64-bit floats"))
    if _cap(r"shaderFloat64 (\d)") == 0:
        _device.append(("shaderFloat64 is unavailable", "the device has no shaderFloat64"))
def device(t):
    return next((w for k, w in _device if k in t), None)
_skipped = []
def keep(t):
    w = device(t)
    if w:
        _skipped.append("%s: %s" % (cut(t), w))
    return not w
# M198: a warning with no text is no goal. On 2026-11-05 the warning "" was the goal of 15 rounds, and no patch can
# remove a text that is not there
m = [x for x in d.get("missed") or [] if not skip(x) and cut(name(x)).strip() and cut(name(x)) not in gone and keep(name(x))]
w = [x for x in d.get("warnings") or [] if not skip(x) and cut(x.get("message", "")).strip() and
     cut(x.get("message", "")) not in gone and keep(x.get("message", ""))]
if _skipped:
    with open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "avisos-do-device.txt"), "w") as f:
        f.write("\n".join(dict.fromkeys(_skipped)) + "\n")
print(cut(name(m[0])) if m else (cut(w[0].get("message", "")) if w else ""))
PY
}
# vigia_mac DIR GID LOG: o vigia do Mac, em segundo plano enquanto o jogo roda. A cada 10 s le LOG (vigia_jogo). No
# primeiro problema grava DIR/vigia.txt e manda SIGTERM ao jogo: o SDL faz dele um quit, e o jogo sai limpo em 1 s (fase 0
# do plano modos-de-teste). O jogo e o processo GID com --shot=DIR/shot nos argumentos: so o desta execucao
vigia_mac() {
    local dir=$1 gid=$2 log=$3 motivo p pj t
    while sleep 10; do
        pj=""
        for p in $(pgrep -x "$gid"); do
            ps -o args= -p "$p" 2>/dev/null | grep -qF -- "--shot=$dir/shot" && pj=$p
        done
        [ -n "$pj" ] || continue   # o jogo ainda nao abriu, ou ja saiu: jogar_mac para este vigia
        motivo=$(vigia_jogo "$dir" "$log" "$dir") && continue
        vigia_para "$motivo" "$dir"
        kill -TERM "$pj"
        for t in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pj" 2>/dev/null || return 0; sleep 1; done
        kill -KILL "$pj"
        return 0
    done
}
# vigia_para MOTIVO DIR: o motivo do vigia em DIR/vigia.txt, a pasta da execucao. A etapa 2 le o arquivo pela pasta de
# fonte.txt, e nao toma uma parada do vigia por morte ou travamento
vigia_para() { printf '%s\n' "$1" > "$2/vigia.txt"; info "O vigia parou o jogo: $1"; }
# vigia_jogo RUNDIR LOG [SHOTS]: o vigia do modo "Ate o erro" (Fernando, 2026-11-18). Le o log de uma execucao que ainda
# roda. Uma falha, ou um aviso que o objetivo pegaria: imprime "falha <assinatura>" ou "aviso <texto>" e sai com 1. Nada:
# sai com 0. O mesmo resumo da etapa 2 e o mesmo alvo_aviso: o objetivo da rodada e o problema que parou o jogo. Com
# SHOTS (as capturas: o Mac e o iPhone, nao o simulador), tambem a imagem (plano vigia-fps-imagem, parte A): a cada 30 s
# vigia_imagem roda em segundo plano, e uma linha dele em vigia/imagem.txt e o problema "imagem <texto>"
vigia_jogo() {
    local v=$1/vigia id o
    mkdir -p "$v" && cp "$2" "$v/jogo.log" 2>/dev/null || return 0
    "$SCAN_BIN" --scan-log "$v/jogo.log" > "$v/scan.json" 2>/dev/null || return 0
    o=$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print("" if d.get("outcome") == "no failure logged" else d.get("signature") or d.get("outcome"))' "$v/scan.json" 2>/dev/null)
    [ -n "$o" ] && { printf 'falha %s\n' "$o"; return 1; }
    id=$(grep -m1 -aoE '0[14][0-9A-F]{11}000' "$v/jogo.log" | head -1)
    o=$(DESISTIDOS=$HERE/desistidos/$id-$TARGET.txt alvo_aviso "$v/scan.json")
    [ -n "$o" ] && { printf 'aviso %s\n' "$o"; return 1; }
    [ -n "${3:-}" ] || return 0
    [ -s "$v/imagem.txt" ] && { cat "$v/imagem.txt"; return 1; }
    # uma checagem por vez, 30 s depois do fim da ultima. A saida vai para /dev/null: o $(...) de quem chama nao espera
    if [ ! -e "$v/imagem.rodando" ] && [ $(( $(date +%s) - $(cat "$v/imagem-t" 2>/dev/null || echo 0) )) -ge 30 ]; then
        : > "$v/imagem.rodando"
        ( vigia_imagem "$1" "$3"; rm -f "$v/imagem.rodando" ) > /dev/null 2>&1 &
    fi
    return 0
}
# vigia_imagem RUNDIR SHOTS: a checagem da imagem do vigia, sobre uma copia do resumo (vigia/imagem-scan.json): imagem.py
# (a tela branca ou preta) e, com o video de referencia do jogo, referencia.py (o cache dele deixa a chamada em segundos).
# --estaveis deixa de fora a captura mais nova e as de menos de 2 s, que o jogo ainda pode escrever. Um "image wrong" ou
# "image differs" vai para vigia/imagem.txt. vigia/imagem-t tem a hora do fim. Os erros dos dois vao para
# vigia/imagem.err: em 2026-11-18 o referencia.py nao escreveu nada numa run do game-B com 14 capturas diferentes, e
# o /dev/null nao disse por que
vigia_imagem() {
    local v=$1/vigia s=$2 tid o rc
    cp "$v/scan.json" "$v/imagem-scan.json" 2>/dev/null || return 0
    python3 -I "$HERE/imagem.py" "$v/imagem-scan.json" "$s" --estaveis > /dev/null 2>> "$v/imagem.err" ||
        { rc=$?; printf '%s imagem.py saiu com %s\n' "$(date +%T)" "$rc" >> "$v/imagem.err"; }
    tid=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("title_id", ""))' "$v/imagem-scan.json" 2>/dev/null)
    if [ -n "$tid" ] && [ -s "$HERE/referencias/$tid/index.json" ]; then
        python3 -I "$HERE/referencia.py" compara "$v/imagem-scan.json" "$s" "$HERE/referencias/$tid" --estaveis > /dev/null \
            2>> "$v/imagem.err" || { rc=$?; printf '%s referencia.py saiu com %s\n' "$(date +%T)" "$rc" >> "$v/imagem.err"; }
    fi
    o=$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["failure"]["fatal"] if d.get("outcome") in ("image wrong", "image differs") else "")' "$v/imagem-scan.json" 2>/dev/null)
    [ -n "$o" ] && printf 'imagem %s\n' "$o" > "$v/imagem.txt"
    date +%s > "$v/imagem-t"
}
# o fps medio do log (linhas "perf:" do --stats), ou vazio
fps_do() { grep -aoE 'perf: [0-9.]+' "$1" 2>/dev/null | awk '{s+=$2; n++} END{if(n) printf "%.1f", s/n}'; }
# fps_quedas LOG PISO [ARQ]: as quedas do log, das linhas da probe _frame-time (uma por janela de 1 s, plano
# explora-60fps 1.3). Uma janela abaixo de PISO fps conta round(segundos da janela) quedas: uma parada de 3 s sao 3. Os
# primeiros 60 s ficam de fora (o boot e o menu). ARQ recebe uma linha por janela com queda: o segundo, o tamanho e o
# frame mais lento com as esperas dele. Sem linha da probe, a saida e vazia: o log nao mede as quedas
fps_quedas() {
    awk -v piso="$2" -v arq="${3:-/dev/null}" '
        /\] probe: frame-time .* In the last [0-9.]+ ms: [0-9]+ frames/ {
            t = $0; sub(/^\[ */, "", t); sub(/\].*/, "", t)
            w = $0; sub(/.* In the last /, "", w); f = w; sub(/ ms:.*/, "", w); sub(/^[0-9.]+ ms: /, "", f); sub(/ frames.*/, "", f)
            n++; ws = w / 1000
            if (ws <= 0 || t - ws < 60 || f / ws >= piso) next
            q = int(ws + 0.5); tot += q
            s = $0; sub(/^.*probe: frame-time /, "", s); sub(/\. In the last .*/, "", s)
            printf "at %.0f s: %d s under %s fps (%d frames in %.0f ms), the slowest frame %s\n", t - ws, q, piso, f, w, s > arq
        }
        END { if (n) print tot + 0 }' "$1" 2>/dev/null
}
# fps_piso ID: o piso do fps: 60 fps nos alvos do Mac e do iPhone. A meta e 120, e uma queda abaixo de 60 conta (Fernando, 2026-11-13; antes 45 e 25). fps-alvo/<id>-<alvo>.txt
# (um numero) da outro piso a um jogo
fps_piso() {
    local p=""
    [ -s "$HERE/fps-alvo/$1-$TARGET.txt" ] && p=$(grep -m1 -oE '^[0-9]+(\.[0-9]+)?' "$HERE/fps-alvo/$1-$TARGET.txt")
    printf '%s\n' "${p:-60}"
}
# mediana N...: a mediana dos numeros (o do meio, o menor dos dois do meio), ou vazio sem numero
mediana() { printf '%s\n' "$@" | grep -E '^[0-9.]+$' | sort -n | awk '{a[NR] = $1} END {if (NR) print a[int((NR + 1) / 2)]}'; }
# fps_runs PREFIXO PISO COMANDO: as 3 runs de uma medida do fps (plano explora-60fps 1.4). COMANDO (por eval) roda o jogo
# e deixa a pasta da run em JOGO_DIR. O log de cada run vai para PREFIXO-<n>.log, e as quedas para PREFIXO-quedas.txt.
# FPS_MEDIAS e FPS_QUEDAS_RUNS: a media e as quedas de cada run ("?" numa run sem a probe). FPS_MEDIA e FPS_QUEDAS: as
# medianas, vazias sem medida
fps_runs() {
    local pre=$1 piso=$2 cmd=$3 n l q
    FPS_MEDIAS="" FPS_QUEDAS_RUNS=""
    : > "$pre-quedas.txt"
    for n in 1 2 3; do
        JOGO_DIR=""
        eval "$cmd"
        l=${JOGO_DIR:+$JOGO_DIR/game.log}
        { [ -n "$l" ] && [ -s "$l" ]; } || { FPS_QUEDAS_RUNS="$FPS_QUEDAS_RUNS ?"; continue; }
        cp "$l" "$pre-$n.log"
        FPS_MEDIAS="$FPS_MEDIAS $(fps_do "$pre-$n.log")"
        printf '== run %s\n' "$n" >> "$pre-quedas.txt"
        q=$(fps_quedas "$pre-$n.log" "$piso" "$pre-quedas.run")
        cat "$pre-quedas.run" >> "$pre-quedas.txt" 2>/dev/null; rm -f "$pre-quedas.run"
        FPS_QUEDAS_RUNS="$FPS_QUEDAS_RUNS ${q:-?}"
    done
    FPS_MEDIAS=${FPS_MEDIAS# } FPS_QUEDAS_RUNS=${FPS_QUEDAS_RUNS# }
    FPS_MEDIA=$(mediana $FPS_MEDIAS) FPS_QUEDAS=$(mediana $FPS_QUEDAS_RUNS)
}
# fps_jogo ID RAIZ: uma run do objetivo fps (plano explora-60fps 1.2): 600 s com o roteiro, a resolution 1 e o teto do
# alvo, sem capturas e com o Mac livre (Q1: o Mac faz os patches tambem para o iPhone). No Mac, o runtime de RAIZ. No
# iPhone, o app que esta nele, com o log do jogo vazio antes
# fps_jogo ID RAIZ imagem: a run do objetivo imagem (plano explora-60fps 1.1), a mesma com uma captura por segundo para
# referencia.py: no Mac --shot_every no teto do alvo, no iPhone o print a cada 1 s. O Switch 2 segue a regra do Switch 1
fps_jogo() {
    local sem=1 passo=10 shot=()
    if [ "${3:-}" = imagem ]; then
        sem="" passo=1 shot=(--shot_every="${SNX_FPS_ALVO:-120}")
    fi
    if [ "$TARGET" = ios ]; then
        local vazio
        vazio=$(mktemp); phone_put "$vazio" "Library/scarletnx/state/recompiled/$1/$1.log" || :; rm -f "$vazio"
        wait_machine_free; antes_de_pesar "o jogo"
        SNX_SEM_CAPTURAS=$sem SNX_IOS_SHOT_S=$passo SNX_IOS_FPS=${SNX_FPS_ALVO:-120} SNX_IOS_RES=1 SNX_JOGA=${SNX_JOGA:-1} \
            jogar_com_toques "$1" 600
    else
        SNX_SEM_CAPTURAS=$sem SNX_JOGA=${SNX_JOGA:-1} jogar_local "$1" 600 "$2" --fps_limit=0 --resolution=1 ${shot[@]+"${shot[@]}"}
    fi
}
# fps_base_build: a base desta rodada na $TESTE com _probe-ns e _frame-time, compilada, para as runs do fps no Mac
# contarem as quedas (plano explora-60fps 1.3). O build vai para RUN/build-fps.txt. 1 quando a probe nao aplica ou o
# build falha: a medida da base nao vale
fps_base_build() {
    local p f="$RUN/build-fps.txt"
    mkdir -p "$RUN"; : > "$f"
    limpa_teste >> "$f" 2>&1 || return 1
    git -C "$TESTE" checkout -q --detach "$(git -C "$SRC" rev-parse HEAD)" >> "$f" 2>&1 || return 1
    apply_base >> "$f" 2>&1 || return 1
    for p in _probe-ns _frame-time; do aplica_lab "$TESTE" "$(probe_patch "$p")" >> "$f" 2>&1 || return 1; done
    wait_machine_free
    antes_de_pesar "o build" && (cd "$TESTE" && stale_sdk_fix "$TESTE/build/macos" && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" > /dev/null &&
        nice -n 10 cmake --build --preset macos --parallel "$JOBS") >> "$f" 2>&1 < /dev/null
}

# jogar_com_toques TITLE_ID SEGUNDOS: abre o ScarletNX com JIT e o jogo, sem um toque da pessoa. Numa sessao de UI
# so (o JIT so vale assim): o StikDebug liga o JIT, e o mesmo testSession toca na aba Games e no primeiro jogo da lista.
# Em 2026-10-29 o play-ios.sh deixava o app no Menu, e o autorun nao dispara porque a lista de jogos so carrega em
# Games. As posicoes sao normalizadas, da tela em paisagem (2556x1179), tiradas de um print do app:
#   Games (aba)        0,1405  0,053
#   primeiro jogo      0,25    0,281
# Em 2026-11-19 a lista ganhou o titulo "Recompiled" no alto, e o primeiro jogo desceu de 0,196 para 0,281 (o centro
# da linha no print 1179 px de altura: 331 px). O toque antigo caia no titulo, e o jogo nao abria.
# Le o log do jogo a cada 10 s e tira um print a cada 10 s, numa pasta nova de ~/snx-lab/iphone/runs.
TOQUE_GAMES="0.1405|0.053"
TOQUE_JOGO="0.25|0.281"
# o OK do aviso "Last Run" (0,837 0,677). Em 2026-11-19 14:17 o aviso apareceu mesmo depois do sem_last_run_ios (o
# registro de uma run de 14:08:59), e os toques cairam nele. Sem o aviso, o ponto cai no quadro Status do Menu, que
# nao faz nada
TOQUE_OK_LAST_RUN="0.837|0.677"
# ios_fps LIMITE TITLE_ID [RESOLUCAO]: o fps_limit do ini do jogo no iPhone, e a resolution quando RESOLUCAO vem (o
# objetivo fps, 1: plano explora-60fps 1.2). A resolution vai nos inis do jogo, e sai do settings.ini global (que vence o ini do jogo), com a copia de antes em ini-backups/. Teste sem relacao com desempenho = 15 (regra do
# Fernando, 2026-10-27: pesa menos e esquenta menos). Guarda uma copia com data do ini de antes
# ios_roteiro ID: o roteiro de roteiros/<id>.ini (script= e tipo=) nos dois inis do jogo no iPhone: script=, press_len
# e swkbd_text no comeco, fora das secoes. Em 2026-11-02 o game-A passou sozinho da criacao do personagem assim ("am: swkbd
# accepted" aos 30 s), sem driver de UI e sem senha. Em 10-31 o swkbd_text estava so no ini de Documents/, e o runtime
# le o de Library/. Sem roteiro, nada muda
# ini_le REMOTE LOCAL: an ini of the phone into LOCAL. 0 with the file, or 0 with an empty LOCAL when the phone has no
# such file. 1 when the read failed and the file is there (or the phone gave no list): the caller must not write it
# back. On 2026-11-06 a failed Wi-Fi read let ios_fps write the global settings.ini and the 27 KB game ini again
# with only fps_limit, and the game lost its settings and the roteiro
ini_le() {
    local lista
    phone_get "$1" "$2" && return 0
    lista=$(limite 60 xcrun devicectl device info files --device "$UDID" --domain-type appDataContainer \
        --domain-identifier "$BUNDLE" --subdirectory "$(dirname "$1")" 2>/dev/null) || lista=""
    if [ -n "$lista" ] && ! printf '%s\n' "$lista" | grep -q "^$(basename "$1") "; then
        : > "$2"; return 0
    fi
    aviso "iPhone: nao li $1, e ele existe (ou o iPhone nao respondeu): o ini fica como esta"
    return 1
}
ios_roteiro() {
    # SNX_ROTEIRO (a theory's roteiro: field, as in jogar_mac): that file in place of the game's own
    local id=$1 r=${SNX_ROTEIRO:-$HERE/roteiros/$1.ini} remoto tmp sc nome press
    [ -s "$r" ] || return 0
    sc=$(grep -m1 '^script=' "$r" | cut -d= -f2-)
    # press= do roteiro (ms): 300, como um dedo. Com 1000, a caixa "Are you OK with this look?" do game-A ignorava o A
    press=$(grep -m1 '^press=' "$r" | cut -d= -f2-)
    nome=$(grep -m1 '^tipo=' "$r" | cut -d= -f2-)
    # SNX_JOGA=0 (o exploratorio sem jogar sozinho): o roteiro sai dos inis, senao os botoes de antes continuam la
    [ "${SNX_JOGA:-}" = 0 ] && sc="" nome=""
    if [ -z "$sc" ]; then
        tmp=$(mktemp -d)
        for remoto in "Library/scarletnx/config/recompiled/$id/$id.ini" "Documents/recompiled/$id/$id.ini"; do
            phone_get "$remoto" "$tmp/ini" || continue
            grep -v -E '^(script|press_len|swkbd_text)=' "$tmp/ini" > "$tmp/novo"
            cmp -s "$tmp/ini" "$tmp/novo" || phone_put "$tmp/novo" "$remoto" || :
        done
        rm -rf "$tmp"
        return 0
    fi
    tmp=$(mktemp -d)
    for remoto in "Library/scarletnx/config/recompiled/$id/$id.ini" "Documents/recompiled/$id/$id.ini"; do
        ini_le "$remoto" "$tmp/ini" || continue
        { printf 'script=%s\npress_len=%s\n' "$sc" "${press:-300}"; [ -n "$nome" ] && printf 'swkbd_text=%s\n' "$nome"
          grep -v -E '^(script|press_len|swkbd_text)=' "$tmp/ini"; } > "$tmp/novo"
        phone_put "$tmp/novo" "$remoto" || :
    done
    rm -rf "$tmp"
    info "iPhone: o roteiro de $id nos inis (os botoes ate $(printf '%s' "$sc" | tr ',' '\n' | tail -1 | cut -d: -f1) ms${nome:+, o nome $nome})"
}
ios_fps() {
    # os dois inis do jogo, como o jogar_sim: o runtime le o de Library/scarletnx/config/recompiled/<id>/ (snx_game_files
    # da ao .ini o tipo SNX_USER_CONFIG). Em 2026-10-31 so o de Documents/ recebia o limite, e as rodadas do iPhone
    # rodaram com fps_limit=30 (probe settings de 00:16 e 00:18 de 11-01). O seattle achou isso no simulador
    local lim=$1 id=$2 res=${3:-} remoto tmp ok="" kv k v sec sw2kv=() jogo_ok=1
    # um jogo de Switch 2 (Fernando, 2026-11-06): memory_fit_mode=1 (com 0 o jogo sai aos 3 s) e log=2, como no Mac
    # (jogar_mac). O resto e a regra do Switch 1 (2026-11-16). O settings.ini global so troca uma chave que ele ja tem
    if is_sw2 "$id"; then
        sw2kv=(Performance.memory_fit_mode=1 Debug.log=2)
        jogo_ok=""
    fi
    # com a resolution do objetivo fps, vsync=0: com ela, a tela de 60 Hz seria o teto, e a meta e 120 (2026-11-13)
    [ -n "$res" ] && sw2kv+=("Graphics.resolution=$res" "Graphics.vsync=0")
    tmp=$(mktemp -d)
    mkdir -p "$HOME/snx-lab/iphone/ini-backups"
    # e o settings.ini global, que vence o ini do jogo: em 2026-11-02 ele tinha fps_limit=30, e o do jogo 15
    for remoto in "Library/scarletnx/config/settings.ini" "Library/scarletnx/config/recompiled/$id/$id.ini" "Documents/recompiled/$id/$id.ini"; do
        ini_le "$remoto" "$tmp/ini" || continue
        # replace '/' with '_' in the remote path for backup filename
        safe_remoto="${remoto//\//_}"
        cp "$tmp/ini" "$HOME/snx-lab/iphone/ini-backups/$(date +%Y-%m-%d_%H%M%S)-$id-${safe_remoto}.ini"
        if grep -q '^fps_limit=' "$tmp/ini"; then
            sed -i '' "s/^fps_limit=.*/fps_limit=$lim/" "$tmp/ini"
        else
            printf '\n[Performance]\nfps_limit=%s\n' "$lim" >> "$tmp/ini"
        fi
        for kv in ${sw2kv[@]+"${sw2kv[@]}"}; do
            sec=${kv%%.*} kv=${kv#*.} k=${kv%%=*} v=${kv#*=}
            # o settings.ini global fica como esta: ele vale tambem para o Switch 1, e uma chave do Switch 2 la mudaria
            # as passadas dele (revisao EGM do pipeline, 2026-11-06). So o aviso, porque ele vence o ini do jogo
            # A resolution e o vsync pedidos sao a excecao: eles saem do global, e o ini do jogo vale
            if [ "$remoto" = Library/scarletnx/config/settings.ini ] && { [ "$k" = resolution ] || [ "$k" = vsync ]; } && [ -n "$res" ]; then
                sed -i '' -E "/^[[:space:]]*resolution[[:space:]]*=/d" "$tmp/ini"
            elif [ "$remoto" = Library/scarletnx/config/settings.ini ]; then
                grep -qE "^[[:space:]]*$k[[:space:]]*=" "$tmp/ini" &&
                    aviso "iPhone: o settings.ini global tem $k, que vence o $k=$v do ini do jogo"
            elif grep -qE "^[[:space:]]*$k[[:space:]]*=" "$tmp/ini"; then
                sed -i '' -E "s/^[[:space:]]*$k[[:space:]]*=.*/$k=$v/" "$tmp/ini"
            else
                printf '\n[%s]\n%s=%s\n' "$sec" "$k" "$v" >> "$tmp/ini"
            fi
        done
        if phone_put "$tmp/ini" "$remoto"; then
            ok="$ok $safe_remoto"
            [ "$remoto" = "Library/scarletnx/config/recompiled/$id/$id.ini" ] && jogo_ok=1
        fi
    done
    [ -n "$ok" ] && info "iPhone: fps_limit=$lim${sw2kv[*]:+ e ${sw2kv[*]}} no ini de $id ($ok)"
    rm -rf "$tmp"
    # sem o ini do jogo com memory_fit_mode=1, a run de um jogo de Switch 2 nao vale: o jogo sai aos 3 s
    [ -n "$jogo_ok" ]
}

# ios_vpn: o LocalDevVPN ligado, antes do StikDebug (pedido do Fernando, 2026-10-30). Sem a VPN, o StikDebug da
# "Connection Error ... 10.7.0.1 ... Failed to create tunnel", e a rodada nao pega log. A barra de status nao mostra a
# VPN ao teste de UI: o app da VPN mostra "Connected to 10.7.1.1/32" e o botao "Disconnect" quando ela esta ligada.
# Desligada, o passo toca em "Connect" (o tapif compara o rotulo inteiro, nunca toca em "Disconnect") e confere de novo.
# 0 = ligada, 1 = desligada, 2 = o runner de UI nao instala
# sem_last_run_ios: apaga o registro da run anterior (state/last-run.ini e last-run-N.ini, src/gui/last_run.c). Com
# ele, o menu abre com o aviso "Last Run" por cima, o toque no jogo cai no aviso, e o jogo nao abre (2026-11-19 11:38:
# a rodada esperou 5 min na tela e saiu sem log). Cada run que o iOS encerra (jetsam) deixa esse registro
sem_last_run_ios() {
    local f
    for f in last-run.ini last-run-2.ini last-run-3.ini last-run-4.ini last-run-5.ini last-run-6.ini last-run-7.ini last-run-8.ini; do   # GUI_RUN_LOGS 8
        limite 20 afcclient $(rede) -u "$UDID" --container "$BUNDLE" -- rm "Library/scarletnx/state/$f" >/dev/null 2>&1 || :
    done
}
LDV=com.jkcoxson.LocalDevVPN
ios_vpn() {
    local out t="$HOME/snx-lab/lab/ios-ui/device-test.sh" log="$HOME/snx-lab/lab/ios-ui/device/last.log"
    out=$(UDID=$UDID limite 180 "$t" "has|$LDV|Connected to|5" 2>&1)
    if grep -qiE 'Unable to Install|profile has expired|Missing test product' "$log" 2>/dev/null; then
        if grep -q 'profile has expired' "$log"; then
            IOS_PAROU="o runner de UI nao instala no iPhone: o perfil de provisionamento expirou (assine o runner de novo)"
        elif grep -q 'Missing test product' "$log"; then
            IOS_PAROU="o runner de UI nao esta no Mac (falta o Driver-Runner.app em lab/ios-ui/device/build-out): refaca o build-for-testing, ou use o modo 2 (sem senha)"
        else
            IOS_PAROU="o runner de UI nao instala no iPhone (veja $log)"
        fi
        return 2
    fi
    case $out in *"has Connected to yes"*) return 0 ;; esac
    # o pior Connect das 5 medicoes de 2026-10-30 levou 12 s: 6 s de espera e ate 10 s de checagem
    local tentativas=1
    while [ $tentativas -le 3 ]; do
        out=$(UDID=$UDID limite 180 "$t" "tapif|$LDV|Connect|3;wait|6;has|$LDV|Connected to|10" 2>&1)
        case $out in *"has Connected to yes"*) info "iPhone: o LocalDevVPN estava desligado, e o pipeline o ligou (tentativa $tentativas de 3)"; return 0 ;; esac
        [ $tentativas -lt 3 ] && info "iPhone: o LocalDevVPN nao conectou na tentativa $tentativas, tentando de novo..."
        tentativas=$((tentativas + 1))
    done
    IOS_PAROU="o LocalDevVPN esta desligado no iPhone, e o toque em Connect nao o ligou apos 3 tentativas. Ligue o LocalDevVPN e rode de novo"
    return 1
}

# confere_iphone: a conferencia do iPhone que falhou antes da rodada, ou nada. Como o testar-iphone.sh (2026-10-30): o
# erro 4016 do CoreDevice e um iPhone bloqueado, com a tela apagada ou fora do Wi-Fi, e a lista de apps sem o ScarletNX
# e um iPhone sem o app. O .app-ios diz se o app e o da base. Nunca para a rodada: o relatorio diz a conferencia
confere_iphone() {
    local apps espera tent=0
    # ate 3 tentativas, com esperas de 30 e 60 s entre elas: um iPhone bloqueado ou um Wi-Fi que acorda pode
    # perder uma so chamada (rodadas-ios/2026-11-12_231028). Sem info aqui: a saida da funcao e o texto da conferencia
    for espera in 30 60 120; do
        tent=$((tent + 1))
        apps=$(limite 30 xcrun devicectl device info apps --device "$UDID" 2>&1)
        [ -n "$apps" ] && break
        [ "$espera" -lt 120 ] && sleep "$espera"
    done
    if [ -z "$apps" ]; then
        echo "o iPhone nao respondeu ao devicectl em 30 s ($tent tentativas, com esperas de 30 e 60 s entre elas)"
    elif printf '%s' "$apps" | grep -qE 'error 4016|usage assertion|not connected|unavailable'; then
        echo "o iPhone nao responde (bloqueado, tela apagada ou fora do Wi-Fi)"
    elif ! printf '%s' "$apps" | grep -q "$BUNDLE"; then
        echo "o ScarletNX nao esta no iPhone"
    elif [ "$(cat "$RODADAS/.app-ios" 2>/dev/null)" != base ]; then
        echo "o app do iPhone nao e o da base ($(cat "$RODADAS/.app-ios" 2>/dev/null || echo 'sem marca'))"
    fi
    return 0
}
# espera_menu DIR SEGUNDOS: uma captura da tela do iPhone por segundo (DIR/shots), ate o menu do ScarletNX aparecer.
# O menu e bege (brilho medio acima de 150 numa reducao a 8x8), o StikDebug e preto (abaixo de 100). 0 quando apareceu
espera_menu() {
    local dir=$1 lim=$2 t0 n=0 f b ok_menu=0
    t0=$(date +%s)
    mkdir -p "$dir/shots"
    while [ $(( $(date +%s) - t0 )) -lt "$lim" ]; do
        n=$((n + 1))
        f=$dir/shots/menu-$(printf %03d $n).png
        if limite 60 xcrun devicectl device capture screenshot --device "$UDID" --destination "$f" >/dev/null 2>&1; then
            b=$(sips -z 8 8 -s format bmp "$f" --out "$f.bmp" >/dev/null 2>&1 && python3 -I -c "import sys
d=open(sys.argv[1],'rb').read();o=int.from_bytes(d[10:14],'little');p=d[o:];print(sum(p)//max(1,len(p)))" "$f.bmp")
            rm -f "$f.bmp"
            # duas capturas seguidas: em 2026-10-30 uma captura do meio da troca de app deu 164 (o menu deu 202)
            if [ "${b:-0}" -gt 150 ]; then
                ok_menu=$((ok_menu + 1))
                [ $ok_menu -ge 2 ] && { info "O menu do ScarletNX apareceu em $(( $(date +%s) - t0 )) s."; return 0; }
                continue
            fi
            ok_menu=0
        fi
        sleep 1
    done
    return 1
}
# sistema_da_run DIR: what iOS said about the run, as a [system] block at the end of DIR/game.log (sistema_ios.py), where
# the scan, memoria.py and the planner read it (Fernando, 2026-11-03: "atualize nosso script para pegar todos esses logs
# e dados"). It takes the MetricKit reports that the app wrote since the run started (crashes, hangs, CPU and disk
# exceptions with the call stack: iOS gives a crash at the next start of the app), and the app's error log. The system
# log (syslog.txt) and the JetsamEvent reports (jetsam/) come from jogar_com_toques
sistema_da_run() {
    local dir=$1 f desde
    # from 3 min before the run (.inicio comes after the launch, and the report of an earlier crash comes at the launch)
    desde=$(date -r $(( $(stat -f %m "$dir/.inicio" 2>/dev/null || date +%s) - 180 )) +%Y-%m-%d_%H%M%S)
    # o hospede do LiveContainer (teorias tipo app): a pasta dele no container do LiveContainer. O phone_get ja vai la
    local cont=$BUNDLE pre=""
    [ -n "${SNX_IOS_LC:-}" ] && cont=$LC_BUNDLE pre=$SNX_IOS_LC_DADOS/
    limite 60 afcclient $(rede) -u "$UDID" --container "$cont" -- ls "${pre}Documents/logs" 2>/dev/null | grep -E '^metrickit-[0-9_-]+\.json$' |
        while read -r f; do
            [[ "${f#metrickit-}" > "$desde" ]] || continue
            mkdir -p "$dir/metrickit"
            phone_get "Documents/logs/$f" "$dir/metrickit/$f" || :
        done
    phone_get Documents/logs/scarletnx-error.log "$dir/error.log" || :
    # SNX_PROC_NOME: the name of the game's process in the system log, the local nome of jogar_com_toques (scarletnx,
    # or livecontainer when the game runs in the LiveContainer)
    SNX_SIMBOLOS=$RODADAS-simbolos SNX_PROC_NOME=${nome:-scarletnx} python3 -I "$HERE/sistema_ios.py" "$dir" > "$dir/sistema.txt" 2> "$dir/sistema.err" || :
    [ -s "$dir/sistema.txt" ] && cat "$dir/sistema.txt" >> "$dir/game.log"
    return 0
}
# para_apps_ios: fecha o ScarletNX, o LiveContainer (o app estatico como hospede, teorias tipo app, 2026-11-06) e o
# StikDebug antes de uma run, e confere por ate 30 s que nenhum app do jogo ficou vivo. Dois apps do jogo juntos dividem
# a memoria e o calor do iPhone, e a run media os dois. Volta 1 com um app do jogo vivo. Uma lista vazia e um devicectl
# que nao respondeu, nao um app vivo
para_apps_ios() {
    local lista p pid i vivo
    for i in 1 2 3 4 5 6; do
        [ "$i" -gt 1 ] && sleep 5
        lista=$(limite 30 xcrun devicectl device info processes --device "$UDID" 2>/dev/null)
        [ -n "$lista" ] || return 0
        vivo=""; printf '%s' "$lista" | grep -qi -E 'scarletnx\.app/scarletnx|livecontainer\.app/' && vivo=1
        [ "$i" -gt 1 ] && [ -z "$vivo" ] && return 0
        # a primeira volta fecha tambem o StikDebug, sempre (como antes: a folha da sessao anterior cobria o botao do JIT)
        for p in 'ScarletNX.app/scarletnx' 'LiveContainer.app/' 'StikDebug.app'; do
            pid=$(printf '%s' "$lista" | awk -v p="$p" 'index(tolower($0), tolower(p)) {print $1; exit}')
            [ -n "$pid" ] && limite 30 xcrun devicectl device process terminate --device "$UDID" --pid "$pid" >/dev/null 2>&1 || :
        done
        [ -z "$vivo" ] && return 0
    done
    return 1
}
jogar_com_toques() {
    local gid=$1 secs=$2 dir n=0 t0 glog="Library/scarletnx/state/recompiled/$1/$1.log" fim=ran mao=""
    export JOGO_DIR=""
    local t_ini
    t_ini=$(date +%s)   # o inicio da espera antes do jogo (espera.txt)
    # o processo do jogo e o nome dele no log do sistema: o do LiveContainer quando o jogo roda nele (SNX_IOS_LC, as
    # teorias tipo app). Lidos aqui, nao quando o arquivo carrega: a teoria liga o SNX_IOS_LC no meio da passada
    local proc=ScarletNX.app/scarletnx nome=scarletnx
    [ -n "${SNX_IOS_LC:-}" ] && proc=LiveContainer.app/ nome=livecontainer
    # os botoes e o nome do roteiro do jogo, sem driver (2026-11-02). O modo "Eu jogo": sem roteiro, a pessoa joga
    if [ "${SNX_BASE_MODO:-}" = manual ]; then SNX_JOGA=0 ios_roteiro "$gid"; else ios_roteiro "$gid"; fi
    # o modo "Ate o erro": o roteiro todo (a 10 fps), e o vigia para o jogo antes
    [ "${SNX_BASE_MODO:-}" = erro ] && [ -s "$HERE/roteiros/$gid.ini" ] &&
        secs=$(secs_roteiro "$(sed -n 's/^script=//p' "$HERE/roteiros/$gid.ini" | head -1)" "$secs" 10)
    # 10 fps fora dos testes de desempenho, para gastar menos bateria (Fernando, 2026-11-02). Uma teoria de desempenho
    # (opcao 7) passa SNX_IOS_FPS=0: com o 10 fixo, ela media so o limite (2026-11-05)
    # SNX_IOS_RES: a resolution do objetivo fps (1). Vazia, os inis ficam com a resolution que tem
    ios_fps "${SNX_IOS_FPS:-10}" "$gid" "${SNX_IOS_RES:-}" || {
        printf '%s\n' "o ini do jogo de Switch 2 nao recebeu memory_fit_mode=1 (Library/scarletnx/config/recompiled/$gid/$gid.ini)" > "$RUNS_DIR/.parou"
        return 1
    }
    # Fernando, 2026-10-30: no modo manual, o script pergunta antes se abre o jogo sozinho ou se a pessoa abre
    if [ -z "$AUTO" ]; then
        menu "Como abrir o jogo no iPhone?" "Sozinho, digitando a senha: o driver de UI toca no StikDebug e no jogo" \
            "Sozinho, sem senha: o link do JIT e o autorun.txt, sem driver de UI" \
            "Eu abro a mao (o script so espera e pega o log)" "Voltar"
        [ "$ESCOLHA" = 4 ] && return 1
        [ "$ESCOLHA" = 2 ] && SNX_IOS_SEM_SENHA=1
        [ "$ESCOLHA" = 3 ] && mao=1
    fi
    # SNX_IOS_SEM_SENHA=1 (Fernando, 2026-10-31): sem o driver de UI, que pede o codigo do iPhone a cada sessao (3 por
    # execucao do jogo). O LocalDevVPN fica sem checagem: sem ele o JIT nao liga, e o log diz isso
    local sem_senha=${SNX_IOS_SEM_SENHA:-}
    [ -n "$mao" ] && sem_senha=""
    if [ -z "$mao" ] && [ -z "$sem_senha" ] && ! ios_vpn; then
        erro "$IOS_PAROU"
        mkdir -p "$RUNS_DIR"; printf '%s\n' "$IOS_PAROU" > "$RUNS_DIR/.parou"
        return 1
    fi
    rm -f "$RUNS_DIR/.parou"
    dir=$RUNS_DIR/$(date +%Y-%m-%d_%H%M%S)-$gid
    mkdir -p "$dir/shots"
    export JOGO_DIR=$dir
    # o terceiro canal do log (probes/_logsink-ios.patch): o receptor no Mac e o logsink.txt no iPhone, em todos os
    # modos de abrir o jogo. Uma falha aqui nunca para a run
    logsink_put
    # ta: a hora do launch do app, a base do duracao.txt. O t0 vem depois dos toques (ate 120 s do menu), e a folga da
    # morte saia negativa: um log de 72 s numa espera de 41 s (2026-11-03)
    local ta
    ta=$(date +%s)
    if [ -n "$mao" ]; then
        # the marker line before the run, as in the sem_senha branch: a game that never started left the log of the run
        # before as this run's
        printf 'lab: log cleared before the run %s\n' "$(date +%H:%M:%S)" > "$dir/vazio.log"
        phone_put "$dir/vazio.log" "$glog" 2>/dev/null || :
        sem_last_run_ios
        info "Abra o StikDebug, ligue o JIT do ScarletNX e abra o jogo $gid no iPhone."
        read -r -p "Aperte Enter quando o jogo comecar a abrir: " _
        ta=$(date +%s)
    elif [ -n "$sem_senha" ]; then
        info "Sem senha: o link do JIT abre o ScarletNX pelo StikDebug, e o autorun.txt abre o jogo $gid..."
        para_apps_ios || { printf '%s\n' "um app do jogo continuou vivo antes da run" > "$RUNS_DIR/.parou"; return 1; }
        # o log do jogo vazio antes: o laco abaixo le o log do iPhone, e o FATAL de uma execucao antiga parecia novo
        # one line, not an empty file: afcclient did not replace the log with an empty one, and a game that never
        # started left the log of the run before as this run's (2026-11-02, a notice of the setup held the autorun)
        printf 'lab: log cleared before the run %s\n' "$(date +%H:%M:%S)" > "$dir/vazio.log"
        phone_put "$dir/vazio.log" "$glog" 2>/dev/null || :
        sem_last_run_ios
        # o build de lab abre o jogo de Documents/autorun.txt (probes/_autorun-ios.patch) e apaga o arquivo
        printf '%s\n' "$gid" > "$dir/autorun.txt"
        # a queda de conexao do devicectl (CoreDeviceError 7000, "The connection to the remote device was interrupted",
        # 2026-11-04 15:07) parou a rodada na primeira falha. Agora: 30 s, o iPhone conferido (devicectl-info.txt) e mais
        # 2 tentativas. O .parou leva a ultima linha do erro do devicectl (autorun.err)
        # ate 5 tentativas, com a espera dobrando a cada uma (30, 60, 120 e 240 s). O erro de cada tentativa fica em autorun.err
        local tent_a erro_a espera_a=30
        for tent_a in 1 2 3 4 5; do
            phone_put "$dir/autorun.txt" "Documents/autorun.txt" 2> "$dir/autorun.err" && break
            if [ "$tent_a" -eq 5 ]; then
                erro_a=$(grep -v -E '^[[:space:]-]*$' "$dir/autorun.err" | tail -1 | sed 's/^[[:space:]]*//')
                printf '%s\n' "falha ao transferir autorun.txt depois de 5 tentativas (o iPhone responde?): ${erro_a:-sem erro do devicectl}" > "$RUNS_DIR/.parou"
                return 1
            fi
            aviso "O autorun.txt nao foi para o iPhone (tentativa $tent_a de 5): espero $espera_a s e confiro o iPhone."
            sleep "$espera_a"
            espera_a=$((espera_a * 2))
            limite 30 xcrun devicectl device info details --device "$UDID" >> "$dir/devicectl-info.txt" 2>&1 || :
        done
        # ta de novo: sem isso o duracao.txt conta a espera das tentativas, e a rodada parece uma morte do app
        ta=$(date +%s)
        if [ -n "${SNX_IOS_LC:-}" ]; then   # o app estatico como hospede do LiveContainer: o link dele abre o ScarletNX
            limite 90 xcrun devicectl device process launch --terminate-existing --device "$UDID" \
                --payload-url "livecontainer://livecontainer-launch?bundle-name=org.scarletnx.app" "$LC_BUNDLE" > "$dir/jit.log" 2>&1 || :
        elif [ -n "${SNX_IOS_SEM_JIT:-}" ]; then   # o codigo do jogo esta no app: abre direto, sem o StikDebug
            limite 90 xcrun devicectl device process launch --terminate-existing --device "$UDID" "$BUNDLE" > "$dir/jit.log" 2>&1 || :
        else
        limite 60 xcrun devicectl device process launch --device "$UDID" --payload-url "stikjit://enable-jit?bundle-id=$BUNDLE" "$STIK" \
            > "$dir/jit.log" 2>&1 || :
        fi
    else
    info "Abrindo o StikDebug, ligando o JIT e tocando em Games e no jogo (sem toque seu)..."
    # fecha os dois apps antes, como o play-ios.sh: em 2026-10-29 o StikDebug abriu com a folha "Running
    # universal.js" da sessao anterior por cima, e o botao do JIT ficou coberto
    para_apps_ios || { printf '%s\n' "um app do jogo continuou vivo antes da run" > "$RUNS_DIR/.parou"; return 1; }
    # the marker line before the run, as in the sem_senha branch: a game that never started left the log of the run
    # before as this run's
    printf 'lab: log cleared before the run %s\n' "$(date +%H:%M:%S)" > "$dir/vazio.log"
    phone_put "$dir/vazio.log" "$glog" 2>/dev/null || :
    sem_last_run_ios
    # Fernando, 2026-10-31, medido com ~/snx-lab/sw/toques-cronometro.sh (uma captura por segundo): o driver abre o
    # StikDebug sozinho (o passo label), entao o launch pelo devicectl e as esperas de 2 s e 4 s sairam. Depois do toque
    # no JIT, o script espera o menu do ScarletNX aparecer (bege nas capturas), em vez de 10 s fixos: no dia 30 o JIT
    # levou 4 s numa vez e quase 60 s em outra, e os toques de 10 s depois cairam no StikDebug
    UDID=$UDID limite 180 "$HOME/snx-lab/lab/ios-ui/device-test.sh" "tapif|$STIK|Done|2;label|$STIK|Enable JIT for ScarletNX" \
        > "$dir/ui.log" 2>&1
    # Fernando, 2026-10-30: os piores tempos das 5 medicoes como piso. O menu levou de 4 a 6 s depois do toque no JIT:
    # o script espera 6 s antes da primeira captura, e depois o menu (2 capturas seguidas), por ate 120 s
    sleep 6
    if ! espera_menu "$dir" 120; then
        erro "O menu do ScarletNX nao apareceu em 120 s depois do toque no JIT (as capturas estao em $dir/shots)."
        printf '%s\n' "o menu do ScarletNX nao apareceu depois do JIT" > "$RUNS_DIR/.parou"
        return 1
    fi
    UDID=$UDID limite 180 "$HOME/snx-lab/lab/ios-ui/device-test.sh" \
        "at|$BUNDLE|$TOQUE_OK_LAST_RUN;wait|2;at|$BUNDLE|$TOQUE_GAMES;wait|3;at|$BUNDLE|$TOQUE_JOGO;wait|2;at|$BUNDLE|$TOQUE_JOGO" >> "$dir/ui.log" 2>&1
    fi
    t0=$(date +%s)
    # tempos.tsv:762: a etapa 1 levou 277 s, e a mediana das ultimas 20 e 127 s. A espera antes do jogo (os inis, a VPN,
    # o JIT e o menu) vai para espera.txt, e uma espera de mais de 60 s vira um aviso. Sem a espera da pessoa (mao)
    if [ -z "$mao" ]; then
        printf '%s\n' "$((t0 - t_ini))" > "$dir/espera.txt"
        [ $((t0 - t_ini)) -gt 60 ] && aviso "Espera de $((t0 - t_ini)) s antes do jogo no iPhone (os inis, a VPN, o JIT e o menu: $dir/espera.txt)."
    fi
    : > "$dir/game.log"
    rm -f "$dir/parado.txt"; u_antes="" parado=0
    # o log do sistema do iPhone durante a run (Fernando, 2026-11-03: "quanto mais logs ... melhor"). O iOS mata o app
    # por memoria sem linha no log do jogo, e o kernel escreve o motivo ("memorystatus: killing ... (per-process-limit)").
    # So as linhas do kill e da saida do app: o log todo tem uns 2000 linhas por segundo, e "runningboard" pegava o
    # RunningBoardServices de todo processo (10000 linhas numa run de 2026-11-03, sem o kill)
    local slog_pid=""
    : > "$dir/.inicio"   # the JetsamEvent reports newer than this file are of this run
    if command -v idevicesyslog >/dev/null; then
        # the pid of idevicesyslog itself: it ignores SIGPIPE, so a kill of the grep left it, and the run waited for it
        # (2026-11-03, a preflight of 23 min)
        idevicesyslog $(rede) -u "$UDID" 2>/dev/null \
            > >(grep -a --line-buffered -i -E "memorystatus: .*$nome|$nome.*(exceeded|jetsam|killing|termination reported|Process exited|exited\$)|(ReportSystemMemory|ReportCrash).*$nome" |
                grep -a --line-buffered -v -E 'state update|SUPPRESSING|reaper' > "$dir/syslog.txt") &
        slog_pid=$!
    fi
    local passo=${SNX_IOS_SHOT_S:-10} t_le manual="" rc motivo
    # o modo "Ate o erro": um print por segundo, para o vigia da imagem (10 capturas seguidas sao 10 s, como no Mac)
    [ "${SNX_BASE_MODO:-}" = erro ] && passo=1
    # o modo "Eu jogo": sem tempo e sem a checagem do log parado, ate o Enter da pessoa (ou um crash)
    if [ "${SNX_BASE_MODO:-}" = manual ] && { : < /dev/tty; } 2>/dev/null; then
        manual=1
        info "Jogue no iPhone. Aperte Enter aqui quando terminar."
        parar_pausa
    fi
    while [ -n "$manual" ] || [ $(( $(date +%s) - t0 )) -lt $((secs + 15)) ]; do
        # o print a cada SNX_IOS_SHOT_S (1 s no objetivo imagem, para referencia.py), e o log lido a cada 10 s, como
        # antes: parado conta leituras de 10 s
        t_le=$(( $(date +%s) + 10 ))
        while :; do
            if [ -n "$manual" ]; then
                read -r -t "$passo" _ < /dev/tty; rc=$?
                [ "$rc" -gt 128 ] || { fim=manual; break; }   # 0 e o Enter, 1 o fim da entrada
            else sleep "$passo"; fi
            n=$((n + 1))
            # SNX_SEM_CAPTURAS=1 (as runs do fps): sem o print, que custa frames ao jogo (plano explora-60fps 1.2)
            [ -z "${SNX_SEM_CAPTURAS:-}" ] && { limite 60 xcrun devicectl device capture screenshot --device "$UDID" \
                --destination "$dir/shots/$(printf %03d $n)-$(( $(date +%s) - t0 ))s.png" >/dev/null 2>&1 || :; }
            [ "$(date +%s)" -ge "$t_le" ] && break
        done
        if [ "$fim" = manual ]; then phone_get "$glog" "$dir/game.log" || :; fim=ran; break; fi
        phone_get "$glog" "$dir/game.log" || continue
        if grep -a -q "FATAL\|Crash (signal" "$dir/game.log"; then fim=crash; break; fi
        # o modo "Ate o erro": o vigia le o log copiado, e o primeiro problema acaba a run e fecha o app
        if [ "${SNX_BASE_MODO:-}" = erro ] && ! motivo=$(vigia_jogo "$dir" "$dir/game.log" "$dir/shots"); then
            vigia_para "$motivo" "$dir"; para_apps_ios || :; fim=vigia; break
        fi
        [ -n "$manual" ] && continue
        # the game writes a line each 5 s at the least (perf:): a log that stays the same at two reads in a row, with
        # no FATAL, is an app that the system closed (2026-11-02: a wait of 15 s more than the run hid it). parado.txt
        # tells classify.py --morte
        u=$(grep -a -o '^\[ *[0-9.]*\]' "$dir/game.log" | tail -1 | tr -d '[] ')
        if [ -n "$u" ] && [ "$u" = "${u_antes:-}" ]; then parado=$((${parado:-0} + 1)); else parado=0; fi
        u_antes=$u
        # o Switch 2 no iPhone fica 54,6 s sem linha no loading (2026-11-06): 9 leituras (uns 90 s), e nao 2
        if [ "$parado" -ge "$([ "${SNX_SW2:-0}" = 1 ] && echo 9 || echo 2)" ]; then printf '%s\n' "$u" > "$dir/parado.txt"; fim=parado; break; fi
    done
    [ -n "$manual" ] && parar_volta
    # o tempo da run acabou: mais uma leitura do log, ate 3 tentativas com 10 s entre elas. Uma queda do Wi-Fi no fim da
    # run deixava o log de uma leitura antiga, e classify.py --morte dava KILLED_BY_SYSTEM. Sem leitura, a hora vai para
    # leitura-perdida.txt, e classify.py nao conta a morte
    if [ "$fim" = ran ]; then
        local tent_l
        for tent_l in 1 2 3; do
            phone_get "$glog" "$dir/game.log" && break
            if [ "$tent_l" -eq 3 ]; then
                date '+%Y-%m-%d %H:%M:%S' > "$dir/leitura-perdida.txt"
                aviso "iPhone: o log do jogo nao veio depois de 3 tentativas no fim da run (leitura-perdida.txt)."
                break
            fi
            sleep 10
        done
    fi
    # a log that stops is not yet a dead app: on 2026-11-03 the log stopped at 87.8 s, and iOS killed the app 30 s later
    # (exceeded mem limit: ActiveHard 4096 MB). The capture and the JetsamEvent wait until the app is gone, 90 s at most
    # also a run that ends on its time with the log stopped at the last read (2026-11-03 22:54: the log stopped at 84.9 s,
    # the time ended first, and the capture stopped before the kill)
    local morre="" espera_fim=0
    # each run that did not crash waits until the app is gone, 90 s at most, with the capture still on: the kill comes
    # after the log stops, and the log can stop after the run's time (2026-11-04 03:27: the app died after the time of
    # the run, and the capture had stopped). An app gone in the wait is an app that died
    # the wait only when the last read did not move (Fernando, 2026-11-07): a log that still moved is an app that ran
    if [ "$fim" != crash ] && [ "${parado:-0}" -ge 1 ]; then
        local lista vivo=""
        while [ $espera_fim -lt 90 ]; do
            lista=$(limite 30 xcrun devicectl device info processes --device "$UDID" 2>/dev/null)
            [ -n "$lista" ] || { vivo=desconhecido; break; }   # no answer: no death to say
            printf '%s' "$lista" | grep -qiF "$proc" || { vivo=""; break; }
            vivo=1; sleep 5; espera_fim=$((espera_fim + 5))
        done
        if [ -z "$vivo" ]; then
            morre=1
            printf '%s\n' "$espera_fim" > "$dir/morte-depois.txt"   # seconds from the end of the run to the app's end
        elif [ "$vivo" = 1 ] && [ -f "$dir/parado.txt" ]; then
            # alive after the wait: the log paused, the app did not die (2026-11-04 11:20: the log stopped at 83 s
            # under memory pressure, and the game ran on to 637 s at 1.5 fps). The log of now, and no death
            phone_get "$glog" "$dir/game.log" || :
            mv "$dir/parado.txt" "$dir/pausa.txt"
            aviso "O log parou em $(cat "$dir/pausa.txt") s, mas o app continuou vivo depois de 90 s: pausa, nao morte (pausa.txt)."
            # the app is alive after a long pause: the run reads on to its time (t0 + secs + 15), with the same loop. A
            # log that stops again leaves parado.txt
            parado=0
            while [ $(( $(date +%s) - t0 )) -lt $((secs + 15)) ]; do
                t_le=$(( $(date +%s) + 10 ))
                while :; do
                    sleep "$passo"
                    n=$((n + 1))
                    [ -z "${SNX_SEM_CAPTURAS:-}" ] && { limite 60 xcrun devicectl device capture screenshot --device "$UDID" \
                        --destination "$dir/shots/$(printf %03d $n)-$(( $(date +%s) - t0 ))s.png" >/dev/null 2>&1 || :; }
                    [ "$(date +%s)" -ge "$t_le" ] && break
                done
                phone_get "$glog" "$dir/game.log" || continue
                if grep -a -q "FATAL\|Crash (signal" "$dir/game.log"; then fim=crash; break; fi
                u=$(grep -a -o '^\[ *[0-9.]*\]' "$dir/game.log" | tail -1 | tr -d '[] ')
                if [ -n "$u" ] && [ "$u" = "${u_antes:-}" ]; then parado=$((${parado:-0} + 1)); else parado=0; fi
                u_antes=$u
                if [ "$parado" -ge "$([ "${SNX_SW2:-0}" = 1 ] && echo 9 || echo 2)" ]; then printf '%s\n' "$u" > "$dir/parado.txt"; fim=parado; break; fi
            done
        fi
    fi
    if [ -n "$slog_pid" ]; then
        sleep 3   # the lines of the kill come a moment after the app's end
        kill "$slog_pid" 2>/dev/null; wait "$slog_pid" 2>/dev/null
        k=$(grep -a -i 'memorystatus' "$dir/syslog.txt" | grep -a -i "$nome" | grep -a -i -E 'kill|jetsam|exceeded' | tail -1)
        # no kill in the live capture of an app that died: the log archive of the phone, from the start of the run
        # (Fernando, 2026-11-03: "poe o 2"). It holds what the live relay drops, as the kill of 15:54 showed. About
        # 35 s and 300 MB for each minute, in a folder that goes at once
        if [ -z "$k" ] && { [ -n "$morre" ] || [ "$fim" = crash ]; }; then
            local arq; arq=$(mktemp -d)
            # by cable first, then by Wi-Fi: the Wi-Fi link of usbmuxd can drop while devicectl still sees the phone
            local desde; desde=$(stat -f %m "$dir/.inicio")
            if { limite 240 idevicesyslog -u "$UDID" archive "$arq/a.tar" --start-time "$desde" > /dev/null 2>&1 ||
                 limite 240 idevicesyslog -n -u "$UDID" archive "$arq/a.tar" --start-time "$desde" > /dev/null 2>&1; } &&
                mkdir -p "$arq/a.logarchive" && tar -xf "$arq/a.tar" -C "$arq/a.logarchive" 2> /dev/null; then
                rm -f "$arq/a.tar"
                # the end of the app only: "jetsam" alone takes the priority lists of RunningBoard, many lines each
                /usr/bin/log show --archive "$arq/a.logarchive" --style compact --predicate "eventMessage CONTAINS[c] \"$nome\" AND (eventMessage CONTAINS \"exceeded mem limit\" OR eventMessage CONTAINS \"killing_specific_process\" OR eventMessage CONTAINS \"killed by jetsam\" OR eventMessage CONTAINS \"termination reported\" OR eventMessage CONTAINS \"Process exited\")" 2> /dev/null |
                    grep -a -E '^[0-9]{4}-' | sed 's/^/[archive] /' >> "$dir/syslog.txt"
                k=$(grep -a -i 'memorystatus' "$dir/syslog.txt" | grep -a -i "$nome" | grep -a -i -E 'kill|jetsam|exceeded' | tail -1)
            fi
            rm -rf "$arq"
        fi
        [ -n "$k" ] && info "O iOS fechou o app: ${k:0:220} (syslog.txt)"
    fi
    # o relatorio de memoria do iOS (JetsamEvent): o footprint e o limite do app na hora em que o iOS o fechou. So com
    # Ajustes > Privacidade e Seguranca > Analise e Melhorias > Compartilhar Analise do iPhone ligado
    if [ -n "$morre" ] && command -v idevicecrashreport >/dev/null; then
        local jt; jt=$(mktemp -d)
        sleep 5   # iOS writes the report some seconds after the kill
        limite 60 idevicecrashreport $(rede) -u "$UDID" -k -f JetsamEvent "$jt" >/dev/null 2>&1 || :
        find "$jt" -type f -name 'JetsamEvent-*.ips' -newer "$dir/.inicio" -exec grep -l -a -i "$nome" {} + 2>/dev/null |
            while read -r f; do mkdir -p "$dir/jetsam"; cp "$f" "$dir/jetsam/"; done
        rm -rf "$jt"
        [ -d "$dir/jetsam" ] && info "Relatorio de memoria do iOS: $dir/jetsam/" ||
            info "Sem relatorio de memoria do iOS (JetsamEvent): veja se Compartilhar Analise do iPhone esta ligado."
    fi
    # o tempo desde o launch do app (ta), nao desde o fim dos toques: um log que para muito antes dele, sem FATAL, e o
    # sistema que fechou o app (classify.py --morte)
    printf '%s\n' "$(( $(date +%s) - ta ))" > "$dir/duracao.txt"
    # the app gone from the phone at the end of the wait, with no FATAL: iOS closed it. The wait can end before two
    # reads of a stopped log (2026-11-02, pass 10: 148 MiB free 1.6 s before the end, and the goal became an empty
    # warning). An empty list of processes is a devicectl that did not answer, not a death
    if [ ! -f "$dir/parado.txt" ] && [ -s "$dir/game.log" ] && ! grep -a -q "FATAL\|Crash (signal" "$dir/game.log"; then
        local procs
        procs=$(limite 30 xcrun devicectl device info processes --device "$UDID" 2>/dev/null)
        if [ -n "$procs" ] && ! printf '%s' "$procs" | grep -qiF "$proc"; then
            grep -a -o '^\[ *[0-9.]*\]' "$dir/game.log" | tail -1 | tr -d '[] ' > "$dir/parado.txt"
            aviso "O app saiu do iPhone sem FATAL no fim da espera: o sistema o fechou (parado.txt)."
        fi
    fi
    # no line of the game: the game never started (the marker of the clear is all), not a result
    # one more read before that: on 2026-11-03 the run saw only the marker, but the game ran (shots/002-46s.png, 9,9 fps)
    # and the log on the iPhone had 31086 lines to 74,46 s. The runtime can replace the log file at the start of the run
    # (log_open), and afcclient can then read the old file
    grep -a -q '^\[ *[0-9]' "$dir/game.log" 2>/dev/null || phone_get "$glog" "$dir/game.log" || :
    if ! grep -a -q '^\[ *[0-9]' "$dir/game.log" 2>/dev/null; then
        # the game on the screen: the last two captures differ (the game draws frames) and the last is not the beige
        # menu of the ScarletNX (brightness above 150, as in espera_menu)
        local s1 s2 bl=""
        s1=$(ls -1 "$dir/shots/"[0-9]*.png 2>/dev/null | tail -2 | head -1)
        s2=$(ls -1 "$dir/shots/"[0-9]*.png 2>/dev/null | tail -1)
        if [ -n "$s2" ]; then
            bl=$(sips -z 8 8 -s format bmp "$s2" --out "$s2.bmp" >/dev/null 2>&1 && python3 -I -c "import sys
d=open(sys.argv[1],'rb').read();o=int.from_bytes(d[10:14],'little');p=d[o:];print(sum(p)//max(1,len(p)))" "$s2.bmp")
            rm -f "$s2.bmp"
        fi
        if [ -n "$s1" ] && [ "$s1" != "$s2" ] && ! cmp -s "$s1" "$s2" && [ "${bl:-255}" -le 150 ]; then
            aviso "O log nao veio: as capturas mostram o jogo, mas o log do iPhone so tem a marca da limpeza (veja as capturas em $dir/shots)."
        else
            aviso "O jogo nao abriu: o log do iPhone so tem a marca da limpeza (veja as capturas em $dir/shots)."
        fi
        : > "$dir/game.log"; rm -f "$dir/parado.txt"; fim=no-log
    fi

    [ -s "$dir/game.log" ] || fim=no-log
    # os erros do MoltenVK vao para o log do console do app (Documents/logs/scarletnx-console-<dia>.log), nao para o do
    # jogo. Em 2026-11-02 o "VK_ERROR_OUT_OF_DEVICE_MEMORY: vkAllocateMemory() ... 134217728 bytes" antes dos crashes do
    # game-A so estava la, e o planejador apontou outro lugar. As linhas [mvk-*] desta execucao (depois do ultimo
    # "ScarletNX starts") vao para o fim do game.log
    if [ -s "$dir/game.log" ] && phone_get "Documents/logs/scarletnx-console-$(date +%Y-%m-%d).log" "$dir/console.log"; then
        # os erros e as linhas do crash inteiros (ate 30), os avisos uma vez cada, com a contagem: 50 avisos iguais do
        # "primitive restart" empurravam os erros para fora
        awk '/===== ScarletNX starts/ {n = NR} {l[NR] = $0}
             END {for (i = n; i <= NR; i++) {
                     if ((l[i] ~ /^\[mvk-error\]/ || l[i] ~ /MoltenVK \+/) && e++ < 30) print l[i]
                     else if (l[i] ~ /^\[mvk-warn\]/) w[l[i]]++ }
                  for (k in w) printf "%s (%d times)\n", k, w[k] }' "$dir/console.log" > "$dir/console-mvk.txt"
        if [ -s "$dir/console-mvk.txt" ]; then
            { printf '[console] == the app console for this run: the MoltenVK lines (%s) ==\n' "$(wc -l < "$dir/console-mvk.txt" | tr -d ' ')"
              sed 's/^/[console] /' "$dir/console-mvk.txt"; } >> "$dir/game.log"
        fi
        # o game.log da pasta do app para de crescer depois de uns 50 s, e o console tem a corrida inteira (raleigh,
        # 2026-11-05: o game.log acabava aos 52 s, o console tinha 370 linhas perf:). Com mais linhas perf: no console
        # desta execucao (depois do ultimo "ScarletNX starts") que no game.log, as alem das k primeiras vao para o fim
        local kp
        kp=$(grep -a -c 'perf:' "$dir/game.log" 2>/dev/null) || :
        awk -v k="${kp:-0}" '/===== ScarletNX starts/ {c = 0} /perf:/ {p[++c] = $0}
             END {for (i = k + 1; i <= c; i++) print "[console] " p[i]}' "$dir/console.log" >> "$dir/game.log"
    fi
    [ -s "$dir/game.log" ] && sistema_da_run "$dir"
    local falta
    falta=$(grep -a -m1 -o 'reached code at [0-9a-f]* that the recompiler missed' "$dir/game.log" 2>/dev/null | awk '{print $4}')
    if [ -n "${SNX_IOS_SEM_JIT:-}" ] && [ -n "$falta" ]; then
        # sem JIT, o codigo que o AOT perdeu para o jogo: o endereco vai para os hints do pacote Mach-O, e o proximo app
        # da base (instala_base_ios, que o exploratorio refaz numa parada) o gera (ios_sem_jit_hints.sh faz o mesmo)
        printf '%s\n' "$falta" >> "$HOME/snx-lab/packs-ios-static/$gid/$gid.hints"
        erro "Sem JIT: o jogo chegou ao codigo $falta, que o AOT nao gerou. Ele entrou nos hints; o proximo app da base o tem."
        printf '%s\n' "faltou o codigo $falta no app sem JIT (agora nos hints)" > "$RUNS_DIR/.parou"
        return 1
    fi
    if grep -a -q "only for an attached debugger" "$dir/game.log" 2>/dev/null && [ -z "${SNX_IOS_SEM_JIT:-}" ]; then
        erro "O JIT nao ligou: o LocalDevVPN esta ligado? (pasta $dir)"
        printf '%s\n' "o JIT nao ligou (o LocalDevVPN esta ligado?)" > "$RUNS_DIR/.parou"
        return 1
    fi
    info "Resultado: $fim (pasta $dir)"
    [ "$fim" = crash ] && grep -a -m1 "FATAL\|Crash (signal" "$dir/game.log" | cut -c1-160
    return 0
}
# valores_da_medicao JOGO BASE PROBES: o valores.txt a partir do $RUN/medicao.log (as linhas probe:, os fatos do caminho,
# as regioes, as chamadas que falharam). A etapa 6 e, com as probes sempre ligadas (probes_sempre), a etapa 1 o usam
valores_da_medicao() {
    local g=$1 base=$2 probe=$3
    {
        printf '# %s, %s, build %s com o diagnostico %s\n' "$(date '+%Y-%m-%d %H:%M')" "$g" "${base:0:8}" "$probe"
        # cada chamada que falhou (um resultado diferente de 0), mesmo antiga, e depois as ultimas 60: em
        # 2026-10-29 o unico svcMapPhysicalMemory que falhou era o 8o de 333, e o tail -60 o cortava
        grep -E 'probe: .*-> [0-9a-f]+' "$RUN/medicao.log" | grep -v 'probe: reg x' | grep -vE -- '-> 0( |$)' | head -40
        python3 -I "$HERE/crash_history.py" "$RUN/medicao.log"   # a ultima mudanca do bloco do endereco do crash
        # os bytes nos registradores do crash (regs-at-crash, 2026-10-30): todos, porque a investigacao pede campos
        # dos argumentos ("o byte em x0+0x56"), e fora do tail -60, que eles encheriam
        grep -E 'probe: reg x' "$RUN/medicao.log" | head -160
        # a etapa 6d (pcs-at) como fatos: o caminho que o codigo fez e o que cada instrucao escreveu (pcs_facts.py). Em
        # 2026-10-30 a investigacao recebeu 30 linhas de registradores crus e pediu os mesmos valores de novo
        [ -n "${PROBE_PCS:-}" ] && python3 -I "$HERE/pcs_facts.py" "$RUN/medicao.log" "$PROBE_PCS" \
            "$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('caller',''))" "$RUN/investigacao.json" 2>/dev/null)"
        # as regioes de memoria que o runtime informa ao jogo, com os nomes da Switchbrew (region_facts.py, 2026-10-30)
        python3 -I "$HERE/region_facts.py" "$RUN/medicao.log"
        grep -E 'probe:' "$RUN/medicao.log" | grep -v 'probe: reg x' | grep -v 'probe: at pc' | tail -60
        grep -E 'FATAL|svcBreak' "$RUN/medicao.log" | head -3
    } > "$RUN/valores.txt.novo"
    # os fatos da 6d (pcs_facts.py) nao tem "probe:": em 2026-10-30 5470 linhas "probe: at pc" deram so o caminho, e a
    # etapa disse que nao gravou valores
    if ! grep -qE 'probe:|^measured path' "$RUN/valores.txt.novo"; then
        erro "O log nao tem nenhuma linha probe: (o jogo pode nao ter chegado ao codigo do diagnostico)."
        mv "$RUN/valores.txt.novo" "$RUN/valores-vazio.txt"; return 1
    fi
    mv "$RUN/valores.txt.novo" "$RUN/valores.txt"
    # com as linhas de frame, os registradores e os argumentos das funcoes da investigacao, lidos da pilha
    if grep -q 'probe: frame' "$RUN/medicao.log" && tem investigacao.json; then
        local fn id2
        id2=$(game_id "$g")
        python3 -I -c "import json,sys;[print(f) for f in json.load(open(sys.argv[1])).get('functions',[])[:1]]" "$RUN/investigacao.json" |
            while IFS= read -r fn; do
                python3 -I "$HERE/reconstruct_frames.py" "$RUN/medicao.log" "$DATA/cache/work/$id2" "$TOOLS" "$fn" >> "$RUN/valores.txt" 2>> "$RUN/reconstrucao.err" || :
            done
        info "Argumentos lidos da pilha: $(grep -c 'probe: entry' "$RUN/valores.txt") linhas"
    fi
    python3 -I "$HERE/entry_bytes.py" "$RUN/valores.txt" > /dev/null   # os bytes de cada argumento de entrada
    python3 -I "$HERE/annotate_probe.py" "$RUN/valores.txt"   # o nome de cada InfoType e os tamanhos
    return 0
}
# probes_sempre: os diagnosticos que vao em todo build de lab, e o log da etapa 1 ja traz os valores (Fernando,
# 2026-11-01). Fora: a pcs-at (recompila o jogo com os enderecos da investigacao, etapa 6d) e as auto-* (de uma
# investigacao antiga, disputam o crash.c com as outras)
# limpa_teste: the test tree back to its commit, with the new files of a patch out too. checkout alone left the new
# mip_skip.h of a feature step, and the sum of the next steps did not apply on it (2026-11-03). Only src/ and tests/:
# out/ and the build stay
# $RODADAS/.mexeu-teste-$$: this pass touched the test tree, so sair() cleans it on a Ctrl+C. The subshells of a round keep
# the $$ of the pass, and the menu of another Terminal has another $$ (apply_base, lib/config.sh, writes it too)
limpa_teste() { { : > "$RODADAS/.mexeu-teste-$$"; } 2>/dev/null; git -C "$TESTE" checkout -q -- . && git -C "$TESTE" clean -fdq -- src tests; }
