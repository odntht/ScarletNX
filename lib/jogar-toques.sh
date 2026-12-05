# jogar-toques.sh (parte 7)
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
