# etapas/auto.sh: step 0: the automatic round. snx-etapas.sh sources this file at this place, so its code runs in the same order as before the split
# (2026-11-04). It is not a program: run snx-etapas.sh.
etapa_auto() {
    titulo "Tudo automatico (etapas 1 a 10, no $(alvo_nome))"
    pergunta_jogo || { rel "PAROU: sem jogo escolhido. escolha o jogo e tente de novo."; return 1; }
    # a branch do workspace de aceitos confere no comeco da rodada, e nao so na etapa 10, depois de uns 53 min de trabalho
    # (rodadas-ios/2026-11-05_070708/relatorio.md:33). Sem o worktree (aceitos_diff ja tolera isso), nao ha o que conferir
    if [ -n "${ACEITOS_BRANCH:-}" ] && [ -e "${ACEITOS_WT:-/nonexistent}/.git" ]; then
        local wtb
        wtb=$(git -C "$ACEITOS_WT" symbolic-ref -q --short HEAD)
        if [ "$wtb" != "$ACEITOS_BRANCH" ]; then
            rel "PAROU: $ACEITOS_WT nao esta na branch $ACEITOS_BRANCH (esta em ${wtb:-HEAD solto}). o commit da etapa 10 nao sai assim. troque para a branch e tente de novo."
            return 1
        fi
    fi
    local g=$JOGO gid
    gid=$(game_id "$g")
    case $TARGET in
    ios) info "Precisa: iPhone desbloqueado, no Wi-Fi, LocalDevVPN ligado, e nenhum aviso do iOS na tela." ;;
    sim) info "Precisa: o simulador do lab (~/snx-lab/sims). Nenhum aparelho." ;;
    *) info "O jogo roda neste Mac." ;;
    esac
    sim "Comecar?" || { rel "PAROU: o usuario nao confirmou o inicio. responda sim para comecar."; return 1; }
    pendencias
    base_suja_no_inicio "$SRC"
    precisa_ollama || { rel "PAROU: o Ollama nao esta pronto. inicie o Ollama e tente de novo."; pausa; return 1; }
    # M544: o Ctrl+Esc pergunta quando parar. So na opcao 0: sob um testar-*.sh, o leitor ja e o dele (PARAR_ARQ)
    parar_vigia etapa="no fim da etapa" rodada="no fim da rodada"
    # SNX_ATE_CORRIGIR=1 (Fernando, 2026-10-30): quando os 3 geradores nao mudam a falha, a rodada seguinte tenta de
    # novo com o historico das tentativas (status 4), ate o jogo passar da falha. Teto: SNX_MAX_RODADAS, 50 nesse modo
    local maxv=${SNX_MAX_RODADAS:-$([ -n "${SNX_ATE_CORRIGIR:-}" ] && echo 50 || echo 10)}
    # SNX_EXPLORA=1, o teste exploratorio (Fernando, 2026-10-31): sem teto. Cada patch aceito vira commit (logcls/aceitos)
    # e a base da rodada seguinte. Depois da falha, os avisos, depois o fps. Para com Ctrl+C, ou quando nada sobra
    [ -n "${SNX_EXPLORA:-}" ] && maxv=${SNX_MAX_RODADAS:-1000000}
    # o objetivo fps comeca de novo em cada passada exploratoria: o arquivo de fps_feito vale so para a passada que o fez
    [ -n "${SNX_EXPLORA:-}" ] && rm -f "$(fps_feito_arq "$gid")" "$(imagem_feito_arq "$gid")"
    if [ -n "${SNX_EXPLORA:-}" ]; then info "Teste exploratorio: $([ -n "${SNX_MAX_RODADAS:-}" ] && echo "ate $maxv rodada(s)" || echo "sem teto de rodadas"). Pare com Ctrl+Esc (no fim da etapa ou da rodada) ou Ctrl+C (agora)."
    elif [ -n "${SNX_ATE_CORRIGIR:-}" ]; then info "Modo ate corrigir: no maximo $maxv rodadas."; fi
    local falhas=0   # rodadas seguidas com status 4: na 4a, o opencode confere o plano e o patch
    local img_sem=0   # rodadas da imagem seguidas sem patch aceito (plano explora-60fps 1.1)
    local fps_sem=0   # rodadas de fps seguidas sem patch aceito (M258): fora do subshell da rodada, para a conta ficar
    local sem_ger=0 sig_sem="" sig_agora=""   # rodadas de falha seguidas sem patch de nenhum gerador, com a mesma assinatura
    local sem_jogo=0 sig_jogo="" runs_jogo=()   # M497: rodadas de falha seguidas sem patch no jogo, com a mesma assinatura
    local sem_igual=0 sig_igual="" runs_igual=()   # 2026-11-21: rodadas seguidas da mesma falha com patch no jogo e IGUAL
    local volta=1 status=2 acum="$RODADAS/acumulado-$(date +%Y%m%d_%H%M%S).diff" prox="" src0=$SRC
    : > "$acum"
    # a passada parte da main de agora com os patches aceitos por cima (aceitos_diff, Fernando, 2026-10-31)
    if aceitos_diff "$acum" "$src0"; then
        local acu=$ACUM n
        n=$(grep -c '^diff --git' "$acum")
        [ -e "$acu/.git" ] || git -C "$src0" worktree add --detach "$acu" "$(git -C "$src0" rev-parse HEAD)" >/dev/null
        git -C "$acu" checkout -q -- . && git -C "$acu" checkout -q --detach "$(git -C "$src0" rev-parse HEAD)"
        if git -C "$acu" apply --recount "$acum"; then
            SRC=$acu
            info "Base: main $(git -C "$src0" rev-parse --short=8 HEAD) com os patches aceitos ($n arquivos de $ACEITOS_BRANCH)."
            pendentes_na_base "$acu" "$acum"
        else
            # commit por commit: em 2026-11-02 a main ganhou o mesmo conserto do logscan de um commit da branch, o diff
            # inteiro nao aplicou, a passada partiu so da main, e o game-A caiu de novo no svcBreak que o layout_for da mesma
            # branch corrige. Agora so o commit que nao aplica fica de fora
            git -C "$acu" checkout -q -- .
            : > "$acum"
            local c mb fora="" dentro=0 one
            mb=$(git -C "$ACEITOS_WT" merge-base "$ACEITOS_BRANCH" "$(git -C "$src0" rev-parse HEAD)")
            one=$(mktemp)
            for c in $(git -C "$ACEITOS_WT" rev-list --reverse "$mb..$ACEITOS_BRANCH"); do
                git -C "$ACEITOS_WT" show --format= "$c" -- src tests cmake dist CMakeLists.txt > "$one"
                if [ -s "$one" ] && git -C "$acu" apply --recount "$one" 2> /dev/null; then
                    cat "$one" >> "$acum"; dentro=$((dentro + 1))
                else
                    fora="$fora $(git -C "$ACEITOS_WT" log -1 --format='%h' "$c")"
                fi
            done
            rm -f "$one"
            # um commit que nao aplica na main nova: o rebase da branch num worktree temporario, com o Opus nos conflitos,
            # o check_compile.py e o build (rebase_alvo, base_main.sh). Em 2026-11-03 a main andou 123 commits, 7 dos 9
            # commits ficaram de fora, e a base sem o fix dos vk_desc_pools nao compilou. Um conflito sem solucao para a passada
            if [ -n "$fora" ]; then
                info "Commits de $ACEITOS_BRANCH que nao aplicam na main $(git -C "$src0" rev-parse --short=8 HEAD):$fora. Rebase num worktree temporario, com o Opus nos conflitos (uns 30 min com o build)..."
                [ -s "$acum" ] && { git -C "$acu" apply -R --recount "$acum" || git -C "$acu" checkout -q -- .; }
                # M111: o rebase da mesma ponta da branch sobre a mesma main sai do cache (2026-11-04: duas passadas
                # refizeram o mesmo rebase, uns 30 min cada). Fora de $RODADAS: cada pasta la e uma rodada. A chave tem
                # os dois sha, entao um commit novo na branch ou uma main nova faz o rebase de novo
                local cache
                cache=$HERE/rebase-cache/${TARGET:-ios}/$(git -C "$src0" rev-parse HEAD)-$(git -C "$ACEITOS_WT" rev-parse "$ACEITOS_BRANCH").diff
                if [ -s "$cache" ] && git -C "$acu" apply --check --recount "$cache" 2>/dev/null; then
                    cp "$cache" "$acum" && git -C "$acu" apply --recount "$acum"
                    ok "Rebase: do cache ($cache), sem refazer."
                else
                    . "$HERE/base_main.sh"
                    antes_de_pesar "o build"
                    if ! rebase_alvo "$src0" "$ACEITOS_BRANCH" "$ACEITOS_WT" "$acum" "$RODADAS/rebase-alvo.txt" ||
                        ! git -C "$acu" apply --recount "$acum"; then
                        erro "O rebase de $ACEITOS_BRANCH parou: ${REBASE_PAROU:-o diff do rebase nao aplica na $acu} ($RODADAS/rebase-alvo.txt). A passada nao monta uma base sem esse commit."
                        rel "PAROU: o rebase de $ACEITOS_BRANCH nao aplicou na base. corrija o rebase ($RODADAS/rebase-alvo.txt) e tente de novo."
                        pausa; return 1
                    fi
                    mkdir -p "${cache%/*}" && cp "$acum" "$cache"
                    ok "Rebase: os commits de $ACEITOS_BRANCH aplicam na main, com check_compile.py e build OK ($RODADAS/rebase-alvo.txt)."
                fi
                dentro=$(git -C "$ACEITOS_WT" rev-list --count "$mb..$ACEITOS_BRANCH") fora=""
            fi
            if [ "$dentro" -gt 0 ]; then
                SRC=$acu
                info "Base: main $(git -C "$src0" rev-parse --short=8 HEAD) com $dentro commit(s) de $ACEITOS_BRANCH."
                pendentes_na_base "$acu" "$acum"
            fi
            [ -n "$fora" ] && aviso "Commits de $ACEITOS_BRANCH que nao aplicam na main $(git -C "$src0" rev-parse --short=8 HEAD), fora desta passada:$fora (a main pode ja ter o mesmo conserto: rebase a branch)."
        fi
    elif ls "$PENDENTES"/*.diff > /dev/null 2>&1; then
        local acu=$ACUM
        [ -e "$acu/.git" ] || git -C "$src0" worktree add --detach "$acu" "$(git -C "$src0" rev-parse HEAD)" >/dev/null
        git -C "$acu" checkout -q -- . && git -C "$acu" checkout -q --detach "$(git -C "$src0" rev-parse HEAD)"
        pendentes_na_base "$acu" "$acum" && SRC=$acu
    fi
    scan_da_base "$SRC" && info "Resumo do log: o scanner da base ($SCAN_BIN)." || aviso "O scanner da base nao compilou ($RODADAS/scan-base.txt): fica o da wt-main."
    # no iPhone, a etapa 1 roda o app que esta la: o da base vai antes (o AUTO_FROM=7 comeca na etapa 7 e nao precisa)
    if [ "$TARGET" = ios ] && [ "${AUTO_FROM:-1}" -lt 7 ]; then
        info "Instalando no iPhone o app da base (uns 15 min depois de uma main nova)..."
        instala_base_ios "$SRC" "$acum" || { erro "O app da base nao instalou ($RODADAS/base-instalada.txt)."; rel "PAROU: o app da base nao instalou no iPhone. confira $RODADAS/base-instalada.txt e tente de novo."; pausa; return 1; }
        # pre-voo: o jogo abre e da um log em 25 s? Uma falha de ambiente (a VPN, o JIT, o app sem o autorun) para aqui,
        # com o motivo, e nao 30 min depois na etapa 1 (14 paradas assim de 10-31 a 11-01)
        info "Pre-voo: o jogo abre no iPhone e da um log? (uns 2 min)"
        local pv k tent pvlog="Library/scarletnx/state/recompiled/$gid/$gid.log" m
        for tent in 1 2; do
            # uma linha por passo: a saida da execucao vai para /dev/null, e a tela ficava parada uns 7 min (2026-11-04)
            titulo_janela "Pre-voo, tentativa $tent de 2"
            info "Pre-voo, tentativa $tent de 2: o jogo abre e roda 25 s no iPhone (uns 5 min com a espera do menu)..."
            AUTO=1 jogar_com_toques "$gid" 25 > /dev/null 2>&1
            pv=$(ls -1dt "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}"/*-"$gid"/ 2>/dev/null | head -1)
            [ -n "$pv" ] || { aviso "Pre-voo, tentativa $tent: o jogo nao criou pasta de run"; continue; }
            info "Pre-voo, tentativa $tent de 2: o jogo saiu. Lendo o log e a hora dele no iPhone..."
            # 3 more reads, 10 s apart: on 2026-11-04 12:05 the game ran (the captures), and all reads of the run failed
            # over Wi-Fi. The read 8 min later got the log
            for k in 1 2 3; do
                [ -s "${pv}game.log" ] && break
                sleep 10
                phone_get "$pvlog" "${pv}game.log" || :
            done
            # the log of this run changed on the phone after the run started. The runtime replaces the file at its
            # start, so the marker of the clear can go. On 2026-11-04 13:23 the game stayed on the menu, and the log
            # of 12:05 passed as this run's
            m=$(phone_mtime "$pvlog")
            # a hora que nao veio (o Wi-Fi caiu na leitura) nao e uma hora antiga: em 2026-11-04 22:23 o log desta run
            # (ate 29,96 s, o parado.txt) foi tratado como de antes, porque m vazio virava 0. Mais 2 leituras, e um log
            # sem hora fica, com um aviso. So uma hora que veio e e anterior ao inicio tira o log
            for k in 1 2; do [ -n "$m" ] && break; sleep 10; m=$(phone_mtime "$pvlog"); done
            if [ -s "${pv}game.log" ] && [ -z "$m" ]; then
                aviso "Pre-voo: nao deu para ler a hora do log no iPhone (o Wi-Fi?). O log fica como desta run."
                break
            fi
            if [ -s "${pv}game.log" ] && [ "$m" -ge "$(stat -f %m "${pv}.inicio" 2>/dev/null || echo 0)" ]; then break; fi
            [ -s "${pv}game.log" ] && mv "${pv}game.log" "${pv}game.log.de-antes"
            # a copia por HTTP desta run (probes/_logsink-ios.patch), quando os canais de antes deram um log antigo
            # ou nenhum: sink_copy so aceita uma copia que mudou depois do .inicio
            if sink_copy "$pvlog" "${pv}game.log"; then ok "Pre-voo: o log veio pela copia HTTP."; break; fi
            aviso "Pre-voo: o log no iPhone e de antes desta run, ou nao veio (o jogo nao abriu?). Tentativa $tent de 2."
        done
        # so a marca da limpeza (1 linha, sem "[ hora") nao e log: o jogo nao abriu (2026-11-09, o JIT nao veio)
        if [ -z "$pv" ] || ! grep -a -q '^\[ *[0-9]' "${pv}game.log" 2>/dev/null; then
            erro "Pre-voo: o jogo nao deu log no iPhone. $(cat "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}/.parou" 2>/dev/null) (pasta $pv)"
            info "Confira: iPhone desbloqueado, LocalDevVPN ligado, nenhum aviso do iOS na tela."
            rel "PAROU: o pre-voo nao obteve log do jogo no iPhone. confira o iPhone, a VPN e o JIT, e tente de novo."
            pausa; return 1
        fi
        ok "Pre-voo: o jogo abriu e deu log ($(wc -l < "${pv}game.log" | tr -d ' ') linhas)."
        # sem JIT, o codigo que o AOT perdeu para o jogo: o ciclo dos hints (ios_sem_jit_hints.sh) o junta antes da rodada 1,
        # ate o jogo passar 5 min sem pedir codigo. Em 2026-11-02 foram 4 enderecos ate a customizacao da aparencia
        if [ -n "${SNX_IOS_SEM_JIT:-}" ]; then
            info "Sem JIT: o ciclo dos hints junta o codigo que o AOT perdeu (uns 5 min por endereco que falta)..."
            ios_roteiro "$gid"
            "$HERE/ios_sem_jit_hints.sh" "$gid" 10 300 > "$RODADAS/hints-$(date +%Y%m%d_%H%M).txt" 2>&1
            info "Sem JIT, hints: $(tail -1 "$(ls -1t "$RODADAS"/hints-*.txt | head -1)" | cut -c1-160)"
        fi
    fi
    while [ $volta -le "$maxv" ] && { [ $status -eq 2 ] || [ $status -eq 3 ] || [ $status -eq 4 ]; }; do
    # Ctrl+Esc (M544): um pedido de parada, de qualquer nivel, vale no fim da rodada. Antes da rodada 1, RUN ainda e a
    # rodada de outra passada: so a mensagem
    if parar_pedido; then
        if [ $volta -gt 1 ]; then rel "PAROU: Ctrl+Esc, no fim da rodada $((volta - 1))."; else info "Ctrl+Esc: parado antes da rodada 1."; fi
        break
    fi
    info "== rodada automatica $volta$([ "$maxv" -lt 1000000 ] && echo " de $maxv") =="   # sem teto: so o numero
    # as probes mudaram depois do app da base (o hash de probes_hash): a base de novo antes da rodada. Em 2026-11-02 a
    # rodada 3 nao teve a probe nova, porque o app da base era mais velho que ela
    BASE_NOVA=""
    TEMPOS0=$(wc -l < "$HERE/tempos.tsv" 2>/dev/null | tr -d ' ')   # para a regra da etapa lenta do melhorias.py
    # the app of a refused patch stays on the phone after its round, and the etapa 1 of the next round ran it as the
    # base (2026-11-02 night: the "before" of round 2 was the device lost of a refused patch). The base again
    local por=""
    if [ "$TARGET" = ios ] && [ $volta -gt 1 ]; then
        [ "$(probes_hash)" != "$(cat "$RODADAS/.probes-base" 2>/dev/null)" ] && por="as probes mudaram"
        [ "$(cat "$RODADAS/.app-ios" 2>/dev/null)" != base ] && por="${por:+$por, e }o app do iPhone era o de um teste"
    fi
    if [ -n "$por" ]; then
        info "Antes da rodada $volta: $por. Instalando a base de novo..."
        if instala_base_ios "$SRC" "$acum"; then
            BASE_NOVA="o app da base foi refeito antes desta rodada, porque $por (probes $(cat "$RODADAS/.probes-base"))"
        else
            erro "O app da base nao instalou de novo antes da rodada $volta ($por): $RODADAS/base-instalada.txt."
            rel "PAROU: antes da rodada $volta, $por, e o app da base nao instalou de novo. confira $RODADAS/base-instalada.txt e tente de novo."
            pausa; return 1
        fi
    fi
    # an experiment that a stop cut leaves its key in the game ini, and the etapa 1 ran with it (2026-11-03: a stop of
    # the night loop left vk_descriptors=1). The ini of before goes back first
    [ "$TARGET" = ios ] && { exp_restaura || aviso "O ini de um experimento cortado nao voltou ao iPhone ($RODADAS/.exp-ini)."; }
    # Fernando, 2026-10-30: depois de 3 rodadas seguidas que nao mudaram a falha, um modelo gratis do opencode confere o
    # que os modelos locais fizeram (o plano e cada patch). Os modelos locais continuam escrevendo o plano e o codigo
    # Fernando, 2026-10-30 (substitui a conferencia depois de 3 rodadas): a escala dos geradores. Nivel 1: qwen3.8, gpt-oss
# e qwen3.6 locais (um modelo online gratis responde antes, auto.sh:204). Nivel 2: nemotron-3-ultra, kimi-k3 e qwen-3.8-max.
# Nivel 3: o Claude Opus. Depois o ciclo recomeca. Uma rodada que muda a falha volta ao nivel 1
# Desde 2026-11-15 (o plano da sessao automatica, decisao D1): nivel 1 os online, nivel 2 os locais, nivel 3 o Sonnet e
# depois o Opus (geradores_do_nivel, lib/experimentos.sh)
    # Fernando, 2026-10-31: o revisor confere o plano e cada patch em toda rodada, no mesmo nivel dos geradores. Desde
    # 2026-11-15 a mesma ordem dos geradores: 1 os gratis do opencode, 2 um modelo local de outra familia, 3 o Claude
    # Code, e nunca o modelo que escreveu o patch (validate_step.py, SNX_NIVEL)
    VALIDA_OC=1
    NIVEL=$((falhas % 3 + 1))
    # o nome de cada gerador vem da lista MODELOS_NOME, para a mensagem seguir geradores_do_nivel
    local gnomes="" gn
    for gn in $(geradores_do_nivel); do gnomes="${gnomes:+$gnomes, }${MODELOS_NOME[$((gn - 1))]}"; done
    case $NIVEL in
    1) info "== nivel 1: $gnomes ==" ;;
    2) info "== nivel 2, a rodada de antes nao mudou a falha: $gnomes. Um modelo online gratis responde antes, um diferente para cada tentativa (online-usados.txt). O local so roda se nenhum responder ==" ;;
    3) info "== nivel 3, duas rodadas sem mudanca: $gnomes ==" ;;
    esac
    (
        AUTO=1; T0=$(date +%s); AUTO_JOGO=$gid; PROX_LOG=$prox; BASE_DIFF=$acum
        trap 'painel fim' EXIT   # o tempo da ultima etapa da rodada
        ESPERA_PESADO=0   # a espera de antes_de_pesar na etapa 1
        painel 1 "o jogo roda no $(alvo_nome) sem patch, e o log dessa execucao vira a entrada da rodada"
        # 1. reproduz a falha com o app que esta no iPhone e pega o log dessa execucao
        # a conferencia do iPhone antes da rodada (confere_iphone): sem log na etapa 1, o PAROU diz qual falhou
        local conf=""
        if [ "$TARGET" = ios ]; then
            conf=$(confere_iphone)
            local vazio
            vazio=$(mktemp)
            phone_put "$vazio" "Library/scarletnx/state/recompiled/$gid/$gid.log" || :
            rm -f "$vazio"
        fi
        if [ "${AUTO_FROM:-1}" -ge 7 ] && [ -n "$RUN" ] && [ -s "$RUN/valores.txt" ]; then
            T0=0   # o que a rodada ja tem vale como novo
            rel "recomeco na etapa 7 (AUTO_FROM=7), com os valores e a investigacao desta rodada"
            cat=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1]))['category'])" "$RUN/analysis.json")
            # o que o ramo de baixo define, e que o fim da rodada le sob set -u: o objetivo da rodada, e o id e os
            # desistidos que historico (lib/historico.sh) define
            local obj
            obj=$(cat "$RUN/objetivo.txt" 2>/dev/null || echo falha)
            idnow=$(grep -m1 -oE '0[14][0-9A-F]{11}000' "$RUN/jogo.log" | head -1)
            export DESISTIDOS=$HERE/desistidos/$idnow-$TARGET.txt
        else
        # um log de outra rodada ou com nome de patch nao vale como base desta (2026-11-05): a etapa 1 roda o jogo
        if [ -n "${PROX_LOG:-}" ]; then
            case $PROX_LOG in "$RUN"/*) ;; *) PROX_LOG="" ;; esac
            [ "${PROX_LOG##*/}" = jogo-com-patch.log ] && PROX_LOG=""
        fi
        local trun=""
        if [ -n "${PROX_LOG:-}" ]; then
            AUTO_PICK="De um arquivo" AUTO_REPLY=$PROX_LOG etapa_log   # o log do jogo com o patch da rodada anterior
        elif [ "$TARGET" != ios ]; then
            # duas vezes: no Mac o crash do game-A mudou de lugar entre duas execucoes sem patch (2026-10-29). Com a
            # assinatura instavel, a comparacao da etapa 9 usa so o tipo e o modulo (estavel.txt)
            # a estabilidade da base uma vez por passada (Fernando, 2026-11-07): as rodadas seguintes rodam uma vez, com
            # o resultado das 2 execucoes da primeira (<acumulado>.estavel)
            local est=${BASE_DIFF%.diff}.estavel
            # the base with the accepted patches (base_rt): the wt-main or the wt-macos, or the wt-test with the patches
            base_rt || { erro "auto: a base com os patches aceitos nao montou ou nao compilou ($RODADAS/build-base.txt)."; limpa_teste; exit 1; }
            if [ -s "$est" ]; then
            trun=$(date +%s)
            SNX_BASE_MODO=$(base_modo "$volta") jogar_local "$gid" "$(secs_base 60)" "$BASE_RT" --fps_limit=15 || { erro "auto: o jogo nao rodou no Mac."; exit 1; }
            trun=$(( $(date +%s) - trun ))
            AUTO_PICK="Da ultima execucao" etapa_log
            if [ "$(cat "$est")" = 1 ]; then
                printf '1\n' > "$RUN/instavel.txt"
                rel "a falha muda de lugar sem patch (as 2 execucoes da 1a rodada desta passada, $est): a etapa 9 compara so o tipo e o modulo"
            fi
            else
            trun=$(date +%s)
            SNX_BASE_MODO=$(base_modo "$volta") jogar_local "$gid" "$(secs_base 60)" "$BASE_RT" --fps_limit=15 || { erro "auto: o jogo nao rodou no Mac."; exit 1; }
            local primeiro
            primeiro=$(ls -1dt "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}"/*-$RUNSUF/ | head -1)
            # o modo "Eu jogo": a pessoa joga uma vez so, e a 2a execucao seria outra partida
            [ "$(base_modo "$volta")" = manual ] ||
            SNX_BASE_MODO=$(base_modo "$volta") jogar_local "$gid" "$(secs_base 60)" "$BASE_RT" --fps_limit=15 || { erro "auto: o jogo nao rodou no Mac."; exit 1; }
            trun=$(( $(date +%s) - trun ))
            # a 2a execucao sem log (o jogo morto antes de escrever, "Killed: 9"): a etapa 1 usa a 1a, e nao para
            local segundo unico=""
            segundo=$(ls -1dt "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}"/*-$RUNSUF/ | head -1)
            if [ "$segundo" != "$primeiro" ] && [ ! -s "${segundo}game.log" ] && [ -s "${primeiro}game.log" ]; then
                aviso "A 2a execucao nao deu log ($segundo): a rodada usa a 1a."
                rm -rf "$segundo"; unico=1
            fi
            AUTO_PICK="Da ultima execucao" etapa_log
            local s1 s2
            s1=$("$SCAN_BIN" --scan-log "${primeiro}game.log" 2>/dev/null | python3 -I -c "import json,sys;print(json.load(sys.stdin).get('signature') or '')")
            s2=$("$SCAN_BIN" --scan-log "$RUN/jogo.log" 2>/dev/null | python3 -I -c "import json,sys;print(json.load(sys.stdin).get('signature') or '')")
            if [ "$s1" != "$s2" ]; then
                printf '1\n' > "$RUN/instavel.txt"
                rel "a falha muda de lugar sem patch ($s1 / $s2): a etapa 9 compara so o tipo e o modulo"
            fi
            # so com as 2 execucoes com log: sem a 2a, a rodada seguinte mede de novo
            [ -z "$unico" ] && { [ -s "$RUN/instavel.txt" ] && echo 1 || echo 0; } > "$est"
            fi
            [ "$BASE_RT" = "$TESTE" ] && limpa_teste
        else
            # o jogo nao rodou no iPhone (a VPN, o JIT, o aparelho): a rodada para, e nao le um log velho
            trun=$(date +%s)
            SNX_BASE_MODO=$(base_modo "$volta") jogar_com_toques "$gid" "$(secs_base "${SNX_IOS_SECS:-60}")" ||
                { rodada_nova_sem_log "$g"; rel "PAROU: o jogo nao rodou no iPhone: $(cat "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}/.parou" 2>/dev/null)${conf:+ Conferencia do iPhone antes da rodada: $conf.}"; exit 1; }
            trun=$(( $(date +%s) - trun ))
            AUTO_PICK="Da ultima execucao" etapa_log
        fi
        novo jogo.log || { rodada_nova_sem_log "$g"; rel "PAROU: a etapa 1 nao pegou um log novo. $(cat "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}/.parou" 2>/dev/null)${conf:+ Conferencia do iPhone antes da rodada: $conf.}"; exit 1; }
        # o nome do jogo ao lado do id, como nos menus: o Switch 2 por sw2_nome, o resto pelo nome do NSP em $GAMES
        local gnome=""
        if is_sw2 "$gid" 2>/dev/null; then gnome=$(sw2_nome "$gid" 2>/dev/null)
        else gnome=$(ls "$GAMES" 2>/dev/null | grep -i -m1 "\[$gid\]" | sed -E 's/ *\[.*//'); fi
        [ "$gnome" = "$gid" ] && gnome=""
        printf '# Rodada automatica %s, %s (%s), %s, base %s, nivel %s\n\n' "$(date '+%Y-%m-%d %H:%M')" "$g" "${gnome:-sem nome}" "$TARGET" "$(git -C "$SRC" rev-parse --short HEAD)" "$((falhas % 3 + 1))" > "$RUN/relatorio.md"
        rel "1. log da execucao de agora: $(cat "$RUN/fonte.txt")"
        [ -n "$trun" ] && rel "1. o jogo rodou ${trun}s nesta rodada (o app da base)"
        # a espera da etapa 1 (tempos.tsv:762): o iPhone antes do jogo (espera.txt), e o lock e a memoria livre
        local esp1
        esp1=$(cat "$(dirname "$(cat "$RUN/fonte.txt")")/espera.txt" 2>/dev/null)
        [ "${esp1:-0}" -gt 60 ] && rel "1. espera de $esp1 s antes do jogo no iPhone (os inis, a VPN, o JIT e o menu: espera.txt da execucao)"
        [ "${ESPERA_PESADO:-0}" -gt 60 ] && rel "1. espera de $ESPERA_PESADO s pela memoria livre (antes_de_pesar)"
        [ -n "${BASE_NOVA:-}" ] && rel "base: $BASE_NOVA"
        painel 2 "o resumo do log (--scan-log): se o jogo falhou, os avisos e o fps"
        etapa_scan
        novo scan.json || { rel "PAROU: a etapa 2 nao fez o resumo"; exit 1; }
        rel "2. resumo: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));o=d.get('outcome') or '';s=d.get('signature') or '';print(o + (' | ' + s if s else ''))" "$RUN/scan.json")"
        # M1302: a base run of each cell (alvo e Switch 1 ou 2) goes to problemas.tsv, the one record of the problems
        python3 -I "$HERE/problemas.py" registra "$RUN" "$TARGET" "${SNX_SW2:-0}" "$gid" "$SRC" 2>> "$RUN/problemas.err" || :
        local obj=falha
        # no iPhone o objetivo e so a falha, menos no teste exploratorio: depois dela vem os avisos
        { [ "$TARGET" != ios ] || [ -n "${SNX_EXPLORA:-}" ]; } && obj=$(objetivo)
        [ "$obj" = fim ] && { rel "FIM: sem falha e sem aviso, e os objetivos imagem e fps estao feitos ($(cat "$(imagem_feito_arq "$gid")" 2>/dev/null); $(cat "$(fps_feito_arq "$gid")" 2>/dev/null)). Nada mais a corrigir neste jogo."; exit 0; }
        # o fps do simulador nao e o de um aparelho: sem falha nem aviso, a rodada acaba. No iPhone o fps e objetivo desde
        # 2026-11-13 (plano explora-60fps 1.2, as runs por jogar_com_toques), mas a decisao tambem vem da base desta rodada
        if { [ "$TARGET" = sim ] || [ "$TARGET" = ios ]; } && [ "$obj" = fps ]; then
            # a decisao tem de vir de uma run do app da base desta rodada, nao de um log de outra rodada (2026-11-05: 070708)
            local _fonte
            _fonte=$(cat "$RUN/fonte.txt" 2>/dev/null)
            if [ "${_fonte##*/}" = jogo-com-patch.log ] || { [ -n "$_fonte" ] && case $_fonte in "$RODADAS"/*) [ "$(printf '%s' "$_fonte" | sed "s|$RODADAS/||; s|/.*||")" != "$(basename "$RUN")" ] ;; *) false ;; esac; }; then
                rel "1b. o log da etapa 1 ($_fonte) nao e de uma run do app da base desta rodada: o jogo roda com a base e o resumo e refeita"
                if [ "$TARGET" = ios ]; then
                    SNX_BASE_MODO=$(base_modo "$volta") jogar_com_toques "$gid" "$(secs_base "${SNX_IOS_SECS:-60}")" || { rel "FIM adiado: o jogo nao rodou com a base ($(cat "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}/.parou" 2>/dev/null))"; exit 1; }
                else
                    { base_rt && SNX_BASE_MODO=$(base_modo "$volta") jogar_local "$gid" "$(secs_base 60)" "$BASE_RT" --fps_limit=15; } || { rel "FIM adiado: o jogo nao rodou com a base"; exit 1; }
                    [ "$BASE_RT" = "$TESTE" ] && limpa_teste
                fi
                AUTO_PICK="Da ultima execucao" etapa_log
                etapa_scan
                obj=$(objetivo)
                printf '%s\n' "$obj" > "$RUN/objetivo.txt"
                [ "$obj" = fim ] && { rel "FIM: sem falha e sem aviso, e os objetivos imagem e fps estao feitos. Nada mais a corrigir neste jogo."; exit 0; }
            fi
            if [ "$obj" = fps ] && [ "$TARGET" = sim ]; then
                # o FIM diz o que ficou de fora (2026-10-31: "sem falha nem aviso" com 3 avisos desistidos e um patch na base)
                local nd=0 nb=0 dav=""
                [ -s "$DESISTIDOS" ] && nd=$(grep -v '^#' "$DESISTIDOS" | grep -c .)
                [ -s "${BASE_DIFF:-}" ] && nb=$(grep -c '^diff --git' "$BASE_DIFF")
                if [ -s "$DESISTIDOS" ]; then
                    while IFS= read -r l || [ -n "$l" ]; do
                        case "$l" in \#*) continue ;; esac
                        if [ -z "$(printf '%s' "$l" | tr -d '[:space:]')" ]; then dav="${dav:+$dav, }\"(aviso vazio)\""
                        else dav="${dav:+$dav, }\"$l\""; fi
                    done < "$DESISTIDOS"
                fi
                rel "FIM: nenhum aviso para tentar ($TARGET). $nd aviso(s) em desistidos/$idnow-$TARGET.txt${dav:+: $dav}, $nb patch(es) aceito(s) na base desta passada. O fps de $TARGET ainda nao e objetivo. Decisao com o log $(cat "$RUN/fonte.txt" 2>/dev/null) ($(date -r "$(stat -f %m "$(cat "$RUN/fonte.txt" 2>/dev/null)" 2>/dev/null || echo 0)" '+%Y-%m-%d %H:%M' 2>/dev/null || echo '?'))."; exit 0
            fi
        fi
        # o objetivo imagem (plano explora-60fps 1.1): antes do fps desde 2026-11-18. A rodada corre como a de uma falha, com o
        # veredito da imagem de veredito.py, e objetivo-imagem.txt diz que a falha e a da imagem (o fim da rodada a conta)
        if [ "$obj" = imagem ]; then
            # a base da imagem: 600 s com o roteiro, a resolution 1, o teto do alvo e uma captura por segundo. A run da
            # etapa 1 (60 s, sem roteiro) nao tem capturas bastantes para alinhar as cenas com o video
            rel "1c. a imagem: a base roda 600 s com o roteiro e uma captura por segundo (fps_jogo imagem)"
            { base_rt && fps_jogo "$gid" "$BASE_RT" imagem; } || { rel "FIM adiado: o jogo nao rodou com a base para a imagem"; exit 1; }
            [ "$BASE_RT" = "$TESTE" ] && limpa_teste
            AUTO_PICK="Da ultima execucao" etapa_log
            SNX_JUIZ=1 etapa_scan
            # o juiz de imagem nao rodou (sem memoria, sem o Ollama, sem o modelo, sem ancoras de texto): a imagem nao foi
            # julgada, e nao esta feita (Fernando, 2026-11-18). A proxima passada tenta de novo
            local semjuiz
            semjuiz=$(imagem_sem_juiz "$RUN/scan.json")
            [ -n "$semjuiz" ] && { rel "FIM adiado: a imagem nao foi julgada ($semjuiz)"; exit 1; }
            # "image differs" (referencia.py) e "image wrong" (imagem.py, a tela branca ou preta) sao os dois a imagem
            if ! python3 -I -c "import json,sys;sys.exit(json.load(open(sys.argv[1])).get('outcome') not in ('image differs', 'image wrong'))" "$RUN/scan.json"; then
                imagem_feito "$gid" "a imagem de 600 s nao difere do video de referencia e nao fica branca nem preta (ou o jogo nao tem referencias/<id>/)"; exit 3
            fi
            printf 'imagem\n' > "$RUN/objetivo-imagem.txt"
            rel "objetivo ($TARGET): a imagem, $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print((d.get('failure') or {}).get('fatal') or d.get('signature') or '')" "$RUN/scan.json" 2>/dev/null)"
            obj=falha
        fi
        # o historico de tentativas da ultima rodada com a mesma falha: o que o jogo ja refutou nao se tenta de novo
        historico
        diario_herda
        printf '%s\n' "$obj" > "$RUN/objetivo.txt"
        # as capacidades do device (probe _vkcaps) vao para os fatos: em 2026-10-31 o Opus disse que o fix do
        # "derivative convergence" dependia de supportedStages, que ninguem tinha medido. O log de agora, ou o mais novo
        # da mesma plataforma (o Mac roda sem as probes de lab, e so o build de teste as tem)
        local caps="" lv
        caps=$(grep -a -m1 -oE 'probe: vkcaps .*' "$RUN/jogo.log" 2>/dev/null)
        if [ -z "$caps" ]; then
            for lv in $(ls -1dt "$RODADAS"/*/ 2>/dev/null | sed 1d | head -20); do
                [ "$(cat "${lv}plataforma.txt" 2>/dev/null)" = "$TARGET" ] || continue
                caps=$(grep -a -h -m1 -oE 'probe: vkcaps .*' "${lv}jogo.log" "${lv}jogo-com-patch.log" 2>/dev/null | head -1)
                [ -n "$caps" ] && break
            done
        fi
        if [ -n "$caps" ] && ! grep -qF "probe: vkcaps" "$RUN/fatos.txt" 2>/dev/null; then
            printf '%s (the Vulkan device of this platform)\n' "$caps" >> "$RUN/fatos.txt"
            rel "historico: as capacidades do Vulkan entram nos fatos (probe _vkcaps)"
        fi
        if [ "$obj" = aviso ]; then
            alvo_aviso "$RUN/scan.json" > "$RUN/alvo.txt"
            [ -s "$RUN/avisos-do-device.txt" ] &&
                rel "objetivo: $(grep -c . "$RUN/avisos-do-device.txt") aviso(s) que o device explica ficam de fora (avisos-do-device.txt, probe _vkcaps)"
            # a linha do log que tem o alvo descreve o aviso (o alvo sozinho pode ser um hash, como o de uma macro do
            # MME, 2026-10-29). O alvo continua o texto que a etapa 9 confere
            # um alvo "area kind what" (what curto): a primeira linha com kind e what como palavras
            python3 -I - "$RUN/alvo.txt" "$RUN/jogo.log" > "$RUN/alvo-linha.txt" <<'PY'
import re, sys
alvo = open(sys.argv[1]).read().strip()
parts = alvo.split()
# an empty goal is in every line: on 2026-11-13 it made the first line of the log the goal of 9 rounds
lines = [] if not alvo else open(sys.argv[2], encoding="utf-8", errors="replace").readlines()
for l in lines:
    hit = alvo in l if len(parts) != 3 or len(parts[2]) >= 6 else \
        re.search(r"\b%s\b.*\b%s\b" % (re.escape(parts[1]), re.escape(parts[2])), l)
    if hit:
        print(re.sub(r"^\[[^]]*\] *", "", l.rstrip("\n")))
        break
else:
    # the goal is the label of the summary, and no line has it (rodadas-switch2/2026-11-06_202140: "gpu texture format 0",
    # and game.log:222 is "vulkan: unsupported texture format 0, ..."). The raw line with the most words of the goal,
    # without the area word and the bare numbers, at least half of them, the first on a tie
    words = set(w.lower() for w in parts[1:] if not re.fullmatch(r"[0-9]+", w))
    best, top = None, 0
    for l in lines:
        n = len(words & set(re.findall(r"\w+", l.lower())))
        if n > top:
            best, top = l, n
    if words and best is not None and top * 2 >= len(words):
        print(re.sub(r"^\[[^]]*\] *", "", best.rstrip("\n")))
PY
            # an empty warning is no goal (2026-11-02, pass 10: a whole level of generators on 'o aviso ""')
            if [ ! -s "$RUN/alvo-linha.txt" ] && [ -z "$(tr -d '[:space:]' < "$RUN/alvo.txt" 2>/dev/null)" ]; then
                rel "PAROU: o objetivo e um aviso vazio (alvo.txt): a etapa 2 nao achou falha nem aviso"
                exit 1
            fi
            # quantas vezes o aviso aparece no game.log da etapa 1 (jogo.log), com o mesmo teste do alvo-linha.txt. Com 0,
            # o aviso sumiu, e a rodada acaba sem o planejador e os geradores. Sem numero (o python falhou), a rodada segue
            local aviso_n
            aviso_n=$(python3 -I - "$RUN/alvo.txt" "$RUN/jogo.log" <<'PY'
import re, sys
alvo = open(sys.argv[1]).read().strip()
parts = alvo.split()
n = 0
lines = open(sys.argv[2], encoding="utf-8", errors="replace").readlines()
for l in lines:
    if (alvo in l) if len(parts) != 3 or len(parts[2]) >= 6 else \
            re.search(r"\b%s\b.*\b%s\b" % (re.escape(parts[1]), re.escape(parts[2])), l):
        n += 1
# the same fallback as alvo-linha.txt: with no line of the label, the lines with the most words of the goal (at least
# half). Without it, "gpu texture format 0" gave 0, and the round ended with "aviso sumiu" before the planner
if n == 0 and alvo:
    words = set(w.lower() for w in parts[1:] if not re.fullmatch(r"[0-9]+", w))
    sc = [len(words & set(re.findall(r"\w+", l.lower()))) for l in lines]
    top = max(sc) if sc else 0
    if words and top and top * 2 >= len(words):
        n = sc.count(top)
print(n)
PY
)
            if [ "$aviso_n" = 0 ]; then
                rel "FIM: aviso sumiu. O aviso \"$(cat "$RUN/alvo.txt")\" nao aparece no game.log desta run (jogo.log)."; exit 0
            fi
            rel "objetivo ($TARGET): o aviso \"$( { [ -s "$RUN/alvo-linha.txt" ] && cat "$RUN/alvo-linha.txt"; } || cat "$RUN/alvo.txt")\" tem de sumir (${aviso_n:-?} vez(es) no game.log desta run)"
        elif [ "$obj" = fps ]; then
            # tempos.tsv:2259: a etapa 2 levou 67 s, e a mediana das ultimas 20 e 2 s. O painel 3 so abre depois desta
            # execucao de 60 s sem limite de fps, entao o tempo dela conta na etapa 2. Uma linha no relatorio diz isso
            local tfps fpsm fpsd qa piso
            tfps=$(date +%s)
            # a base com a probe _frame-time, que conta as quedas (plano explora-60fps 1.3): sem ela, a medida nao vale. No
            # iPhone, o app da base ja tem os patches de lab (instala_base_ios), e uma base sem a probe da PAROU abaixo
            if [ "$TARGET" != ios ] && ! fps_base_build; then
                limpa_teste
                rel "PAROU: a base com a probe _frame-time nao montou ou nao compilou ($RUN/build-fps.txt): as runs do fps nao contam as quedas"; exit 1
            fi
            piso=$(fps_piso "$gid")
            # 3 runs de 600 s com o roteiro do jogo, a resolution 1 e o teto do alvo (jogar_mac troca o --fps_limit=0),
            # sem capturas (plano explora-60fps 1.2 e 1.4). Cada lado do veredito leva a mediana das quedas e da media
            fps_runs "$RUN/fps-base" "$piso" 'fps_jogo "$gid" "$TESTE"'
            [ "$TARGET" != ios ] && limpa_teste
            fpsm=$FPS_MEDIA qa=$FPS_QUEDAS
            fpsd=$(python3 -I -c 'import math,sys; v=[float(x) for x in sys.argv[1:]]; m=sum(v)/len(v) if v else 0; print("%.2f" % (math.sqrt(sum((x-m)**2 for x in v)/len(v)) if len(v)>1 else 0.0))' $FPS_MEDIAS)
            tfps=$(( $(date +%s) - tfps ))
            rel "2f. a medicao do fps sem patch levou $tfps s (o build da base com a probe e 3 execucoes do jogo de 600 s): o tempo conta na etapa 2"
            rel "2f. quedas abaixo de $piso fps depois dos 60 s, em cada run da base: ${FPS_QUEDAS_RUNS:-nenhuma linha da probe} (fps-base-quedas.txt)"
            if [ -z "$qa" ]; then
                rel "PAROU: nenhuma run da base tem uma linha da probe _frame-time: o fps nao tem medida (fps-base-*.log)"; exit 1
            fi
            printf '%s\n' "$fpsm" > "$RUN/fps-antes.txt"
            printf '%s\n' "$fpsd" > "$RUN/fps-desvio.txt"
            printf '%s\n' "$qa" > "$RUN/fps-quedas-antes.txt"
            # o resumo das quedas para o planejador e os geradores (plan.py, gen_patch.py): o segundo, o tamanho e o frame
            # mais lento de cada queda, com as esperas dele
            { printf 'The base has a median of %s drops (seconds under the floor of %s fps) in 3 runs of 600 s at resolution 1, after the first 60 s. The mean is %s fps. The drops of the base runs, with the slowest frame of each window and its waits:\n' "$qa" "$piso" "$fpsm"
              grep -v '^==' "$RUN/fps-base-quedas.txt" 2>/dev/null | head -12; } > "$RUN/fps-quedas-resumo.txt"
            # uma base sem queda cumpre o objetivo fps (plano explora-60fps 1.4): no exploratorio, a passada segue para a imagem
            if [ "$qa" = 0 ]; then
                [ -n "${SNX_EXPLORA:-}" ] && { fps_feito "$gid" "a base nao tem queda abaixo de $piso fps (media $fpsm fps)"; exit 3; }   # a rodada seguinte: fim
                rel "FIM: a base nao tem queda abaixo de $piso fps em 600 s (media $fpsm fps)."; exit 0
            fi
            rel "objetivo ($TARGET): menos quedas abaixo de $piso fps (mediana $qa, media $fpsm fps, desvio $fpsd, sem o patch, no teto do alvo)"
        elif python3 -I -c "import json,sys;sys.exit(json.load(open(sys.argv[1])).get('outcome')!='no failure logged')" "$RUN/scan.json"; then
            rel "FIM: o log nao tem falha. Nada a corrigir."; exit 0
        fi
        painel 3 "as regras do classify.py classificam o que o log mostra"
        local cat
        if [ "$obj" = aviso ] && python3 -I -c "import json,sys;sys.exit(0 if json.load(open(sys.argv[1])).get('outcome')=='no failure logged' else 1)" "$RUN/scan.json"; then
            python3 -I -c "import json,sys;json.dump({'category':'NO_FAILURE','model':'skip','seconds':0,'votes':{'NO_FAILURE':0},'agree':0,'answered':0},open(sys.argv[1],'w'),ensure_ascii=False,indent=1)" "$RUN/analysis.json"
            rel "3. analista pulado (objetivo é aviso)"
            cat=NO_FAILURE
        else
            etapa_analista
            novo analysis.json || { rel "PAROU: o analista nao respondeu"; exit 1; }
            cat=$(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(d['category'])" "$RUN/analysis.json")
            rel "3. analista: $cat ($(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print('%s de %s modelos' % (d.get('agree','?'), d.get('answered','?')))" "$RUN/analysis.json"))"
        fi
        # 3i (Fernando, 2026-11-04): as issues do GitHub parecidas com a falha (issues.py, a busca e local) vao como
        # dica para o planejador e o gerador desta rodada, depois das dicas de antes (SNX_DICAS). SNX_ISSUES=0 desliga
        if [ "${SNX_ISSUES:-1}" != 0 ]; then
            local iss
            iss=$(python3 -I "$HERE/issues.py" "$RUN" "$RUN/issues.md" "$TARGET" 2>> "$RUN/issues.err")
            if [ -s "$RUN/issues.md" ]; then
                { [ -n "${SNX_DICAS:-}" ] && [ -s "$SNX_DICAS" ] && { cat "$SNX_DICAS"; printf '\n'; }; cat "$RUN/issues.md"; } > "$RUN/dicas.md"
                export SNX_DICAS=$RUN/dicas.md
                rel "3i. issues parecidas, como dica: $iss"
            else
                rel "3i. nenhuma issue parecida com a falha$([ -s "$RUN/issues.err" ] && echo " ($(tail -1 "$RUN/issues.err" | cut -c1-100))")"
            fi
        fi
        # 3e: as chaves de ini de experimentos/<categoria>.txt, uma execucao do jogo sem patch para cada uma, antes dos
        # geradores (2026-11-02). Os resultados vao para o diario da falha e para os fatos do planejador
        if [ "$obj" = falha ] && [ -s "$HERE/experimentos/$cat.txt" ]; then
            painel 3 "os experimentos de ini de experimentos/$cat.txt, uma execucao do jogo sem patch para cada chave"
            experimentos_da_falha "$cat" "$gid"
            rc=$?
            if [ $rc -eq 1 ]; then
                rel "PAROU: o ini do jogo no iPhone nao voltou ao de antes"
                exit 1
            fi
        fi
        # a rodada de feature (2026-11-03): uma morte por memoria que os experimentos e um nivel de geradores nao mudaram
        # precisa de mais memoria livre, e um patch pequeno nao da isso. Uma feature de features/<categoria>.txt toma o
        # lugar das etapas 4 a 6 (rodada_feature). SNX_FEATURES=0 desliga. Uma feature com o estado "passos" (de uma
        # passada de antes) faz a rodada ser de feature ja, sem esperar uma rodada sem mudanca (feature_em_andamento)
        # O objetivo fps usa features/FPS.txt (M081, 2026-11-04): uma rodada de geradores que nao subiu o fps passa para a
        # feature seguinte da lista, como numa morte por memoria
        FEAT_DIFF="" FEAT_ISSUE=""
        local fcat=""
        if [ "$obj" = falha ] && { [ "$cat" = GPU_OOM ] || [ "$cat" = KILLED_BY_SYSTEM ]; }; then fcat=$cat
        elif [ "$obj" = fps ]; then fcat=FPS; fi
        if [ -n "$fcat" ] && [ "${SNX_FEATURES:-1}" != 0 ] && [ "$TARGET" != sim ] && [ -s "$HERE/features/$fcat.txt" ] &&
            { [ "${falhas:-0}" -ge 1 ] || feature_em_andamento "$fcat"; }; then
            rodada_feature "$fcat"
            case $? in
            0) ;;
            4)  # o passo que falhou e o seguinte aos feitos, a causa e a 1a linha do erro dele (rodada_feature) e a
                # contagem e a "falhas do passo" de feature.py marca falhou (rodadas-ios/2026-11-05_070015/relatorio.md:14)
                local fe=$HERE/features/estado/$FEAT_ISSUE fn ff fc
                fn=$(sed -n 's/^- passos feitos: *//p' "$fe.md" 2>/dev/null | head -1); fn=$(( ${fn:-0} + 1 ))
                ff=$(sed -n 's/^- falhas do passo: *//p' "$fe.md" 2>/dev/null | head -1)
                fc=$(head -1 "$fe-erro-$fn.txt" 2>/dev/null | cut -c1-120)
                if [ -n "$fc" ]; then
                    rel "PROXIMA: o passo $fn da feature #$FEAT_ISSUE FALHOU ($fc), ${ff:-?} vez(es) ate agora (features/estado/$FEAT_ISSUE.md). A rodada seguinte tenta o passo $fn de novo."
                else
                    rel "PROXIMA: a feature #$FEAT_ISSUE ainda nao tem todos os passos (features/estado/$FEAT_ISSUE.md). A rodada seguinte continua."
                fi
                exit 4 ;;
            *) FEAT_DIFF="" FEAT_ISSUE="" ;;
            esac
        fi
        if [ -z "$FEAT_DIFF" ]; then
        painel 4 "onde mexer no codigo, e o plano (o planejador e 2 criticos)"
        # o modelo (plan.py grava "model") e os segundos da etapa 4 vao na linha e no plano.json: qual planejador volta
        # com 0 lugares para um aviso (rodadas/2026-11-05_135521/relatorio.md:10)
        # os valores do log da etapa 1 (probes sempre ligadas) vao ao planejador ja nesta chamada (Fernando, 2026-11-16):
        # o valores.txt tem teto de linhas (valores_da_medicao), e o plano 4b so roda se a 6c ou a 6d o mudar
        local pre4="" vmud="" vsum4=""
        if [ "$obj" = falha ] && grep -a -q 'probe:' "$RUN/jogo.log" 2>/dev/null; then
            cp "$RUN/jogo.log" "$RUN/medicao.log"
            if valores_da_medicao "$g" "$(git -C "$SRC" rev-parse HEAD)" "sempre:$(probes_sempre | tr '\n' ' ')"; then
                pre4=1
                rel "4. valores do log da etapa 1 antes do planejador: $(grep -c 'probe:' "$RUN/valores.txt") linhas probe"
            fi
        fi
        local t4a
        t4a=$(date +%s)
        AUTO_PICK=1 etapa_plano
        novo plano.json || { rel "PAROU: o planejador nao respondeu"; exit 1; }
        t4a=$(( $(date +%s) - t4a ))
        python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));d['seconds']=int(sys.argv[2]);json.dump(d,open(sys.argv[1],'w'),ensure_ascii=False,indent=1)" "$RUN/plano.json" "$t4a"
        # com 0 lugares, as primeiras 200 letras da hipotese (plan.py grava "hypothesis"): o planejador nao achou o
        # codigo, ou achou que nao ha nada a mudar (rodadas/2026-11-05_140034/relatorio.md:11)
        rel "4. plano $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));p=d.get('places',[]);c=d.get('check') or [];s=', '.join('%s:%d'%(x['file'],x['first']) for x in p[:3]);print('(modelo %s, %s s):'%(d.get('model') or '?',d.get('seconds','?')),len(p),('lugares: '+s) if s else 'lugares,',len(c),'problemas na checagem'+(': '+' | '.join(str(x)[:160] for x in c) if c else '')+('' if p else ' | hipotese: '+(' '.join(str(d.get('hypothesis') or '').split())[:200] or 'sem hipotese')))" "$RUN/plano.json")"
        # 4i: quais das issues parecidas da 3i o plano cita (issues.py usadas): os arquivos citados nas issues (a linha
        # "Cited code:") com o mesmo nome de um lugar do plano. O plano (plano.json) so tem arquivos e primeira linha nos
        # lugares, sem funcoes: a comparacao e por nome de arquivo. Em 2026-11-07 o plano foi para am.swipc e am.c,
        # fora das 3 issues da 3i (plano 4b)
        if [ -s "$RUN/issues.md" ] && [ -s "$RUN/plano.json" ]; then
            local issplano
            issplano=$(python3 -I "$HERE/issues.py" usadas "$RUN" 2>> "$RUN/issues.err")
            if [ -n "$issplano" ]; then
                rel "3i. issues usadas no plano: $issplano"
            else
                rel "3i. nenhuma das issues parecidas esta no plano"
            fi
        fi
        # 4r: a problem of the check (plan.py, no model) goes back to the planner one time, with the problem in the
        # prompt (rodadas-ios/2026-11-05_080332: "evidence that is not an id of the list: S1", and 9 generators on that
        # plan). Before the guard of the plan with no place, so the guard sees the revised plan. In a failure too, before
        # the steps 5, 6, 5b and 4b, which use this plan (rodadas-switch2/2026-11-07_011753/relatorio.md:7: 2 problems,
        # and the investigation and the measurement ran on the plan that was not revised)
        if python3 -I -c "import json,sys;c=json.load(open(sys.argv[1])).get('check') or [];print('The check of the plan found these problems:\n'+'\n'.join('- %s' % x for x in c));sys.exit(0 if c else 1)" "$RUN/plano.json" > "$RUN/checagem-plano.txt"; then
            export SNX_REVISAO=$RUN/checagem-plano.txt
            AUTO_PICK=1 etapa_plano
            unset SNX_REVISAO
            rel "4r. plano revisto com os problemas da checagem: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));c=d.get('check') or [];print(len(d.get('places',[])),'lugares,',len(c),'problemas na checagem'+(': '+' | '.join(str(x)[:160] for x in c) if c else ''))" "$RUN/plano.json")"
        fi
        # um plano sem lugar no codigo que recebeu nao da patch: em 2026-10-30 os 3 geradores do game-A gastaram 20 min
        # num lugar que um fato tinha tirado
        # so sem medicao (aviso, fps): numa falha o plano 4b, com os valores, decide. Em 2026-10-30 esta parada cortou
        # o game-A antes da probe nova fs-reads rodar
        if [ "$obj" != falha ] &&
            [ "$(python3 -I -c "import json,sys;print(len(json.load(open(sys.argv[1])).get('places',[])))" "$RUN/plano.json")" = 0 ]; then
            # 2026-11-03: um plano sem lugar e uma resposta ruim do planejador, nao uma falha do lab. A rodada seguinte
            # sobe de nivel, como num aviso que os geradores nao tiram. O aviso vai para desistidos so quando o historico
            # tem uma tentativa de plano em cada nivel (rodadas/2026-11-05_140034/relatorio.md:12: uma so chamada do
            # plan.py, com um so modelo, e a linha dizia "nos 3 niveis"). O nivel desta tentativa fica em nivel-plano.txt
            # o planejador diz que o aviso e esperado (veredito_aviso de plan.py: dado_do_jogo ou limite_da_plataforma):
            # um "format 0" pode ser uma textura nula do jogo (rodadas/2026-11-05_140034/relatorio.md:11). O aviso vai
            # para desistidos como esperado, com o motivo, e nao conta como falha do plano
            local vav vmot
            vav=$(python3 -I -c "import json,sys;print(str(json.load(open(sys.argv[1])).get('veredito_aviso') or '').strip())" "$RUN/plano.json" 2>/dev/null)
            if [ "$obj" = aviso ] && [ -n "$idnow" ] && { [ "$vav" = dado_do_jogo ] || [ "$vav" = limite_da_plataforma ]; } &&
                grep -q '[^[:space:]]' "$RUN/alvo.txt" 2>/dev/null; then
                vmot=$(python3 -I -c "import json,sys;print(' '.join(str(json.load(open(sys.argv[1])).get('veredito_motivo') or 'sem motivo').split())[:200])" "$RUN/plano.json" 2>/dev/null)
                mkdir -p "$HERE/desistidos"
                printf '# %s, aviso esperado (%s): %s\n' "$(date '+%Y-%m-%d %H:%M')" "$vav" "${vmot:-sem motivo}" >> "$DESISTIDOS"
                cat "$RUN/alvo.txt" >> "$DESISTIDOS"
                rel "PROXIMA: o planejador diz que o aviso e esperado ($vav: ${vmot:-sem motivo}), sem lugar no codigo. O aviso vai para desistidos/$idnow-$TARGET.txt como esperado, e a rodada seguinte parte do aviso seguinte."; exit 3
            fi
            local ptxt="" pniv="" pmod="" pn=0 pvr pm nv todos=""
            if [ "$obj" = aviso ] && [ -n "$idnow" ] && grep -q '[^[:space:]]' "$RUN/alvo.txt" 2>/dev/null; then
                printf '%s\n' "${NIVEL:-1}" > "$RUN/nivel-plano.txt"
                for pvr in "$RODADAS"/*/; do
                    pvr=${pvr%/}
                    [ -s "$pvr/nivel-plano.txt" ] && mesma_plat "$pvr" || continue
                    [ "$(grep -m1 -oE '0[14][0-9A-F]{11}000' "$pvr/jogo.log" 2>/dev/null | head -1)" = "$idnow" ] || continue
                    [ "$(cat "$pvr/alvo.txt" 2>/dev/null)" = "$(cat "$RUN/alvo.txt")" ] || continue
                    pn=$((pn + 1))
                    pniv="$pniv $(cat "$pvr/nivel-plano.txt")"
                    pm=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('model') or '?')" "$pvr/plano.json" 2>/dev/null)
                    case ", $pmod, " in *", ${pm:-?}, "*) ;; *) pmod="${pmod:+$pmod, }${pm:-?}" ;; esac
                done
                todos=1
                for nv in 1 2 3; do case " $pniv " in *" $nv "*) ;; *) todos="" ;; esac; done
                ptxt=" em $pn tentativa(s) de plano deste aviso (niveis$pniv, modelos: $pmod)"
            fi
            if [ -n "$todos" ]; then
                mkdir -p "$HERE/desistidos"
                printf '# %s, sem lugar no plano, 0 de %s geradores\n' "$(date '+%Y-%m-%d %H:%M')" \
                    "$(set -- $(geradores_do_nivel); echo $#)" >> "$DESISTIDOS"
                cat "$RUN/alvo.txt" >> "$DESISTIDOS"
                rel "PROXIMA: o plano nao tem lugar no codigo que o modelo recebeu (plano.json, fora)$ptxt. O aviso vai para desistidos/$idnow-$TARGET.txt, e a rodada seguinte parte do aviso seguinte."; exit 3
            fi
            # um aviso sem uma tentativa de plano em cada nivel tenta de novo, tambem no nivel 3
            if [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ] || [ -n "$ptxt" ]; then
                rel "PROXIMA: o plano nao tem lugar no codigo que o modelo recebeu (plano.json, fora)$ptxt. A rodada seguinte tenta de novo (nivel $(( ${NIVEL:-1} % 3 + 1 )))."; exit 4
            fi
            rel "PAROU: o plano nao tem lugar no codigo que o modelo recebeu (plano.json, fora)"; exit 1
        fi
        if [ "$(cat "$RUN/objetivo.txt")" = falha ]; then
        # as condicoes que as tentativas de antes com a mesma falha nao mediram (diario_junta): o investigador nao as pede
        # de novo. Em um arquivo a parte: o fatos.txt so tem fatos medidos, e o investigate.py descarta o que ele cobre
        grep -h '^- nao medido: ' "$RUN/tentativas.txt" 2>/dev/null | tail -5 > "$RUN/nao-medido.txt"
        painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
        AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-sonnet-5-5) AUTO_PICK=1 etapa_investigar
        novo investigacao.json || { rel "PAROU: o investigador nao respondeu"; exit 1; }
        rel "5. investigacao: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(len(d.get('conditions',[])),'condicoes, faltam:',', '.join(d.get('values_needed',[])[:4]) or 'nada')" "$RUN/investigacao.json")"
        # faltam: nada (Fernando, 2026-11-16): a lista vazia pula a 5b e a 4b quando a etapa 6 nao grava um valores.txt novo
        local nada5="" vsum5="" pula5b=""
        python3 -I -c "import json,sys;sys.exit(1 if json.load(open(sys.argv[1])).get('values_needed') else 0)" "$RUN/investigacao.json" && nada5=1
        vsum5=$(cksum < "$RUN/valores.txt" 2>/dev/null)
        # M739: se condicoes == 0 e faltam vazio, pula medicao da etapa 6
        local sem_condicoes=""
        if [ -n "$nada5" ] && python3 -I -c "import json,sys;sys.exit(0 if len(json.load(open(sys.argv[1])).get('conditions',[])) == 0 else 1)" "$RUN/investigacao.json" 2>/dev/null; then
            sem_condicoes=1
            rel "6. investigacao sem condicoes e faltam vazio: etapa 6 de medicao pulada"
        fi

        # 6. todos os diagnosticos cuja descricao cita a categoria, juntos
        local i=0 pick=0 f probes=""
        if [ -z "$sem_condicoes" ]; then
        for f in "$HERE"/probes/*.patch; do
            case $(basename "$f") in _*) continue ;; esac
            i=$((i + 1))
            if grep -q "$cat" "${f%.patch}.txt" 2>/dev/null; then
                [ $pick -eq 0 ] && pick=$i
                probes="$probes $(basename "$f" .patch)"
            fi
        done
        # o build da etapa 1 ja tem as probes sempre ligadas (probes_sempre): o log dela e a medicao, e a etapa 6 nao
        # compila nem roda nada (Fernando, 2026-11-01). Sem linhas probe: (o Mac roda a wt-main pura), a etapa 6 de antes
        if grep -a -q 'probe:' "$RUN/jogo.log" 2>/dev/null; then
            cp "$RUN/jogo.log" "$RUN/medicao.log"
            valores_da_medicao "$g" "$(git -C "$SRC" rev-parse HEAD)" "sempre:$(probes_sempre | tr '\n' ' ')" ||
                { rel "PAROU: o log da etapa 1 tem linhas probe:, mas o valores.txt saiu vazio"; exit 1; }
            rel "6. valores do log da etapa 1 (probes sempre ligadas): $(grep -c 'probe:' "$RUN/valores.txt") linhas probe"
            probes=" $(probes_sempre | tr '\n' ' ')"
            [ $pick -eq 0 ] && pick=1
        else
        # uma categoria nova nao tem probe ainda (GUEST_HANG, 2026-10-30): a etapa 6 fica de fora, e a 6b (que escreve
        # uma probe) e a 6d medem
        if [ $pick -eq 0 ]; then
            rel "6. nenhum diagnostico em probes/ cita $cat: a etapa 6 fica de fora, e a 6b e a 6d medem"
        else
        painel 6 "os valores que faltam, com os diagnosticos de probes/ no jogo"
        AUTO_PROBE=$(set -- $probes; echo "$1") AUTO_PROBES=$probes etapa_medir
        # uma medicao sem valores e uma falha do lab, nao do jogo: em 2026-11-03 17:40 e 2026-11-04 23:23 (macos) o
        # _probe-ns.patch nao aplicou na base, as probes que usam o probe_ns() nao compilaram (check_compile.py), e a rodada
        # parou depois de 2237 s de plano e investigacao. A rodada segue sem os valores, como na 6c e na 6d
        if novo valores.txt; then
            rel "6. medicao com$probes: $(grep -c 'probe:' "$RUN/valores.txt") linhas probe, $(grep -c 'probe: entry' "$RUN/valores.txt") argumentos lidos da pilha"
        else
            rel "6. a medicao nao gravou valores (um diagnostico que nao aplica ou nao compila na base, ou o jogo que nao abriu: veja a saida da etapa 6). A rodada segue sem eles"
        fi
        fi
        fi
        fi
        vsum4=$(cksum < "$RUN/valores.txt" 2>/dev/null)   # os valores que a etapa 4 recebeu: a 6c e a 6d so contam se mudarem
        # 5 de novo: o investigador relê o codigo com os valores medidos, e a lista do que falta encolhe
        if [ -n "$nada5" ] && [ "$vsum4" = "$vsum5" ]; then
            pula5b=1
            rel "5b. investigacao de antes: a etapa 5 nao pediu valores, e a etapa 6 nao gravou um valores.txt novo"
        else
        painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
        AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-sonnet-5-5) AUTO_PICK=1 etapa_investigar
        rel "5b. investigacao com os valores: faltam: $(python3 -I -c "import json,sys;print(', '.join(json.load(open(sys.argv[1])).get('values_needed',[])[:4]) or 'nada')" "$RUN/investigacao.json")"
        fi
        # 6b: o que a investigacao ainda pede vira uma probe nova, escrita por um modelo gratis do opencode
        # (write_probe.py, opcao C do Fernando, 2026-10-30). Uma probe nova por rodada, e a medicao roda de novo com ela
        # 2026-11-07: tambem quando o investigador nao pede nada, mas o "missing" do plano pede uma medicao. Em 29
        # rodadas de um loading stuck a 6b nunca rodou, e os geradores escreveram fixes para um palpite
        if [ ! -e "$RUN/probe-auto.txt" ] && python3 -I -c "import json,os,sys;p=os.path.join(sys.argv[2],'plano.json');sys.exit(0 if json.load(open(sys.argv[1])).get('values_needed') or (os.path.exists(p) and str(json.load(open(p)).get('missing') or '').strip()) else 1)" "$RUN/investigacao.json" "$RUN"; then
            local nova rc
            nova=$(python3 -I "$HERE/write_probe.py" "$RUN" "$SRC" "$cat" 2>> "$RUN/probe-auto.err"); rc=$?
            printf '%s\n' "$nova" > "$RUN/probe-auto.txt"
            if [ $rc -eq 0 ]; then
                rel "6b. probe nova: $nova ($(head -1 "$HERE/probes/$nova.txt" | cut -c1-120))"
                local t6b
                t6b=$(date +%s)
                AUTO_PROBE=$nova AUTO_PROBES="$probes $nova" etapa_medir
                [ "$(cksum < "$RUN/valores.txt" 2>/dev/null)" != "$vsum4" ] && vmud=1
                novo valores.txt && rel "6c. medicao com$probes $nova: $(grep -c 'probe:' "$RUN/valores.txt") linhas probe"
                # uma probe da 6b que nao registra nada na run dela sai da categoria: na rodada seguinte a etapa 6 a
                # pegava de novo, e ela de novo nao registrava nada (2026-10-30, uma probe de crash.c para um travamento)
                if [ -s "$RUN/medicao.log" ] && [ "$(stat -f %m "$RUN/medicao.log")" -ge "$t6b" ] &&
                    ! python3 -I "$HERE/write_probe.py" --logou "$HERE/probes/$nova" "$RUN/medicao.log" "$cat" "$(basename "$RUN")"; then
                    rel "6c. a probe $nova nao registrou nada na primeira run: ela sai da categoria $cat (probes/$nova.txt)"
                fi
                painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
        AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-sonnet-5-5) AUTO_PICK=1 etapa_investigar
                rel "5c. investigacao com os valores novos: faltam: $(python3 -I -c "import json,sys;print(', '.join(json.load(open(sys.argv[1])).get('values_needed',[])[:4]) or 'nada')" "$RUN/investigacao.json")"
            else
                rel "6b. sem probe nova: $(printf '%s' "$nova" | cut -c1-200)"
            fi
        fi
        # 6d: um registrador num endereco do codigo do jogo ("w9 at e2b6164"), que nenhuma probe do runtime le. O
        # pcs-at.patch poe um gancho antes de cada endereco, e o jogo e recompilado com ele (Fernando, 2026-10-30)
        local pcs
        pcs=$(python3 -I "$HERE/pcs_needed.py" "$RUN/investigacao.json" 2>> "$RUN/pcs-at.err")
        # o Switch 2 no iOS nao recompila o jogo: o codigo de iOS tem 434 MB, e a passada do Switch 2 no Mac mede o
        # mesmo codigo do jogo (revisao EGM, 2026-11-06)
        if [ -n "$pcs" ] && [ "$TARGET" = ios ] && [ "${SNX_SW2:-0}" = 1 ]; then
            rel "6d. pulada no Switch 2 no iOS: os enderecos $pcs ficam para a passada do Switch 2 no Mac (opcao 4)"
            pcs=""
        fi
        if [ -n "$pcs" ] && [ ! -e "$RUN/pcs-at.txt" ]; then
            printf '%s\n' "$pcs" > "$RUN/pcs-at.txt"
            painel 6 "os registradores do jogo antes de $(printf '%s' "$pcs" | tr ',' '\n' | wc -l | tr -d ' ') enderecos (o jogo recompilado com o gancho)"
            AUTO_PROBE=pcs-at AUTO_PROBES="$probes pcs-at" PROBE_PCS=$pcs etapa_medir
            [ "$(cksum < "$RUN/valores.txt" 2>/dev/null)" != "$vsum4" ] && vmud=1
            if novo valores.txt; then
                rel "6d. registradores em enderecos ($pcs): $(grep -c -E '^- (these listed addresses|the instruction at|registers before)' "$RUN/valores.txt") fatos do caminho"
                painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
                AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-sonnet-5-5) AUTO_PICK=1 etapa_investigar
                rel "5d. investigacao com os registradores: faltam: $(python3 -I -c "import json,sys;print(', '.join(json.load(open(sys.argv[1])).get('values_needed',[])[:4]) or 'nada')" "$RUN/investigacao.json")"
            else
                rel "6d. a medicao com o gancho nao gravou valores (veja recompile-pcs.txt e medicao.log)"
            fi
        fi
        # 4b: o plano de novo, com os valores: uma chamada que falhou na medicao vira lugar e evidencia
        if [ -n "$pre4" ] && [ -z "$vmud" ]; then
            rel "4b. plano de antes: a etapa 4 ja recebeu os valores, e a 6c e a 6d nao mudaram o valores.txt"
        elif [ -n "$pula5b" ] && [ -z "$vmud" ]; then
            rel "4b. plano de antes: a etapa 5 nao pediu valores, e a etapa 6, a 6c e a 6d nao gravaram um valores.txt novo"
        else
        painel 4 "onde mexer no codigo, e o plano (o planejador e 2 criticos)"
        AUTO_PICK=1 etapa_plano
        rel "4b. plano com os valores: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])))" "$RUN/plano.json")"
        fi
        # 4v: o opencode confere o plano. Um PROBLEMA faz o planejador rodar mais uma vez, com o problema no prompt
        # plano_obj: o 4v deu PROBLEMA e o 4v2 nao deu OK (sem resposta, SEM PROVA): a linha PROXIMA culpa o plano, e nao
        # os geradores (rodadas-switch2/2026-11-07_030020/relatorio.md:20)
        local v plano_obj=""
        if [ -n "${VALIDA_OC:-}" ]; then
            painel 4 "o revisor (nivel $NIVEL) confere o plano"
            [ "$NIVEL" = 2 ] && solta_modelos   # o gerador sai da memoria antes do revisor local (nivel 2 desde 2026-11-15)
            v=$(SNX_NIVEL=$NIVEL python3 -I "$HERE/validate_step.py" plan "$RUN" "$SRC" 2>> "$RUN/valida.err")
            rel "4v. revisor nivel $NIVEL, plano: $v"
            case $v in PROBLEMA*)
                export SNX_REVISAO=$RUN/valida-plan.txt
                AUTO_PICK=1 etapa_plano
                unset SNX_REVISAO
                rel "4c. plano revisto: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])))" "$RUN/plano.json")"
                # o plano do 4c com problemas na checagem nao vai para os geradores: a etapa 7 so roda com um plano
                # revisto com 0 problemas (rodadas-ios-switch2/2026-11-07_030037/relatorio.md:19)
                if python3 -I -c "import json,sys;c=json.load(open(sys.argv[1])).get('check') or [];print('The check of the plan found these problems:\n'+'\n'.join('- %s' % x for x in c));sys.exit(0 if c else 1)" "$RUN/plano.json" > "$RUN/checagem-plano.txt"; then
                    if [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; then
                        : > "$RUN/checagem-parou.txt"   # nenhum gerador rodou: a rodada seguinte fica no mesmo nivel
                        rel "PROXIMA: o 4v deu PROBLEMA, e o plano revisto (4c) ainda tem $(grep -c '^- ' "$RUN/checagem-plano.txt") problema(s) na checagem (checagem-plano.txt). Os geradores ficam de fora. A rodada seguinte tenta de novo (nivel ${NIVEL:-1})."; exit 4
                    fi
                    rel "PAROU: o 4v deu PROBLEMA, e o plano revisto (4c) ainda tem problemas na checagem (checagem-plano.txt)"; exit 1
                fi
                v=$(SNX_NIVEL=$NIVEL python3 -I "$HERE/validate_step.py" plan "$RUN" "$SRC" 2>> "$RUN/valida.err")
                rel "4v2. revisor nivel $NIVEL, plano: $v"
                case $v in OK*) ;; *) plano_obj=$(printf '%s' "${v:-sem resposta do revisor}" | cut -c1-120) ;; esac
                case $v in PROBLEMA*)
                    if [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; then
                        rel "PROXIMA: o revisor recusou o plano revisto (4v2). A rodada seguinte tenta de novo (nivel $(( ${NIVEL:-1} % 3 + 1 )))."; exit 4
                    fi
                    rel "PAROU: o revisor recusou o plano revisto (4v2)"; exit 1 ;;
                esac ;;
            esac
            # M227: um SEM PROVA que duvida que um objeto do runtime exista. validate_step.py procurou os nomes em src/
            # (valida-plan-busca.txt). Um nome que existe: o planejador revisa com a busca (4c). Nenhum existe: os
            # geradores ficam de fora. Sem o arquivo, o SEM PROVA segue como antes
            case $v in SEM\ PROVA*) if [ -s "$RUN/valida-plan-busca.txt" ]; then
                local nomes4c
                nomes4c=$(sed -n 's/^- `\([^`]*\)`.*/\1/p' "$RUN/valida-plan-busca.txt" | tr '\n' ' ')
                if grep -q '`: in src/ (' "$RUN/valida-plan-busca.txt"; then
                    export SNX_REVISAO=$RUN/valida-plan-busca.txt
                    AUTO_PICK=1 etapa_plano
                    unset SNX_REVISAO
                    rel "4c. plano revisto com a busca em src/ ($nomes4c): $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])))" "$RUN/plano.json")"
                elif [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; then
                    rel "PROXIMA: o revisor do plano duvida que $nomes4c exista(m), e nenhum arquivo de src/ tem esse nome (valida-plan-busca.txt). Os geradores ficam de fora. A rodada seguinte tenta de novo (nivel $(( ${NIVEL:-1} % 3 + 1 )))."; exit 4
                else
                    rel "PAROU: o revisor do plano duvida que $nomes4c exista(m), e nenhum arquivo de src/ tem esse nome (valida-plan-busca.txt)"; exit 1
                fi
            else
                # um SEM PROVA sem busca em src/ tambem bloqueia (rodadas/2026-11-10_213025/relatorio.md:19: 7 geradores
                # rodaram sobre um plano cuja premissa central o 4v contestou): o planejador revisa o plano com a objecao
                export SNX_REVISAO=$RUN/valida-plan.txt
                AUTO_PICK=1 etapa_plano
                unset SNX_REVISAO
                rel "4c. plano revisto com a objecao do 4v (SEM PROVA): $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])))" "$RUN/plano.json")"
            fi
            # o plano do 4c passa de novo pela checagem e pelo 4v antes dos geradores, como depois de um PROBLEMA
            if python3 -I -c "import json,sys;c=json.load(open(sys.argv[1])).get('check') or [];print('The check of the plan found these problems:\n'+'\n'.join('- %s' % x for x in c));sys.exit(0 if c else 1)" "$RUN/plano.json" > "$RUN/checagem-plano.txt"; then
                if [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; then
                    : > "$RUN/checagem-parou.txt"   # nenhum gerador rodou: a rodada seguinte fica no mesmo nivel
                    rel "PROXIMA: o 4v deu SEM PROVA, e o plano revisto (4c) ainda tem $(grep -c '^- ' "$RUN/checagem-plano.txt") problema(s) na checagem (checagem-plano.txt). Os geradores ficam de fora. A rodada seguinte tenta de novo (nivel ${NIVEL:-1})."; exit 4
                fi
                rel "PAROU: o 4v deu SEM PROVA, e o plano revisto (4c) ainda tem problemas na checagem (checagem-plano.txt)"; exit 1
            fi
            v=$(SNX_NIVEL=$NIVEL python3 -I "$HERE/validate_step.py" plan "$RUN" "$SRC" 2>> "$RUN/valida.err")
            rel "4v2. revisor nivel $NIVEL, plano: $v"
            case $v in OK*) ;; *) plano_obj=$(printf '%s' "${v:-sem resposta do revisor}" | cut -c1-120) ;; esac
            case $v in PROBLEMA* | SEM\ PROVA*)
                if [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; then
                    rel "PROXIMA: o revisor nao aprovou o plano revisto depois do SEM PROVA (4v2). Os geradores ficam de fora. A rodada seguinte tenta de novo (nivel $(( ${NIVEL:-1} % 3 + 1 )))."; exit 4
                fi
                rel "PAROU: o revisor nao aprovou o plano revisto depois do SEM PROVA (4v2)"; exit 1 ;;
            esac ;; esac
        fi
        if [ "$(python3 -I -c "import json,sys;print(len(json.load(open(sys.argv[1])).get('places',[])))" "$RUN/plano.json")" = 0 ]; then
            # no modo ate corrigir, um plano sem lugar e uma tentativa que falhou, nao o fim
            if [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; then
                rel "PROXIMA: o plano com os valores nao tem lugar no codigo que o modelo recebeu. A rodada seguinte tenta de novo (nivel $(( ${NIVEL:-1} % 3 + 1 )))."; exit 4
            fi
            rel "PAROU: o plano com os valores nao tem lugar no codigo que o modelo recebeu (plano.json, fora)"; exit 1
        fi
        else
            rel "5 e 6: sem falha, sem investigacao nem medicao (o objetivo e $(cat "$RUN/objetivo.txt"))"
        fi
        fi   # fim das etapas 4 a 6 (sem feature)
        fi   # fim das etapas 1 a 6 (AUTO_FROM)
        # o nivel dos geradores sai do numero de tentativas do historico para o mesmo aviso (2026-11-09)
        if [ "$(cat "$RUN/objetivo.txt" 2>/dev/null)" = aviso ]; then
            local tent nivel_hist
            tent=$(grep -oE '[0-9]+ tentativas' "$RUN/relatorio.md" 2>/dev/null | head -1 | grep -oE '[0-9]+')
            tent=${tent:-0}
            nivel_hist=1
            [ "$tent" -ge 3 ] && nivel_hist=2
            [ "$tent" -ge 6 ] && nivel_hist=3
            if [ "$nivel_hist" -gt "${NIVEL:-1}" ]; then
                NIVEL=$nivel_hist
                rel "nivel dos geradores: $NIVEL, pelo historico do aviso ($tent tentativas, sem sucesso no nivel anterior)"
            fi
        fi
        # 7 a 9: ate 3 geradores. O teste e o jogo no iPhone julgam cada patch: uma falha igual passa para o proximo
        local tentativa modelo resultado=""
        local nger=3   # os geradores que faltam, para o painel
        local patches=0   # quantos devolveram patch (para a linha PROXIMA)
        local nojogo_n=0 nomes8n=""   # quantos chegaram ao jogo, e os nomes de cada 8n (para a linha PROXIMA: plano novo)
        local rodaram=""   # os numeros dos geradores chamados, uma vez cada (para a linha PROXIMA)
        local execs7=0   # as chamadas de gerador da etapa 7, com as variantes de temperatura (para a linha PROXIMA)
        local timeouts_geradores=0   # timeouts consecutivos de geradores (M715)
        # os geradores locais distintos que voltaram sem patch: com 3 e nenhum patch na rodada, o planejador revisa o
        # plano, e os geradores rodam de novo com o plano revisto, uma vez (rodadas-switch2/2026-11-06_202140/relatorio.md:18)
        local sem_patch="" replano=""
        # os numeros da lista MODELOS: nivel 1 kilo-free (kilo-auto), ovh-free Qwen3.5-397B e ovh-free gpt-oss-120b;
        # nivel 2 qwen3.8, gpt-oss, qwen3.6 (2026-11-15); nivel 3 o Claude Code, Sonnet e depois Opus
        local geradores
        geradores=$(geradores_do_nivel)
        # AUTO_PATCH=<diff> (Fernando, 2026-10-31): a rodada usa esse diff no lugar de um gerador, e segue da etapa 8. Para
        # o replay da rodada de 2026-10-30 23:38, que parou antes da etapa 8 com o patch certo do layout_for
        [ -n "${AUTO_PATCH:-}" ] && geradores="11"
        # 2 respostas de cada gerador local (2026-11-03, sem a de 0.8 desde 2026-11-10): a 1a, e uma variante a 0.5
        # (SNX_AMOSTRAS) so quando a de antes nao chegou ao jogo. Vai para o jogo so a 1a que aplica, compila e passa no
        # ctest. So o Ollama recebe a temperatura: o opencode e o Claude Code dao uma resposta
        local g lista="" temp no_jogo=""
        for g in $geradores; do
            lista="$lista $g"
            if [ -z "${AUTO_PATCH:-}" ] && ! remoto "${MODELOS[$((g - 1))]}"; then
                for temp in ${SNX_AMOSTRAS-0.5}; do lista="$lista $g@$temp"; done
            fi
        done
        geradores=${lista# }
        # a rodada de feature: a soma dos passos e o unico patch, sem a fila e sem geradores
        [ -n "${FEAT_DIFF:-}" ] && geradores="f:$FEAT_DIFF"
        local reais=$geradores filas cand_file="" feat_file="" feat_res="" cand_fila="" cand_assin=""
        filas=$(candidatos_da_falha)
        [ -n "$filas" ] && [ -z "${AUTO_PATCH:-}" ] && [ -z "${FEAT_DIFF:-}" ] && geradores="$filas$geradores" &&
            rel "7. fila: $(set -- $filas; echo $#) candidato(s) que passaram no ctest sem veredito do jogo vao antes dos geradores"
        nger=$(set -- $geradores; echo $#)
        while :; do
        for tentativa in $geradores; do
            cand_file="" temp="" feat_file="" cand_fila="" cand_assin=""
            case $tentativa in
            # a assinatura do candidato da fila (o .assin), antes do candidato_tira: o commit leva ela, e nao a da falha
            # de agora (candidatos_da_falha tambem da os candidatos de outra falha do mesmo jogo)
            c:*) cand_file=${tentativa#c:}; tentativa=${reais%% *}
                 cand_fila=1 cand_assin=$(cat "${cand_file%.diff}.assin" 2>/dev/null) ;;
            f:*) feat_file=${tentativa#f:}; tentativa=14 ;;
            *@*) temp=${tentativa#*@}; tentativa=${tentativa%@*}
                 case " $no_jogo " in *" $tentativa "*) continue ;; esac ;;   # outra resposta dele ja foi ao jogo
            esac
            if [ -n "$temp" ]; then export SNX_TEMPERATURA=$temp; else unset SNX_TEMPERATURA; fi
            modelo=$(printf '%s' "${MODELOS[$((tentativa - 1))]}" | sed -E 's|.*/||; s|:.*||')
            [ -n "$temp" ] && modelo="$modelo-t$temp"
            [ -n "$cand_file" ] && modelo="cand-$(basename "$cand_file" .diff | cut -c1-40)"
            [ -n "$feat_file" ] && modelo="feature-$FEAT_ISSUE"
            rm -f "$RUN/patch.diff"
            nger=$((nger - 1))
            painel 7 "o $modelo escreve um patch para o objetivo" "$nger"
            local tger
            tger=$(date +%s)   # the time of the call, for the 'sem patch' line
            if [ -n "$feat_file" ]; then
                cp "$feat_file" "$RUN/patch.diff"; touch "$RUN/patch.diff"; : > "$RUN/patch-reply.md"
                rel "7. $modelo: a soma dos passos da feature #$FEAT_ISSUE, sem gerador"
            elif [ -n "$cand_file" ]; then
                cp "$cand_file" "$RUN/patch.diff"; touch "$RUN/patch.diff"; : > "$RUN/patch-reply.md"
                rel "7. $modelo: o candidato da fila, sem gerador"
            elif [ -n "${AUTO_PATCH:-}" ]; then
                cp "$AUTO_PATCH" "$RUN/patch.diff"; touch "$RUN/patch.diff" "$RUN/patch-reply.md"
                rel "7. $modelo: o patch de AUTO_PATCH ($AUTO_PATCH), sem gerador"
            else
                AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                # um gerador conta uma vez: as respostas dele em outras temperaturas sao o mesmo gerador
                case " $rodaram " in *" $tentativa "*) ;; *) rodaram="$rodaram $tentativa" ;; esac
                # cada chamada conta aqui, depois do continue de uma variante cujo gerador ja foi ao jogo
                execs7=$((execs7 + 1))
            fi
            # o tamanho do prompt e o codigo que o gerador recebeu (prompt-gerador.txt, gen_patch.py), na linha dele:
            # em rodadas-switch2/2026-11-06_204008 tres modelos grandes voltaram sem patch em 13 a 37 s
            local pinfo=""
            [ "$(stat -f %m "$RUN/prompt-gerador.txt" 2>/dev/null || echo 0)" -ge "$tger" ] &&
                pinfo=", $(head -1 "$RUN/prompt-gerador.txt")"
            # Fernando, 2026-10-31: 106 respostas sem diff, muitas com o mecanismo em texto. O mesmo gerador recebe a
            # resposta dele e escreve so o diff, uma vez. O texto vai para tentativas.txt, para o gerador seguinte
            # M217: a generator that reached its time limit gets no second call, and the line says so
            local limite_txt
            [ "$(stat -f %m "$RUN/patch-reply.md" 2>/dev/null || echo 0)" -ge "$T0" ] &&
                limite_txt=$(grep -m1 '^no answer: the generator time limit' "$RUN/patch-reply.md" 2>/dev/null) || limite_txt=""
            if [ -n "$limite_txt" ] && ! novo patch.diff; then
                timeouts_geradores=$((timeouts_geradores + 1))
                rel "7. $modelo: sem patch (tempo esgotado: ${limite_txt#no answer: }$pinfo)"
                if [ "$timeouts_geradores" -ge 3 ]; then
                    rel "PAROU: geradores timeout"
                    exit 1
                fi
                case " $sem_patch " in *" $tentativa "*) ;; *) remoto "${MODELOS[$((tentativa - 1))]}" || sem_patch="$sem_patch $tentativa" ;; esac
                [ -z "$replano" ] && [ "${patches:-0}" -eq 0 ] && [ "$(set -- $sem_patch; echo $#)" -ge 3 ] && { replano=1; break; }
                continue
            fi
            if ! novo patch.diff && [ -s "$RUN/patch-reply.md" ] && [ "$(stat -f %m "$RUN/patch-reply.md")" -ge "$T0" ]; then
                { printf '## %s, %s: sem diff. A analise que ele escreveu:\n' "$(date '+%H:%M')" "$modelo"
                  grep -v '^[[:space:]]*$' "$RUN/patch-reply.md" | head -25; printf '\n'; } >> "$RUN/tentativas.txt"
                { printf 'Your last answer had no change in the form of the rules. Here is your answer:\n\n'; head -c 6000 "$RUN/patch-reply.md"
                  printf '\n\nWrite the change that this answer describes. Give only the change as blocks of old and new text (FILE:, <<<<<<< OLD, =======, >>>>>>> NEW), with no prose.\n'
                } > "$RUN/sem-diff.txt"
                export SNX_REVISAO=$RUN/sem-diff.txt
                AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                unset SNX_REVISAO
                novo patch.diff && rel "7d. $modelo: sem diff na 1a resposta, diff na 2a"
            fi
            # the answer of each generator in its own file: the next generator writes patch-reply.md again
            if ! novo patch.diff; then
                cp "$RUN/patch-reply.md" "$RUN/patch-reply-$modelo.md" 2>/dev/null
                # the cause of 'sem patch' (rodadas-ios/2026-11-05_082855/relatorio.md:19): gen_patch.py writes "no answer ..."
                # when the API fails or the time ends (gen_patch.py:20, 356, 404). A reply older than the call is an error
                # too: gen_patch.py stopped before it wrote one. A refusal has no block and says so (the SYSTEM rules)
                local causa
                if [ "$(stat -f %m "$RUN/patch-reply.md" 2>/dev/null || echo 0)" -lt "$tger" ]; then
                    causa="erro da chamada: o gerador nao gravou resposta"
                elif grep -q '^no answer' "$RUN/patch-reply.md"; then
                    causa="erro da chamada: $(head -1 "$RUN/patch-reply.md" | cut -c1-100)"
                elif ! grep -q '[^[:space:]]' "$RUN/patch-reply.md"; then
                    causa="resposta vazia"
                elif ! grep -q '^<<<<<<< OLD' "$RUN/patch-reply.md" &&
                    grep -qiE 'give no (diff|change)|no (diff|change) (is|can be) (given|needed)|do not show the cause|nothing to change' "$RUN/patch-reply.md"; then
                    causa="recusa do modelo"
                else
                    causa="resposta sem diff"
                fi
                rel "7. $modelo: sem patch ($causa, $(( $(date +%s) - tger ))s, $(wc -c < "$RUN/patch-reply.md" | tr -d ' ') bytes, patch-reply-$modelo.md$pinfo)"
                # M557: o 1o gerador diz que os arquivos nao mostram a causa. Os outros recebem os mesmos arquivos e recusam
                # igual (2026-11-07: 239 'sem patch' em 25 rodadas). Os geradores da rodada param, e a rodada segue sem patch
                if [ "$causa" = "recusa do modelo" ] && [ "${execs7:-0}" -eq 1 ] && grep -qi 'do not show the cause' "$RUN/patch-reply.md"; then
                    rel "7. M557: o 1o gerador recusou por falta de causa nos arquivos (patch-reply-$modelo.md): os outros geradores da rodada ficam de fora"
                    break
                fi
                case " $sem_patch " in *" $tentativa "*) ;; *) remoto "${MODELOS[$((tentativa - 1))]}" || sem_patch="$sem_patch $tentativa" ;; esac
                [ -z "$replano" ] && [ "${patches:-0}" -eq 0 ] && [ "$(set -- $sem_patch; echo $#)" -ge 3 ] && { replano=1; break; }
                continue
            fi
            # um caminho que nao existe na arvore (src/nx/hle/kernel/svc_mem.c, 2 vezes): o certo vai ao mesmo gerador
            local faltam
            faltam=$(grep -E '^--- a/' "$RUN/patch.diff" | sed -E 's|^--- a/||; s|[[:space:]].*||' | sort -u |
                while IFS= read -r f; do [ -e "$SRC/$f" ] || printf '%s\n' "$f"; done)
            if [ -n "$faltam" ]; then
                { printf 'Your diff changes files that do not exist in the tree:\n'
                  while IFS= read -r f; do
                      printf -- '- %s. Files with that name: %s\n' "$f" \
                          "$(git -C "$SRC" ls-files | grep -E "(^|/)$(basename "$f")\$" | head -3 | tr '\n' ' ')"
                  done <<< "$faltam"
                  printf 'Write the change again with the correct paths, as blocks of old and new text (FILE:, <<<<<<< OLD, =======, >>>>>>> NEW).\n'; } > "$RUN/caminho.txt"
                rel "7p. $modelo: caminho que nao existe ($(printf '%s' "$faltam" | tr '\n' ' ')): o gerador escreve de novo"
                mv "$RUN/patch.diff" "$RUN/patch-caminho-errado-$modelo.diff"
                export SNX_REVISAO=$RUN/caminho.txt
                AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                unset SNX_REVISAO
                if ! novo patch.diff; then rel "7p. $modelo: sem patch com o caminho certo"; continue; fi
            fi
            # 7r (2026-11-02): regras.py confere no diff as hard rules do AGENTS.md (title ID, sleep, retry, SPDX, dado de
            # jogo), sem modelo. Uma falta volta ao mesmo gerador uma vez. A etapa_teste confere de novo antes do build
            if ! python3 -I "$HERE/regras.py" "$RUN/patch.diff" > "$RUN/regras.txt"; then
                rel "7r. $modelo: $(head -1 "$RUN/regras.txt" | cut -c1-140)"
                { cat "$RUN/regras.txt"; printf 'Write the change again without these faults, as blocks of old and new text (FILE:, <<<<<<< OLD, =======, >>>>>>> NEW).\n'; } > "$RUN/regras-prompt.txt"
                mv "$RUN/patch.diff" "$RUN/patch-regra-$modelo.diff"
                export SNX_REVISAO=$RUN/regras-prompt.txt
                AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                unset SNX_REVISAO
                if ! novo patch.diff || ! python3 -I "$HERE/regras.py" "$RUN/patch.diff" > "$RUN/regras.txt"; then
                    rel "7r. $modelo: o patch ainda quebra uma regra (regras.txt)"; continue
                fi
            fi
            cp "$RUN/patch.diff" "$RUN/patch-$modelo.diff"; cp "$RUN/patch-reply.md" "$RUN/patch-reply-$modelo.md"
            patches=$((patches + 1))
            timeouts_geradores=0
            rel "7. $modelo: patch de $(git -C "$SRC" apply --numstat --recount "$RUN/patch.diff" 2>/dev/null | awk '{a+=$1;d+=$2} END{print a"+ "d"-"}') linhas$pinfo"
            # 7v: o opencode confere o patch. Um PROBLEMA faz o mesmo gerador escrever de novo, com o problema no prompt.
            # Uma feature nao tem plano nesta rodada, e cada passo passou no proprio teste: o jogo e a revisao 9b decidem
            # um candidato da fila e julgado pelo plano da rodada que o gerou (.plano.json): sem ele, o 7v fica de fora
            if [ -n "${VALIDA_OC:-}" ] && [ -z "$feat_file" ] && { [ -z "$cand_file" ] || [ -s "${cand_file%.diff}.plano.json" ]; }; then
                if [ -n "$cand_file" ]; then export SNX_PLANO=${cand_file%.diff}.plano.json; else unset SNX_PLANO; fi
                painel 7 "o revisor (nivel $NIVEL) confere o patch do $modelo" "$nger"
                [ "$NIVEL" = 2 ] && solta_modelos   # o gerador sai da memoria antes do revisor local (nivel 2 desde 2026-11-15)
                v=$(SNX_NIVEL=$NIVEL python3 -I "$HERE/validate_step.py" patch "$RUN" "$SRC" 2>> "$RUN/valida.err")
                rel "7v. revisor nivel $NIVEL, patch do $modelo: $v"
                # SEM PROVA (Fernando, 2026-11-01): o patch segue a dica de outro emulador, e so o jogo prova esse passo.
                # Ele vai para o teste e para o jogo, que decidem
                case $v in SEM\ PROVA*) rel "7w. $modelo: patch sem prova medida, da dica de outro emulador: o teste e o jogo decidem" ;; esac
                # a candidate of the queue that the reviewer refuses leaves the queue: it has no generator to write it
                # again. In pass 3 of 2026-11-02 the same refused candidate came back in each round
                case $v in PROBLEMA*) if [ -n "$cand_file" ]; then
                    rel "7c. $modelo: o revisor recusou o candidato, que sai da fila"
                    candidato_tira "$cand_file"; continue
                fi ;; esac
                case $v in PROBLEMA*)
                    export SNX_REVISAO=$RUN/valida-patch.txt
                    mv "$RUN/patch.diff" "$RUN/patch-antes-da-revisao-$modelo.diff"   # sem diff novo, nada fica de antes
                    AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                    unset SNX_REVISAO
                    if ! novo patch.diff; then
                        # sem patch revisto, o patch original (so a recusa pelo credito) segue para o teste
                        mv "$RUN/patch-antes-da-revisao-$modelo.diff" "$RUN/patch.diff"
                        rel "7c. $modelo: sem patch revisto, o patch original vai para o teste sem a correção pedida pelo revisor"
                    else
                        cp "$RUN/patch.diff" "$RUN/patch-$modelo.diff"; cp "$RUN/patch-reply.md" "$RUN/patch-reply-$modelo.md"
                        rel "7c. $modelo: patch revisto de $(git -C "$SRC" apply --numstat --recount "$RUN/patch.diff" 2>/dev/null | awk '{a+=$1;d+=$2} END{print a"+ "d"-"}') linhas"
                        # 7v de novo com o patch revisto e com a objeção anterior: so segue para a etapa 8 se responder OK
                        [ "$NIVEL" = 2 ] && solta_modelos   # o gerador sai da memoria antes do revisor local (nivel 2 desde 2026-11-15)
                        v=$(SNX_NIVEL=$NIVEL SNX_REVISAO_ANTERIOR=$RUN/valida-patch.txt python3 -I "$HERE/validate_step.py" patch "$RUN" "$SRC" 2>> "$RUN/valida.err")
                        rel "7v. revisor nivel $NIVEL, patch revisto do $modelo: $v"
                        case $v in PROBLEMA*)
                            { printf '## %s, %s: o revisor recusou o patch revisto (7v): %s\n' "$(date '+%H:%M')" "$modelo" "${v#PROBLEMA*: }"
                              printf 'O patch novo tem de tratar o que a objeção diz que faltou.\n'
                              python3 -I "$HERE/onde_patch.py" "$RUN/patch.diff" "$SRC" 2>/dev/null; grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
                            rel "7v. $modelo: o revisor recusou o patch revisto"; continue ;;
                        esac
                    fi ;;
                esac
            fi
            : > "$RUN/teste.txt"   # o resultado de um modelo antes nao vale para este
            # um plano de diagnostico so mede: um patch que tira ou muda uma linha nao vai para o teste. Em 2026-11-11 o
            # plano pediu LOGs no present, e 3 geradores mudaram as condicoes dele (IGUAL cada vez)
            if python3 -I -c "import json,sys;sys.exit(0 if json.load(open(sys.argv[1])).get('diagnostic') is True else 1)" "$RUN/plano.json" 2>/dev/null &&
                grep -qE '^-([^-]|$)' "$RUN/patch.diff"; then
                rel "7d. $modelo: o plano e de diagnostico e o patch muda $(grep -cE '^-([^-]|$)' "$RUN/patch.diff") linha(s): ele nao vai para o teste"
                { printf '## %s, %s: recusado, o plano e de diagnostico e o patch muda linhas (so LOG e permitido)\n' "$(date '+%H:%M')" "$modelo"
                  python3 -I "$HERE/onde_patch.py" "$RUN/patch.diff" "$SRC" 2>/dev/null; printf '\n'; } >> "$RUN/tentativas.txt"
                candidato_tira "$cand_file"
                continue
            fi
            # um patch que nao aplica no codigo nao vai para o build: em 2026-10-30 o teste rodou um assim, e deu vazio
            # Fernando, 2026-11-01: 2 de 3 patches do nivel 2 morreram aqui. O do qwen-3.8-max tinha como contexto linhas
            # que ele queria pôr, sem o "+". O erro e as linhas de verdade voltam ao mesmo gerador, uma vez
            # Fernando, 2026-11-01: um patch com o contexto deslocado (as linhas certas, em outro lugar) aplica com
            # menos contexto. ajusta_contexto o reescreve com o contexto real, sem mexer na base, antes de pedir outro
            if ! git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2> /dev/null && ajusta_contexto "$RUN/patch.diff" "$SRC"; then
                rel "8a. $modelo: o patch nao aplicava (sem as linhas diff --git, ou com o contexto deslocado): ajustado, agora aplica"
            fi
            if ! git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2> "$RUN/patch-check.txt"; then
                local pf pl
                pf=$(grep -m1 -oE 'patch failed: [^:]+:[0-9]+' "$RUN/patch-check.txt" | head -1 | sed 's/patch failed: //')
                pl=${pf##*:}; pf=${pf%:*}
                if [ -n "$pf" ] && [ -f "$SRC/$pf" ]; then
                    { printf 'Your diff does not apply: %s\n' "$(head -1 "$RUN/patch-check.txt")"
                      printf 'These are the real lines of %s from %d to %d. Each line starts with its number:\n' "$pf" $((pl > 15 ? pl - 15 : 1)) $((pl + 25))
                      awk -v a=$((pl > 15 ? pl - 15 : 1)) -v z=$((pl + 25)) 'NR>=a && NR<=z {printf "%d: %s\n", NR, $0}' "$SRC/$pf"
                      printf 'Write the change again from these lines, as blocks of old and new text (FILE:, <<<<<<< OLD, =======, >>>>>>> NEW). Copy each OLD text exactly, without the line numbers.\n'
                    } > "$RUN/nao-aplica.txt"
                    rel "8a. $modelo: o patch nao aplica em $pf:$pl: o gerador escreve de novo com as linhas reais"
                    mv "$RUN/patch.diff" "$RUN/patch-nao-aplica-$modelo.diff"
                    export SNX_REVISAO=$RUN/nao-aplica.txt
                    AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                    unset SNX_REVISAO
                fi
            fi
            if ! novo patch.diff || ! git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2> "$RUN/patch-check.txt"; then
                [ -s "$RUN/patch.diff" ] || { rel "8a. $modelo: sem patch novo"; continue; }
                rel "8. $modelo: teste FALHOU (o patch nao aplica: $(head -1 "$RUN/patch-check.txt" | cut -c1-80))"
                candidato_tira "$cand_file"
                { printf '## %s, %s: o patch nao aplica\n' "$(date '+%H:%M')" "$modelo"
                  python3 -I "$HERE/onde_patch.py" "$RUN/patch.diff" "$SRC" 2>/dev/null; grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
                continue
            fi
            painel 8 "o build e o ctest com o patch do $modelo" "$nger"
            local t8
            t8=$(date +%s)
            AUTO_REPLY=$(filtro_do_patch "$RUN/patch.diff") etapa_teste
            t8=$(( $(date +%s) - t8 ))
            rel "8. $modelo: teste $(head -1 "$RUN/teste.txt" 2>/dev/null) (${t8}s)"
            [ $t8 -gt 60 ] && aviso "etapa 8 levou ${t8}s (mediana ~15s): build ou ctest lento; veja $RUN/build.txt e $RUN/teste.txt"
            [ -s "$RUN/teste-novo.txt" ] && rel "8t. $modelo: $(head -1 "$RUN/teste-novo.txt" | cut -c1-140)"
            # 8t (M080): o teste novo falha com o patch. O mesmo gerador recebe a saida e o teste, uma vez, e o mesmo
            # teste roda de novo (SNX_TESTADOR_REUSA)
            if grep -q '^FALHOU (o teste novo falha com o patch)' "$RUN/teste.txt"; then
                mv "$RUN/patch.diff" "$RUN/patch-teste-novo-$modelo.diff"
                export SNX_REVISAO=$RUN/teste-novo-revisao.txt
                AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                unset SNX_REVISAO
                if novo patch.diff && git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2> "$RUN/patch-check.txt"; then
                    cp "$RUN/patch.diff" "$RUN/patch-$modelo.diff"; cp "$RUN/patch-reply.md" "$RUN/patch-reply-$modelo.md"
                    : > "$RUN/teste.txt"
                    painel 8 "o build e o ctest com o patch do $modelo, depois do teste novo" "$nger"
                    SNX_TESTADOR_REUSA=1 AUTO_REPLY=$(filtro_do_patch "$RUN/patch.diff") etapa_teste
                    rel "8t. $modelo: teste $(head -1 "$RUN/teste.txt" 2>/dev/null), $(head -1 "$RUN/teste-novo.txt" 2>/dev/null | cut -c1-100)"
                else
                    rel "8t. $modelo: sem patch novo que aplique"
                    printf 'FALHOU (o teste novo falha com o patch)\n' > "$RUN/teste.txt"
                fi
            fi
            # um build que falha num nome que nao existe (THREAD_MAX sem o include, g_thread_stack_mb no lugar de
            # g_settings.thread_stack_mb, 2026-10-31): o mesmo gerador recebe o erro e os nomes da arvore, uma vez
            if grep -q '^FALHOU (o build falhou)' "$RUN/teste.txt" && [ ! -e "$RUN/lab-build-falhou" ] &&
                python3 -I "$HERE/build_names.py" "$RUN/build.txt" "$SRC" > "$RUN/nomes.txt" 2>> "$RUN/nomes.err"; then
                rel "8n. $modelo: nome que nao existe ($(grep -E '^- ' "$RUN/nomes.txt" | cut -d' ' -f2 | tr '\n' ' ')): o gerador escreve de novo"
                nomes8n="$nomes8n$(grep -E '^- ' "$RUN/nomes.txt" | cut -d' ' -f2 | sort -u)"$'\n'
                mv "$RUN/patch.diff" "$RUN/patch-nome-errado-$modelo.diff"
                export SNX_REVISAO=$RUN/nomes.txt
                AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                unset SNX_REVISAO
                if novo patch.diff && git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2> "$RUN/patch-check.txt"; then
                    cp "$RUN/patch.diff" "$RUN/patch-$modelo.diff"; cp "$RUN/patch-reply.md" "$RUN/patch-reply-$modelo.md"
                    : > "$RUN/teste.txt"
                    painel 8 "o build e o ctest com o patch do $modelo, com os nomes da arvore" "$nger"
                    AUTO_REPLY=$(filtro_do_patch "$RUN/patch.diff") etapa_teste
                    rel "8n. $modelo: teste $(head -1 "$RUN/teste.txt" 2>/dev/null)"
                else
                    rel "8n. $modelo: sem patch novo que aplique"
                    printf 'FALHOU (o build falhou)\n' > "$RUN/teste.txt"
                fi
            fi
            if [ -e "$RUN/lab-build-falhou" ]; then
                rel "PAROU: o build do lab falhou numa biblioteca de fora, sem relacao com o patch ($RUN/build.txt)"; exit 1
            fi
            if ! grep -q '^PASSOU' "$RUN/teste.txt" 2>/dev/null; then
                { printf '## %s, %s: o teste falhou (%s)\n' "$(date '+%H:%M')" "$modelo" "$(head -1 "$RUN/teste.txt")"
                  python3 -I "$HERE/onde_patch.py" "$RUN/patch.diff" "$SRC" 2>/dev/null; grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
                continue
            fi
            # 7v final: o revisor confere uma vez o patch.diff que passou no build e no ctest, depois de 8a, 8t e 8n, que
            # podem ter trocado o patch que o 7v de antes viu. Um PROBLEMA nao vai ao jogo
            if [ -n "${VALIDA_OC:-}" ] && [ -z "$feat_file" ] && { [ -z "$cand_file" ] || [ -s "${cand_file%.diff}.plano.json" ]; }; then
                if [ -n "$cand_file" ]; then export SNX_PLANO=${cand_file%.diff}.plano.json; else unset SNX_PLANO; fi
                painel 7 "o revisor (nivel $NIVEL) confere o patch final do $modelo" "$nger"
                [ "$NIVEL" = 2 ] && solta_modelos   # o gerador sai da memoria antes do revisor local (nivel 2 desde 2026-11-15)
                v=$(SNX_NIVEL=$NIVEL python3 -I "$HERE/validate_step.py" patch "$RUN" "$SRC" 2>> "$RUN/valida.err")
                rel "7v final. revisor nivel $NIVEL, patch final do $modelo: $v"
                case $v in PROBLEMA*)
                    rel "8. $modelo: recusado pelo revisor (7v final)"; continue ;;
                esac
            fi
            # passou no ctest: entra na fila ate o jogo dar um veredito (um candidato ja esta nela)
            [ -z "$cand_file" ] && no_jogo="$no_jogo $tentativa"   # as outras respostas dele ficam de fora
            [ -z "$cand_file" ] && cand_file=$(candidato_guarda "$modelo")
            painel 9 "o jogo no $(alvo_nome) com o patch do $modelo: o objetivo mudou?" "$nger"
            rm -f "$RUN/jogo.txt" "$RUN/jogo-sem-log"   # o veredito de um patch de antes nao vale para este
            nojogo_n=$((nojogo_n + 1))
            AUTO_PROBES=$(lista_probes "$cat") etapa_jogo
            resultado=$(cat "$RUN/jogo.txt" 2>/dev/null)
            [ -n "$feat_file" ] && feat_res=$resultado
            rel "9. $modelo: ${resultado:-sem resultado do jogo}"
            # INVALIDA (veredito.py): a run que nao testou o patch para a rodada com o motivo, e o patch fica na fila de
            # candidatos. Em 2026-11-11 quatro runs assim viraram IGUAL, e o historico marcou os lugares como refutados
            case $resultado in INVALIDA*)
                rel "PAROU: a run com o patch de $modelo nao vale: ${resultado#INVALIDA: }"
                exit 1 ;;
            esac
            # M833 (2026-11-11): um patch que so adiciona log vira fato, com as vezes que a linha nova veio no jogo com o
            # patch. Sem isto, o "0 vezes em 379854 pulos" do render.c:3761 sumiu, e a rodada seguinte pediu o mesmo
            # (Fernando, 2026-11-16, revisao das descartadas): quando o log_patch_facts.py da saida, o patch e so
            # diagnostico. Ele nao vira commit (a etapa 10 fica de fora), e vira uma probe nova em probes/
            local fp
            fp=$(python3 -I "$HERE/log_patch_facts.py" "$RUN/patch.diff" "$RUN/jogo-com-patch.log" "$modelo" \
                "$(git -C "$SRC" rev-parse --short=8 HEAD 2>/dev/null)" 2>/dev/null)
            if [ -n "$fp" ]; then
                printf '%s\n' "$fp" >> "$RUN/fatos-patch.txt"; printf '%s\n' "$fp" >> "$RUN/fatos.txt"
                rel "9f. $fp"
                # o patch e so log: ele nao e um fix. Guarda como probe e nao chama a etapa 10
                local probe_nome
                probe_nome=$(printf '%s' "$modelo" | tr -c 'a-game-A-Z0-9' '-' | sed 's/^-*//; s/-*$//')
                [ -z "$probe_nome" ] && probe_nome="probe-$(date +%s)"
                cp "$RUN/patch.diff" "$HERE/probes/${probe_nome}.patch"
                printf '%s\n' "$fp" > "$HERE/probes/${probe_nome}.txt"
                rel "9f. o patch e so log: guardado como probe probes/${probe_nome}.patch, sem commit"
                resultado=""
                continue
            fi
            # as linhas probe: do jogo com o patch viram fatos tambem (probe_facts.py): em 2026-11-11 o present-targets
            # mostrou para onde a cena ia, e as 2 rodadas seguintes nao receberam isso
            fp=$(python3 -I "$HERE/probe_facts.py" "$RUN/jogo-com-patch.log" "$(git -C "$SRC" rev-parse --short=8 HEAD 2>/dev/null)" 2>/dev/null)
            if [ -n "$fp" ]; then
                printf '%s\n' "$fp" >> "$RUN/fatos-patch.txt"; printf '%s\n' "$fp" >> "$RUN/fatos.txt"
                rel "9p. $(printf '%s\n' "$fp" | wc -l | tr -d ' ') resumo(s) de probe viraram fatos: $(printf '%s\n' "$fp" | cut -d' ' -f2 | tr '\n' ' ')"
            fi
            if [ -n "$resultado" ]; then candidato_tira "$cand_file"
            else rel "9. $modelo: sem veredito, o patch fica na fila de candidatos ($(cand_dir))"; fi
            # M113: o jogo com o patch sem log e a mesma causa da etapa 1 sem log (a conexao com o iPhone, ou o log do
            # app), e nao um veredito do patch. Conta como parada: em 2026-11-04, de 20:32 a 21:21, dois patches ficaram
            # sem log, a rodada seguiu, e o teste exploratorio so parou na 3a parada seguida, as 22:15
            if [ -e "$RUN/jogo-sem-log" ]; then
                rel "PAROU: a etapa 9 nao pegou o log do jogo com o patch de $modelo (a conexao com o iPhone, ou o log do app)"
                exit 1
            fi
            {   # o historico que o proximo gerador le (gen_patch.py): o que ja foi tentado e o que o jogo disse. O
                # "where: arquivo:linha, in funcao()" de cada hunk (onde_patch.py): em 2026-10-30 o qwen3.8 achou que
                # os patches refutados eram no svc_signal_addr, e eram no codigo da variavel de condicao
                printf '## %s, %s: %s\n' "$(date '+%H:%M')" "$modelo" "${resultado:-sem resultado}"
                [ -s "$RUN/tela.txt" ] && cat "$RUN/tela.txt"   # as bibliotecas de shader, os pipelines e o brilho da tela
                python3 -I "$HERE/onde_patch.py" "$RUN/patch.diff" "$SRC" 2>/dev/null; grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20
                if [ -s "$RUN/jogo-com-patch.log" ] && grep -q 'probe:' "$RUN/jogo-com-patch.log"; then
                    printf 'What the game saw with this patch (probe lines that changed against the run without it):\n'
                    diff <(grep -oE 'probe: svcGetInfo.*' "$RUN/medicao.log" | sort -u) \
                         <(grep -oE 'probe: svcGetInfo.*' "$RUN/jogo-com-patch.log" | sort -u) | grep '^>' | grep -v RandomEntropy | head -12
                fi
                printf '\n'
            } >> "$RUN/tentativas.txt"
            # a segunda opiniao, de um modelo gratis do opencode (pedido do Fernando, 2026-10-30): o juiz ve so o log.
            # Na mesma noite, o juiz aceitou um patch do game-D que fazia um cabecalho comer a palavra seguinte
            case $resultado in MELHOROU* | MUDOU*)
                local revisao
                painel 10 "3 modelos online gratis revisam o patch do $modelo, cada um sem ver os outros. Se nenhum recusar, vira commit local" "$nger"
                revisao=$(python3 -I "$HERE/review_patch.py" "$RUN" "$SRC" 2>> "$RUN/revisao.err")
                printf '%s\n' "$revisao" > "$RUN/revisao.txt"
                rel "9b. revisao: $revisao"
                case $revisao in
                RECUSA*)
                    { printf '## %s, %s: o revisor recusou: %s\n' "$(date '+%H:%M')" "$modelo" "${revisao#RECUSA: }"
                      python3 -I "$HERE/onde_patch.py" "$RUN/patch.diff" "$SRC" 2>/dev/null; grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
                    resultado=""; continue ;;
                APROVA*) ;;
                *) registra_patch "$modelo" "$resultado (sem revisao)"
                   rel "PAROU: nenhum modelo do opencode revisou o patch de $modelo. Ele esta em PATCHES.md, sem revisao"; exit 1 ;;
                esac
                break ;;
            esac
            resultado=""
        done
        # 7q: 3 geradores locais distintos sem patch e nenhum patch na rodada: a causa e o plano. O planejador revisa o
        # plano com essa nota, e os geradores rodam de novo nesta rodada com o plano revisto (uma vez so)
        if [ "$replano" = 1 ]; then
            replano=2
            { printf 'No generator could follow this plan. The first model of 3 generator families gave no patch for it:'
              for gn in $sem_patch; do printf ' %s' "${MODELOS_NOME[$((gn - 1))]}"; done
              printf '.\nWrite a revised plan that a generator can follow: name the exact places and the exact change.\n'; } > "$RUN/replano.txt"
            rel "7q. $(set -- $sem_patch; echo $#) geradores sem patch e nenhum patch na rodada: o planejador revisa o plano (replano.txt), e as variantes restantes ficam de fora"
            export SNX_REVISAO=$RUN/replano.txt
            AUTO_PICK=1 etapa_plano
            unset SNX_REVISAO
            rel "7q. plano revisto: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])))" "$RUN/plano.json"). Os geradores rodam de novo com ele"
            geradores=$reais sem_patch=""
            nger=$(set -- $geradores; echo $#)
            continue
        fi
        break
        done
        # o estado da feature: feita (MELHOROU ou MUDOU), testada (IGUAL ou PIOROU), ou mais uma vez sem veredito
        # quantos geradores foram configurados e quantos de fato chamados, para a linha PROXIMA
        echo "$(set -- $(geradores_do_nivel); echo $#)" > "$HERE/geradores-configurados.txt"
        if [ -n "${FEAT_ISSUE:-}" ]; then
            python3 -I "$HERE/feature.py" marca "$FEAT_ISSUE" jogo "${feat_res:-sem veredito do jogo: $(tail -1 "$RUN/relatorio.md" | cut -c12-200)}" ||
                rel "feature: o estado da #$FEAT_ISSUE nao foi gravado"
            rel "feature #$FEAT_ISSUE: $(grep -m1 '^- estado:' "$HERE/features/estado/$FEAT_ISSUE.md" 2>/dev/null)"
        fi
        if [ -z "$resultado" ]; then
            # quantos geradores devolveram patch nesta rodada, para a conta de fora do subshell (patches-rodada.txt)
            printf '%s\n' "${patches:-0}" > "$RUN/patches-rodada.txt"
            # a linha PROXIMA conta os geradores que rodaram, e nao os 3 de antes: o nivel 3 tem so o Opus
            # (rodadas-ios/2026-11-05_083819/relatorio.md:18). Os geradores do nivel que nao rodaram vao na linha, com o motivo
            local nrod gfora="" gn2 porque
            nrod=$(set -- $rodaram; echo $#)
            if [ -n "${AUTO_PATCH:-}" ]; then porque="o patch de AUTO_PATCH tomou o lugar dos geradores"
            elif [ -n "${FEAT_DIFF:-}" ]; then porque="a rodada de feature nao chama geradores"
            else porque="a etapa 7 nao os chamou"; fi
            for gn2 in $(geradores_do_nivel); do
                case " $rodaram " in *" $gn2 "*) ;; *) gfora="${gfora:+$gfora, }${MODELOS_NOME[$((gn2 - 1))]}" ;; esac
            done
            [ -n "$gfora" ] && gfora=" Nao rodaram: $gfora ($porque)."
            # Fernando, 2026-10-31: um aviso passa pelos 3 niveis antes de ir para desistidos. Antes ia no nivel 1, o
            # status 3 zerava a contagem, e o opencode e o Claude Code nunca entravam (10 rodadas no nivel 1, 2026-10-31)
            if [ "$obj" = aviso ] && [ "${NIVEL:-1}" -lt 3 ]; then
                if [ "${patches:-0}" -eq 0 ]; then
                    if ! grep -q '[^[:space:]]' "$RUN/alvo.txt" 2>/dev/null; then
                        rel "FIM: nenhum gerador devolveu patch, e o aviso do objetivo e vazio. A rodada nao tem o que corrigir."; exit 1
                    fi
                    rel "PROXIMA: nenhum gerador devolveu patch no nivel ${NIVEL:-1}. Nenhum patch foi testado. A rodada seguinte tenta o mesmo aviso no nivel $(( ${NIVEL:-1} + 1 ))."; exit 4
                fi
                rel "PROXIMA: o(s) $nrod gerador(es) do nivel ${NIVEL:-1} que rodaram ($execs7 chamada(s) na etapa 7, com as variantes de temperatura) nao tiraram o aviso.$gfora A rodada seguinte tenta o mesmo aviso no nivel $(( ${NIVEL:-1} + 1 ))."; exit 4
            fi
            if [ "$obj" = aviso ] && [ -n "$idnow" ] && grep -q '[^[:space:]]' "$RUN/alvo.txt" 2>/dev/null; then
                mkdir -p "$HERE/desistidos"
                printf '# %s, %s, %s de %s geradores\n' "$(date '+%Y-%m-%d %H:%M')" \
                    "$([ "${patches:-0}" -gt 0 ] && echo "com ${patches} patch(es)" || echo "sem patch")" \
                    "$nrod" "$(set -- $(geradores_do_nivel); echo $#)" >> "$DESISTIDOS"
                cat "$RUN/alvo.txt" >> "$DESISTIDOS"
                rel "PROXIMA: o(s) $nrod gerador(es) que rodaram ($execs7 chamada(s) na etapa 7, com as variantes de temperatura) nao tiraram o aviso.$gfora Ele vai para desistidos/$idnow-$TARGET.txt (apague a linha para tentar de novo), e a rodada seguinte parte do aviso seguinte."; exit 3
            fi
            # nenhum patch chegou ao jogo, e os 8n repetem o mesmo nome (rodadas-switch2/2026-11-05_120131/relatorio.md:52):
            # a causa e o plano, nao os geradores. Os nomes vao para o diario da falha (tentativas.txt), e o nivel fica
            # (plano-novo.txt, lido depois da rodada)
            local repetidos
            repetidos=$(printf '%s' "$nomes8n" | grep . | sort | uniq -d | tr '\n' ' ')
            if [ "$obj" = falha ] && [ "$nojogo_n" -eq 0 ] && [ -n "$repetidos" ] &&
                { [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; }; then
                printf -- '- nomes que nao existem na arvore, que o plano desta rodada pediu (o build de mais de um patch falhou neles): %s\n\n' "$repetidos" >> "$RUN/tentativas.txt"
                printf '%s\n' "$repetidos" > "$RUN/plano-novo.txt"
                rel "PROXIMA: plano novo. Nenhum patch chegou ao jogo, e o build de mais de um patch falhou no(s) mesmo(s) nome(s) que nao existe(m) ($repetidos), pela mesma causa do plano. Os nomes vao para o diario da falha, e a rodada seguinte fica no nivel ${NIVEL:-1}."; exit 4
            fi
            if [ -n "${SNX_ATE_CORRIGIR:-}" ]; then
                if [ "$obj" = fps ]; then
                    local fpsb
                    fpsb=$(cat "$RUN/fps-antes.txt" 2>/dev/null)
                    if [ "${nojogo_n:-0}" -eq 0 ]; then
                        rel "PROXIMA: fps da base ${fpsb:-?} fps, nenhum patch para testar. Modo ate corrigir: a rodada seguinte tenta de novo, com estas tentativas no historico."; exit 4
                    fi
                    rel "PROXIMA: fps da base ${fpsb:-?} fps, $nojogo_n patch(es) testado(s) no jogo. Modo ate corrigir: a rodada seguinte tenta de novo, com estas tentativas no historico."; exit 4
                fi
                if [ "$obj" = falha ] && [ -n "${plano_obj:-}" ]; then
                    rel "PROXIMA: o plano tem objecoes nao resolvidas (4v deu PROBLEMA, 4v2: $plano_obj, valida-plan.txt). A falha nao mudou com este plano. Modo ate corrigir: a rodada seguinte pede um plano novo, com estas tentativas no historico."; exit 4
                fi
                rel "PROXIMA: o(s) $nrod gerador(es) que rodaram ($execs7 chamada(s) na etapa 7, com as variantes de temperatura) nao mudaram a falha.$gfora Modo ate corrigir: a rodada seguinte tenta de novo, com estas tentativas no historico."; exit 4
            fi
            # a escala vale tambem fora do modo ate corrigir: os niveis 2 e 3 rodam so quando o de antes falhou
            if [ "${NIVEL:-1}" -lt 3 ]; then
                if [ "$obj" = falha ] && [ -n "${plano_obj:-}" ]; then
                    rel "PROXIMA: o plano tem objecoes nao resolvidas (4v deu PROBLEMA, 4v2: $plano_obj, valida-plan.txt). A falha nao mudou com este plano. A rodada seguinte pede um plano novo, no nivel $(( ${NIVEL:-1} + 1 ))."; exit 4
                fi
                rel "PROXIMA: o(s) $nrod gerador(es) do nivel ${NIVEL:-1} que rodaram ($execs7 chamada(s) na etapa 7, com as variantes de temperatura) nao mudaram a falha.$gfora A rodada seguinte sobe para o nivel $(( ${NIVEL:-1} + 1 ))."; exit 4
            fi
            rel "FIM: nenhum dos 3 geradores mudou a falha. A investigacao e os valores ficam para uma pessoa."; exit 1
        fi
        printf '%s\n' "$RUN" > "$RODADAS/.ultima-aceita"
        registra_patch "$modelo" "$resultado"
        # Fernando, 2026-10-30: a patch that the judge and the opencode reviewer accept becomes a commit on the local
        # branch logcls/aceitos (~/snx-lab/wt-commits), for a PR that he opens with a person. Never a push
        # um candidato da fila (Fernando, 2026-11-07): so MELHOROU vira commit, nunca MUDOU, e a mensagem leva a
        # assinatura do .assin dele (SNX_COMMIT_ASSINATURA). Com MUDOU, o patch vai para $PENDENTES sem o .cmd
        local commit sem_cmd=""
        case ${cand_fila:+c}$resultado in
        cMELHOROU*) commit=$(SNX_COMMIT_ASSINATURA=$cand_assin python3 -I "$HERE/commit_patch.py" "$RUN" "$src0" "$modelo" "$resultado" "$(cat "$RUN/revisao.txt" 2>/dev/null)" "$TARGET" 2>> "$RUN/commit.err") ;;
        c*) commit="PENDENTE: o candidato da fila deu ${resultado%%:*}, e so MELHOROU de um candidato vira commit"; sem_cmd=1 ;;
        *) commit=$(python3 -I "$HERE/commit_patch.py" "$RUN" "$src0" "$modelo" "$resultado" "$(cat "$RUN/revisao.txt" 2>/dev/null)" "$TARGET" 2>> "$RUN/commit.err") ;;
        esac
        rel "10. commit: ${commit:-PENDENTE: commit_patch.py nao respondeu (commit.err)}"
        # um commit PENDENTE (o 1Password travado, 2026-10-31): o patch vai para $PENDENTES, e as passadas seguintes o
        # poem na base depois dos de $ACEITOS_BRANCH. commita-pendentes.sh faz os commits com o Fernando no Mac
        case $commit in COMMIT*) ;; *)
            mkdir -p "$PENDENTES"
            cp "$RUN/patch.diff" "$PENDENTES/$(basename "$RUN").diff"
            [ -n "$sem_cmd" ] ||
                printf '%q ' env SNX_COMMIT_BRANCH="$ACEITOS_BRANCH" SNX_COMMIT_WT="$ACEITOS_WT" SNX_COMMIT_ASSINATURA="$cand_assin" python3 -I "$HERE/commit_patch.py" "$RUN" "$src0" "$modelo" "$resultado" "$(cat "$RUN/revisao.txt" 2>/dev/null)" "$TARGET" > "$PENDENTES/$(basename "$RUN").cmd"
            rel "10. o patch fica em $PENDENTES/$(basename "$RUN").diff: as proximas passadas partem dele" ;;
        esac
        printf -- '- Commit: %s\n' "${commit:-PENDENTE}" >> "$HERE/PATCHES.md"
        case $resultado in
        # no Mac o objetivo e o proximo da lista (falha, aviso, fps): um aviso que sumiu leva ao aviso seguinte. Em
        # 2026-10-30 o game-M parou no FIM depois do ssl:s, e o pedido e seguir ate o jogo rodar limpo
        MELHOROU*) if [ "$TARGET" != ios ] || [ -n "${SNX_EXPLORA:-}" ]; then
                rel "PROXIMA: $resultado com o patch de $modelo. A rodada seguinte parte deste patch."; exit 2
            fi
            rel "FIM: o jogo passou da falha com o patch de $modelo. Revise o patch antes de qualquer commit." ;;
        MUDOU*) rel "PROXIMA: a falha mudou com o patch de $modelo. A rodada seguinte parte deste patch."; exit 2 ;;
        esac
    )
    status=$?
    # no teste exploratorio, um PAROU (a VPN, um modelo que nao respondeu, o iPhone bloqueado) tenta de novo, ate 3
    # seguidos: a passada roda a noite inteira. A 4a parada seguida encerra, porque a causa e fixa
    if [ -n "${SNX_EXPLORA:-}" ] && [ $status -eq 1 ]; then
        paradas=$((${paradas:-0} + 1))
        # 2026-11-07: uma queda do Wi-Fi as 03:16 deu 3 paradas em 20 min, e a passada acabou ate as 09:35. A espera
        # cresce (2, 10 e 30 min), e so a 4a parada seguida encerra
        if [ $paradas -lt 4 ]; then
            local espera=30
            # sem case dentro de $(...): o bash 3.2 do macOS nao le o ")" do padrao ali (syntax error, 2026-11-07)
            [ $paradas -eq 1 ] && espera=2
            [ $paradas -eq 2 ] && espera=10
            aviso "Teste exploratorio: a rodada parou ($paradas seguida(s)). Tento de novo em $espera min."
            sleep $((espera * 60))
            # o app do iPhone pode ser o da etapa 9 de antes (sem o autorun, 2026-11-01 00:46): o da base vai de novo
            if [ "$TARGET" = ios ]; then
                instala_base_ios "$SRC" "$acum" || aviso "O app da base nao instalou de novo ($RODADAS/base-instalada.txt)."
            fi
            status=3
        else
            erro "Teste exploratorio: 4 paradas seguidas. Encerro a passada (veja o relatorio.md da ultima rodada)."
        fi
    else
        paradas=0
    fi
    if [ $status -eq 4 ]; then falhas=$((falhas + 1)); else falhas=0; fi
    RUN=$(ls -1d "$RODADAS"/*/ 2>/dev/null | tail -1); RUN=${RUN%/}
    # M258: o objetivo fps nao tem falha para corrigir, e o modo ate corrigir repetia a mesma rodada sem fim. A conta fica
    # aqui, fora do subshell da rodada: um patch aceito ou outro objetivo a zera
    if [ "$(cat "$RUN/objetivo.txt" 2>/dev/null)" != fps ] || [ $status -eq 2 ]; then fps_sem=0
    elif [ $status -eq 4 ]; then fps_sem=$((fps_sem + 1)); fi
    if [ ! -s "$RUN/objetivo-imagem.txt" ] || [ $status -eq 2 ]; then img_sem=0
    elif [ $status -eq 4 ]; then img_sem=$((img_sem + 1)); fi
    # a mesma falha sem nenhum patch dos geradores (patches-rodada.txt com 0) e com a mesma assinatura do scan.json: a conta
    # sobe. Outro resultado a zera (rodadas-switch2/2026-11-07_015033/relatorio.md:20)
    sig_agora=""
    if [ $status -eq 4 ] && [ "$(cat "$RUN/objetivo.txt" 2>/dev/null)" = falha ] && [ "$(cat "$RUN/patches-rodada.txt" 2>/dev/null)" = 0 ]; then
        sig_agora=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('signature') or '')" "$RUN/scan.json" 2>/dev/null)
    fi
    if [ -n "$sig_agora" ] && [ "$sig_agora" = "$sig_sem" ]; then sem_ger=$((sem_ger + 1))
    elif [ -n "$sig_agora" ]; then sem_ger=1
    else sem_ger=0; fi
    sig_sem=$sig_agora
    # M497 (Fernando, 2026-11-07): a mesma falha em rodadas seguidas sem nenhum patch que chegou ao jogo (sem
    # jogo-com-patch.log), tambem quando os geradores escreveram patches que o revisor, o build ou o 7d recusaram.
    # Em 2026-11-11/12 o game-A no Mac fez 13 rodadas assim numa noite
    local sj=""
    if [ $status -eq 4 ] && [ "$(cat "$RUN/objetivo.txt" 2>/dev/null)" = falha ] && [ ! -s "$RUN/jogo-com-patch.log" ]; then
        sj=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('signature') or '')" "$RUN/scan.json" 2>/dev/null)
    fi
    if [ -n "$sj" ] && [ "$sj" = "$sig_jogo" ]; then sem_jogo=$((sem_jogo + 1)); runs_jogo+=("$RUN")
    elif [ -n "$sj" ]; then sem_jogo=1; runs_jogo=("$RUN")
    else sem_jogo=0; runs_jogo=(); fi
    sig_jogo=$sj
    # Fernando, 2026-11-21: a mesma falha em rodadas seguidas, cada uma com patch no jogo (jogo-com-patch.log) e o veredito
    # IGUAL. Subir de nivel so gastava mais rodadas: 83 dos 116 veredictos de novembro foram IGUAL
    local si=""
    if [ $status -eq 4 ] && [ "$(cat "$RUN/objetivo.txt" 2>/dev/null)" = falha ] && [ -s "$RUN/jogo-com-patch.log" ] &&
        grep -q '^IGUAL' "$RUN/jogo.txt" 2>/dev/null; then
        si=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('signature') or '')" "$RUN/scan.json" 2>/dev/null)
    fi
    if [ -n "$si" ] && [ "$si" = "$sig_igual" ]; then sem_igual=$((sem_igual + 1)); runs_igual+=("$RUN")
    elif [ -n "$si" ]; then sem_igual=1; runs_igual=("$RUN")
    else sem_igual=0; runs_igual=(); fi
    sig_igual=$si
    # a linha PROXIMA: plano novo (plano-novo.txt): a rodada seguinte pede um plano novo no mesmo nivel dos geradores
    # a parada por problema na checagem do plano revisto (checagem-parou.txt, sem gerador) tambem nao sobe o nivel
    [ $status -eq 4 ] && [ -n "$RUN" ] && { [ -s "$RUN/plano-novo.txt" ] || [ -e "$RUN/checagem-parou.txt" ]; } && falhas=$((falhas - 1))
    # uma morte por memoria vai ao nivel 3 (o Opus) em cada rodada sem mudanca (2026-11-04, Fernando: "faca todas as
    # melhorias"): os geradores dos niveis 1 e 2 escrevem patches pequenos, nomes que nao existem e codigo que nao compila,
    # e o jogo precisa de centenas de MiB a menos. Antes era so depois de uma rodada, e a pasta simbolos em RODADAS fazia
    # este teste ler a rodada errada, e nenhuma rodada da noite de 2026-11-04 chegou ao Opus
    if [ $status -eq 4 ] && [ -n "$RUN" ] &&
        grep -qsE '"category": *"(GPU_OOM|KILLED_BY_SYSTEM|HOST_ABORT_OOM_OR_DRIVER)"' "$RUN/analysis.json"; then
        falhas=2   # NIVEL=$((falhas % 3 + 1)) da 3
        info "Morte por memoria: a rodada seguinte usa o nivel 3."
    fi
    diario_junta   # as tentativas desta rodada entram no diario da falha
    # a etapa das melhorias (2026-11-02): o melhorias.py escreve em MELHORIAS.md as melhorias possiveis do pipeline, pelas
    # regras e por um modelo local. O aplica_melhoria.py implementa uma delas. Nunca param a rodada: um erro vira uma linha
    if [ -n "$RUN" ] && [ -d "$RUN" ]; then
        python3 -I "$HERE/melhorias.py" "$RUN" "$HERE/MELHORIAS.md" "$RODADAS" "${TEMPOS0:-}" > "$RUN/melhorias.txt" 2>&1 ||
            rel "melhorias: $(grep -m1 '^melhorias: erro' "$RUN/melhorias.txt" || tail -1 "$RUN/melhorias.txt" | cut -c1-200)"
        [ -s "$RUN/melhorias.txt" ] && ! grep -q '^melhorias: erro' "$RUN/melhorias.txt" &&
            rel "melhorias: $(grep -c '^M[0-9]' "$RUN/melhorias.txt") entrada(s) nova(s) em MELHORIAS.md"

    fi
    # o plano da sessao automatica, parte C (decisao D4, 2026-11-15): no exploratorio, o aplicador roda no fim de cada
    # rodada, no maximo 30 minutos (SNX_MELHORIA_ATE) ou 3 entradas, o que vier antes, num worker de melhorias-paralelo.sh.
    # O commit vai ao main da arvore principal do logcls (a primeira de git worktree list), tambem quando a passada roda de
    # outra worktree. Antes, nenhuma etapa da rodada chamava o aplicador. Um erro vira uma linha, e a rodada segue
    if [ -n "${SNX_EXPLORA:-}" ] && [ -n "$RUN" ] && [ -d "$RUN" ]; then
        local mprinc mfim
        mprinc=$(git -C "$HERE" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
        # --prazo=30: o melhorias-paralelo.sh conta os 30 minutos antes da espera pela maquina livre, e a espera para no prazo
        "${mprinc:-$HERE}/melhorias-paralelo.sh" 1 --cada=3 --todas --prazo=30 > "$RUN/aplicador.txt" 2>&1 < /dev/null || :
        mfim=$(grep -E '^w1 [0-9:]+ (fim|parou):' "$RUN/aplicador.txt" | tail -1 | cut -d' ' -f3-)
        rel "aplicador: $(grep -c ' feita pelo pipeline' "$RUN/aplicador.txt") entrada(s) feita(s), $(printf '%s' "${mfim:-$(tail -1 "$RUN/aplicador.txt")}" | cut -c1-160) (aplicador.txt)"
    fi
    # depois de SNX_FPS_RODADAS (SNX_SEM_PATCH, 5) rodadas de fps seguidas sem patch aceito, a passada deste jogo acaba (status 0), e o
    # testar-macos.sh passa ao jogo seguinte, em vez de outra rodada igual
    # No exploratorio, o fps fica feito e a passada segue para a imagem (status 3)
    if [ $status -eq 4 ] && [ "$fps_sem" -ge "${SNX_FPS_RODADAS:-${SNX_SEM_PATCH:-5}}" ] && [ -n "${SNX_EXPLORA:-}" ]; then
        fps_feito "$gid" "$fps_sem rodadas de fps seguidas sem patch aceito (SNX_FPS_RODADAS, ${SNX_FPS_RODADAS:-${SNX_SEM_PATCH:-5}})"
        # as quedas que ficaram vao para o Fernando decidir (plano explora-60fps, o 3 do "depois")
        rel "fps: $fps_sem rodadas sem patch aceito, e a imagem ja estava feita: a rodada seguinte acaba o jogo. Para o Fernando decidir: $(python3 -I "$HERE/decidir_sem_jogo.py" "$HERE/MELHORIAS.md" --tipo fps "$RUN" 2>&1 | tail -1) em MELHORIAS.md."
        fps_sem=0 status=3
    elif [ $status -eq 4 ] && [ "$fps_sem" -ge "${SNX_FPS_RODADAS:-${SNX_SEM_PATCH:-5}}" ]; then
        rel "FIM: $fps_sem rodadas de fps seguidas sem patch aceito (SNX_FPS_RODADAS, ${SNX_FPS_RODADAS:-${SNX_SEM_PATCH:-5}}). A passada deste jogo acaba, e a passada segue para o jogo seguinte."
        status=0
    fi
    # SNX_SEM_PATCH (5): as rodadas seguidas sem patch aceito antes de a passada desistir de um objetivo e deixar uma
    # entrada em MELHORIAS.md para o Fernando (Fernando, 2026-11-13: 5 rodadas, de modo geral; antes eram 3)
    # o objetivo imagem: SNX_SEM_PATCH rodadas seguidas sem patch aceito, e a cena vai para o Fernando decidir (plano explora-60fps 1.1)
    # no exploratorio (2026-11-18), a imagem fica feita e a passada segue para o fps (status 3), como o fps fazia antes
    if [ $status -eq 4 ] && [ "$img_sem" -ge "${SNX_SEM_PATCH:-5}" ]; then
        local dimg
        dimg=$(python3 -I "$HERE/decidir_sem_jogo.py" "$HERE/MELHORIAS.md" --tipo imagem "$RUN" 2>&1 | tail -1)
        if [ -n "${SNX_EXPLORA:-}" ]; then
            imagem_feito "$gid" "$img_sem rodadas da imagem seguidas sem patch aceito (SNX_SEM_PATCH)"
            rel "imagem: $img_sem rodadas sem patch aceito, a passada segue para o fps. Para o Fernando decidir: $dimg em MELHORIAS.md."
            img_sem=0 status=3
        else
            rel "FIM: $img_sem rodadas da imagem seguidas sem patch aceito. A passada deste jogo acaba. Para o Fernando decidir: $dimg em MELHORIAS.md."
            img_sem=0 status=0
        fi
    fi
    # depois de SNX_SEM_PATCH (5) rodadas seguidas sem patch de nenhum gerador para a mesma falha, a passada deste jogo acaba (status 0),
    # como no fps, em vez de outra rodada igual
    if [ $status -eq 4 ] && [ "$sem_ger" -ge "${SNX_SEM_PATCH:-5}" ]; then
        rel "FIM: $sem_ger rodadas seguidas sem patch de nenhum gerador para a mesma falha ($sig_sem). A passada deste jogo acaba, e a passada segue para o jogo seguinte. Para o Fernando decidir: $(python3 -I "$HERE/decidir_sem_jogo.py" "$HERE/MELHORIAS.md" "$RUN" 2>&1 | tail -1) em MELHORIAS.md."
        status=0
    fi
    if [ $status -eq 4 ] && [ "$sem_jogo" -ge "${SNX_SEM_JOGO:-5}" ]; then
        local dec
        dec=$(python3 -I "$HERE/decidir_sem_jogo.py" "$HERE/MELHORIAS.md" "${runs_jogo[@]}" 2>&1 | tail -1)
        rel "FIM: $sem_jogo rodadas seguidas da mesma falha sem patch testado no jogo ($sig_jogo, M497). A passada deste jogo acaba, e a passada segue para o jogo seguinte. Para o Fernando decidir: $dec em MELHORIAS.md."
        status=0
    fi
    # SNX_SEM_IGUAL (3): a falha fica para uma sessao, com os arquivos dos patches que o jogo refutou (decidir_sem_jogo.py)
    if [ $status -eq 4 ] && [ "$sem_igual" -ge "${SNX_SEM_IGUAL:-3}" ]; then
        local deci
        deci=$(python3 -I "$HERE/decidir_sem_jogo.py" "$HERE/MELHORIAS.md" --tipo igual "${runs_igual[@]}" 2>&1 | tail -1)
        rel "FIM: $sem_igual rodadas seguidas da mesma falha com patch no jogo e veredito IGUAL ($sig_igual, SNX_SEM_IGUAL). A passada deste jogo acaba, e a passada segue para o jogo seguinte. Para uma sessao decidir: $deci em MELHORIAS.md."
        status=0
    fi
    tem relatorio.md && { printf '\n'; cat "$RUN/relatorio.md"; }
    if [ $status -eq 2 ]; then
        # o patch aceito entra na base: wt-acum = main + os patches aceitos, e o proximo gerador le o codigo dela
        cat "$RUN/patch.diff" >> "$acum"
        local acu=$ACUM
        [ -e "$acu/.git" ] || git -C "$src0" worktree add --detach "$acu" "$(git -C "$src0" rev-parse HEAD)" >/dev/null
        git -C "$acu" checkout -q --detach "$(git -C "$src0" rev-parse HEAD)"
        git -C "$acu" checkout -q -- .
        # --recount como o testador: o hunk do ssl:s (2026-10-30) dizia 7 linhas e tinha 6
        git -C "$acu" apply --recount "$acum" || { erro "Os patches aceitos nao aplicam juntos: parei."; break; }
        SRC=$acu
        prox=$RUN/jogo-com-patch.log
        printf -- '- base da proxima rodada: %s (%s)\n' "$acum" "$acu" >> "$RUN/relatorio.md"
    fi
    volta=$((volta + 1))
    unset AUTO_PATCH AUTO_FROM   # so a 1a rodada: as seguintes partem do log com o patch, com geradores
    done
    SRC=$src0
    # status 5: o Ctrl+Esc parou a rodada no fim de uma etapa (lib/historico.sh, painel). A maquina volta como no sair
    if [ $status -eq 5 ]; then
        pesado_solta; solta_modelos; limpa_teste 2>/dev/null || :; devolve_runtime
        info "Parado pelo Ctrl+Esc no fim da etapa: os modelos sairam da memoria, e a $(basename "$TESTE") esta limpa."
    fi
    parar_solta
    pausa
}

# arquivos sugeridos pra cada categoria (ponto de partida, voce pode trocar)
sugestao() {
    case $1 in
    ADDRESS_SPACE_RESERVE_FAILED) echo "src/nx/memory/mem.c" ;;
    GUEST_HEAP_INIT_FAILED) echo "src/nx/hle/svc/svc_mem.c src/nx/memory/mem.c" ;;
    HOST_THREAD_LIMIT) echo "src/nx/hle/kernel/thread.c src/nx/runtime/platform/plat_posix.c" ;;
    JIT_NOT_ENABLED) echo "src/nx/runtime/guest_jit.c" ;;
    CODE_MISSED_BY_RECOMPILER) echo "src/common/cpu/recompiler/llvm/jit_service.c" ;;
    GPU_OOM) echo "src/nx/gpu/vk/cmd.c src/nx/gpu/vk/device.c" ;;
    # o footprint que o iOS conta tem a memoria do guest e a do Metal (2026-11-02)
    KILLED_BY_SYSTEM) echo "src/nx/gpu/vk/memory.c src/nx/memory/mem.c" ;;
    GPU_DRIVER_CRASH) echo "src/nx/gpu/vk/pipeline.c" ;;
    HOST_ABORT_OOM_OR_DRIVER) echo "src/nx/gpu/vk/cmd.c" ;;
    # o crash.c so escreve o relatorio do crash, nunca e a causa: em 2026-10-30 o plano 4b do game-N foi para ele
    GUEST_CRASH) echo "" ;;
    SERVICE_COMMAND_MISSING) echo "src/nx/hle/kernel/ipc.c" ;;
    # M801 (2026-11-11): a cena branca ou preta vem do renderer. Sem dica, o plano do game-B ia para os comandos am/hid
    IMAGE_WRONG) echo "src/nx/gpu/vk/render.c src/nx/gpu/nvn/nvn_draw.c" ;;
    *) echo "" ;;
    esac
}

