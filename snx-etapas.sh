#!/bin/bash
# snx-etapas.sh: assistente interativo das etapas log -> analise -> patch -> teste do ScarletNX.
# Cada rodada fica numa pasta em ~/snx-lab/logcls/rodadas/<data>/. O menu mostra o que a rodada atual ja tem.
# Uso: ~/snx-lab/logcls/snx-etapas.sh   (ou o app "ScarletNX Etapas" em ~/Applications)
set -uo pipefail

# O script inteiro fica dentro de { }: o bash le tudo antes de executar.
# Assim, editar este arquivo com uma rodada aberta nao quebra a rodada.
{

HERE=$(cd "$(dirname "$0")" && pwd)
# 6 jobs de build, nao 10: o build roda com os modelos locais no mesmo Mac de 36 GB (Fernando, 2026-10-30)
JOBS=${JOBS:-6}
. "$HOME/snx-lab/iphone/common.sh"   # SRC, LLVM_MACOS, PATH do cmake e ninja, wait_machine_free, game_id
RODADAS=$HERE/rodadas
TESTE=$HOME/snx-lab/wt-test          # worktree onde o testador aplica o patch e compila
ACUM=$HOME/snx-lab/wt-acum           # main + os patches aceitos (modo automatico)
STATUS=$HERE/testes/status.txt
# Fernando, 2026-10-30: a passada do iPhone roda junto com a do Mac. Ela tem as pastas e as worktrees dela, e a do Mac
# (ou a copia ~/snx-lab/logcls-cap) fica com as de sempre. O wt-gencheck e o do write_probe.py (SNX_GENCHECK)
if [ "${TARGET:-ios}" = ios ]; then
    RODADAS=$HERE/rodadas-ios
    TESTE=$HOME/snx-lab/wt-test-ios
    ACUM=$HOME/snx-lab/wt-acum-ios
    STATUS=$HERE/testes/status-ios.txt
    export SNX_GENCHECK=$HOME/snx-lab/wt-gencheck-ios
fi
# Fernando, 2026-10-31: um jogo de Switch 2 (SNX_SW2=1, que o testar-macos.sh liga para um title ID 04...) usa sempre
# uma branch separada, com switch2 no nome: as rodadas, as worktrees e os patches aceitos (switch2/aceitos em
# wt-commits-switch2) nunca se misturam com os do Switch 1 (logcls/aceitos em wt-commits). O lock e o mesmo do Mac
if [ "${SNX_SW2:-0}" = 1 ]; then
    # a base e a branch switch2/game-B-boot (wt-switch2): a main ainda nao tem o PAuth nem o SNX_ABI 16, e o jogo
    # para no rtld sem eles (2026-10-31). switch2/aceitos parte dela. A meta do fps e SNX_FPS_ALVO, 30 (Fernando, 2026-11-01)
    export SRC=$HOME/snx-lab/wt-switch2
    # o que outros emuladores acharam para o Switch 2 (dicas/switch2.md), como dica e nao como fato: plan.py e
    # gen_patch.py o leem (Fernando, 2026-11-01: "olhar outros projetos no github")
    export SNX_DICAS=${SNX_DICAS:-$HERE/dicas/switch2.md}
    SNX_FPS_ALVO=${SNX_FPS_ALVO:-30}
    RODADAS=$HERE/rodadas-switch2
    TESTE=$HOME/snx-lab/wt-test-switch2
    ACUM=$HOME/snx-lab/wt-acum-switch2
    STATUS=$HERE/testes/status-switch2.txt
    export SNX_COMMIT_BRANCH=${SNX_COMMIT_BRANCH:-switch2/aceitos} SNX_COMMIT_WT=${SNX_COMMIT_WT:-$HOME/snx-lab/wt-commits-switch2}
fi
FEATWT=${TESTE/wt-test/wt-feature}   # a soma dos passos de uma feature (rodada_feature), sem build
# a branch dos patches aceitos e a worktree dela: commit_patch.py le as mesmas variaveis
ACEITOS_BRANCH=${SNX_COMMIT_BRANCH:-logcls/aceitos}
ACEITOS_WT=${SNX_COMMIT_WT:-$HOME/snx-lab/wt-commits}
# branch-alvo-<TARGET>.conf ("BRANCH WORKTREE"): a branch de um workspace do Conductor recebe os commits e e a base das
# passadas (Fernando, 2026-10-31). commit_patch.py le o mesmo arquivo
if [ -z "${SNX_COMMIT_BRANCH:-}" ] && [ -s "$HERE/branch-alvo-${TARGET:-ios}.conf" ]; then
    read -r ACEITOS_BRANCH ACEITOS_WT < "$HERE/branch-alvo-${TARGET:-ios}.conf"
fi
# os patches aceitos com o commit PENDENTE (o 1Password travado), um par .diff e .cmd por rodada, por branch
PENDENTES=$HERE/pendentes/${ACEITOS_BRANCH//\//_}
# pesado.sh (worcester, 2026-10-30): um trabalho pesado por vez no Mac (build, recompilacao, jogo no Mac), para todas
# as passadas. MEU_LOCK e o lock desta passada, para outra_passada_ativa
MEU_LOCK=$HERE/testes/.lock
[ "${TARGET:-ios}" = ios ] && MEU_LOCK=$HERE/testes/.lock-ios
. "$HERE/pesado.sh"
SCAN_BIN=$SRC/build/macos/scarletnx
TOOLS=$SRC   # tools/disasm.py and the macOS build: always wt-main. SRC can become wt-acum (patches accepted before)
# BASE_DIFF: the patches that an earlier automatic round accepted. They go on top of the base in wt-test, so that
# the next round starts from the code that already passed the game
BASE_DIFF=${BASE_DIFF:-}
apply_base() { [ -n "$BASE_DIFF" ] && [ -s "$BASE_DIFF" ] && git -C "$TESTE" apply --recount "$BASE_DIFF"; return 0; }
mkdir -p "$RODADAS"

B=$'\e[1m' D=$'\e[2m' G=$'\e[32m' Y=$'\e[33m' R=$'\e[31m' N=$'\e[0m'
titulo() { printf '\n%s== %s ==%s\n' "$B" "$*" "$N"; }
info() { printf '%s%s%s\n' "$D" "$*" "$N"; }
ok() { printf '%s%s%s\n' "$G" "$*" "$N"; }
aviso() { printf '%s%s%s\n' "$Y" "$*" "$N"; }
erro() { printf '%s%s%s\n' "$R" "$*" "$N"; }

# No modo automatico (AUTO=1, opcao 0 do menu) as perguntas se respondem sozinhas:
#   pergunta: AUTO_REPLY se houver, senao o padrao. sim: "nao" para "Seguir pra etapa..." (o modo automatico chama
#   a proxima etapa), "sim" para o resto. menu: AUTO_PICK (padrao 1). pausa: nao espera.
AUTO=${AUTO:-}
# pergunta "texto" [padrao] -> REPLY
pergunta() {
    local def=${2:-}
    if [ -n "$AUTO" ]; then REPLY=${AUTO_REPLY:-$def}; printf '%s: %s (auto)\n' "$1" "$REPLY"; return 0; fi
    read -r -p "$1${def:+ ${D}[Enter = $def]${N}}: " REPLY
    [ -z "$REPLY" ] && REPLY=$def
    return 0
}
sim() {
    if [ -n "$AUTO" ]; then
        case $1 in Seguir*) printf '%s nao (auto)\n' "$1"; return 1 ;; esac
        printf '%s sim (auto)\n' "$1"; return 0
    fi
    read -r -p "$1 ${D}[S/n]${N}: " REPLY
    case $REPLY in [nN]*) return 1 ;; esac
    return 0
}
# menu "titulo" opcao1 opcao2 ... -> ESCOLHA (numero)
menu() {
    local t=$1 i=1 o
    shift
    printf '%s\n' "$t"
    for o in "$@"; do printf '  %s%d%s) %s\n' "$B" "$i" "$N" "$o"; i=$((i + 1)); done
    if [ -n "$AUTO" ]; then ESCOLHA=${AUTO_PICK:-1}; printf 'Escolha: %s (auto)\n' "$ESCOLHA"; return 0; fi
    while true; do
        read -r -p "Escolha (1-$#): " ESCOLHA
        case $ESCOLHA in '' | *[!0-9]*) ;; *) [ "$ESCOLHA" -ge "${MENU_MIN:-1}" ] && [ "$ESCOLHA" -le $# ] && return 0 ;; esac
        erro "Opcao invalida."
    done
}
# caminho arrastado pro terminal vem com aspas ou barras de escape
limpa_caminho() {
    local p=${1//\\ / }
    p=${p#[\"\']}; p=${p%[\"\']}; p=${p%% }
    printf '%s' "${p/#\~/$HOME}"
}
pausa() { [ -n "$AUTO" ] && return 0; read -r -p "${D}Enter pra voltar ao menu${N} " _; }
# pergunta_jogo -> JOGO, em maiusculas e conferido por game_id antes de qualquer passo longo.
# Em 2026-10-29 um "game-A" em minusculas so falhou no play-ios.sh, depois de 15 minutos de build
# escolhe_jogo -> JOGO (o title ID): um menu com os jogos base da pasta dos NSPs ($GAMES), pelo nome do arquivo.
# Um update (title ID que termina em 800) nao e um jogo: ele entra junto com o base (Fernando, 2026-10-30)
escolhe_jogo() {
    local nomes=() ids=() f n id
    while IFS= read -r f; do
        id=$(basename "$f" | sed -nE 's/.*\[(01[0-9A-Fa-f]{14})\].*/\1/p' | tr a-f A-F)
        case $id in *000) ;; *) continue ;; esac
        case " ${ids[*]:-} " in *" $id "*) continue ;; esac
        n=$(basename "$f" | sed -E 's/ *\[.*//')
        nomes+=("$n"); ids+=("$id")
    done < <(find "$GAMES" -maxdepth 1 \( -iname '*.nsp' -o -iname '*.xci' \) | sort)
    [ ${#ids[@]} -gt 0 ] || { erro "Nenhum NSP ou XCI em $GAMES."; return 1; }
    menu "Qual jogo? (de $GAMES)" "${nomes[@]}" "Voltar"
    [ "$ESCOLHA" -le ${#ids[@]} ] || return 1
    JOGO=${ids[$((ESCOLHA - 1))]}
    info "${nomes[$((ESCOLHA - 1))]}: $JOGO"
}
# escolhe_jogo_sw2 -> JOGO: um menu com os jogos de Switch 2 ja extraidos em $DATA/cache/work/04* (common.sh)
escolhe_jogo_sw2() {
    local nomes=() ids=() id
    for id in $(sw2_ids); do nomes+=("$(sw2_nome "$id")"); ids+=("$id"); done
    [ ${#ids[@]} -gt 0 ] || { erro "Nenhum jogo de Switch 2 extraido em $DATA/cache/work/04*."; return 1; }
    menu "Qual jogo de Switch 2?" "${nomes[@]}" "Voltar"
    [ "$ESCOLHA" -le ${#ids[@]} ] || return 1
    JOGO=${ids[$((ESCOLHA - 1))]}
    info "${nomes[$((ESCOLHA - 1))]}: $JOGO"
}
pergunta_jogo() {
    # sem o modo automatico, a lista da pasta dos NSPs
    if [ -z "$AUTO" ]; then escolhe_jogo; return; fi
    while true; do
        pergunta "Jogo (game-A, AC, game-F, game-H, game-M, game-J, game-E, game-W, game-B ou um title ID)" "${AUTO_JOGO:-game-A}"
        JOGO=$(printf '%s' "$REPLY" | tr '[:lower:]' '[:upper:]')
        (game_id "$JOGO" >/dev/null 2>&1) && return 0
        erro "Jogo desconhecido: $REPLY"
        [ -n "$AUTO" ] && return 1
    done
}

# ---- Ollama: sobe o serve se nao estiver no ar, e derruba na saida so se foi este script que subiu
SUBI_OLLAMA=
ollama_no_ar() { curl -s -o /dev/null http://127.0.0.1:11434/api/version; }
# solta_modelos: os modelos do Ollama saem da memoria. antes_de_pesar O_QUE: solta os modelos, e espera ate 2 min por
# 20% de memoria livre (memory_pressure) antes de um build, uma recompilacao ou o jogo. O Mac tem 36 GB, e um modelo
# sozinho ocupa 23 GB: o jogo ou um build com ele na memoria podem travar o Mac (Fernando, 2026-10-30)
solta_modelos() {
    local mo
    # a outra passada pode estar com um modelo no meio de uma resposta: um stop a interrompe (2026-10-30)
    if outra_passada_ativa; then info "A outra passada esta rodando: os modelos ficam, e espero memoria livre."; return 0; fi
    for mo in $(ollama ps 2>/dev/null | awk 'NR>1 {print $1}'); do ollama stop "$mo" >/dev/null 2>&1 || :; done
}
memoria_livre() { memory_pressure 2>/dev/null | awk -F': ' '/free percentage/ {gsub("%", "", $2); print $2 + 0}'; }
antes_de_pesar() {
    local e0
    e0=$(date +%s)
    # o lock de trabalho pesado, com um limite de seguranca pelo tipo do trabalho (pesado.sh)
    case $1 in "o jogo") pesado_pega "$1 ($TARGET)" 600 ;; "a recompilacao") pesado_pega "$1 ($TARGET)" 3600 ;;
    *) pesado_pega "$1 ($TARGET)" 1800 ;; esac
    solta_modelos
    local t=0 livre
    livre=$(memoria_livre)
    while [ "${livre:-100}" -lt 20 ] && [ $t -lt 120 ]; do
        [ $t -eq 0 ] && info "Memoria livre em ${livre}%: espero ate 2 min antes de $1."
        sleep 10
        t=$((t + 10))
        livre=$(memoria_livre)
    done
    [ "${livre:-100}" -lt 20 ] && aviso "Memoria livre ainda em ${livre}% depois de 2 min: sigo com $1."
    # tempos.tsv:762: a etapa 1 levou 277 s, e a mediana das ultimas 20 e 127 s. A espera do lock e da memoria livre
    # soma em ESPERA_PESADO (a etapa 1 do modo automatico a leva ao relatorio), e uma espera de mais de 60 s vira um aviso
    local e=$(( $(date +%s) - e0 ))
    ESPERA_PESADO=$(( ${ESPERA_PESADO:-0} + e ))
    [ "$e" -gt 60 ] && aviso "Espera de $e s antes de $1 (o lock de pesado.sh ou a memoria livre)."
    return 0
}
precisa_ollama() {
    ollama_no_ar && return 0
    info "Subindo ollama serve..."
    OLLAMA_FLASH_ATTENTION=1 OLLAMA_KV_CACHE_TYPE=q8_0 nohup ollama serve >> "$HOME/lab-ollama/serve.log" 2>&1 &
    SUBI_OLLAMA=$!
    for _ in $(seq 1 30); do ollama_no_ar && return 0; sleep 1; done
    erro "O ollama serve nao subiu. Veja ~/lab-ollama/serve.log"
    return 1
}
# Fernando, 2026-10-30: parar no meio de uma etapa (Ctrl+C, fechar a janela do Dock) devolve a maquina. Os processos
# filhos param (build, jogo, modelo, opencode), os modelos saem da memoria, a wt-test volta ao limpo e o runtime do
# jogo do Mac volta ao de antes. O codigo do jogo com o gancho da 6d volta no inicio da proxima passada (pendencias)
mata_filhos() {
    local f
    for f in $(pgrep -P "$1" 2>/dev/null); do
        mata_filhos "$f"
        kill "$f" 2>/dev/null
    done
}
sair() {
    trap - INT TERM HUP
    if [ -n "${PARANDO:-}" ]; then exit 130; fi
    PARANDO=1
    mata_filhos $$
    pesado_solta
    solta_modelos
    if [ -n "$SUBI_OLLAMA" ]; then kill "$SUBI_OLLAMA" 2>/dev/null && info "ollama serve parado."; fi
    # so quando a passada parou no meio (um sinal): a saida pelo menu deixa a wt-test como esta
    [ "${1:-}" = sinal ] && { limpa_teste 2>/dev/null || :; }
    local gt
    gt=$(cat "$RODADAS/.runtime-trocado" 2>/dev/null)
    if [ -n "$gt" ] && [ -f "$HOME/snx-lab/iphone/runtime-de-antes-$gt" ]; then
        cp -p "$HOME/snx-lab/iphone/runtime-de-antes-$gt" "$DATA/recompiled/$gt/$gt" && rm -f "$RODADAS/.runtime-trocado"
    fi
    [ -e "$RODADAS/.pcs-pendente" ] &&
        aviso "O codigo do jogo ficou com o gancho da etapa 6d. A proxima passada recompila o jogo sem ele antes de comecar."
    [ "${1:-}" = sinal ] || exit 0
    info "Parado: os modelos sairam da memoria, e a wt-test esta limpa."
    exit 130
}
trap 'sair sinal' INT TERM HUP
# pendencias de uma passada que parou no meio: o runtime do jogo do Mac e o codigo do jogo com o gancho da 6d
pendencias() {
    local gt
    gt=$(cat "$RODADAS/.runtime-trocado" 2>/dev/null)
    if [ -n "$gt" ] && [ -f "$HOME/snx-lab/iphone/runtime-de-antes-$gt" ]; then
        cp -p "$HOME/snx-lab/iphone/runtime-de-antes-$gt" "$DATA/recompiled/$gt/$gt" && rm -f "$RODADAS/.runtime-trocado"
    fi
    [ -e "$RODADAS/.pcs-pendente" ] || return 0
    local alvo gp
    read -r alvo gp < "$RODADAS/.pcs-pendente"
    info "A passada de antes parou com o gancho da 6d no codigo de $gp ($alvo): recompilando sem ele..."
    antes_de_pesar "a recompilacao"
    if [ "$alvo" = macos ]; then
        (SRC=$TOOLS nice -n 10 "$HERE/recompila-mac.sh" "$gp") > "$RODADAS/pendencia-pcs.txt" 2>&1 < /dev/null
    else
        { (SRC=$TOOLS nice -n 10 "$HOME/snx-lab/iphone/recompile-ios.sh" "$gp") &&
          { [ "$alvo" != ios ] || "$HOME/snx-lab/iphone/push-game-ios.sh" "$gp" --code-only; }; } > "$RODADAS/pendencia-pcs.txt" 2>&1 < /dev/null
    fi && rm -f "$RODADAS/.pcs-pendente" || aviso "A recompilacao sem o gancho falhou ($RODADAS/pendencia-pcs.txt)."
}

# ---- rodada atual
RUN=$(ls -1d "$RODADAS"/*/ 2>/dev/null | tail -1)
RUN=${RUN%/}
nova_rodada() {
    RUN=$RODADAS/$(date +%Y-%m-%d_%H%M%S)
    mkdir -p "$RUN"
}
tem() { [ -n "$RUN" ] && [ -s "$RUN/$1" ]; }
marca() { if tem "$1"; then printf '%s[feito]%s %s' "$G" "$N" "$2"; else printf '%s[ -- ]%s %s' "$D" "$N" "$2"; fi; }

estado() {
    titulo "ScarletNX Etapas"
    if [ -z "$RUN" ]; then info "Nenhuma rodada ainda. Comece pela etapa 1."; return; fi
    info "Rodada: $RUN"
    if tem jogo.log; then
        # a idade do log: em 2026-10-29 a etapa 1 falhou (iPhone fora do alcance), o menu voltou na rodada antiga e
        # nada mostrava que o log era de horas antes
        local idade=$(( ($(date +%s) - $(stat -f %m "$RUN/jogo.log")) / 60 ))
        if [ "$idade" -ge 30 ]; then
            aviso "Log: $(cat "$RUN/fonte.txt" 2>/dev/null) (pego ha $idade min: e o de uma rodada antiga?)"
        else
            info "Log: $(cat "$RUN/fonte.txt" 2>/dev/null) (pego ha $idade min)"
        fi
    fi
    if tem scan.json; then
        python3 -I -c "
import json,sys
d=json.load(open(sys.argv[1]))
print('Resumo:', d.get('outcome'), '|', d.get('signature') or '-', '|', (d.get('build') or '')[:50])
" "$RUN/scan.json"
    fi
    if tem analysis.json; then
        python3 -I -c "
import json,sys
a=json.load(open(sys.argv[1]))
v=a.get('votes'); print('Analise:', a.get('category'), '| %s de %s modelos' % (a.get('agree','?'), a.get('answered','?')) if v else '', '|', (a.get('next_step') or '')[:90])
" "$RUN/analysis.json"
    fi
    tem teste.txt && info "Teste: $(head -1 "$RUN/teste.txt")"
}

# ---- etapa 1: pegar o log
etapa_log() {
    titulo "Etapa 1: pegar o log"
    menu "De onde vem o log?" \
        "Do iPhone agora (logs-ios.sh: copia pro Mac e APAGA no iPhone)" \
        "Da ultima execucao do play-ios.sh (~/snx-lab/iphone/runs)" \
        "De um arquivo (arraste pro Terminal)" \
        "Voltar"
    local f=
    case $ESCOLHA in
    1)
        pergunta_jogo
        local g=$JOGO id
        id=$(game_id "$g") || return
        sim "O logs-ios.sh apaga os logs no iPhone depois de copiar. Continuar?" || return
        "$HOME/snx-lab/iphone/logs-ios.sh" "$g" ||
            { erro "logs-ios.sh falhou (veja a mensagem acima). Nenhuma rodada nova: o menu continua na anterior."; pausa; return; }
        local d
        d=$(ls -1dt "$HOME/snx-lab/iphone/logs"/*/ 2>/dev/null | head -1)
        f=$(find "${d%/}" -name "$id.log" 2>/dev/null | head -1)
        ;;
    2)
        local d
        # a ultima execucao desta plataforma: runs/ e de todas as passadas. Em 2026-10-30 a passada do iPhone pegou o log
        # de uma execucao no Mac da outra passada (-mac), e a rodada viu "sem falha"
        if [ "$TARGET" = ios ]; then
            d=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1)
        else
            d=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-$RUNSUF/ 2>/dev/null | head -1)
        fi
        f=${d%/}/game.log
        ;;
    3)
        pergunta "Caminho do log"
        f=$(limpa_caminho "$REPLY")
        ;;
    *) return ;;
    esac
    if [ -z "$f" ] || [ ! -s "$f" ]; then erro "Nao achei o log (${f:-nenhum})."; pausa; return; fi
    nova_rodada
    cp "$f" "$RUN/jogo.log"
    printf '%s\n' "$f" > "$RUN/fonte.txt"
    ok "Log copiado pra rodada: $(wc -c < "$RUN/jogo.log" | tr -d ' ') bytes."
    sim "Seguir pra etapa 2 (resumo)?" && etapa_scan
}

# ---- etapa 2: resumo deterministico (scarletnx --scan-log)
etapa_scan() {
    titulo "Etapa 2: resumo do log (--scan-log)"
    tem jogo.log || { aviso "Faca a etapa 1 antes."; pausa; return; }
    [ -x "$SCAN_BIN" ] || { erro "Sem $SCAN_BIN. Rode ~/snx-lab/iphone/install-scarletnx.sh antes."; pausa; return; }
    "$SCAN_BIN" --scan-log "$RUN/jogo.log" > "$RUN/scan.json" 2>/dev/null
    # um travamento (sem frame ate o fim, threads esperando) e falha: o resumo so conhece crash e fatal (2026-11-02)
    local trav
    trav=$(python3 -I "$HERE/travamento.py" "$RUN/scan.json" "$RUN/jogo.log" 2>/dev/null)
    [ -n "$trav" ] && aviso "Travamento: $trav (o scan.json o tem como a falha)"
    # um log que para antes do fim da execucao, sem FATAL, crash nem shutdown: o iOS fechou o app (jetsam, 2026-11-02)
    local morte
    morte=$(python3 -I "$HERE/classify.py" --morte "$RUN/scan.json" "$RUN/jogo.log" "$(dirname "$(cat "$RUN/fonte.txt" 2>/dev/null)")" 2>/dev/null)
    [ -n "$morte" ] && aviso "Morto pelo sistema: $morte (o scan.json o tem como a falha)"
    "$SCAN_BIN" --scan-log "$RUN/jogo.log" --format markdown > "$RUN/scan.md" 2>/dev/null
    tem scan.json || { erro "O --scan-log nao gerou nada."; pausa; return; }
    head -40 "$RUN/scan.md"
    info "(resumo inteiro em $RUN/scan.md)"
    sim "Seguir pra etapa 3 (analista)?" && etapa_analista
}

# ---- etapa 3: analista (todos os modelos leves classificam, e o script compara)
# Pra adicionar um modelo: ponha o nome do Ollama nesta lista, do mais confiavel pro menos (o empate vai pro primeiro).
# granite4:1b in place of qwen3.5-abliterated:4B (2026-11-03, eval.py on the 24 labeled logs): 22/24 in 1.1 s against
# 20/24 in 4.4 s. Its two errors gave GUEST_CRASH for GPU_DRIVER_CRASH
ANALISTAS=(hermes3:8b huihui_ai/qwen3.5-abliterated:9b granite4:1b)
# Fernando, 2026-10-30: cada etapa com IA mostra a mesma lista: os 7 modelos locais, os do opencode (os gratis dele e
# os gratis do OpenRouter) e o Claude Code Opus 5.5. O opencode recebe o prompt sem linhas do log e sem disassembly
# (oc.sem_jogo). No modo automatico, AUTO_MODELO escolhe o modelo, ou o padrao da etapa
MODELOS=(hf.co/HauhauCS/Gemma4-26B-A4B-QAT-Uncensored-HauhauCS-Balanced-MTP:Q4_K_M huihui_ai/qwen3.5-abliterated:27b
    devstral-small-2:24b qwen3.6:35b-a3b-coding qwen3.8:27b gpt-oss:20b qwen3-coder:30b
    opencode/glm-5.3-flash-free opencode/deepseek-v4.1-flash-free opencode/nemotron-3.5-lightning-free
    openrouter/nvidia/nemotron-3-ultra-550b-a55b:free openrouter/thinkingmachines/inkling:free openrouter/openrouter/free
    claude/claude-opus-5-5
    apinex/free/kimi-k3 apinex/free/qwen-3.8-max apinex/free/gpt-6-luna apinex/free/glm-5.3 apinex/free/deepseek-v4.1-flash
    apinex/free/minimax-m3.1-flash moonmath-zro/deepseek-v4.1-flash
    kilo-free/kilo-auto/free ovh-free/Qwen3.5-397B-A17B ovh-free/gpt-oss-120b google/gemini-3.5-flash
    kilo-free/nvidia/nemotron-3-ultra-550b-a55b:free)
MODELOS_NOME=("Gemma4 26B (local)" "qwen3.5 27B (local)" "devstral-small-2 24B (local)" "qwen3.6 35B MoE (local)"
    "qwen3.8 27B (local)" "gpt-oss 20B (local)" "qwen3-coder 30B (local)"
    "opencode glm-5.3-flash (gratis, fora da maquina)" "opencode deepseek-v4.1-flash (gratis, fora da maquina)"
    "opencode nemotron-3.5-lightning (gratis, fora da maquina)" "OpenRouter nemotron-3-ultra-550b (gratis, fora da maquina)"
    "OpenRouter inkling (gratis, fora da maquina)" "OpenRouter free, o roteador escolhe (gratis, fora da maquina)"
    "Claude Code claude-opus-5-5 (fora da maquina)"
    "apinex kimi-k3 (gratis, fora da maquina)" "apinex qwen-3.8-max (gratis, fora da maquina)"
    "apinex gpt-6-luna (gratis, fora da maquina)" "apinex glm-5.3 (gratis, fora da maquina)"
    "apinex deepseek-v4.1-flash (gratis, fora da maquina)" "apinex minimax-m3.1-flash (gratis, fora da maquina)"
    "moonmath-zro deepseek-v4.1-flash (gratis, fora da maquina)"
    "kilo auto, o roteador escolhe (gratis, fora da maquina)" "OVH Qwen3.5-397B (gratis, fora da maquina)"
    "OVH gpt-oss-120b (gratis, fora da maquina)" "Google gemini-3.5-flash (gratis, fora da maquina)"
    "kilo nemotron-3-ultra-550b (gratis, fora da maquina)")
# escolhe_modelo TITULO PADRAO [PRIMEIRA]: MODELO recebe o modelo escolhido. PADRAO e o numero na lista (1 a 14).
# PRIMEIRA e uma opcao a mais no topo (o analista: os 3 leves). Com ela escolhida, MODELO fica vazio
escolhe_modelo() {
    local titulo=$1 padrao=$2 primeira=${3:-} i itens=() base=0
    MODELO=
    if [ -n "$AUTO" ]; then
        if [ -n "$primeira" ] && [ -z "${AUTO_MODELO:-}" ]; then return 0; fi
        MODELO=${AUTO_MODELO:-${MODELOS[$((padrao - 1))]}}; return 0
    fi
    [ -n "$primeira" ] && { itens+=("$primeira"); base=1; }
    for i in "${!MODELOS[@]}"; do
        itens+=("${MODELOS_NOME[$i]}$([ "$((i + 1))" = "$padrao" ] && [ -z "$primeira" ] && printf '  - padrao')")
    done
    menu "$titulo" "${itens[@]}" "Voltar"
    [ "$ESCOLHA" -le $((${#MODELOS[@]} + base)) ] || return 1
    [ "$ESCOLHA" -le "$base" ] && return 0
    MODELO=${MODELOS[$((ESCOLHA - base - 1))]}
}
remoto() { case $1 in claude/* | opencode/* | openrouter/* | apinex/* | moonmath-zro/* | kilo-free/* | ovh-free/* | google/*) return 0 ;; esac; return 1; }
etapa_analista() {
    titulo "Etapa 3: analista (${#ANALISTAS[@]} modelos leves)"
    tem scan.json || { aviso "Faca a etapa 2 antes."; pausa; return; }
    # Fernando, 2026-10-30: cada etapa com IA mostra os modelos locais e o Claude Code Opus 5.5. O opencode fica fora
    # das etapas cujo prompt tem linhas do log ou disassembly (o analista, o planejador e o investigador)
    local lista=("${ANALISTAS[@]}")
    escolhe_modelo "Modelo do analista:" 0 "Os ${#ANALISTAS[@]} leves juntos (${ANALISTAS[*]})  -  padrao" || return
    [ -n "$MODELO" ] && lista=("$MODELO")
    remoto "${lista[0]}" || precisa_ollama || { pausa; return; }
    mkdir -p "$RUN/analistas"
    local m f
    for m in "${lista[@]}"; do
        f=$RUN/analistas/$(printf '%s' "$m" | tr '/:' '__').json
        info "Perguntando ao $m..."
        # um limite por modelo: em 2026-11-03 a etapa 3 levou 324 s, e a mediana das ultimas 20 e 16 s (tempos.tsv:720).
        # Sem resposta no limite, o modelo conta como ERRO e a comparacao segue com os outros
        limite 180 python3 -I "$HERE/classify.py" "$m" "$RUN/scan.json" > "$f" ||
            { [ -s "$f" ] || { printf '{"error": "sem resposta em 180 s (limite)"}\n' > "$f"
                               aviso "O $m nao respondeu em 180 s: sigo sem ele."; }; }
    done
    python3 -I - "$RUN" "${lista[@]}" <<'PY' || { pausa; return; }
import json, os, sys
from collections import Counter
run, models = sys.argv[1], sys.argv[2:]
G, Y, R, B, D, N = "\033[32m", "\033[33m", "\033[31m", "\033[1m", "\033[2m", "\033[0m"
got = []
for m in models:
    d = json.loads(open(os.path.join(run, "analistas", m.replace("/", "_").replace(":", "_") + ".json")).readline())
    got.append((m, d))
ok = [(m, d) for m, d in got if "answer" in d]
if not ok:
    print(R + "Nenhum modelo respondeu." + N); sys.exit(1)
votes = Counter(d["answer"]["category"] for _, d in ok)
top = max(votes.values())
winner = next(d["answer"]["category"] for _, d in ok if votes[d["answer"]["category"]] == top)
for m, d in got:
    name = m.split("/")[-1]
    if "answer" not in d:
        print("%s%-24s%s %sERRO%s %s" % (B, name, N, R, N, d.get("error", "")[:80])); continue
    a = d["answer"]; c = a["category"]
    cor = G if c == winner else Y
    print("%s%-24s%s %s%-30s%s %s%5.1f s%s" % (B, name, N, cor, c, N, D, d["s"], N))
    print("   %s" % a["next_step"][:150])
    if a["evidence"]: print("   %sevidencia: %s%s" % (D, a["evidence"][0][:140], N))
n = len(ok)
falhou = "" if n == len(got) else " (%d de %d responderam)" % (n, len(got))
if top == n:
    print("\n" + G + "Os %d modelos que responderam concordam: %s%s" % (n, winner, falhou) + N)
else:
    print("\n" + Y + "Sem consenso. Maioria: %s (%d de %d)%s. Confira as evidencias acima." % (winner, top, n, falhou) + N)
best = next(d for _, d in ok if d["answer"]["category"] == winner)
res = dict(best["answer"], model=best["model"], seconds=best["s"], votes=dict(votes), agree=top, answered=n)
json.dump(res, open(os.path.join(run, "analysis.json"), "w"), ensure_ascii=False, indent=1)
PY
    sim "Seguir pra etapa 4 (planejador)?" && etapa_plano
}

# ---- etapa 4: planejador (acha no codigo as linhas que imprimem o log, e um modelo escreve o plano)
etapa_plano() {
    [ -z "$AUTO" ] && [ ! -e "$RUN/.historico" ] && { historico; diario_herda; }   # os fatos e o diario tambem no semi-automatico
    titulo "Etapa 4: planejador (onde mexer e o plano)"
    tem analysis.json || { aviso "Faca a etapa 3 antes."; pausa; return; }
    local cat
    cat=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1]))['category'])" "$RUN/analysis.json")
    # notas do teste de 2026-10-29 (um log): Gemma4 7, qwen3.5 6-7, devstral 5, qwen3.6 5, qwen3.8 5, gpt-oss 3, qwen3-coder 3
    # o padrao e o Opus (Fernando, 2026-10-30): no game-A, so ele achou o layout de memoria. O melhor local e o Gemma4
    escolhe_modelo "Modelo do planejador (os criticos continuam locais):" 14 || return
    local m=$MODELO t4 t4p t4f segunda=""
    t4=$(date +%s)
    precisa_ollama || { pausa; return; }
    memoria_nos_fatos
    t4p=$(date +%s)
    info "Procurando no codigo as linhas que imprimem o log, perguntando ao $m e depois ao critico..."
    # shellcheck disable=SC2046
    python3 -I -B "$HERE/plan.py" "$m" "$RUN" "$SRC" $(sugestao "$cat") || { erro "O planejador falhou."; pausa; return; }
    # um lugar fora do codigo que o modelo recebeu: o planejador recebe esse trecho e responde mais uma vez
    # (Fernando, 2026-10-30, como no gerador). So uma vez: SNX_PLAN_EXTRA ja posto quer dizer a segunda resposta
    local fora
    fora=$(python3 -I -c "
import json,re,sys
p=json.load(open(sys.argv[1]))
out=[]
for c in p.get('check') or []:
    m=re.search(r'outside the code that the model received: (\S+):(\d+)-(\d+)',str(c))
    if m: out.append('%s:%d-%d' % (m.group(1), max(1,int(m.group(2))-20), int(m.group(3))+20))
print(' '.join(out[:4]))" "$RUN/plano.json" 2>/dev/null)
    if [ -n "$fora" ] && [ -z "${SNX_PLAN_EXTRA:-}" ]; then
        info "O plano citou codigo fora do que recebeu ($fora): o planejador responde de novo com esse trecho."
        segunda=" (com a segunda resposta, $fora)"
        cp "$RUN/plano.json" "$RUN/plano-1.json"
        SNX_PLAN_EXTRA=$fora python3 -I -B "$HERE/plan.py" "$m" "$RUN" "$SRC" $(sugestao "$cat") ||
            { cp "$RUN/plano-1.json" "$RUN/plano.json"; aviso "A segunda resposta do planejador falhou: fica a primeira."; }
    fi
    # tempos.tsv:840: a etapa 4 levou 201 s, e a mediana das ultimas 20 e 58 s. O tempo antes do planejador (o ollama
    # serve e o memoria.py) e o do plan.py (o planejador, os criticos e a segunda resposta) vao para tempo-plano.txt, e
    # uma etapa de mais de 120 s vira um aviso
    t4f=$(date +%s)
    printf '%s s antes do planejador (precisa_ollama, memoria_nos_fatos), %s s no plan.py com %s%s\n' \
        $((t4p - t4)) $((t4f - t4p)) "$m" "$segunda" > "$RUN/tempo-plano.txt"
    if [ $((t4f - t4)) -gt 120 ]; then
        aviso "A etapa 4 levou $((t4f - t4)) s: $(cat "$RUN/tempo-plano.txt")"
        [ -n "$AUTO" ] && rel "4. etapa lenta, $((t4f - t4)) s: $(cat "$RUN/tempo-plano.txt") (tempo-plano.txt)"
    fi
    python3 -I - "$RUN" <<'PY'
import json, sys, os
run = sys.argv[1]
B, D, G, Y, N = "\033[1m", "\033[2m", "\033[32m", "\033[33m", "\033[0m"
loc = json.load(open(os.path.join(run, "locais.json")))
print(D + "Lugares achados no codigo: %d" % len(loc) + N)
for l in loc[:8]:
    print(D + "  %s:%s  %s" % (l["file"], l.get("line") or "-", l["why"][:90]) + N)
p = json.load(open(os.path.join(run, "plano.json")))
print("\n" + B + "Hipotese:" + N, p["hypothesis"])
print(B + "Evidencias:" + N)
for e in p["evidence"]: print("  - " + e[:160])
print(B + "Onde mexer:" + N)
for x in p["places"]: print("  %s%s:%d-%d%s  %s" % (G, x["file"], x["first"], x["last"], N, x["why"][:120]))
print(B + "Passos:" + N)
for i, s in enumerate(p["steps"], 1): print("  %d. %s" % (i, s))
print(B + "Como verificar:" + N, p["verify"])
if p.get("missing"): print(Y + "Falta: " + p["missing"] + N)
if p.get("check"):
    print("\n" + Y + B + "Checagem automatica: %d problema(s). Confira antes de gerar o patch:" % len(p["check"]) + N)
    for c in p["check"]: print(Y + "  - " + c + N)
else:
    print("\n" + G + "Checagem automatica: evidencias e lugares conferem com o log e o codigo." + N)
PY
    info "(plano em $RUN/plano.json, lugares em $RUN/locais.json)"
    sim "Seguir pra etapa 5 (investigar o codigo do jogo)?" && etapa_investigar
}

# ---- etapa 5: investigador (le o codigo do jogo nas funcoes dos frames, antes de alguem escrever um patch)
etapa_investigar() {
    [ -z "$AUTO" ] && [ ! -e "$RUN/.historico" ] && { historico; diario_herda; }   # os fatos e o diario tambem no semi-automatico
    titulo "Etapa 5: investigador (o que o codigo do jogo confere)"
    tem scan.json || { aviso "Faca a etapa 2 antes."; pausa; return; }
    local id work
    id=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('title_id') or '')" "$RUN/scan.json")
    work="$DATA/cache/work/$id"
    [ -d "$work/exefs" ] || { erro "Sem o jogo extraido em $work. Rode ~/snx-lab/logcls/recompila-mac.sh antes."; pausa; return; }
    escolhe_modelo "Modelo do investigador:" 4 || return
    local m=$MODELO
    remoto "$m" || precisa_ollama || { pausa; return; }
    info "Desmontando as funcoes dos frames e perguntando ao $m..."
    python3 -I -B "$HERE/investigate.py" "$m" "$RUN" "$TOOLS" "$work" || { erro "O investigador falhou."; pausa; return; }
    python3 -I - "$RUN" <<'PY'
import json, os, sys
B, D, Y, G, N = "\033[1m", "\033[2m", "\033[33m", "\033[32m", "\033[0m"
d = json.load(open(os.path.join(sys.argv[1], "investigacao.json")))
print(D + "Funcoes: " + "; ".join(d["functions"]) + N)
print(B + "Condicoes que levam a falha:" + N)
for c in d.get("conditions", []): print("  %s  %s  %s(de: %s)%s" % (c["address"], c["tests"][:90], D, c["value_from"][:50], N))
print(B + "Valores que faltam saber:" + N)
for v in d.get("values_needed", []): print("  - " + v)
print(B + "Como obter:" + N, d.get("how_to_get_them", ""))
print((Y + "Checagem: " + "; ".join(d["check"]) + N) if d.get("check") else (G + "Checagem: os enderecos conferem com o disassembly." + N))
PY
    info "(disassembly em $RUN/disasm.txt)"
    info "A etapa 6 (medir) pega esses valores no iPhone e grava $RUN/valores.txt, que o gerador le."
    info "Sem os valores, o gerador nao grava patch (trava)."
    sim "Seguir pra etapa 6 (medir os valores no iPhone)?" && etapa_medir
}

# ---- o alvo: TARGET=ios (o padrao, o iPhone), TARGET=macos (este Mac) ou TARGET=sim (o simulador de iOS deste Mac)
TARGET=${TARGET:-ios}
RUNSUF=mac; [ "$TARGET" = sim ] && RUNSUF=sim   # o fim do nome das pastas de runs/ de uma execucao neste Mac
# jogar_mac TITLE_ID SEGUNDOS RUNTIME [--k=v...]: roda o jogo neste Mac com o runtime RUNTIME (o build/macos/scarletnx
# do main ou da wt-test) e devolve o runtime de antes no fim. Um codigo de jogo de outro SNX_ABI e recompilado antes
# (recompile-macos.sh). O log vai para uma pasta nova de ~/snx-lab/iphone/runs/<data>-<id>-mac/game.log.
# Sem relacao com desempenho: fps_limit=15, porque o jogo e o LLM local juntos travam o Mac (Fernando, 2026-10-30). O alvo de desempenho roda sem limite, --fps_limit=0 (Fernando, 2026-10-30).
# jogar_local TITLE_ID SEGUNDOS RAIZ [--k=v...]: o jogo neste Mac (TARGET=macos, o runtime RAIZ/build/macos) ou no
# simulador de iOS (TARGET=sim, o app compilado da RAIZ)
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
jogar_sim() {
    local gid=$1 secs=$2 raiz=$3 dir app cont head mo d2 lpid tipo=""
    # com roteiros/<id>.toques, um jogador toca na tela (XCUITest) no simulador do conjunto padrao, sem script= e sem a
    # probe do nome (Fernando, 2026-11-01: "clicar na tela e fazer tudo como se tivesse jogando")
    local toques=$HERE/roteiros/$gid.toques upid="" SIMSET=$SIMSET SIMDEV=$SIMDEV
    [ "${SNX_JOGA:-}" = 0 ] && toques=/nenhum   # o exploratorio sem jogar sozinho: sem os toques do roteiro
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
    if [ -s "$RODADAS/.sim.diff" ] && ! git -C "$WTSIM" apply --recount "$RODADAS/.sim.diff"; then
        erro "O diff de $raiz nao aplica na $WTSIM."; return 1
    fi
    git -C "$WTSIM" apply "$HERE/probes/_autorun-ios.patch" || { erro "O _autorun-ios.patch nao aplica na $WTSIM."; return 1; }
    # as outras probes de lab com "_" (o _vkcaps, 2026-10-31): sem uma delas, a rodada segue
    local pl
    for pl in "$HERE"/probes/_*.patch; do
        case $(basename "$pl") in _autorun-ios.patch) continue ;; esac
        git -C "$WTSIM" apply "$pl" || aviso "$(basename "$pl") nao aplica na $WTSIM: ficou de fora"
    done
    # as probes sempre ligadas tambem no simulador (Fernando, 2026-11-01): o log da etapa 1 ja traz os valores. Nenhuma
    # mensagem delas tem as palavras que o resumo conta como aviso (warning_word do logscan.c), conferido no mesmo dia
    for pl in $(probes_sempre); do
        git -C "$WTSIM" apply "$HERE/probes/$pl.patch" 2>/dev/null || aviso "$pl (sempre ligada) nao aplica na $WTSIM: ficou de fora"
    done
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
    simlab bootstatus "$SIMDEV" -b >/dev/null 2>&1 || { erro "O simulador $SIMDEV nao ligou."; return 1; }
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
    if [ -n "$toques" ]; then
        # os toques no lugar do script=: os inis ficam sem ele
        for sini in "$cont/Documents/recompiled/$gid/$gid.ini" "$cont/Library/scarletnx/config/recompiled/$gid/$gid.ini"; do
            grep -vE '^(script|press_len|swkbd_text)=' "$sini" > "$sini.tmp" && mv "$sini.tmp" "$sini"
        done
        [ "$secs" -lt "${SNX_SIM_TOQUES_SECS:-180}" ] && secs=${SNX_SIM_TOQUES_SECS:-180}
        info "Simulador: os toques de $(basename "$toques") no $SIMDEV, $secs s de jogo"
    elif [ -s "$rot" ]; then
        # o roteiro passa dos 60 s (o game-A-bench vai a 87 s): a execucao dura SNX_SIM_ROTEIRO_SECS, 130 s por padrao
        [ "$secs" -lt "${SNX_SIM_ROTEIRO_SECS:-130}" ] && secs=${SNX_SIM_ROTEIRO_SECS:-130}
        # tipo=: o nome que a probe _lab-type digita na caixa de texto do runtime e confirma, como um jogador (2026-11-01)
        tipo=$(sed -n 's/^tipo=//p' "$rot" | head -1)
        info "Simulador: o roteiro $(basename "$rot") nos dois inis de $gid ($(grep -cE '^[a-z_]+=' "$rot") chaves), $secs s de jogo"
    fi
    for d2 in Documents Library/scarletnx Library/scarletnx/state; do printf '%s' "$gid" > "$cont/$d2/autorun.txt"; done
    # 4. o jogo roda SEGUNDOS, com um print no fim
    antes_de_pesar "o jogo"
    dir=$HOME/snx-lab/iphone/runs/$(date +%Y-%m-%d_%H%M%S)-$gid-sim
    mkdir -p "$dir"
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
    sleep "$secs"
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
jogar_mac() {
    # SNX_TOQUES=1: o botao A (bit 0 da mascara do npad) a cada 3 s, dos 6 s ate 3 s antes do fim. Sem entrada, 60 s
    # mostram so os menus (o game-W e o game-E ficaram limpos ali, 2026-10-30). Cada rodada usa a mesma entrada
    local toques="" t nome="" press=300
    if [ "${SNX_TOQUES:-0}" = 1 ]; then
        for ((t = 6000; t < ${2:-60} * 1000 - 3000; t += 3000)); do toques="${toques:+$toques,}$t:1"; done
    fi
    # SNX_JOGA=1 (o exploratorio jogando sozinho): o roteiro do jogo, os botoes e o nome, como no iPhone (2026-11-02)
    if [ "${SNX_JOGA:-}" = 1 ] && [ -s "$HERE/roteiros/$1.ini" ]; then
        toques=$(grep -m1 '^script=' "$HERE/roteiros/$1.ini" | cut -d= -f2-)
        nome=$(grep -m1 '^tipo=' "$HERE/roteiros/$1.ini" | cut -d= -f2-)
        press=$(grep -m1 '^press=' "$HERE/roteiros/$1.ini" | cut -d= -f2-)
        press=${press:-300}
    fi
    local gid=$1 secs=$2 rt=$3 g dir abi_game abi_src a
    shift 3
    # Switch 2 (Fernando, 2026-10-31): a 15 fps, na menor qualidade (SW2_ARGS de common.sh) e com uma captura por
    # segundo (a cada 15 presents). O objetivo fps (--fps_limit=0) roda com o teto da meta, SNX_FPS_ALVO (30): acima dela
    # nao ha o que medir (Fernando, 2026-11-01)
    if is_sw2 "$gid"; then
        local sw2=() lim=15
        for a in "$@"; do case $a in --fps_limit=0) lim=${SNX_FPS_ALVO:-30} ;; --fps_limit=*) ;; *) sw2+=("$a") ;; esac; done
        # shellcheck disable=SC2086
        set -- ${sw2[@]+"${sw2[@]}"} --fps_limit=$lim $SW2_ARGS --shot_every=15
    fi
    g=$DATA/recompiled/$gid
    if [ ! -x "$g/$gid" ] || [ ! -f "$g/${gid}_code.so" ]; then
        info "Sem o jogo de macOS em $g: recompilando do NSP (de 4 a 60 minutos)..."
        nice -n 10 "$HERE/recompila-mac.sh" "$gid" > "$RODADAS/recompile-$gid.txt" 2>&1 ||
            { erro "A recompilacao falhou ($RODADAS/recompile-$gid.txt)."; return 1; }
    fi
    abi_game=$(head -1 "$g/$gid.abi" 2>/dev/null)
    abi_src=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TOOLS/src/common/cpu/aarch64/cpu.h")
    if [ "$abi_game" != "$abi_src" ]; then
        info "O codigo do jogo e do ABI $abi_game e o runtime e do $abi_src: recompilando (pode demorar)..."
        nice -n 10 "$HERE/recompila-mac.sh" "$gid" > "$RODADAS/recompile-$gid.txt" 2>&1 ||
            { erro "A recompilacao falhou ($RODADAS/recompile-$gid.txt)."; return 1; }
    fi
    dir=$HOME/snx-lab/iphone/runs/$(date +%Y-%m-%d_%H%M%S)-$gid-mac
    mkdir -p "$dir"
    # uma copia so, sobrescrita: uma copia de 88 MB por rodada encheu 4,9 GiB em uma noite (2026-10-30)
    cp -p "$g/$gid" "$HOME/snx-lab/iphone/runtime-de-antes-$gid"
    printf '%s\n' "$gid" > "$RODADAS/.runtime-trocado"   # sair() devolve o runtime de antes se a passada parar aqui
    cp "$rt" "$g/$gid"
    : > "$DATA/state/recompiled/$gid/$gid.log" 2>/dev/null || :
    # os modelos do Ollama saem da memoria antes do jogo: eles ocupam de 12 a 24 GB da memoria unificada, e o
    # orcamento de memoria do runtime pode depender do que o Mac tem livre (2026-10-29, um MapPhysicalMemory com
    # LimitReached no game-A). O jogo roda com a memoria de um uso normal. O Ollama carrega de novo quando precisa
    local mo
    antes_de_pesar "o jogo"
    info "Rodando $gid no Mac por $secs s com $rt..."
    ( cd "$g" && HOME=$LAB_HOME SDL_VULKAN_LIBRARY=$L/lab/mvk-macos/libMoltenVK.dylib DYLD_LIBRARY_PATH=$L/lab/mvk-macos \
        nice -n 10 "./$gid" --seconds="$secs" --shot="$dir/shot" --stats=2 ${toques:+--script="$toques"} ${toques:+--press_len=$press} \
            ${nome:+--swkbd_text="$nome"} "$@" > "$dir/run.log" 2>&1 )
    cp -p "$HOME/snx-lab/iphone/runtime-de-antes-$gid" "$g/$gid"   # o runtime de antes volta sempre
    rm -f "$RODADAS/.runtime-trocado"
    cp "$DATA/state/recompiled/$gid/$gid.log" "$dir/game.log" 2>/dev/null || :
    [ -s "$dir/game.log" ] || cp "$dir/run.log" "$dir/game.log"
    info "Resultado no Mac: $(grep -c . "$dir/game.log") linhas de log (pasta $dir)"
    return 0
}
# o objetivo de uma rodada no Mac, do resumo: falha (o jogo caiu), aviso (o log tem missed ou warnings) ou fps
objetivo() {
    local o
    o=$(python3 -I - "$RUN/scan.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
if d.get("outcome") != "no failure logged":
    print("falha")
else:
    print("aviso?")
PY
)
    # the same list as alvo_aviso, with the warnings given up (desistidos/<id>-<TARGET>.txt) left out
    if [ "$o" = "aviso?" ]; then [ -n "$(alvo_aviso "$RUN/scan.json")" ] && o=aviso || o=fps; fi
    printf '%s\n' "$o"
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
gone = set(cut(l) for l in open(_d)) if _d and os.path.exists(_d) else set()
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
m = [x for x in d.get("missed") or [] if not skip(x) and cut(name(x)) not in gone and keep(name(x))]
w = [x for x in d.get("warnings") or [] if not skip(x) and cut(x.get("message", "")) not in gone and keep(x.get("message", ""))]
if _skipped:
    with open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "avisos-do-device.txt"), "w") as f:
        f.write("\n".join(dict.fromkeys(_skipped)) + "\n")
print(cut(name(m[0])) if m else (cut(w[0].get("message", "")) if w else ""))
PY
}
# o fps medio do log (linhas "perf:" do --stats), ou vazio
fps_do() { grep -aoE 'perf: [0-9.]+' "$1" 2>/dev/null | awk '{s+=$2; n++} END{if(n) printf "%.1f", s/n}'; }

# jogar_com_toques TITLE_ID SEGUNDOS: abre o ScarletNX com JIT e o jogo, sem um toque da pessoa. Numa sessao de UI
# so (o JIT so vale assim): o StikDebug liga o JIT, e o mesmo testSession toca na aba Games e no primeiro jogo da lista.
# Em 2026-10-29 o play-ios.sh deixava o app no Menu, e o autorun nao dispara porque a lista de jogos so carrega em
# Games. As posicoes sao normalizadas, da tela em paisagem (2556x1179), tiradas de um print do app:
#   Games (aba)        0,1405  0,053
#   primeiro jogo      0,25    0,196
# Le o log do jogo a cada 10 s e tira um print a cada 10 s, numa pasta nova de ~/snx-lab/iphone/runs.
TOQUE_GAMES="0.1405|0.053"
TOQUE_JOGO="0.25|0.196"
# ios_fps LIMITE TITLE_ID: o fps_limit do ini do jogo no iPhone. Teste sem relacao com desempenho = 15 (regra do
# Fernando, 2026-10-27: pesa menos e esquenta menos). Guarda uma copia com data do ini de antes
# ios_roteiro ID: o roteiro de roteiros/<id>.ini (script= e tipo=) nos dois inis do jogo no iPhone: script=, press_len
# e swkbd_text no comeco, fora das secoes. Em 2026-11-02 o game-A passou sozinho da criacao do personagem assim ("am: swkbd
# accepted" aos 30 s), sem driver de UI e sem senha. Em 10-31 o swkbd_text estava so no ini de Documents/, e o runtime
# le o de Library/. Sem roteiro, nada muda
ios_roteiro() {
    local id=$1 r=$HERE/roteiros/$1.ini remoto tmp sc nome press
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
        phone_get "$remoto" "$tmp/ini" || : > "$tmp/ini"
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
    local lim=$1 id=$2 remoto tmp ok=""
    tmp=$(mktemp -d)
    mkdir -p "$HOME/snx-lab/iphone/ini-backups"
    # e o settings.ini global, que vence o ini do jogo: em 2026-11-02 ele tinha fps_limit=30, e o do jogo 15
    for remoto in "Library/scarletnx/config/settings.ini" "Library/scarletnx/config/recompiled/$id/$id.ini" "Documents/recompiled/$id/$id.ini"; do
        phone_get "$remoto" "$tmp/ini" || : > "$tmp/ini"
        cp "$tmp/ini" "$HOME/snx-lab/iphone/ini-backups/$(date +%Y-%m-%d_%H%M%S)-$id-${remoto%%/*}.ini"
        if grep -q '^fps_limit=' "$tmp/ini"; then
            sed -i '' "s/^fps_limit=.*/fps_limit=$lim/" "$tmp/ini"
        else
            printf '\n[Performance]\nfps_limit=%s\n' "$lim" >> "$tmp/ini"
        fi
        phone_put "$tmp/ini" "$remoto" && ok="$ok ${remoto%%/*}"
    done
    [ -n "$ok" ] && info "iPhone: fps_limit=$lim no ini de $id ($ok)"
    rm -rf "$tmp"
}

# ios_vpn: o LocalDevVPN ligado, antes do StikDebug (pedido do Fernando, 2026-10-30). Sem a VPN, o StikDebug da
# "Connection Error ... 10.7.0.1 ... Failed to create tunnel", e a rodada nao pega log. A barra de status nao mostra a
# VPN ao teste de UI: o app da VPN mostra "Connected to 10.7.1.1/32" e o botao "Disconnect" quando ela esta ligada.
# Desligada, o passo toca em "Connect" (o tapif compara o rotulo inteiro, nunca toca em "Disconnect") e confere de novo.
# 0 = ligada, 1 = desligada, 2 = o runner de UI nao instala
LDV=com.jkcoxson.LocalDevVPN
ios_vpn() {
    local out t="$HOME/snx-lab/lab/ios-ui/device-test.sh" log="$HOME/snx-lab/lab/ios-ui/device/last.log"
    out=$(UDID=$UDID "$t" "has|$LDV|Connected to|5" 2>&1)
    if grep -qiE 'Unable to Install|profile has expired' "$log" 2>/dev/null; then
        if grep -q 'profile has expired' "$log"; then
            IOS_PAROU="o runner de UI nao instala no iPhone: o perfil de provisionamento expirou (assine o runner de novo)"
        else
            IOS_PAROU="o runner de UI nao instala no iPhone (veja $log)"
        fi
        return 2
    fi
    case $out in *"has Connected to yes"*) return 0 ;; esac
    # o pior Connect das 5 medicoes de 2026-10-30 levou 12 s: 6 s de espera e ate 10 s de checagem
    out=$(UDID=$UDID "$t" "tapif|$LDV|Connect|3;wait|6;has|$LDV|Connected to|10" 2>&1)
    case $out in *"has Connected to yes"*) info "iPhone: o LocalDevVPN estava desligado, e o pipeline o ligou"; return 0 ;; esac
    IOS_PAROU="o LocalDevVPN esta desligado no iPhone, e o toque em Connect nao o ligou. Ligue o LocalDevVPN e rode de novo"
    return 1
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
    limite 60 afcclient $(rede) -u "$UDID" --container "$BUNDLE" -- ls Documents/logs 2>/dev/null | grep -E '^metrickit-[0-9_-]+\.json$' |
        while read -r f; do
            [[ "${f#metrickit-}" > "$desde" ]] || continue
            mkdir -p "$dir/metrickit"
            phone_get "Documents/logs/$f" "$dir/metrickit/$f" || :
        done
    phone_get Documents/logs/scarletnx-error.log "$dir/error.log" || :
    SNX_SIMBOLOS=$RODADAS-simbolos python3 -I "$HERE/sistema_ios.py" "$dir" > "$dir/sistema.txt" 2> "$dir/sistema.err" || :
    [ -s "$dir/sistema.txt" ] && cat "$dir/sistema.txt" >> "$dir/game.log"
    return 0
}
jogar_com_toques() {
    local gid=$1 secs=$2 dir n=0 t0 glog="Library/scarletnx/state/recompiled/$1/$1.log" fim=ran mao=""
    local t_ini
    t_ini=$(date +%s)   # o inicio da espera antes do jogo (espera.txt)
    ios_roteiro "$gid"   # os botoes e o nome do roteiro do jogo, sem driver (2026-11-02)
    ios_fps 10 "$gid"   # 10 fps fora dos testes de desempenho, para gastar menos bateria (Fernando, 2026-11-02)
    # Fernando, 2026-10-30: no modo manual, o script pergunta antes se abre o jogo sozinho ou se a pessoa abre
    if [ -z "$AUTO" ]; then
        menu "Como abrir o jogo no iPhone?" "Sozinho, digitando a senha: o driver de UI toca no StikDebug e no jogo" \
            "Sozinho, sem senha: o link do JIT e o autorun.txt, sem driver de UI" \
            "Eu abro a mao (o script so espera e pega o log)"
        [ "$ESCOLHA" = 2 ] && SNX_IOS_SEM_SENHA=1
        [ "$ESCOLHA" = 3 ] && mao=1
    fi
    # SNX_IOS_SEM_SENHA=1 (Fernando, 2026-10-31): sem o driver de UI, que pede o codigo do iPhone a cada sessao (3 por
    # execucao do jogo). O LocalDevVPN fica sem checagem: sem ele o JIT nao liga, e o log diz isso
    local sem_senha=${SNX_IOS_SEM_SENHA:-}
    [ -n "$mao" ] && sem_senha=""
    if [ -z "$mao" ] && [ -z "$sem_senha" ] && ! ios_vpn; then
        erro "$IOS_PAROU"
        mkdir -p "$HOME/snx-lab/iphone/runs"; printf '%s\n' "$IOS_PAROU" > "$HOME/snx-lab/iphone/runs/.parou"
        return 1
    fi
    rm -f "$HOME/snx-lab/iphone/runs/.parou"
    dir=$HOME/snx-lab/iphone/runs/$(date +%Y-%m-%d_%H%M%S)-$gid
    mkdir -p "$dir/shots"
    # ta: a hora do launch do app, a base do duracao.txt. O t0 vem depois dos toques (ate 120 s do menu), e a folga da
    # morte saia negativa: um log de 72 s numa espera de 41 s (2026-11-03)
    local ui="" ta
    ta=$(date +%s)
    if [ -n "$mao" ]; then
        info "Abra o StikDebug, ligue o JIT do ScarletNX e abra o jogo $gid no iPhone."
        read -r -p "Aperte Enter quando o jogo comecar a abrir: " _
        ta=$(date +%s)
    elif [ -n "$sem_senha" ]; then
        info "Sem senha: o link do JIT abre o ScarletNX pelo StikDebug, e o autorun.txt abre o jogo $gid..."
        local p pid
        for p in 'ScarletNX.app/scarletnx' 'StikDebug.app'; do
            pid=$(limite 30 xcrun devicectl device info processes --device "$UDID" 2>/dev/null | awk -v p="$p" 'tolower($0) ~ tolower(p) {print $1; exit}')
            [ -n "$pid" ] && limite 30 xcrun devicectl device process terminate --device "$UDID" --pid "$pid" >/dev/null 2>&1 || :
        done
        # o log do jogo vazio antes: o laco abaixo le o log do iPhone, e o FATAL de uma execucao antiga parecia novo
        # one line, not an empty file: afcclient did not replace the log with an empty one, and a game that never
        # started left the log of the run before as this run's (2026-11-02, a notice of the setup held the autorun)
        printf 'lab: log cleared before the run %s\n' "$(date +%H:%M:%S)" > "$dir/vazio.log"
        phone_put "$dir/vazio.log" "$glog" 2>/dev/null || :
        # o build de lab abre o jogo de Documents/autorun.txt (probes/_autorun-ios.patch) e apaga o arquivo
        printf '%s\n' "$gid" > "$dir/autorun.txt"
        # a queda de conexao do devicectl (CoreDeviceError 7000, "The connection to the remote device was interrupted",
        # 2026-11-04 15:07) parou a rodada na primeira falha. Agora: 30 s, o iPhone conferido (devicectl-info.txt) e mais
        # 2 tentativas. O .parou leva a ultima linha do erro do devicectl (autorun.err)
        local tent_a erro_a
        for tent_a in 1 2 3; do
            phone_put "$dir/autorun.txt" "Documents/autorun.txt" 2> "$dir/autorun.err" && break
            if [ "$tent_a" -eq 3 ]; then
                erro_a=$(grep -v -E '^[[:space:]-]*$' "$dir/autorun.err" | tail -1 | sed 's/^[[:space:]]*//')
                printf '%s\n' "o autorun.txt nao foi para o iPhone depois de 3 tentativas (o iPhone responde?): ${erro_a:-sem erro do devicectl}" > "$HOME/snx-lab/iphone/runs/.parou"
                return 1
            fi
            aviso "O autorun.txt nao foi para o iPhone (tentativa $tent_a de 3): espero 30 s e confiro o iPhone."
            sleep 30
            limite 30 xcrun devicectl device info details --device "$UDID" >> "$dir/devicectl-info.txt" 2>&1 || :
        done
        # ta de novo: sem isso o duracao.txt conta a espera das tentativas, e a rodada parece uma morte do app
        ta=$(date +%s)
        if [ -n "${SNX_IOS_SEM_JIT:-}" ]; then   # o codigo do jogo esta no app: abre direto, sem o StikDebug
            limite 90 xcrun devicectl device process launch --terminate-existing --device "$UDID" "$BUNDLE" > "$dir/jit.log" 2>&1 || :
        else
        limite 60 xcrun devicectl device process launch --device "$UDID" --payload-url "stikjit://enable-jit?bundle-id=$BUNDLE" "$STIK" \
            > "$dir/jit.log" 2>&1 || :
        fi
    else
    info "Abrindo o StikDebug, ligando o JIT e tocando em Games e no jogo (sem toque seu)..."
    # fecha os dois apps antes, como o play-ios.sh: em 2026-10-29 o StikDebug abriu com a folha "Running
    # universal.js" da sessao anterior por cima, e o botao do JIT ficou coberto
    local p
    for p in 'ScarletNX.app/scarletnx' 'StikDebug.app'; do
        local pid
        pid=$(limite 30 xcrun devicectl device info processes --device "$UDID" 2>/dev/null | awk -v p="$p" 'tolower($0) ~ tolower(p) {print $1; exit}')
        [ -n "$pid" ] && limite 30 xcrun devicectl device process terminate --device "$UDID" --pid "$pid" >/dev/null 2>&1 || :
    done
    # Fernando, 2026-10-31, medido com ~/snx-lab/sw/toques-cronometro.sh (uma captura por segundo): o driver abre o
    # StikDebug sozinho (o passo label), entao o launch pelo devicectl e as esperas de 2 s e 4 s sairam. Depois do toque
    # no JIT, o script espera o menu do ScarletNX aparecer (bege nas capturas), em vez de 10 s fixos: no dia 30 o JIT
    # levou 4 s numa vez e quase 60 s em outra, e os toques de 10 s depois cairam no StikDebug
    UDID=$UDID "$HOME/snx-lab/lab/ios-ui/device-test.sh" "tapif|$STIK|Done|2;label|$STIK|Enable JIT for ScarletNX" \
        > "$dir/ui.log" 2>&1
    # Fernando, 2026-10-30: os piores tempos das 5 medicoes como piso. O menu levou de 4 a 6 s depois do toque no JIT:
    # o script espera 6 s antes da primeira captura, e depois o menu (2 capturas seguidas), por ate 120 s
    sleep 6
    if ! espera_menu "$dir" 120; then
        erro "O menu do ScarletNX nao apareceu em 120 s depois do toque no JIT (as capturas estao em $dir/shots)."
        printf '%s\n' "o menu do ScarletNX nao apareceu depois do JIT" > "$HOME/snx-lab/iphone/runs/.parou"
        return 1
    fi
    UDID=$UDID "$HOME/snx-lab/lab/ios-ui/device-test.sh" \
        "at|$BUNDLE|$TOQUE_GAMES;wait|3;at|$BUNDLE|$TOQUE_JOGO;wait|2;at|$BUNDLE|$TOQUE_JOGO" >> "$dir/ui.log" 2>&1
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
            > >(grep -a --line-buffered -i -E 'memorystatus: .*scarletnx|scarletnx.*(exceeded|jetsam|killing|termination reported|Process exited|exited$)|(ReportSystemMemory|ReportCrash).*scarletnx' |
                grep -a --line-buffered -v -E 'state update|SUPPRESSING|reaper' > "$dir/syslog.txt") &
        slog_pid=$!
    fi
    while [ $(( $(date +%s) - t0 )) -lt $((secs + 15)) ]; do
        sleep 10
        n=$((n + 1))
        limite 60 xcrun devicectl device capture screenshot --device "$UDID" \
            --destination "$dir/shots/$(printf %03d $n)-$(( $(date +%s) - t0 ))s.png" >/dev/null 2>&1 || :
        phone_get "$glog" "$dir/game.log" || continue
        if grep -a -q "FATAL\|Crash (signal" "$dir/game.log"; then fim=crash; break; fi
        # the game writes a line each 5 s at the least (perf:): a log that stays the same at two reads in a row, with
        # no FATAL, is an app that the system closed (2026-11-02: a wait of 15 s more than the run hid it). parado.txt
        # tells classify.py --morte
        u=$(grep -a -o '^\[ *[0-9.]*\]' "$dir/game.log" | tail -1 | tr -d '[] ')
        if [ -n "$u" ] && [ "$u" = "${u_antes:-}" ]; then parado=$((${parado:-0} + 1)); else parado=0; fi
        u_antes=$u
        if [ "$parado" -ge 2 ]; then printf '%s\n' "$u" > "$dir/parado.txt"; fim=parado; break; fi
    done
    # a log that stops is not yet a dead app: on 2026-11-03 the log stopped at 87.8 s, and iOS killed the app 30 s later
    # (exceeded mem limit: ActiveHard 4096 MB). The capture and the JetsamEvent wait until the app is gone, 90 s at most
    # also a run that ends on its time with the log stopped at the last read (2026-11-03 22:54: the log stopped at 84.9 s,
    # the time ended first, and the capture stopped before the kill)
    local morre="" espera_fim=0
    # each run that did not crash waits until the app is gone, 90 s at most, with the capture still on: the kill comes
    # after the log stops, and the log can stop after the run's time (2026-11-04 03:27: the app died after the time of
    # the run, and the capture had stopped). An app gone in the wait is an app that died
    if [ "$fim" != crash ]; then
        local lista vivo=""
        while [ $espera_fim -lt 90 ]; do
            lista=$(limite 30 xcrun devicectl device info processes --device "$UDID" 2>/dev/null)
            [ -n "$lista" ] || { vivo=desconhecido; break; }   # no answer: no death to say
            printf '%s' "$lista" | grep -qi 'scarletnx.app/scarletnx' || { vivo=""; break; }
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
        fi
    fi
    if [ -n "$slog_pid" ]; then
        sleep 3   # the lines of the kill come a moment after the app's end
        kill "$slog_pid" 2>/dev/null; wait "$slog_pid" 2>/dev/null
        k=$(grep -a -i 'memorystatus' "$dir/syslog.txt" | grep -a -i 'scarletnx' | grep -a -i -E 'kill|jetsam|exceeded' | tail -1)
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
                /usr/bin/log show --archive "$arq/a.logarchive" --style compact --predicate 'eventMessage CONTAINS[c] "scarletnx" AND (eventMessage CONTAINS "exceeded mem limit" OR eventMessage CONTAINS "killing_specific_process" OR eventMessage CONTAINS "killed by jetsam" OR eventMessage CONTAINS "termination reported" OR eventMessage CONTAINS "Process exited")' 2> /dev/null |
                    grep -a -E '^[0-9]{4}-' | sed 's/^/[archive] /' >> "$dir/syslog.txt"
                k=$(grep -a -i 'memorystatus' "$dir/syslog.txt" | grep -a -i 'scarletnx' | grep -a -i -E 'kill|jetsam|exceeded' | tail -1)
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
        idevicecrashreport $(rede) -u "$UDID" -k -f JetsamEvent "$jt" >/dev/null 2>&1 || :
        find "$jt" -type f -name 'JetsamEvent-*.ips' -newer "$dir/.inicio" -exec grep -l -a -i 'scarletnx' {} + 2>/dev/null |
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
        if [ -n "$procs" ] && ! printf '%s' "$procs" | grep -qi 'ScarletNX.app/scarletnx'; then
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
    if [ -n "$ui" ]; then
        kill "$ui" 2>/dev/null || :
        wait "$ui" 2>/dev/null || :   # sem a mensagem "Terminated" do bash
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
    fi
    [ -s "$dir/game.log" ] && sistema_da_run "$dir"
    local falta
    falta=$(grep -a -m1 -o 'reached code at [0-9a-f]* that the recompiler missed' "$dir/game.log" 2>/dev/null | awk '{print $4}')
    if [ -n "${SNX_IOS_SEM_JIT:-}" ] && [ -n "$falta" ]; then
        # sem JIT, o codigo que o AOT perdeu para o jogo: o endereco vai para os hints do pacote Mach-O, e o proximo app
        # da base (instala_base_ios, que o exploratorio refaz numa parada) o gera (ios_sem_jit_hints.sh faz o mesmo)
        printf '%s\n' "$falta" >> "$HOME/snx-lab/packs-ios-static/$gid/$gid.hints"
        erro "Sem JIT: o jogo chegou ao codigo $falta, que o AOT nao gerou. Ele entrou nos hints; o proximo app da base o tem."
        printf '%s\n' "faltou o codigo $falta no app sem JIT (agora nos hints)" > "$HOME/snx-lab/iphone/runs/.parou"
        return 1
    fi
    if grep -a -q "only for an attached debugger" "$dir/game.log" 2>/dev/null && [ -z "${SNX_IOS_SEM_JIT:-}" ]; then
        erro "O JIT nao ligou: o LocalDevVPN esta ligado? (pasta $dir)"
        printf '%s\n' "o JIT nao ligou (o LocalDevVPN esta ligado?)" > "$HOME/snx-lab/iphone/runs/.parou"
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
        [ -n "${PROBE_PCS:-}" ] && python3 -I "$HERE/pcs_facts.py" "$RUN/medicao.log" "$PROBE_PCS"
        # as regioes de memoria que o runtime informa ao jogo, com os nomes da Switchbrew (region_facts.py, 2026-10-30)
        python3 -I "$HERE/region_facts.py" "$RUN/medicao.log"
        grep -E 'probe:' "$RUN/medicao.log" | grep -v 'probe: reg x' | grep -v 'probe: at pc' | tail -60
        grep -E 'FATAL|svcBreak' "$RUN/medicao.log" | head -3
    } > "$RUN/valores.txt.novo"
    if ! grep -q 'probe:' "$RUN/valores.txt.novo"; then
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
limpa_teste() { git -C "$TESTE" checkout -q -- . && git -C "$TESTE" clean -fdq -- src tests; }
# aplica_lab TREE PATCH: a lab patch, or the same with less context (-C1) when a new main moved the lines around it.
# On 2026-11-02 two probes fell out of the base in one day (sdl-events, fs-reads) for one changed line next to them
aplica_lab() {
    git -C "$1" apply --recount "$2" 2>/dev/null && return 0
    git -C "$1" apply --recount -C1 "$2" 2>/dev/null && { aviso "$(basename "$2"): aplicou com menos contexto (-C1)"; return 0; }
    return 1
}
probes_sempre() {
    local f n
    for f in "$HERE"/probes/*.patch; do
        n=$(basename "$f" .patch)
        case $n in _* | pcs-at | auto-*) continue ;; esac
        printf '%s\n' "$n"
    done
}
# probes_hash: o hash dos patches que vao no app da base (os _*.patch e as probes_sempre), pelo nome e pelo conteudo.
# instala_base_ios o grava em $RODADAS/.probes-base, e cada rodada depois da 1a o compara (2026-11-02: a rodada 3 nao
# teve a probe nova, porque o app da base era mais velho que ela). So o iPhone guarda um app da base: o simulador aplica
# as probes em cada build (jogar_sim), e o Mac roda a base da wt-main sem probes
probes_hash() {
    local p
    (   cd "$HERE/probes" || exit 1
        { for p in _*.patch; do [ -f "$p" ] && printf '%s\n' "$p"; done
          for p in $(probes_sempre); do printf '%s.patch\n' "$p"; done; } | sort -u | while IFS= read -r p; do shasum -a 256 "$p"; done
    ) | shasum -a 256 | cut -c1-16
}

# ---- etapa 6: medir (um build de lab com um patch de diagnostico, no iPhone, e as linhas "probe:" do log)
# Os patches de diagnostico ficam em $HERE/probes/<nome>.patch, cada um com <nome>.txt dizendo o que registra.
# Um patch de diagnostico so registra valores no log. Nunca e um fix, e nunca entra num commit.
etapa_medir() {
    titulo "Etapa 6: medir os valores que faltam (no iPhone)"
    tem investigacao.json || aviso "Sem investigacao (etapa 5): nao se sabe o que medir."
    local lista=() d
    # os patches com "_" na frente nao sao diagnosticos: vao junto com qualquer um (o _autorun-ios abre o jogo sozinho)
    for d in "$HERE"/probes/*.patch; do
        case $(basename "$d") in _*) continue ;; esac
        [ -f "$d" ] && lista+=("$(basename "$d" .patch)")
    done
    [ ${#lista[@]} -eq 0 ] && { erro "Nenhum patch de diagnostico em $HERE/probes/."; pausa; return; }
    for d in "${lista[@]}"; do info "$d: $(head -1 "$HERE/probes/$d.txt" 2>/dev/null)"; done
    # Fernando, 2026-10-30: duas opcoes depois da lista (o modo automatico escolhe pelo numero da lista, que nao muda):
    # as da categoria da falha juntas, como no modo automatico, e todas juntas. O pcs-at precisa dos enderecos: no menu,
    # eles vem da investigacao (pcs_needed.py), e o jogo e recompilado com o gancho, como na etapa 6d
    local n=${#lista[@]} cat="" probe sel=() AUTO_PROBES=${AUTO_PROBES:-} PROBE_PCS=${PROBE_PCS:-}
    tem analysis.json && cat=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('category') or '')" "$RUN/analysis.json")
    menu "Qual diagnostico?" "${lista[@]}" "Todas as da categoria ${cat:-(sem analise)} juntas, como no modo automatico" \
        "Todas juntas (o pcs-at com os enderecos da investigacao)" "Voltar"
    if [ "$ESCOLHA" -eq $((n + 1)) ] || [ "$ESCOLHA" -eq $((n + 2)) ]; then
        for d in "${lista[@]}"; do
            [ "$d" = pcs-at ] && [ "$ESCOLHA" -eq $((n + 1)) ] && continue
            if [ "$ESCOLHA" -eq $((n + 2)) ] || { [ -n "$cat" ] && grep -q "$cat" "$HERE/probes/$d.txt" 2>/dev/null; }; then sel+=("$d"); fi
        done
        [ ${#sel[@]} -gt 0 ] || { aviso "Nenhum diagnostico cita ${cat:-a categoria}."; pausa; return; }
        probe=${sel[0]}
        AUTO_PROBES="${sel[*]}"
        info "Juntas: ${sel[*]}"
    else
        [ "$ESCOLHA" -le "$n" ] || return
        probe=${lista[$((ESCOLHA - 1))]}
    fi
    # o pcs-at escolhido no menu: os enderecos que a investigacao pede. Sem nenhum, ele sai (nao mediria nada)
    if [ -z "$AUTO" ] && { [ "$probe" = pcs-at ] || [[ " $AUTO_PROBES " == *" pcs-at "* ]]; }; then
        PROBE_PCS=$(python3 -I "$HERE/pcs_needed.py" "$RUN/investigacao.json" 2>/dev/null)
        if [ -n "$PROBE_PCS" ]; then
            info "pcs-at: o jogo e recompilado com o gancho em $PROBE_PCS (de 4 a 60 minutos a mais)"
        else
            aviso "pcs-at: a investigacao nao pede registrador em endereco nenhum. Ele fica de fora."
            AUTO_PROBES=$(printf '%s' "$AUTO_PROBES" | tr ' ' '\n' | grep -vx pcs-at | tr '\n' ' ')
            [ "$probe" = pcs-at ] && { probe=${AUTO_PROBES%% *}; [ -n "$probe" ] || { pausa; return; }; }
        fi
    fi
    local g
    pergunta_jogo
    g=$JOGO
    pergunta "Segundos de jogo" 60
    local secs=$REPLY
    info "Isto aplica $probe na $TESTE, instala no iPhone (cerca de 15 minutos) e roda o jogo por $secs s."
    info "Precisa: iPhone desbloqueado, no Wi-Fi, sem cabo, LocalDevVPN ligado."
    sim "Comecar?" || return
    local base
    base=$(git -C "$SRC" rev-parse HEAD)
    [ -e "$TESTE/.git" ] || git -C "$SRC" worktree add --detach "$TESTE" "$base" >/dev/null ||
        { erro "Nao criei a worktree."; pausa; return; }
    if [ -n "$(git -C "$TESTE" status --porcelain --untracked-files=no)" ]; then
        git -C "$TESTE" diff > "$RUN/wt-test-anterior.diff"
        info "A $TESTE tinha mudancas: guardadas em $RUN/wt-test-anterior.diff."
        limpa_teste
    fi
    git -C "$TESTE" checkout -q --detach "$base"
    apply_base
    # um diagnostico escrito sobre outra base (a branch do Switch 2 mudou o svcGetInfo, 2026-11-01) aplica com uma
    # linha de contexto, onde as linhas vizinhas mudaram: -C1 antes de desistir
    git -C "$TESTE" apply "$HERE/probes/$probe.patch" 2> /dev/null || git -C "$TESTE" apply -C1 "$HERE/probes/$probe.patch" ||
        { erro "O diagnostico nao aplica em ${base:0:8}."; pausa; return; }
    # no modo automatico, os outros diagnosticos da categoria tambem (AUTO_PROBES): juntos mostram mais
    local outro
    for outro in ${AUTO_PROBES:-} $(probes_sempre); do
        case "+$probe+" in *"+$outro+"*) continue ;; esac
        { git -C "$TESTE" apply "$HERE/probes/$outro.patch" 2> /dev/null || git -C "$TESTE" apply -C1 "$HERE/probes/$outro.patch"; } &&
            probe="$probe+$outro" || aviso "$outro nao aplica junto: ficou de fora"
    done
    # o build de lab abre sozinho o jogo do Documents/autorun.txt (o play-ios.sh o envia). Sem isso o main espera um
    # toque no iPhone, e em 2026-10-29 o jogo so abriu depois dos 60 s do play-ios.sh
    local extra
    for extra in "$HERE"/probes/_*.patch; do
        [ -f "$extra" ] || continue
        # so o _autorun e obrigatorio: sem o _vkcaps (2026-10-31), o build segue
        case $(basename "$extra") in
        _autorun*) git -C "$TESTE" apply "$extra" || { limpa_teste; erro "$(basename "$extra") nao aplica em ${base:0:8}."; pausa; return; } ;;
        *) git -C "$TESTE" apply "$extra" || aviso "$(basename "$extra") nao aplica em ${base:0:8}: ficou de fora" ;;
        esac
    done
    # alguns segundos de compilacao antes de 15 minutos de build (check_compile.py)
    if ! python3 -I "$HERE/check_compile.py" "$TESTE"; then
        limpa_teste
        erro "Os patches nao compilam: nada foi instalado."; pausa; return
    fi
    local antes inicio
    antes=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | head -1)
    inicio=$(date +%s)
    if [ "$TARGET" = sim ]; then
        :   # o simulador: o jogar_sim compila o app da wt-test, com o diagnostico
    elif [ "$TARGET" = macos ]; then
        # no Mac: o build de macOS da wt-test com o diagnostico, e o jogo roda com esse runtime (jogar_mac)
        if ! (cd "$TESTE" && antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/macos" && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" >/dev/null &&
            nice -n 10 cmake --build --preset macos --parallel "$JOBS") > "$RUN/build-medir.txt" 2>&1 < /dev/null; then
            erro "O build de macOS com o diagnostico falhou ($RUN/build-medir.txt)."; limpa_teste; pausa; return
        fi
    elif ! { antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/ios"; antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/macos"; instala_app_ios medida; }; then
        erro "A instalacao falhou."; limpa_teste; pausa; return
    fi
    # PROBE_PCS (etapa 6d, Fernando 2026-10-30): o codigo do jogo recompilado pelo recompilador da wt-test, com o gancho
    # do pcs-at.patch antes de cada endereco. Depois da medicao, o codigo volta ao de antes (recompile sem o gancho)
    local gpcs
    gpcs=$(game_id "$g")
    if [ -n "${PROBE_PCS:-}" ]; then
        info "O jogo recompilado com o gancho em $PROBE_PCS (de 4 a 60 minutos)..."
        printf '%s %s\n' "$TARGET" "$gpcs" > "$RODADAS/.pcs-pendente"   # a proxima passada desfaz, se esta parar
        antes_de_pesar "a recompilacao"
        if [ "$TARGET" = macos ]; then
            (SRC=$TESTE SNX_PROBE_PCS=$PROBE_PCS nice -n 10 "$HERE/recompila-mac.sh" "$gpcs") > "$RUN/recompile-pcs.txt" 2>&1 < /dev/null
        else
            { (SRC=$TESTE SNX_PROBE_PCS=$PROBE_PCS nice -n 10 "$HOME/snx-lab/iphone/recompile-ios.sh" "$gpcs") &&
              { [ "$TARGET" != ios ] || "$HOME/snx-lab/iphone/push-game-ios.sh" "$gpcs" --code-only; }; } > "$RUN/recompile-pcs.txt" 2>&1 < /dev/null
        fi || { erro "A recompilacao com o gancho falhou ($RUN/recompile-pcs.txt)."; limpa_teste; pausa; return; }
        grep -q 'SNX_PROBE_PCS has' "$RUN/recompile-pcs.txt" || aviso "O recompilador nao leu o SNX_PROBE_PCS ($RUN/recompile-pcs.txt)."
    fi
    # o log do jogo no iPhone precisa estar vazio: em 2026-10-29 ele tinha o FATAL de uma execucao anterior, e o
    # play-ios.sh leu esse FATAL 10 s depois de abrir o StikDebug, antes de o jogo comecar
    local gid
    gid=$(game_id "$g")
    if [ "$TARGET" = ios ]; then
    info "O log do jogo no iPhone fica vazio antes de rodar (o de antes iria enganar a leitura)."
    sim "Esvaziar Library/scarletnx/state/recompiled/$gid/$gid.log no iPhone?" ||
        { limpa_teste; info "Sem esvaziar, a medicao nao e confiavel. Parei."; pausa; return; }
    local vazio
    vazio=$(mktemp)
    phone_put "$vazio" "Library/scarletnx/state/recompiled/$gid/$gid.log" ||
        { rm -f "$vazio"; limpa_teste; erro "Nao consegui esvaziar o log no iPhone."; pausa; return; }
    rm -f "$vazio"
    # o autorun do build de lab le o autorun.txt da pasta de dados do app. O play-ios.sh o grava em Documents/, a
    # pasta de dados de 10-27. No main de hoje ela e Library/scarletnx (com config/, cache/ e state/): o arquivo vai
    # para as duas, e o jogo abre sozinho (em 2026-10-29 o app ficou na lista de jogos esperando um toque)
    local auto d2
    auto=$(mktemp)
    printf '%s' "$gid" > "$auto"
    for d2 in Library/scarletnx/autorun.txt Library/scarletnx/state/autorun.txt; do phone_put "$auto" "$d2" || :; done
    rm -f "$auto"
    fi   # so no iPhone
    if [ "$TARGET" != ios ]; then
        jogar_local "$gid" "$secs" "$TESTE" --fps_limit=15
    else
        jogar_com_toques "$gid" "$secs"
    fi
    limpa_teste   # o diagnostico sai da worktree: nunca fica para um teste ou um commit
    if [ -n "${PROBE_PCS:-}" ]; then
        info "O codigo do jogo volta ao de antes, sem o gancho..."
        if [ "$TARGET" = macos ]; then
            (SRC=$TOOLS nice -n 10 "$HERE/recompila-mac.sh" "$gpcs") >> "$RUN/recompile-pcs.txt" 2>&1 < /dev/null
        else
            { (SRC=$TOOLS nice -n 10 "$HOME/snx-lab/iphone/recompile-ios.sh" "$gpcs") &&
              { [ "$TARGET" != ios ] || "$HOME/snx-lab/iphone/push-game-ios.sh" "$gpcs" --code-only; }; } >> "$RUN/recompile-pcs.txt" 2>&1 < /dev/null
        fi && rm -f "$RODADAS/.pcs-pendente" ||
            aviso "O codigo do jogo ficou com o gancho: a proxima passada recompila sem ele ($RUN/recompile-pcs.txt)."
    fi
    local depois
    depois=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | head -1)
    if [ -z "$depois" ] || [ "$depois" = "$antes" ]; then
        erro "O play-ios.sh nao fez nenhuma execucao nova em ~/snx-lab/iphone/runs."; pausa; return
    fi
    if [ ! -s "${depois%/}/game.log" ]; then
        # log vazio: o jogo nao abriu. Em 2026-10-29 um aviso do iOS ("Apple Account Sign In Requested") ficou na
        # frente do StikDebug, e o toque do JIT nao aconteceu
        local foto
        foto=$(ls -1 "${depois%/}/shots/"*.png 2>/dev/null | tail -1)
        erro "O jogo nao abriu (o log ficou vazio). Veja o ultimo print: ${foto:-nenhum}"
        info "Causas comuns: um aviso do iOS na frente do StikDebug, o iPhone bloqueado, o LocalDevVPN desligado."
        pausa; return
    fi
    # o log tem de ser desta execucao: a hora dele (a do iPhone, mantida na copia) vem depois do inicio da etapa
    if [ "$(stat -f %m "${depois%/}/game.log")" -lt "$inicio" ]; then
        erro "O log do jogo e de antes desta etapa: o jogo nao rodou com o diagnostico. Rode a etapa de novo."
        pausa; return
    fi
    cp "${depois%/}/game.log" "$RUN/medicao.log"
    valores_da_medicao "$g" "$base" "$probe" || { pausa; return; }
    ok "Valores medidos: $(grep -c 'probe:' "$RUN/valores.txt" | tr -d ' ') linhas em $RUN/valores.txt"
    tail -15 "$RUN/valores.txt"
    info "O gerador (etapa 7) le o valores.txt, e a trava sai."
    sim "Seguir pra etapa 7 (gerar patch)?" && etapa_patch
}

# lista_probes CATEGORIA: os diagnosticos de probes/ cuja descricao cita a categoria
lista_probes() {
    local f out=""
    for f in "$HERE"/probes/*.patch; do
        case $(basename "$f") in _*) continue ;; esac
        grep -q "$1" "${f%.patch}.txt" 2>/dev/null && out="$out $(basename "$f" .patch)"
    done
    printf '%s' "$out"
}

# registra_patch MODELO RESULTADO: cada patch que mudou a falha no jogo vai para $HERE/PATCHES.md (o que foi feito,
# por que, e o que mudou) e para $HERE/aceitos/ (o diff). Nada disso entra no git: a pessoa decide o que vira commit
registra_patch() {
    local modelo=$1 resultado=$2 n copia f
    # o mesmo patch de novo (uma passada nova parte do main sem ele) nao e um patch novo: em 2026-10-30 o ssl:s do
    # game-M entrou duas vezes
    for f in "$HERE"/aceitos/*.diff; do
        [ -f "$f" ] || continue
        if [ "$(grep -E '^[-+][^-+]' "$f")" = "$(grep -E '^[-+][^-+]' "$RUN/patch.diff")" ]; then
            rel "o mesmo patch de $(basename "$f"): nao registro de novo"; return 0
        fi
    done
    n=$(ls "$HERE/aceitos" 2>/dev/null | grep -c '\.diff$')
    copia=$HERE/aceitos/$(date +%Y-%m-%d_%H%M)-$((n + 1)).diff
    cp "$RUN/patch.diff" "$copia"
    {
        printf '\n## %s, patch %d (%s)\n\n' "$(date '+%Y-%m-%d %H:%M')" $((n + 1)) "$modelo"
        printf -- '- Rodada: `%s`\n' "$RUN"
        printf -- '- Falha antes: %s\n' "$(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(d.get('signature') or d.get('outcome'))" "$RUN/scan.json")"
        printf -- '- Resultado no jogo com o patch: %s\n' "$resultado"
        printf -- '- Teste: %s\n' "$(head -1 "$RUN/teste.txt")"
        [ -s "$RUN/ctest-falhas.txt" ] && printf -- '- %s\n' "$(tr '\n' ' ' < "$RUN/ctest-falhas.txt")"
        printf -- '- Arquivos: %s\n' "$(grep -E '^\+\+\+ b/' "$RUN/patch.diff" | sed 's|^+++ b/||' | tr '\n' ' ')"
        printf -- '- Diff: `%s`\n\n' "$copia"
        printf 'O que o gerador explicou (o mecanismo e as suposicoes, como ele escreveu):\n\n'
        sed -n '/^```diff/q;p' "$RUN/patch-reply.md" | head -40 | sed 's/^/> /'
        printf '\n```diff\n'; cat "$RUN/patch.diff"; printf '```\n'
    } >> "$HERE/PATCHES.md"
    rel "registrado em PATCHES.md (patch $((n + 1)))"
}

# ---- etapa 0: tudo automatico. Roda 1 a 9 em sequencia, com os modelos que ganharam nos bancos de teste de
# 2026-10-29, e para sozinho numa trava (sem diagnostico para a categoria, valores que faltam, patch que nao aplica
# ou nao compila, teste que falha). Cada passo vai para relatorio.md da rodada.
rel() { printf -- '- %s %s\n' "$(date +%H:%M:%S)" "$*" >> "$RUN/relatorio.md"; printf '%s== auto: %s ==%s\n' "$B" "$*" "$N"; }
novo() { [ -s "$RUN/$1" ] && [ "$(stat -f %m "$RUN/$1")" -ge "$T0" ]; }
# ---- o painel do modo automatico (Fernando, 2026-10-30): antes de cada etapa, a etapa, o que ela verifica, o que
# falta e a hora prevista do fim da rodada. A previsao e a mediana das ultimas 10 vezes de cada etapa nesta plataforma
# (tempos.tsv: plataforma, etapa, segundos), ou um padrao quando ainda nao ha medida
PAINEL_NOMES=("" "Rodar o jogo e pegar o log" "Resumo do log" "Analista" "Planejador" "Investigador" "Medir"
    "Gerador" "Testador" "Jogo com o patch" "Revisao e commit")
painel_padrao() {   # segundos de uma etapa sem medida
    case $1 in
    1) case $TARGET in macos) echo 150 ;; *) echo 300 ;; esac ;;
    2) echo 10 ;; 3) echo 60 ;; 4) echo 120 ;; 5) echo 180 ;; 6) echo 400 ;; 7) echo 150 ;; 8) echo 180 ;;
    9) case $TARGET in macos) echo 90 ;; *) echo 240 ;; esac ;;
    10) echo 60 ;;
    esac
}
painel_tempo() {   # painel_tempo ETAPA: os segundos previstos
    local t
    t=$(awk -F'\t' -v p="$TARGET" -v e="$1" '$1 == p && $2 == e {print $3}' "$HERE/tempos.tsv" 2>/dev/null | tail -10 |
        sort -n | awk '{v[NR] = $1} END {if (NR) print v[int((NR + 1) / 2)]}')
    printf '%s' "${t:-$(painel_padrao "$1")}"
}
# painel ETAPA "o que verifica" [MODELOS_DEPOIS]: fecha o tempo da etapa anterior e mostra a nova. MODELOS_DEPOIS: os
# geradores que ainda vem depois deste (as etapas 7 a 9 repetem para cada um)
PAINEL_ETAPA="" PAINEL_T=""
painel() {
    pesado_solta   # uma etapa nova: o trabalho pesado da etapa de antes acabou (pesado.sh)
    local e=$1 o_que=${2:-} depois=${3:-} agora fim s f falta="" n i nome
    agora=$(date +%s)
    if [ -n "$PAINEL_ETAPA" ] && [ -n "$PAINEL_T" ]; then
        printf '%s\t%s\t%s\n' "$TARGET" "$PAINEL_ETAPA" $((agora - PAINEL_T)) >> "$HERE/tempos.tsv"
    fi
    PAINEL_ETAPA=$e PAINEL_T=$agora
    [ "$e" = fim ] && return 0
    # o que falta: as etapas depois desta. Com um aviso como objetivo, a 5 e a 6 nao rodam
    s=$(painel_tempo "$e")
    for ((i = e + 1; i <= 10; i++)); do
        if [ "$i" -eq 5 ] || [ "$i" -eq 6 ]; then
            local ob
            ob=$(cat "$RUN/objetivo.txt" 2>/dev/null); [ "$TARGET" = ios ] && ob=falha
            [ "$ob" = falha ] || continue
        fi
        falta="$falta, $i ${PAINEL_NOMES[$i]}"
        s=$((s + $(painel_tempo "$i")))
    done
    # os geradores que ainda faltam: cada um passa pelas etapas 7, 8 e 9
    n=${depois:-0}
    [ "$n" -gt 0 ] && { falta="$falta (e mais $n gerador(es))"
        s=$((s + n * ($(painel_tempo 7) + $(painel_tempo 8) + $(painel_tempo 9)))); }
    fim=$(date -r $((agora + s)) +%H:%M)
    nome=${PAINEL_NOMES[$e]}
    printf '\n%s+-- %s | %s | rodada %s de %s | %s%s\n' "$B" "${AUTO_JOGO:-?}" "$TARGET" "${volta:-?}" "${maxv:-10}" "$(date +%H:%M)" "$N"
    printf '%s|%s Etapa %s de 10: %s\n' "$B" "$N" "$e" "$nome"
    printf '%s|%s Verificando: %s\n' "$B" "$N" "$o_que"
    printf '%s|%s Falta: %s\n' "$B" "$N" "${falta#, }"
    printf '%s|%s Previsto: esta etapa uns %s min. A rodada termina por volta das %s (uns %s min)\n' "$B" "$N" \
        $(( ($(painel_tempo "$e") + 59) / 60 )) "$fim" $(( (s + 59) / 60 ))
    printf '%s+--%s\n' "$B" "$N"
    # a mesma informacao num arquivo, para quem olha de fora (testes/status.txt)
    { printf '%s %s rodada %s: etapa %s (%s): %s. Fim previsto %s\n' "$(date +%H:%M)" "$TARGET" "${volta:-?}" "$e" "$nome" \
        "$o_que" "$fim"; } > "$STATUS" 2>/dev/null || :
}
# historico: as tentativas de uma rodada antiga com a mesma falha, e os fatos que as medicoes de antes provaram
# (fatos.txt). Fernando, 2026-10-30: tambem no modo semi-automatico, antes do planejador, do investigador e do
# gerador, e so com os fatos medidos no commit desta rodada (base8). Precisa de jogo.log e scan.json na rodada
historico() {
    [ -s "$RUN/jogo.log" ] && [ -s "$RUN/scan.json" ] || return 0
    local base8
    base8=$(git -C "$SRC" rev-parse --short=8 HEAD 2>/dev/null)
    local assin velha
    # sem o deslocamento: no Mac o crash do game-A muda de lugar dentro da mesma funcao (2026-10-29)
    assin=$(python3 -I -c "import json,re,sys;print(re.sub(r'\+[0-9a-f]+\b','',json.load(open(sys.argv[1])).get('signature') or ''))" "$RUN/scan.json")
    # e do mesmo jogo: "no failure logged" e a assinatura de todo jogo que nao falha. Em 2026-10-29 o game-E
    # recebeu as tentativas do game-G
    # idnow fica global: o fim da rodada o usa (desistidos/<id>)
    idnow=$(grep -m1 -oE '01[0-9A-F]{11}000' "$RUN/jogo.log" | head -1)   # -o gives each match of the line: a line with the ID two times split the diary path (2026-11-03)
    # e da mesma plataforma: em 2026-10-30 a primeira rodada do simulador recebeu as tentativas do Mac. Uma rodada
    # antiga nao tem plataforma.txt: ela e do Mac ou do iPhone, nunca do simulador
    printf '%s\n' "$TARGET" > "$RUN/plataforma.txt"
    mesma_plat() { [ "$(cat "$1/plataforma.txt" 2>/dev/null)" = "$TARGET" ] || { [ ! -f "$1/plataforma.txt" ] && [ "$TARGET" != sim ]; }; }
    export DESISTIDOS=$HERE/desistidos/$idnow-$TARGET.txt   # por plataforma: um aviso do simulador pode nao existir no Mac
    # sem falha, a assinatura e a mesma em toda rodada: o historico vem so de uma rodada com o mesmo aviso. Em 2026-10-31
    # o tentativas.txt do simulador levava os avisos anteriores, foi de 14 KB a 61 KB, e o gerador local levou 20 min
    local alvo_agora=""
    if [ "$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('outcome'))" "$RUN/scan.json")" = "no failure logged" ]; then
        alvo_agora=$(alvo_aviso "$RUN/scan.json")
    fi
    for velha in $(ls -1dt "$RODADAS"/*/ | sed 1d); do
        velha=${velha%/}
        [ -s "$velha/tentativas.txt" ] && [ -s "$velha/scan.json" ] || continue
        [ "$(grep -m1 -oE '01[0-9A-F]{11}000' "$velha/jogo.log" 2>/dev/null | head -1)" = "$idnow" ] && mesma_plat "$velha" || continue
        if [ -n "$alvo_agora" ]; then
            case $(cat "$velha/alvo.txt" 2>/dev/null) in "$alvo_agora"*) ;; *) continue ;; esac
        fi
        if [ "$(python3 -I -c "import json,re,sys;print(re.sub(r'\+[0-9a-f]+\b','',json.load(open(sys.argv[1])).get('signature') or ''))" "$velha/scan.json")" = "$assin" ]; then
            cp "$velha/tentativas.txt" "$RUN/tentativas.txt"
            # e o que as medicoes de antes provaram: em 2026-10-30 o plano do game-A apontou a memoria da GPU, que 4
            # medicoes ja tinham descartado (0 GPU-owned range no endereco do crash)
            local v
            for v in $(ls -1dt "$RODADAS"/*/ | sed 1d); do
                [ -s "${v}valores.txt" ] && [ "$(grep -m1 -oE '01[0-9A-F]{11}000' "${v}jogo.log" 2>/dev/null | head -1)" = "$idnow" ] && mesma_plat "${v%/}" &&
                # Fernando, 2026-10-30: so os fatos medidos no mesmo commit. O LimitReached do 112db409 sumiu no 254d4cb8
                grep -q -m1 "^# .*, build ${base8} " "${v}valores.txt" &&
                    { grep -hE "probe: (the crash address|page [0-9a-f]+:|svc[A-game-A-z]+ .*-> [1-9a-f])" "${v}valores.txt" \
                        | sed -E 's/^\[[^]]*\] *//; s/[0-9a-f]{7,}/ADDR/g' | head -8
                      # o caminho da etapa 6d fica com os enderecos: o codigo do jogo esta no mesmo lugar em cada rodada
                      grep -hE "^- (the instruction at|these listed addresses never ran)" "${v}valores.txt" | head -6
                      grep -hE "^- [A-game-A-z]+Region(Address|Size) = " "${v}valores.txt" | head -8; }
            done | sort | uniq -c | sort -rn | head -30 > "$RUN/fatos.txt"   # 30: as 8 linhas de regioes, as 6 do caminho e as de probe (12 cortava a alias, 2026-10-30)
            # os fatos que uma pessoa provou a mao (fatos/<id>.txt) vem primeiro: em 2026-10-30 o replano do game-A
            # voltou ao LimitReached, que um teste sem a checagem do orcamento tinha descartado
            [ -s "$HERE/fatos/$idnow.txt" ] && { cat "$HERE/fatos/$idnow.txt"; cat "$RUN/fatos.txt"; } > "$RUN/fatos.tmp" &&
                mv "$RUN/fatos.tmp" "$RUN/fatos.txt"
            [ -s "$RUN/fatos.txt" ] && rel "historico: $(wc -l < "$RUN/fatos.txt" | tr -d ' ') fatos medidos antes (fatos.txt)"
            rel "historico: $(grep -c '^## ' "$RUN/tentativas.txt") tentativas de $(basename "$velha"), com $([ -n "$alvo_agora" ] && echo "o mesmo aviso" || echo "a mesma falha")"
            break
        fi
    done
    # os fatos de uma pessoa (fatos/<id>.txt) entram tambem sem historico: em 2026-10-30 o game-C nao tinha rodada
    # antiga, e o fato do RED de 64 bits nao chegava ao gerador
    if [ -s "$HERE/fatos/$idnow.txt" ] && ! grep -qF "$(head -1 "$HERE/fatos/$idnow.txt")" "$RUN/fatos.txt" 2>/dev/null; then
        # o "|| :": sem fatos.txt o cat falha, e o grupo inteiro falhava, sem o mv (2026-10-30)
        { cat "$HERE/fatos/$idnow.txt"; cat "$RUN/fatos.txt" 2>/dev/null || :; } > "$RUN/fatos.tmp" && mv "$RUN/fatos.tmp" "$RUN/fatos.txt"
    fi
    : > "$RUN/.historico"
}
# ajusta_contexto DIFF SRC: DIFF aplica em SRC com uma linha de contexto (git apply -C1), e nao com o contexto todo.
# Os arquivos que ele muda vao para um repositorio temporario, o patch aplica la com -C1, e o git diff de la vira o
# DIFF, com o contexto de verdade. SRC nao muda. 0 quando reescreveu, 1 quando nem assim aplica
ajusta_contexto() {
    local diff=$1 src=$2 tmp f
    # um diff sem as linhas "diff --git" entre os arquivos: com --recount, o git conta o "--- a/<proximo arquivo>" como
    # uma linha removida do hunk de antes (2026-11-01, o patch do qwen3.8 no am.swipc). Cada "--- a/X" seguido de
    # "+++ b/X" ganha o seu "diff --git a/X b/X"
    if ! grep -q '^diff --git ' "$diff"; then
        python3 -I - "$diff" <<'PY'
import re, sys
p = sys.argv[1]
lines = open(p, encoding="utf-8", errors="replace").read().split("\n")
out = []
for i, l in enumerate(lines):
    m = re.match(r"--- a/(\S+)", l)
    if m and i + 1 < len(lines) and lines[i + 1].startswith("+++ b/"):
        out.append("diff --git a/%s b/%s" % (m.group(1), lines[i + 1][6:].split()[0]))
    out.append(l)
open(p + ".cabecalhos", "w").write("\n".join(out))
PY
        if git -C "$src" apply --check --recount "$diff.cabecalhos" 2> /dev/null; then
            mv "$diff" "$diff.antes-do-ajuste" && mv "$diff.cabecalhos" "$diff"
            return 0
        fi
        rm -f "$diff.cabecalhos"
    fi
    git -C "$src" apply --check --recount -C1 "$diff" 2> /dev/null || return 1
    tmp=$(mktemp -d)
    git -C "$tmp" init -q && git -C "$tmp" config user.email lab@localhost && git -C "$tmp" config user.name lab || { rm -rf "$tmp"; return 1; }
    while IFS= read -r f; do
        [ -f "$src/$f" ] || continue
        mkdir -p "$tmp/$(dirname "$f")" && cp "$src/$f" "$tmp/$f"
    done < <(git -C "$src" apply --numstat --recount -C1 "$diff" 2> /dev/null | cut -f3)
    git -C "$tmp" add -A && git -C "$tmp" commit -q -m base &&
        git -C "$tmp" apply --recount -C1 "$diff" && git -C "$tmp" diff > "$diff.ajustado" &&
        [ -s "$diff.ajustado" ] && git -C "$src" apply --check "$diff.ajustado" 2> /dev/null &&
        mv "$diff" "$diff.antes-do-ajuste" && mv "$diff.ajustado" "$diff"
    local rc=$?
    rm -rf "$tmp" "$diff.ajustado"
    return $rc
}
# ---- o progresso cumulativo de uma falha (Fernando, 2026-11-01: "etapas separadas, com progresso cumulativo")
# assin_de SCAN_JSON: a assinatura da falha sem os deslocamentos (a mesma do historico)
assin_de() {
    python3 -I -c "import json,re,sys;print(re.sub(r'\+[0-9a-f]+\b','',json.load(open(sys.argv[1])).get('signature') or ''))" "$1" 2>/dev/null
}
# o diario de uma falha: progresso/<jogo>-<plataforma>/<assinatura>.md. Cada rodada com essa falha junta nele as suas
# tentativas (o que cada gerador tentou e o que o build, o ctest e o jogo disseram). Ele nunca e sobrescrito, nem
# quando a main muda, e a rodada seguinte o le inteiro como o tentativas.txt (o gen_patch.py manda as ultimas 8)
diario_de() {
    local slug
    slug=$(printf '%s' "$(assin_de "$RUN/scan.json")" | tr -c 'A-game-A-z0-9._-' '_' | cut -c1-80)
    printf '%s/progresso/%s-%s/%s.md' "$HERE" "${idnow:-jogo}" "$TARGET" "${slug:-sem-assinatura}"
}
diario_herda() {
    local d
    d=$(diario_de)
    printf '%s\n' "$d" > "$RUN/.diario"
    [ -s "$d" ] && cp "$d" "$RUN/tentativas.txt" && rel "historico: o diario da falha ($(grep -c '^## ' "$d") tentativas, $(basename "$(dirname "$d")"))"
    stat -f %z "$RUN/tentativas.txt" 2>/dev/null > "$RUN/.herdado" || echo 0 > "$RUN/.herdado"
}
diario_junta() {
    local d h
    [ -s "$RUN/.diario" ] && [ -s "$RUN/tentativas.txt" ] || return 0
    d=$(cat "$RUN/.diario"); h=$(cat "$RUN/.herdado" 2>/dev/null || echo 0)
    mkdir -p "$(dirname "$d")"
    [ "$(stat -f %z "$RUN/tentativas.txt")" -gt "${h:-0}" ] || return 0
    { printf '\n# rodada %s (%s, base %s)\n' "$(basename "$RUN")" "$TARGET" "$(git -C "$SRC" rev-parse --short=8 HEAD 2>/dev/null)"
      tail -c +$((h + 1)) "$RUN/tentativas.txt"; } >> "$d"
}
# a fila de candidatos: um patch que passou no ctest e ainda nao teve veredito do jogo (o pipeline parou entre a etapa
# 8 e a 9, ou o jogo nao abriu). A rodada seguinte com a mesma falha testa a fila no jogo antes de gerar patch novo.
# Em 2026-11-01 o patch do qwen-3.8-max das 00:44 passou no ctest e se perdeu: o app da etapa 9 nao tinha o autorun
cand_dir() { printf '%s/candidatos/%s-%s' "$HERE" "${idnow:-jogo}" "$TARGET"; }
candidato_guarda() {
    local f
    mkdir -p "$(cand_dir)"
    f="$(cand_dir)/$(basename "$RUN")-$1.diff"
    cp "$RUN/patch.diff" "$f" && assin_de "$RUN/scan.json" > "${f%.diff}.assin"
    printf '%s\n' "$f"
}
candidato_tira() { [ -n "${1:-}" ] && rm -f "$1" "${1%.diff}.assin"; return 0; }
candidatos_da_falha() {
    local f a lista=""
    a=$(assin_de "$RUN/scan.json")
    for f in "$(cand_dir)"/*.diff; do
        [ -f "$f" ] && [ "$(cat "${f%.diff}.assin" 2>/dev/null)" = "$a" ] && lista="${lista}c:$f "
    done
    # nenhum da mesma falha: os do mesmo jogo e plataforma. Em 2026-11-02 o mesmo mecanismo (o espaco de enderecos)
    # trocou o fatal por um travamento, e a fila do HOST_ROOM, presa na assinatura do fatal, nao rodou
    if [ -z "$lista" ]; then
        for f in "$(cand_dir)"/*.diff; do [ -f "$f" ] && lista="${lista}c:$f "; done
    fi
    printf '%s' "$lista"
}
# aceitos_diff DIFF SRC: the patches of logcls/aceitos (wt-commits) that main does not have yet, as one diff. Each pass
# starts from the newest main with them on top (Fernando, 2026-10-31): before, a pass started from main alone, and the
# game-A rounds stopped again at the svcBreak that the layout_for patch of 10-30 had fixed. 0 with no patch to give
aceitos_diff() {
    local out=$1 src=$2 c=$ACEITOS_WT mb
    git -C "$c" rev-parse -q --verify "$ACEITOS_BRANCH" > /dev/null 2>&1 || return 1
    mb=$(git -C "$c" merge-base "$ACEITOS_BRANCH" "$(git -C "$src" rev-parse HEAD)" 2>/dev/null) || return 1
    git -C "$c" diff "$mb" "$ACEITOS_BRANCH" -- src tests cmake dist CMakeLists.txt > "$out"
    [ -s "$out" ]
}
# scan_da_base SRC: the log summary of the pass's base, not of main: the base can change the scanner (2026-11-01, the
# shipped shaders that do not translate were in the workspace branch, and the wt-main scarletnx did not see them).
# snx-logscan is 3 C files (src/common/CMakeLists.txt), so it builds in a second. SCAN_BIN becomes a wrapper that takes
# the "--scan-log" of scarletnx. On a failure, SCAN_BIN stays the wt-main one
scan_da_base() {
    local src=$1 out=$RODADAS/.scan f
    mkdir -p "$out"
    for f in logscan_main logscan demangle; do
        clang -std=c99 -O1 -w -I"$src/src" -c "$src/src/common/utilities/$f.c" -o "$out/$f.o" 2>> "$out/build.txt" || return 1
    done
    clang++ "$out"/logscan_main.o "$out"/logscan.o "$out"/demangle.o -o "$out/snx-logscan" 2>> "$out/build.txt" || return 1
    printf '#!/bin/bash\n[ "${1:-}" = --scan-log ] && shift\nexec "%s" "$@"\n' "$out/snx-logscan" > "$out/scan.sh"
    chmod +x "$out/scan.sh"
    SCAN_BIN=$out/scan.sh
}
# pendentes_na_base ACU ACUM: the patches whose commit is PENDENTE ($PENDENTES/*.diff, by round), each one that
# applies on ACU after the others, into ACU and ACUM. 0 when one went in
# scan_da_base SRC: SCAN_BIN from the base of the pass. The summary ran with wt-main's scarletnx, so a fix of logscan.c in
# the base (pendentes/ext-iphone-b7b8b459-logscan.diff, 2026-11-01) never reached it. snx-logscan is 3 files, built in
# seconds. It takes the log with no --scan-log, so a wrapper keeps the calls of the pipeline
scan_da_base() {
    local src=$1 b=$HERE/bin
    [ "$src" = "$TOOLS" ] && return 0
    mkdir -p "$b"
    if /usr/bin/clang -std=c99 -O2 -I"$src/src" -I"$TOOLS/build/macos/src/common/a64dec" -I"$HOME/snx-lab/cpm-cache/yyjson/4aac/src" \
        "$src/src/common/utilities/logscan_main.c" "$src/src/common/utilities/logscan.c" "$src/src/common/utilities/demangle.c" \
        -lc++ -o "$b/snx-logscan-base" > "$RODADAS/scan-base.txt" 2>&1; then
        printf '#!/bin/bash\n# scarletnx --scan-log LOG [...] as snx-logscan LOG [...]: the scan of the base (scan_da_base)\n[ "$1" = --scan-log ] && shift\nexec "%s" "$@"\n' "$b/snx-logscan-base" > "$b/scan-base"
        chmod +x "$b/scan-base"
        SCAN_BIN=$b/scan-base
        info "Base: o resumo do log usa o snx-logscan da base ($SCAN_BIN)."
    else
        aviso "O snx-logscan da base nao compilou ($RODADAS/scan-base.txt): o resumo usa o do wt-main"
    fi
}
pendentes_na_base() {
    local acu=$1 acum=$2 p n=0
    for p in "$PENDENTES"/*.diff; do
        [ -f "$p" ] || continue
        if git -C "$acu" apply --recount "$p" 2>/dev/null; then
            cat "$p" >> "$acum"; n=$((n + 1))
        else
            aviso "$(basename "$p") (commit pendente) nao aplica na base: ficou de fora"
        fi
    done
    [ $n -gt 0 ] && info "Base: mais $n patch(es) com o commit pendente ($PENDENTES)."
    [ $n -gt 0 ]
}
# instala_base_ios SRC DIFF: the app of the pass's base (main + the accepted patches + the lab's _*.patch) on the
# iPhone, before round 1. Step 1 runs the app that is on the iPhone, which can be the build of any earlier pass
# instala_app_ios base|teste|medida: o app da $TESTE no iPhone. SNX_IOS_SEM_JIT=1 (Fernando, 2026-11-02): o app com o
# codigo do jogo dentro (ios_sem_jit.sh), que roda sem JIT, sem StikDebug e sem VPN. O jogo em Mach-O vem da base
# (recompilado so na base e na medida com o gancho pcs-at, que mudam o codigo do jogo)
instala_app_ios() {
    if [ -z "${SNX_IOS_SEM_JIT:-}" ]; then
        SRC=$TESTE nice -n 10 "$HOME/snx-lab/iphone/install-scarletnx.sh" --no-pull
        return
    fi
    local g=${AUTO_JOGO:-$(grep -a -m1 -oE '01[0-9A-F]{11}000' "$RUN/jogo.log" 2>/dev/null)} rec=--no-recompile
    [ -n "$g" ] || g=$(game_id "${JOGO:-game-A}")
    { [ "$1" = base ] || { [ "$1" = medida ] && [ -n "${PROBE_PCS:-}" ]; }; } && rec=""
    SNX_PROBE_PCS=${PROBE_PCS:-} nice -n 10 "$HERE/ios_sem_jit.sh" "$g" --tree "$TESTE" --keep $rec || return
    guarda_simbolos "$TESTE/build/ios-static/scarletnx.app/scarletnx"
}
# guarda_simbolos BIN: the functions of the app that went to the iPhone, by its UUID, for sistema_ios.py: a MetricKit
# report gives each frame as the binary's UUID and an offset in its __TEXT, and the report of a crash comes at the next
# start, often of a later build (2026-11-03: the CPU exception's frames were of an older app). The list of symbols,
# compressed (about 8 MB), not the binary (565 MB). The newest 20 stay. Beside RODADAS, not in it: each reader of
# "$RODADAS"/*/ took the folder for the newest round (2026-11-04: melhorias.py wrote 7 entries on rodadas-ios/simbolos)
guarda_simbolos() {
    local bin=$1 dir=$RODADAS-simbolos uuid
    [ -f "$bin" ] || return 0
    uuid=$(dwarfdump --uuid "$bin" 2>/dev/null | awk '/arm64/ {print $2; exit}')
    [ -n "$uuid" ] || return 0
    mkdir -p "$dir"
    [ -s "$dir/$uuid.txt.gz" ] && return 0
    { otool -l "$bin" | awk '/segname __TEXT$/ {f=1} f && /vmaddr/ {print "text", $2; exit}'
      nm -n --defined-only "$bin" | grep -E '^[0-9a-f]+ [tT] '; } | gzip -6 > "$dir/$uuid.txt.gz" || rm -f "$dir/$uuid.txt.gz"
    ls -t "$dir"/*.txt.gz 2>/dev/null | tail -n +21 | while read -r f; do rm -f "$f"; done
    return 0
}
instala_base_ios() {
    local src=$1 diff=$2 extra rc=0 hash
    echo desconhecido > "$RODADAS/.app-ios"   # o app do iPhone: base, teste ou desconhecido (os experimentos de ini)
    hash=$(probes_hash)   # antes do build: uma probe que muda durante o build vale para a proxima base
    limpa_teste && git -C "$TESTE" checkout -q --detach "$(git -C "$src" rev-parse HEAD)" || return 1
    if [ -s "$diff" ]; then git -C "$TESTE" apply --recount "$diff" || { limpa_teste; return 1; }; fi
    for extra in "$HERE"/probes/_*.patch; do
        [ -f "$extra" ] || continue
        case $(basename "$extra") in
        _autorun*) git -C "$TESTE" apply "$extra" || { erro "$(basename "$extra") nao aplica na base."; limpa_teste; return 1; } ;;
        *) aplica_lab "$TESTE" "$extra" || aviso "$(basename "$extra") nao aplica na base: ficou de fora" ;;
        esac
    done
    for extra in $(probes_sempre); do
        aplica_lab "$TESTE" "$HERE/probes/$extra.patch" || aviso "$extra (sempre ligada) nao aplica na base: ficou de fora"
    done
    # o que vai no app, no comeco do log: em 2026-10-31 o app da base saiu "d22bbab" sem -dirty e sem o autorun, e o log
    # nao dizia o que a wt-test tinha na hora do build
    { printf 'base: %s, probes %s\n' "$(git -C "$TESTE" describe --always --dirty --abbrev=8)" "$hash"; git -C "$TESTE" diff --stat; } > "$RODADAS/base-instalada.txt"
    python3 -I "$HERE/check_compile.py" "$TESTE" >> "$RODADAS/base-instalada.txt" 2>&1 ||
        { erro "A base nao compila ($RODADAS/base-instalada.txt)."; limpa_teste; return 1; }
    { antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/ios"; stale_sdk_fix "$TESTE/build/macos"
      instala_app_ios base; } >> "$RODADAS/base-instalada.txt" 2>&1 || rc=1
    limpa_teste
    # o app instalado tem de ser o da arvore com os patches: o carimbo do commit leva -dirty
    # grep -c, nao -q: com pipefail, o -q fecha o pipe, o strings leva SIGPIPE, e um app certo dava "sem os patches"
    local app
    app=$(ls -1dt "$HOME"/snx-lab/ios-signed$([ -n "${SNX_IOS_SEM_JIT:-}" ] && echo -static)/*/scarletnx.app | head -1)
    if [ $rc -eq 0 ] && [ "$(strings "$app/scarletnx" | grep -c -- '-dirty (clang')" -eq 0 ]; then
        erro "O app da base saiu sem os patches (sem -dirty no carimbo): veja $RODADAS/base-instalada.txt."
        rc=1
    fi
    [ $rc -eq 0 ] && { echo base > "$RODADAS/.app-ios"; printf '%s\n' "$hash" > "$RODADAS/.probes-base"; }
    return $rc
}
# t_falha LOG: o segundo da falha (FATAL, crash ou abort) no log, sem a fracao. Nada sem falha
t_falha() {
    local t s
    t=$(grep -a -m1 -E 'FATAL|Crash \(signal|Shutdown: abort' "$1" 2>/dev/null | grep -o '^\[ *[0-9]*' | tr -d '[ ')
    # sem linha de falha: o app morto pelo sistema (classify.py --morte) falhou na ultima linha do log, o "seconds" do
    # resumo ao lado (jogo.log -> scan.json, X.log -> X.scan.json)
    if [ -z "$t" ]; then
        case $1 in */jogo.log) s=${1%/jogo.log}/scan.json ;; *.log) s=${1%.log}.scan.json ;; *) s="" ;; esac
        [ -n "$s" ] && t=$(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(int(d['seconds']) if d.get('outcome')=='killed by system' else '')" "$s" 2>/dev/null)
    fi
    [ -n "$t" ] && printf '%s\n' "$t"
    return 0
}
# secs_do_teste LOG: o tempo do jogo na etapa 10 do iPhone, pelo menos o dobro do tempo da falha de LOG (60 a 600 s). Em
# 2026-11-02 dois patches deram MELHOROU em 71 e 77 s de jogo, e a base caia aos 70 s
secs_do_teste() {
    local tb s=60
    tb=$(t_falha "$1")
    [ -n "$tb" ] && [ $((tb * 2)) -gt $s ] && s=$((tb * 2))
    [ $s -gt 600 ] && s=600
    printf '%s\n' "$s"
}
# repete_tarde N PREFIXO TITLE_ID COMANDO (2026-11-03): um MUDOU por "a mesma falha bem mais tarde" vem de uma run so, e a
# margem de memoria da rajada varia de run para run (o vk_descriptors viveu 141 s numa run e 78 s em outra). COMANDO (uma
# execucao do jogo, por eval) roda N vezes mais. O log de cada uma vai para PREFIXO-<i>.log, e REPETE_TEMPOS recebe o
# "seconds" de cada uma, separados por espaco ("?" quando o jogo nao abriu ou o log e antigo). veredito.py le esses tempos,
# e os logs de REPETE_LOGS (SNX_LOGS_EXTRA) para o pico do footprint
repete_tarde() {
    local n=$1 pre=$2 gid=$3 cmd=$4 i antes dir vazio s
    REPETE_TEMPOS="" REPETE_LOGS=""
    for ((i = 1; i <= n; i++)); do
        if [ "$TARGET" = ios ]; then
            vazio=$(mktemp)
            phone_put "$vazio" "Library/scarletnx/state/recompiled/$gid/$gid.log" || :
            rm -f "$vazio"
        fi
        antes=$(date +%s)
        eval "$cmd"
        if [ "$TARGET" = ios ]; then
            dir=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1)
        else
            dir=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-$RUNSUF/ 2>/dev/null | head -1)
        fi
        s=""
        if [ -n "$dir" ] && [ -s "${dir%/}/game.log" ] && [ "$(stat -f %m "${dir%/}/game.log")" -ge "$antes" ]; then
            cp "${dir%/}/game.log" "$pre-$i.log"
            "$SCAN_BIN" --scan-log "$pre-$i.log" > "$pre-$i.scan.json" 2>/dev/null
            python3 -I "$HERE/travamento.py" "$pre-$i.scan.json" "$pre-$i.log" > /dev/null 2>&1 || :
            python3 -I "$HERE/classify.py" --morte "$pre-$i.scan.json" "$pre-$i.log" "${dir%/}" > /dev/null 2>&1 || :
            s=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('seconds') or '')" "$pre-$i.scan.json" 2>/dev/null)
        fi
        REPETE_TEMPOS="$REPETE_TEMPOS ${s:-?}"
        if [ -n "$s" ]; then REPETE_LOGS="$REPETE_LOGS $pre-$i.log"; else REPETE_LOGS="$REPETE_LOGS ?"; fi
    done
    REPETE_TEMPOS=${REPETE_TEMPOS# } REPETE_LOGS=${REPETE_LOGS# }
}
# uma_run: o veredito na entrada vem de uma run so e precisa de mais 2 (M032): a mesma falha bem mais tarde, ou o pico do
# footprint que caiu ou subiu 100 MiB (2026-11-03)
uma_run() { grep -qE '^MUDOU: a mesma falha bem mais tarde|o pico do footprint.*numa run|^MUDOU: na cena.*numa run'; }
# exp_joga_ios REMOTO INI COPIA TITLE_ID SEGUNDOS: uma execucao do jogo no iPhone com o ini do experimento, e o ini de
# antes volta depois (exp_restaura)
exp_joga_ios() {
    printf '%s %s\n' "$1" "$3" > "$RODADAS/.exp-ini"
    phone_put "$2" "$1" || { rm -f "$RODADAS/.exp-ini"; return 1; }
    jogar_com_toques "$4" "$5"
    exp_restaura
}
# memoria_nos_fatos: a linha do tempo da memoria antes da falha (memoria.py) vai para os fatos do planejador e, uma vez
# por rodada, para o diario da falha. Em 2026-11-02 o game-A falhou 5 rodadas seguidas numa falta de memoria da GPU, e o
# que achou a causa foi ler o que cresceu antes da falha: os descriptor pools de 5 para 15 em 0,3 s
memoria_nos_fatos() {
    local mem sis
    [ -s "$RUN/jogo.log" ] || return 0
    # what iOS said about the run (sistema_da_run): the kill, the memory report, MetricKit, the launcher's lines
    # without the lines that every run has the same (the address space of the start) and with the last 2 "threads:"
    # lines alone: on 2026-11-04 the 40 lines had 9 of the start and 7 of threads, and no line on the GPU memory
    sis=$( { grep -a '^\[system\] ' "$RUN/jogo.log" | grep -a -v -E "\] (memory: (the task's address space|[0-9]+ [GK]iB of address space|[0-9]+ KiB host pages|no traps)|metrickit: subscribed|threads:)"
             grep -a '^\[system\] threads:' "$RUN/jogo.log" | tail -2; } | head -40)
    if [ -n "$sis" ] && ! grep -qF '[system] ' "$RUN/fatos.txt" 2>/dev/null; then
        printf '%s\n' "$sis" >> "$RUN/fatos.txt"
        [ -n "${AUTO:-}" ] && rel "historico: o que o iOS disse da run entra nos fatos ($(printf '%s\n' "$sis" | grep -c .) linhas [system])"
    fi
    mem=$(python3 -I "$HERE/memoria.py" "$RUN/jogo.log" 2>> "$RUN/memoria.err")
    [ -n "$mem" ] || return 0
    printf '%s\n' "$mem" > "$RUN/memoria.txt"
    grep -qF "memory: the window is" "$RUN/fatos.txt" 2>/dev/null ||
        { printf '%s\n' "$mem" >> "$RUN/fatos.txt"
          [ -n "${AUTO:-}" ] && rel "historico: a memoria antes da falha entra nos fatos ($(grep -c . "$RUN/memoria.txt") linhas, memoria.txt)"; }
    if [ ! -e "$RUN/.memoria" ]; then
        { printf '## %s, memoria antes da falha (memoria.py, o log sem patch desta rodada)\n' "$(date '+%H:%M')"
          printf '%s\n\n' "$mem"; } >> "$RUN/tentativas.txt"
        : > "$RUN/.memoria"
    fi
}
# exp_restaura: devolve ao iPhone o ini do jogo de antes de um experimento ($RODADAS/.exp-ini: "REMOTO COPIA"). Tambem
# na rodada seguinte, se um experimento parou no meio (Ctrl+C) e deixou a chave no ini
exp_restaura() {
    local remoto bk
    [ -s "$RODADAS/.exp-ini" ] || return 0
    read -r remoto bk < "$RODADAS/.exp-ini"
    if [ -f "$bk" ] && phone_put "$bk" "$remoto"; then rm -f "$RODADAS/.exp-ini"; return 0; fi
    erro "Nao consegui devolver o ini do jogo ao iPhone ($remoto, copia em $bk)."
    return 1
}
# experimentos_da_falha CATEGORIA TITLE_ID (2026-11-02): o jogo sem patch roda uma vez com cada chave de ini de
# experimentos/<CATEGORIA>.txt ("chave=valor | motivo") que o diario da falha ainda nao mostra como feita, antes dos
# geradores. O game-A falhou 5 rodadas seguidas numa falta de memoria da GPU, e um teste de chaves de ini, sem patch, mostrou
# o mecanismo. No iPhone a chave vai para o ini do jogo, que volta ao de antes depois da execucao. No Mac ela vai na linha
# de comando. O simulador fica de fora. O tempo e a execucao sao os da etapa 10. O veredito (veredito.py) compara com o
# log sem a chave, e cada resultado entra no diario ("## ..., experimento CHAVE=VALOR: ...") e nos fatos ("fact: ...")
experimentos_da_falha() {
    local cat=$1 gid=$2 f=$HERE/experimentos/$1.txt d linha kv chave motivo secs tb t1 antes dir rc v tmp remoto bk global
    [ -s "$f" ] || return 0
    if [ "$TARGET" = sim ]; then rel "3e. experimentos: o simulador nao recebe chaves de ini (so o iPhone e o Mac)"; return 0; fi
    d=$(cat "$RUN/.diario" 2>/dev/null)
    tb=$(t_falha "$RUN/jogo.log")
    secs=60
    [ "$TARGET" = ios ] && secs=$(secs_do_teste "$RUN/jogo.log")
    if [ "$TARGET" = ios ]; then
        exp_restaura || { rel "3e. experimentos: PAROU, o ini de um experimento de antes nao voltou ao iPhone ($RODADAS/.exp-ini)"; return 0; }
        if [ "$(cat "$RODADAS/.app-ios" 2>/dev/null)" != base ]; then
            rel "3e. experimentos: o app do iPhone nao e o da base ($(cat "$RODADAS/.app-ios" 2>/dev/null || echo 'sem marca')): ficam para a rodada que comeca com o app da base"
            return 0
        fi
    fi
    # e os tentativas.txt das rodadas de antes do mesmo jogo e plataforma: uma rodada que parou no meio nao chega ao
    # diario (diario_junta), e o resolution=0.5 rodou de novo com o mesmo IGUAL (2026-11-02_202808/tentativas.txt:24)
    local velhas="" v
    for v in "$RODADAS"/*/; do
        [ "${v%/}" = "$RUN" ] && continue
        [ -s "${v}tentativas.txt" ] && mesma_plat "${v%/}" &&
            [ "$(grep -m1 -oE '01[0-9A-F]{11}000' "${v}jogo.log" 2>/dev/null | head -1)" = "${idnow:-$gid}" ] &&
            velhas="$velhas ${v}tentativas.txt"
    done
    exec 3< "$f"
    while IFS= read -r -u 3 linha; do
        case $linha in '#'* | '') continue ;; esac
        kv=${linha%% | *}; motivo=""
        [ "$kv" != "$linha" ] && motivo=${linha#* | }
        chave=${kv%%=*}
        # e nos diarios das outras assinaturas do mesmo jogo e plataforma: em 2026-11-02 o vk_budget_mb=1024 rodou de
        # novo com outra assinatura da mesma falta de memoria, e deu IGUAL outra vez
        # o title ID da rodada (gid) tambem: sem idnow, os diarios das outras assinaturas ficavam de fora, e o
        # async_pipelines=1 rodou de novo com o mesmo IGUAL (rodadas-ios/2026-11-02_220758/tentativas.txt:109)
        # e os diarios gravados sem idnow (progresso/jogo-<plataforma>/, diario_de): o vk_max_allocation_mb=64 rodou de
        # novo com o mesmo MUDOU (rodadas-ios/2026-11-02_220758/tentativas.txt:115)
        # e as pastas de diario com o title ID duas vezes no nome (o idnow de duas linhas, antes do grep -o de 2026-11-03):
        # o moltenvk_config=MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS=0 rodou de novo com o mesmo MUDOU
        # (rodadas-ios/2026-11-03_011918/tentativas.txt:192)
        # shellcheck disable=SC2086
        if grep -qsF "experimento $kv:" "$d" "$RUN/tentativas.txt" "$HERE/progresso/${idnow:-jogo}-$TARGET"/*.md \
            "$HERE/progresso/$gid-$TARGET"/*.md "$HERE/progresso/jogo-$TARGET"/*.md \
            "$HERE/progresso/"*"$gid"*"-$TARGET"/*.md $velhas; then
            info "Experimento $kv: ja feito (diario da falha, de outra assinatura do jogo ou de uma rodada de antes)."; continue
        fi
        rel "3e. experimento $kv: o jogo sem patch, $secs s"
        antes=$(date +%s); global=""
        if [ "$TARGET" = ios ]; then
            remoto="Library/scarletnx/config/recompiled/$gid/$gid.ini"
            tmp=$(mktemp -d)
            if ! phone_get "$remoto" "$tmp/orig"; then
                rel "3e. experimentos: PAROU, nao li o ini do jogo no iPhone ($remoto)"; rm -rf "$tmp"; break
            fi
            mkdir -p "$HOME/snx-lab/iphone/ini-backups"
            bk=$HOME/snx-lab/iphone/ini-backups/$(date +%Y-%m-%d_%H%M%S)-$gid-experimento.ini
            cp "$tmp/orig" "$bk"
            printf '%s %s\n' "$remoto" "$bk" > "$RODADAS/.exp-ini"
            { grep -v -E "^[[:space:]]*$chave[[:space:]]*=" "$tmp/orig"; printf '%s\n' "$kv"; } > "$tmp/novo"
            # o settings.ini global vence o ini do jogo (o fps_limit=30 de 2026-11-02): uma chave la e um aviso no diario
            phone_get "Library/scarletnx/config/settings.ini" "$tmp/global" 2>/dev/null &&
                grep -qE "^[[:space:]]*$chave[[:space:]]*=" "$tmp/global" &&
                global="o settings.ini global tambem tem $chave ($(grep -m1 -E "^[[:space:]]*$chave[[:space:]]*=" "$tmp/global")), e ele pode vencer"
            if ! phone_put "$tmp/novo" "$remoto"; then
                rel "3e. experimentos: PAROU, a chave $kv nao foi para o ini do iPhone"; rm -f "$RODADAS/.exp-ini"; rm -rf "$tmp"; break
            fi
            cp "$tmp/novo" "$RUN/experimento-$chave.ini"   # para as runs a mais de um MUDOU por tempo (repete_tarde)
            rm -rf "$tmp"
            jogar_com_toques "$gid" "$secs"; rc=$?
            exp_restaura || { rel "3e. experimentos: PAROU, o ini do jogo nao voltou ao de antes ($RODADAS/.exp-ini)"; break; }
            dir=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1)
        else
            jogar_local "$gid" "$secs" "$TOOLS" --fps_limit=15 "--$kv"; rc=0   # a idade do log decide, como na etapa 10
            dir=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-$RUNSUF/ 2>/dev/null | head -1)
        fi
        if [ $rc -ne 0 ] || [ -z "$dir" ] || [ ! -s "${dir%/}/game.log" ] || [ "$(stat -f %m "${dir%/}/game.log")" -lt "$antes" ]; then
            rel "3e. experimento $kv: sem resultado (o jogo nao abriu ou o log e antigo). $(cat "$HOME/snx-lab/iphone/runs/.parou" 2>/dev/null)"
            printf '## %s, experimento %s sem resultado: o jogo nao abriu ou o log e antigo\n\n' "$(date '+%H:%M')" "$kv" >> "$RUN/tentativas.txt"
            continue
        fi
        # o veredito da etapa 10, numa pasta com o log sem a chave como "sem patch" e o log com a chave como "com patch"
        tmp=$(mktemp -d)
        ln -s "$RUN/scan.json" "$tmp/scan.json"; ln -s "$RUN/jogo.log" "$tmp/jogo.log"
        [ -e "$RUN/instavel.txt" ] && ln -s "$RUN/instavel.txt" "$tmp/instavel.txt"
        cp "${dir%/}/game.log" "$RUN/experimento-$chave.log"
        cp "$RUN/experimento-$chave.log" "$tmp/jogo-com-patch.log"
        "$SCAN_BIN" --scan-log "$tmp/jogo-com-patch.log" > "$tmp/jogo-com-patch.scan.json" 2>/dev/null
        python3 -I "$HERE/travamento.py" "$tmp/jogo-com-patch.scan.json" "$tmp/jogo-com-patch.log" > /dev/null 2>&1 || :
        python3 -I "$HERE/classify.py" --morte "$tmp/jogo-com-patch.scan.json" "$tmp/jogo-com-patch.log" "${dir%/}" > /dev/null 2>&1 || :
        cp "$tmp/jogo-com-patch.scan.json" "$RUN/experimento-$chave.scan.json"
        v=$(SNX_REPETE=1 HERE="$HERE" TARGET="$TARGET" python3 -I "$HERE/veredito.py" "$tmp" falha "" "" "" "${dir%/}" 2>> "$RUN/experimentos.err" |
            sed 's/com o patch/com a chave/g; s/sem o patch/sem a chave/g')
        # um veredito de uma run (o tempo ou o pico do footprint): mais 2 runs com a mesma chave, e o veredito com as 3
        # vezes (2 de 3 tem de passar)
        if printf '%s\n' "$v" | uma_run; then
            rel "3e. experimento $kv: $(printf '%s' "$v" | cut -d: -f1) de uma run so, o jogo roda mais 2 vezes com a chave"
            if [ "$TARGET" = ios ]; then
                repete_tarde 2 "$RUN/experimento-$chave" "$gid" 'exp_joga_ios "$remoto" "$RUN/experimento-$chave.ini" "$bk" "$gid" "$secs"'
            else
                repete_tarde 2 "$RUN/experimento-$chave" "$gid" 'jogar_local "$gid" "$secs" "$TOOLS" --fps_limit=15 "--$kv"'
            fi
            v=$(SNX_TEMPOS_EXTRA=$REPETE_TEMPOS SNX_LOGS_EXTRA=$REPETE_LOGS HERE="$HERE" TARGET="$TARGET" python3 -I "$HERE/veredito.py" "$tmp" falha "" "" "" "${dir%/}" 2>> "$RUN/experimentos.err" |
                sed 's/com o patch/com a chave/g; s/sem o patch/sem a chave/g')
        fi
        [ -s "$tmp/tela.txt" ] && cp "$tmp/tela.txt" "$RUN/experimento-$chave.tela.txt"
        t1=$(t_falha "$RUN/experimento-$chave.log")
        local com="nenhuma falha"
        [ -n "$t1" ] && com="a falha aos $t1 s"
        rel "3e. experimento $kv: ${v:-sem veredito} (sem a chave a falha aos ${tb:-?} s, com a chave $com)"
        {   printf '## %s, experimento %s: %s\n' "$(date '+%H:%M')" "$kv" "${v:-sem veredito}"
            printf -- '- sem a chave, a falha aos %s s. Com a chave: %s, numa execucao de %s s (pasta %s)\n' "${tb:-?}" \
                "$com" "$secs" "$(basename "${dir%/}")"
            [ -n "$motivo" ] && printf -- '- motivo da chave: %s\n' "$motivo"
            [ -n "$global" ] && printf -- '- cuidado: %s\n' "$global"
            [ -s "$tmp/tela.txt" ] && cat "$tmp/tela.txt"
            python3 -I - "$kv" "${v:-}" "${tb:-}" "${t1:-}" "$secs" "$RUN/experimento-$chave.scan.json" "$tmp/tela.txt" <<'PY'
import json, os, sys
kv, v, tb, t1, secs, scan, tela = sys.argv[1:8]
s = json.load(open(scan)) if os.path.exists(scan) and os.path.getsize(scan) else {}
word = v.split(":", 1)[0]
what = {"IGUAL": "the same failure", "MELHOROU": "no failure in %s s of play" % (s.get("seconds") or secs),
        "MUDOU": "the failure changed", "PIOROU": "a new failure"}.get(word, "no verdict")
if "pico do footprint" in v:   # the measure (2026-11-03): the game can still die
    what = "the peak footprint %s by 100 MiB or more" % ("fell" if word == "MELHOROU" else "rose")
out = "fact: ini experiment %s, no patch (the base build): %s." % (kv, what)
out += " Without the key, the failure at %s s." % (tb or "?")
if t1:
    out += " With the key: %s at %s s." % (s.get("signature") or s.get("outcome") or "a failure", t1)
if word == "MUDOU" and not t1:
    out += " The run passed the old failure, but the screen was black or many pipelines failed, so the game may draw nothing."
if os.path.exists(tela) and os.path.getsize(tela):
    out += " " + " ".join((lambda x: x[:1].upper() + x[1:])(l.strip("- \n").rstrip(".")) + "." for l in open(tela) if l.strip())
print(out)
PY
            printf '\n'; } >> "$RUN/tentativas.txt"
        rm -rf "$tmp"
    done
    exec 3<&-
    # os resultados desta rodada e das de antes (o diario) vao para os fatos do planejador
    local fatos
    fatos=$(grep -h '^fact: ini experiment' "$d" "$RUN/tentativas.txt" 2>/dev/null | sort -u | sed 's/^fact: //')
    if [ -n "$fatos" ]; then
        printf '%s\n' "$fatos" | while IFS= read -r linha; do
            grep -qxF "$linha" "$RUN/fatos.txt" 2>/dev/null || printf '%s\n' "$linha" >> "$RUN/fatos.txt"
        done
        rel "3e. experimentos: $(printf '%s\n' "$fatos" | grep -c .) resultado(s) nos fatos do planejador"
    fi
    return 0
}
# os geradores do nivel da rodada, pelos numeros da lista MODELOS: nivel 1 qwen3.8, gpt-oss, qwen3.6; nivel 2
# nemotron-3-ultra (OpenRouter, o que achou o layout_for em 2026-10-30), kimi-k3 e qwen-3.8-max (apinex); nivel 3 o
# Claude Code Opus 5.5
geradores_do_nivel() { case ${NIVEL:-1} in 2) echo "11 15 16" ;; 3) echo 14 ;; *) echo "5 6 4" ;; esac; }
# feature_prepara ESTADO: a worktree da feature ($FEATWT) com a base desta rodada no indice (o HEAD do SRC e os patches
# aceitos) e os passos feitos (ESTADO.diff) por cima, sem build. git diff nela da so a feature
feature_prepara() {
    local est=$1 head
    head=$(git -C "$SRC" rev-parse HEAD)
    [ -e "$FEATWT/.git" ] || git -C "$src0" worktree add --detach "$FEATWT" "$head" > /dev/null || return 1
    git -C "$FEATWT" reset -q --hard && git -C "$FEATWT" clean -fdq && git -C "$FEATWT" checkout -q --detach "$head" || return 1
    if [ -s "${BASE_DIFF:-}" ]; then git -C "$FEATWT" apply --recount --index "$BASE_DIFF" || return 1; fi
    if [ -s "$est.diff" ]; then git -C "$FEATWT" apply --recount --intent-to-add "$est.diff" || return 1; fi
    return 0
}
# rodada_feature CAT (2026-11-03): uma noite de rodadas nao passou da primeira cutscene no iPhone. O jogo precisa de
# uns 4 GiB, o limite do iOS e uns 4 GiB, e os patches pequenos dos geradores nao mudam isso. A feature seguinte de
# features/CAT.txt: o Opus escreve o desenho (passos de um arquivo, umas 40 linhas e um teste cada), e os geradores do
# nivel escrevem um passo de cada vez. Cada passo compila e passa no teste dele (etapa_teste com o filtro do passo), em
# cima dos passos de antes. O estado fica em features/estado/<issue>.md e a soma em <issue>.diff, para a rodada ou a
# passada seguinte. Retorna 0 com FEAT_DIFF (todos os passos feitos: o jogo roda com a soma), 4 quando um passo falhou
# em todos os geradores, ou 1 sem feature aberta ou sem desenho
rodada_feature() {
    local cat=$1 issue est passo n file spec check g ok_passo m filtro
    issue=$(python3 -I "$HERE/feature.py" proxima "$cat" 2>> "$RUN/feature.err")
    if [ -z "$issue" ]; then rel "4f. feature: nenhuma feature aberta em features/$cat.txt"; return 1; fi
    FEAT_ISSUE=$issue
    est=$HERE/features/estado/$issue
    feature_prepara "$est" || { rel "4f. feature #$issue: a worktree da feature nao ficou pronta ($FEATWT)"; return 1; }
    # um desenho novo: 3 revisores do EGM (o Opus, sem a conversa) o leem, e o Opus o escreve de novo uma vez (2026-11-03)
    painel 4 "o Opus escreve o desenho da feature #$issue, em passos pequenos (num desenho novo, 3 revisores o leem e ele o escreve de novo)"
    if ! python3 -I "$HERE/feature.py" desenho "$issue" "$cat" "$RUN" "$FEATWT" > "$RUN/feature-desenho.txt" 2>&1; then
        rel "4f. feature #$issue: sem desenho ($(tail -1 "$RUN/feature-desenho.txt" | cut -c1-200))"; return 1
    fi
    rel "4f. feature #$issue: $(grep -m1 '^# ' "$est.md" | cut -c3-), $(grep -c '^STEP ' "$est.md") passos, $(grep -m1 '^- passos feitos:' "$est.md" | cut -d: -f2 | tr -d ' ') feitos"
    while passo=$(python3 -I "$HERE/feature.py" passo "$issue" "$FEATWT" 2>> "$RUN/feature.err") && [ -n "$passo" ]; do
        IFS='|' read -r n file spec check <<< "$passo"   # | e nao tab: o read junta tabs seguidos, e SPEC pode ser vazio
        filtro=memory   # o filtro do ctest do modo automatico, quando o passo so tem de compilar
        case $check in ctest\ *) filtro=${check#ctest }; filtro=${filtro%% *} ;; esac
        ok_passo=""
        rm -f "$RUN/feature-erro.txt"
        for g in $(geradores_do_nivel); do
            m=$(printf '%s' "${MODELOS[$((g - 1))]}" | sed -E 's|.*/||; s|:.*||')
            painel 7 "o $m escreve o passo $n da feature #$issue ($file)"
            python3 -I "$HERE/feature.py" prompt "$issue" "$n" "$RUN/feature-erro.txt" > "$RUN/feature-passo.txt"
            rm -f "$RUN/patch.diff"
            # shellcheck disable=SC2086
            SNX_PASSO=$RUN/feature-passo.txt python3 -I -B "$HERE/gen_patch.py" "${MODELOS[$((g - 1))]}" "$RUN" "$FEATWT" $spec \
                > "$RUN/feature-gen-$n-$m.txt" 2>&1
            if [ ! -s "$RUN/patch.diff" ] || ! git -C "$FEATWT" apply --check --recount "$RUN/patch.diff" 2> "$RUN/patch-check.txt"; then
                { printf 'The model gave no change that applies. %s\n' "$(tail -1 "$RUN/feature-gen-$n-$m.txt")"
                  cat "$RUN/patch-check.txt" 2>/dev/null; } | head -8 > "$RUN/feature-erro.txt"
                rel "4f. passo $n, $m: sem mudanca que aplique ($(head -1 "$RUN/feature-erro.txt" | cut -c1-120))"; continue
            fi
            cp "$RUN/patch.diff" "$RUN/feature-passo-$n-$m.diff"
            git -C "$FEATWT" apply --recount --intent-to-add "$RUN/patch.diff"
            # o teste da soma dos passos na base, como o de um patch: o build e o ctest com o filtro do passo
            git -C "$FEATWT" diff > "$RUN/patch.diff"
            : > "$RUN/teste.txt"
            painel 8 "o build e o ctest ($filtro) com os passos 1 a $n da feature #$issue"
            SNX_TESTADOR=off AUTO_REPLY=$filtro etapa_teste > "$RUN/feature-teste-$n-$m.txt" 2>&1
            if [ -e "$RUN/lab-build-falhou" ]; then
                rel "PAROU: o build do lab falhou numa biblioteca de fora, sem relacao com o passo ($RUN/build.txt)"; exit 1
            fi
            if grep -q '^PASSOU' "$RUN/teste.txt"; then
                cp "$RUN/patch.diff" "$est.diff"
                python3 -I "$HERE/feature.py" marca "$issue" ok "$n" "$m, $(head -1 "$RUN/teste.txt")"
                rel "4f. passo $n de $(grep -c '^STEP ' "$est.md") da feature #$issue, $m: $(head -1 "$RUN/teste.txt")"
                ok_passo=1; break
            fi
            { head -2 "$RUN/teste.txt"; grep -h -m8 -E 'error:|\*\*\*|Failed' "$RUN/build.txt" "$RUN/ctest.txt" 2>/dev/null; } > "$RUN/feature-erro.txt"
            rel "4f. passo $n, $m: $(head -1 "$RUN/teste.txt")"
            feature_prepara "$est" || { rel "4f. feature #$issue: a worktree da feature nao voltou aos passos feitos"; return 1; }
        done
        if [ -z "$ok_passo" ]; then
            python3 -I "$HERE/feature.py" marca "$issue" falhou "$n" "$(head -1 "$RUN/feature-erro.txt" 2>/dev/null)"
            { printf '## %s, feature #%s: o passo %s falhou em todos os geradores do nivel %s\n' "$(date '+%H:%M')" "$issue" "$n" "${NIVEL:-1}"
              head -4 "$RUN/feature-erro.txt" 2>/dev/null; printf '\n'; } >> "$RUN/tentativas.txt"
            return 4
        fi
    done
    [ -s "$est.diff" ] || { rel "4f. feature #$issue: nenhum passo deu mudanca"; return 1; }
    FEAT_DIFF=$est.diff
    rel "4f. feature #$issue: todos os passos feitos ($(git -C "$FEATWT" diff --shortstat | sed 's/^ *//')): o jogo roda com a soma"
    return 0
}
# feature_em_andamento CAT: 0 quando a feature seguinte de features/CAT.txt tem o estado "passos" em features/estado/
# (2026-11-03: a passada nova comecou com uma rodada normal de geradores, uns 30 a 40 min antes de voltar a #731)
feature_em_andamento() {
    local issue
    issue=$(python3 -I "$HERE/feature.py" proxima "$1" 2>/dev/null)
    [ -n "$issue" ] && grep -qE '^- estado: *passos' "$HERE/features/estado/$issue.md" 2>/dev/null
}
etapa_auto() {
    titulo "Tudo automatico (etapas 1 a 9)"
    pergunta_jogo || return
    local g=$JOGO gid
    gid=$(game_id "$g")
    info "Precisa: iPhone desbloqueado, no Wi-Fi, LocalDevVPN ligado, e nenhum aviso do iOS na tela."
    sim "Comecar?" || return
    pendencias
    precisa_ollama || { pausa; return; }
    # SNX_ATE_CORRIGIR=1 (Fernando, 2026-10-30): quando os 3 geradores nao mudam a falha, a rodada seguinte tenta de
    # novo com o historico das tentativas (status 4), ate o jogo passar da falha. Teto: SNX_MAX_RODADAS, 50 nesse modo
    local maxv=${SNX_MAX_RODADAS:-$([ -n "${SNX_ATE_CORRIGIR:-}" ] && echo 50 || echo 10)}
    # SNX_EXPLORA=1, o teste exploratorio (Fernando, 2026-10-31): sem teto. Cada patch aceito vira commit (logcls/aceitos)
    # e a base da rodada seguinte. Depois da falha, os avisos, depois o fps. Para com Ctrl+C, ou quando nada sobra
    [ -n "${SNX_EXPLORA:-}" ] && maxv=${SNX_MAX_RODADAS:-1000000}
    if [ -n "${SNX_EXPLORA:-}" ]; then info "Teste exploratorio: sem teto de rodadas. Pare com Ctrl+C."
    elif [ -n "${SNX_ATE_CORRIGIR:-}" ]; then info "Modo ate corrigir: no maximo $maxv rodadas."; fi
    local falhas=0   # rodadas seguidas com status 4: na 4a, o opencode confere o plano e o patch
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
                . "$HERE/base_main.sh"
                antes_de_pesar "o build"
                if ! rebase_alvo "$src0" "$ACEITOS_BRANCH" "$ACEITOS_WT" "$acum" "$RODADAS/rebase-alvo.txt" ||
                    ! git -C "$acu" apply --recount "$acum"; then
                    erro "O rebase de $ACEITOS_BRANCH parou: ${REBASE_PAROU:-o diff do rebase nao aplica na $acu} ($RODADAS/rebase-alvo.txt). A passada nao monta uma base sem esse commit."
                    pausa; return
                fi
                ok "Rebase: os commits de $ACEITOS_BRANCH aplicam na main, com check_compile.py e build OK ($RODADAS/rebase-alvo.txt)."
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
    scan_da_base "$SRC" && info "Resumo do log: o scanner da base ($SCAN_BIN)." || aviso "O scanner da base nao compilou ($RODADAS/.scan/build.txt): fica o da wt-main."
    scan_da_base "$SRC"
    # no iPhone, a etapa 1 roda o app que esta la: o da base vai antes (o AUTO_FROM=7 comeca na etapa 7 e nao precisa)
    if [ "$TARGET" = ios ] && [ "${AUTO_FROM:-1}" -lt 7 ]; then
        info "Instalando no iPhone o app da base (uns 15 min depois de uma main nova)..."
        instala_base_ios "$SRC" "$acum" || { erro "O app da base nao instalou ($RODADAS/base-instalada.txt)."; pausa; return; }
        # pre-voo: o jogo abre e da um log em 25 s? Uma falha de ambiente (a VPN, o JIT, o app sem o autorun) para aqui,
        # com o motivo, e nao 30 min depois na etapa 1 (14 paradas assim de 10-31 a 11-01)
        info "Pre-voo: o jogo abre no iPhone e da um log? (uns 2 min)"
        local pv k tent pvlog="Library/scarletnx/state/recompiled/$gid/$gid.log" m
        for tent in 1 2; do
            AUTO=1 jogar_com_toques "$gid" 25 > /dev/null 2>&1
            pv=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-"$gid"/ 2>/dev/null | head -1)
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
            if [ -s "${pv}game.log" ] && [ "${m:-0}" -ge "$(stat -f %m "${pv}.inicio" 2>/dev/null || echo 0)" ]; then break; fi
            [ -s "${pv}game.log" ] && mv "${pv}game.log" "${pv}game.log.de-antes"
            aviso "Pre-voo: o log no iPhone e de antes desta run, ou nao veio (o jogo nao abriu?). Tentativa $tent de 2."
        done
        if [ ! -s "${pv}game.log" ]; then
            erro "Pre-voo: o jogo nao deu log no iPhone. $(cat "$HOME/snx-lab/iphone/runs/.parou" 2>/dev/null) (pasta $pv)"
            info "Confira: iPhone desbloqueado, LocalDevVPN ligado, nenhum aviso do iOS na tela."
            pausa; return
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
    info "== rodada automatica $volta de $maxv =="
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
            BASE_NOVA="$por, mas o app da base nao instalou de novo ($RODADAS/base-instalada.txt)"
        fi
    fi
    # an experiment that a stop cut leaves its key in the game ini, and the etapa 1 ran with it (2026-11-03: a stop of
    # the night loop left vk_descriptors=1). The ini of before goes back first
    [ "$TARGET" = ios ] && { exp_restaura || aviso "O ini de um experimento cortado nao voltou ao iPhone ($RODADAS/.exp-ini)."; }
    # Fernando, 2026-10-30: depois de 3 rodadas seguidas que nao mudaram a falha, um modelo gratis do opencode confere o
    # que os modelos locais fizeram (o plano e cada patch). Os modelos locais continuam escrevendo o plano e o codigo
    # Fernando, 2026-10-30 (substitui a conferencia depois de 3 rodadas): a escala dos geradores. A 1a rodada usa os
    # modelos locais. Se ela nao muda a falha, a 2a usa os modelos do opencode (os gratis dele e os do OpenRouter). Se
    # tambem nao muda, a 3a usa o proprio Claude Code (claude-opus-5-5 e claude-sonnet-5-5, sem ferramentas). O Wally saiu
    # por causa das travas dele (a chave no 1Password). Depois o ciclo recomeca. Uma rodada que muda a falha volta ao nivel 1
    # Fernando, 2026-10-31: o revisor confere o plano e cada patch em toda rodada, no mesmo nivel dos geradores:
    # 1 um modelo local de outra familia, 2 os gratis do opencode, 3 o Claude Code (validate_step.py, SNX_NIVEL)
    VALIDA_OC=1
    NIVEL=$((falhas % 3 + 1))
    case $NIVEL in
    2) info "== a rodada de antes nao mudou a falha: nesta, os geradores sao os modelos do opencode ==" ;;
    3) info "== duas rodadas sem mudanca: nesta, os geradores sao os do Claude Code ==" ;;
    esac
    (
        AUTO=1; T0=$(date +%s); AUTO_JOGO=$gid; PROX_LOG=$prox; BASE_DIFF=$acum
        trap 'painel fim' EXIT   # o tempo da ultima etapa da rodada
        ESPERA_PESADO=0   # a espera de antes_de_pesar na etapa 1
        painel 1 "o jogo roda no $TARGET sem patch, e o log dessa execucao vira a entrada da rodada"
        # 1. reproduz a falha com o app que esta no iPhone e pega o log dessa execucao
        if [ "$TARGET" = ios ]; then
            local vazio
            vazio=$(mktemp)
            phone_put "$vazio" "Library/scarletnx/state/recompiled/$gid/$gid.log" || :
            rm -f "$vazio"
        fi
        if [ "${AUTO_FROM:-1}" -ge 7 ] && [ -n "$RUN" ] && [ -s "$RUN/valores.txt" ]; then
            T0=0   # o que a rodada ja tem vale como novo
            rel "recomeco na etapa 7 (AUTO_FROM=7), com os valores e a investigacao desta rodada"
            cat=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1]))['category'])" "$RUN/analysis.json")
        else
        if [ -n "${PROX_LOG:-}" ]; then
            AUTO_PICK=3 AUTO_REPLY=$PROX_LOG etapa_log   # o log do jogo com o patch da rodada anterior
        elif [ "$TARGET" != ios ]; then
            # duas vezes: no Mac o crash do game-A mudou de lugar entre duas execucoes sem patch (2026-10-29). Com a
            # assinatura instavel, a comparacao da etapa 9 usa so o tipo e o modulo (estavel.txt)
            jogar_local "$gid" 60 "$TOOLS" --fps_limit=15 || { erro "auto: o jogo nao rodou no Mac."; exit 1; }
            local primeiro
            primeiro=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-$RUNSUF/ | head -1)
            jogar_local "$gid" 60 "$TOOLS" --fps_limit=15 || { erro "auto: o jogo nao rodou no Mac."; exit 1; }
            AUTO_PICK=2 etapa_log
            local s1 s2
            s1=$("$SCAN_BIN" --scan-log "${primeiro}game.log" 2>/dev/null | python3 -I -c "import json,sys;print(json.load(sys.stdin).get('signature') or '')")
            s2=$("$SCAN_BIN" --scan-log "$RUN/jogo.log" 2>/dev/null | python3 -I -c "import json,sys;print(json.load(sys.stdin).get('signature') or '')")
            if [ "$s1" != "$s2" ]; then
                printf '1\n' > "$RUN/instavel.txt"
                rel "a falha muda de lugar sem patch ($s1 / $s2): a etapa 9 compara so o tipo e o modulo"
            fi
        else
            # o jogo nao rodou no iPhone (a VPN, o JIT, o aparelho): a rodada para, e nao le um log velho
            jogar_com_toques "$gid" 60 ||
                { rel "PAROU: o jogo nao rodou no iPhone: $(cat "$HOME/snx-lab/iphone/runs/.parou" 2>/dev/null)"; exit 1; }
            AUTO_PICK=2 etapa_log
        fi
        novo jogo.log || { rel "PAROU: a etapa 1 nao pegou um log novo. $(cat "$HOME/snx-lab/iphone/runs/.parou" 2>/dev/null)"; exit 1; }
        printf '# Rodada automatica %s, %s\n\n' "$(date '+%Y-%m-%d %H:%M')" "$g" > "$RUN/relatorio.md"
        rel "1. log da execucao de agora: $(cat "$RUN/fonte.txt")"
        # a espera da etapa 1 (tempos.tsv:762): o iPhone antes do jogo (espera.txt), e o lock e a memoria livre
        local esp1
        esp1=$(cat "$(dirname "$(cat "$RUN/fonte.txt")")/espera.txt" 2>/dev/null)
        [ "${esp1:-0}" -gt 60 ] && rel "1. espera de $esp1 s antes do jogo no iPhone (os inis, a VPN, o JIT e o menu: espera.txt da execucao)"
        [ "${ESPERA_PESADO:-0}" -gt 60 ] && rel "1. espera de $ESPERA_PESADO s pelo lock de pesado.sh e pela memoria livre (antes_de_pesar)"
        [ -n "${BASE_NOVA:-}" ] && rel "base: $BASE_NOVA"
        painel 2 "o resumo do log (--scan-log): se o jogo falhou, os avisos e o fps"
        etapa_scan
        novo scan.json || { rel "PAROU: a etapa 2 nao fez o resumo"; exit 1; }
        rel "2. resumo: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(d.get('outcome'),'|',d.get('signature'))" "$RUN/scan.json")"
        # o historico de tentativas da ultima rodada com a mesma falha: o que o jogo ja refutou nao se tenta de novo
        historico
        diario_herda
        local obj=falha
        # no iPhone o objetivo e so a falha, menos no teste exploratorio: depois dela vem os avisos
        { [ "$TARGET" != ios ] || [ -n "${SNX_EXPLORA:-}" ]; } && obj=$(objetivo)
        # o fps do simulador nao e o de um aparelho: sem falha nem aviso, a rodada acaba. No iPhone o fps ainda nao e
        # objetivo (o jogar_local do fps roda no Mac)
        if { [ "$TARGET" = sim ] || [ "$TARGET" = ios ]; } && [ "$obj" = fps ]; then
            # o FIM diz o que ficou de fora (2026-10-31: "sem falha nem aviso" com 3 avisos desistidos e um patch na base)
            local nd=0 nb=0
            [ -s "$DESISTIDOS" ] && nd=$(grep -c . "$DESISTIDOS")
            [ -s "${BASE_DIFF:-}" ] && nb=$(grep -c '^diff --git' "$BASE_DIFF")
            rel "FIM: nenhum aviso para tentar ($TARGET). $nd aviso(s) em desistidos/$idnow-$TARGET.txt, $nb patch(es) aceito(s) na base desta passada. O fps de $TARGET ainda nao e objetivo."; exit 0
        fi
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
for l in open(sys.argv[2], encoding="utf-8", errors="replace"):
    hit = alvo in l if len(parts) != 3 or len(parts[2]) >= 6 else \
        re.search(r"\b%s\b.*\b%s\b" % (re.escape(parts[1]), re.escape(parts[2])), l)
    if hit:
        print(re.sub(r"^\[[^]]*\] *", "", l.rstrip("\n")))
        break
PY
            # an empty warning is no goal (2026-11-02, pass 10: a whole level of generators on 'o aviso ""')
            if [ ! -s "$RUN/alvo-linha.txt" ] && [ -z "$(tr -d '[:space:]' < "$RUN/alvo.txt" 2>/dev/null)" ]; then
                rel "PAROU: o objetivo e um aviso vazio (alvo.txt): a etapa 2 nao achou falha nem aviso"
                exit 1
            fi
            rel "objetivo ($TARGET): o aviso \"$(cat "$RUN/alvo-linha.txt" 2>/dev/null || cat "$RUN/alvo.txt")\" tem de sumir"
        elif [ "$obj" = fps ]; then
            jogar_local "$gid" 60 "$TOOLS" --fps_limit=0
            fps_do "$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-$RUNSUF/ | head -1)game.log" > "$RUN/fps-antes.txt"
            rel "objetivo ($TARGET): subir o fps ($(cat "$RUN/fps-antes.txt") fps sem o patch, sem limite de fps)"
            # SNX_FPS_ALVO (o Switch 2: 30): na meta, a passada acaba
            if [ -n "${SNX_FPS_ALVO:-}" ] && awk -v f="$(cat "$RUN/fps-antes.txt")" -v a="$SNX_FPS_ALVO" 'BEGIN{exit !(f != "" && f + 0 >= a - 0.5)}'; then
                rel "FIM: o jogo roda a $(cat "$RUN/fps-antes.txt") fps, na meta de $SNX_FPS_ALVO fps."; exit 0
            fi
            # sem limite de fps (Fernando, 2026-10-30): nao ha teto para comparar, e a rodada sempre tenta subir o fps
        elif python3 -I -c "import json,sys;sys.exit(json.load(open(sys.argv[1])).get('outcome')!='no failure logged')" "$RUN/scan.json"; then
            rel "FIM: o log nao tem falha. Nada a corrigir."; exit 0
        fi
        painel 3 "3 modelos leves classificam o que o log mostra"
        etapa_analista
        novo analysis.json || { rel "PAROU: o analista nao respondeu"; exit 1; }
        local cat
        cat=$(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(d['category'])" "$RUN/analysis.json")
        rel "3. analista: $cat ($(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print('%s de %s modelos' % (d.get('agree','?'), d.get('answered','?')))" "$RUN/analysis.json"))"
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
            4) rel "PROXIMA: a feature #$FEAT_ISSUE ainda nao tem todos os passos (features/estado/$FEAT_ISSUE.md). A rodada seguinte continua."; exit 4 ;;
            *) FEAT_DIFF="" FEAT_ISSUE="" ;;
            esac
        fi
        if [ -z "$FEAT_DIFF" ]; then
        painel 4 "onde mexer no codigo, e o plano (o planejador e 2 criticos)"
        AUTO_PICK=1 etapa_plano
        novo plano.json || { rel "PAROU: o planejador nao respondeu"; exit 1; }
        rel "4. plano: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(len(d.get('places',[])),'lugares,',len(d.get('check',[])),'problemas na checagem')" "$RUN/plano.json")"
        # um plano sem lugar no codigo que recebeu nao da patch: em 2026-10-30 os 3 geradores do game-A gastaram 20 min
        # num lugar que um fato tinha tirado
        # so sem medicao (aviso, fps): numa falha o plano 4b, com os valores, decide. Em 2026-10-30 esta parada cortou
        # o game-A antes da probe nova fs-reads rodar
        if [ "$obj" != falha ] &&
            [ "$(python3 -I -c "import json,sys;print(len(json.load(open(sys.argv[1])).get('places',[])))" "$RUN/plano.json")" = 0 ]; then
            # 2026-11-03: um plano sem lugar e uma resposta ruim do planejador, nao uma falha do lab. A rodada seguinte
            # sobe de nivel, como num aviso que os geradores nao tiram. No nivel 3, o aviso vai para desistidos
            if [ "$obj" = aviso ] && [ "${NIVEL:-1}" -ge 3 ] && [ -n "$idnow" ] && [ -s "$RUN/alvo.txt" ]; then
                mkdir -p "$HERE/desistidos"; cat "$RUN/alvo.txt" >> "$DESISTIDOS"
                rel "PROXIMA: o plano nao tem lugar no codigo que o modelo recebeu (plano.json, fora) nos 3 niveis. O aviso vai para desistidos/$idnow-$TARGET.txt, e a rodada seguinte parte do aviso seguinte."; exit 3
            fi
            if [ -n "${SNX_ATE_CORRIGIR:-}" ] || [ "${NIVEL:-1}" -lt 3 ]; then
                rel "PROXIMA: o plano nao tem lugar no codigo que o modelo recebeu (plano.json, fora). A rodada seguinte tenta de novo (nivel $(( ${NIVEL:-1} % 3 + 1 )))."; exit 4
            fi
            rel "PAROU: o plano nao tem lugar no codigo que o modelo recebeu (plano.json, fora)"; exit 1
        fi
        if [ "$(cat "$RUN/objetivo.txt")" = falha ]; then
        painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
        AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-opus-5-5) AUTO_PICK=1 etapa_investigar
        novo investigacao.json || { rel "PAROU: o investigador nao respondeu"; exit 1; }
        rel "5. investigacao: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(len(d.get('conditions',[])),'condicoes, faltam:',', '.join(d.get('values_needed',[])[:4]))" "$RUN/investigacao.json")"
        # 6. todos os diagnosticos cuja descricao cita a categoria, juntos
        local i=0 pick=0 f probes=""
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
        if [ $pick -eq 0 ]; then
            rel "PAROU: nenhum diagnostico em probes/ cita $cat. Escreva um (probes/<nome>.patch e .txt)."; exit 1
        fi
        painel 6 "os valores que faltam, com os diagnosticos de probes/ no jogo"
        AUTO_PICK=$pick AUTO_PROBES=$probes etapa_medir
        novo valores.txt || { rel "PAROU: a medicao nao gravou valores (veja medicao.log e o ultimo print)"; exit 1; }
        rel "6. medicao com$probes: $(grep -c 'probe:' "$RUN/valores.txt") linhas probe, $(grep -c 'probe: entry' "$RUN/valores.txt") argumentos lidos da pilha"
        fi
        # 5 de novo: o investigador relê o codigo com os valores medidos, e a lista do que falta encolhe
        painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
        AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-opus-5-5) AUTO_PICK=1 etapa_investigar
        rel "5b. investigacao com os valores: faltam: $(python3 -I -c "import json,sys;print(', '.join(json.load(open(sys.argv[1])).get('values_needed',[])[:4]) or 'nada')" "$RUN/investigacao.json")"
        # 6b: o que a investigacao ainda pede vira uma probe nova, escrita por um modelo gratis do opencode
        # (write_probe.py, opcao C do Fernando, 2026-10-30). Uma probe nova por rodada, e a medicao roda de novo com ela
        if [ ! -e "$RUN/probe-auto.txt" ] && python3 -I -c "import json,sys;sys.exit(0 if json.load(open(sys.argv[1])).get('values_needed') else 1)" "$RUN/investigacao.json"; then
            local nova rc
            nova=$(python3 -I "$HERE/write_probe.py" "$RUN" "$SRC" "$cat" 2>> "$RUN/probe-auto.err"); rc=$?
            printf '%s\n' "$nova" > "$RUN/probe-auto.txt"
            if [ $rc -eq 0 ]; then
                rel "6b. probe nova: $nova ($(head -1 "$HERE/probes/$nova.txt" | cut -c1-120))"
                AUTO_PICK=$pick AUTO_PROBES="$probes $nova" etapa_medir
                novo valores.txt && rel "6c. medicao com$probes $nova: $(grep -c 'probe:' "$RUN/valores.txt") linhas probe"
                painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
        AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-opus-5-5) AUTO_PICK=1 etapa_investigar
                rel "5c. investigacao com os valores novos: faltam: $(python3 -I -c "import json,sys;print(', '.join(json.load(open(sys.argv[1])).get('values_needed',[])[:4]) or 'nada')" "$RUN/investigacao.json")"
            else
                rel "6b. sem probe nova: $(printf '%s' "$nova" | cut -c1-200)"
            fi
        fi
        # 6d: um registrador num endereco do codigo do jogo ("w9 at e2b6164"), que nenhuma probe do runtime le. O
        # pcs-at.patch poe um gancho antes de cada endereco, e o jogo e recompilado com ele (Fernando, 2026-10-30)
        local pcs
        pcs=$(python3 -I "$HERE/pcs_needed.py" "$RUN/investigacao.json" 2>> "$RUN/pcs-at.err")
        if [ -n "$pcs" ] && [ ! -e "$RUN/pcs-at.txt" ]; then
            printf '%s\n' "$pcs" > "$RUN/pcs-at.txt"
            painel 6 "os registradores do jogo antes de $(printf '%s' "$pcs" | tr ',' '\n' | wc -l | tr -d ' ') enderecos (o jogo recompilado com o gancho)"
            AUTO_PICK=$pick AUTO_PROBES="$probes pcs-at" PROBE_PCS=$pcs etapa_medir
            if novo valores.txt; then
                rel "6d. registradores em enderecos ($pcs): $(grep -c -E '^- (these listed addresses|the instruction at|registers before)' "$RUN/valores.txt") fatos do caminho"
                painel 5 "o que o codigo do jogo confere antes da falha (tools/disasm.py)"
                AUTO_MODELO=$([ "${NIVEL:-1}" -ge 2 ] && echo claude/claude-opus-5-5) AUTO_PICK=1 etapa_investigar
                rel "5d. investigacao com os registradores: faltam: $(python3 -I -c "import json,sys;print(', '.join(json.load(open(sys.argv[1])).get('values_needed',[])[:4]) or 'nada')" "$RUN/investigacao.json")"
            else
                rel "6d. a medicao com o gancho nao gravou valores (veja recompile-pcs.txt e medicao.log)"
            fi
        fi
        # 4b: o plano de novo, com os valores: uma chamada que falhou na medicao vira lugar e evidencia
        painel 4 "onde mexer no codigo, e o plano (o planejador e 2 criticos)"
        AUTO_PICK=1 etapa_plano
        rel "4b. plano com os valores: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])))" "$RUN/plano.json")"
        # 4v: o opencode confere o plano. Um PROBLEMA faz o planejador rodar mais uma vez, com o problema no prompt
        local v
        if [ -n "${VALIDA_OC:-}" ]; then
            painel 4 "o revisor (nivel $NIVEL) confere o plano"
            [ "$NIVEL" = 1 ] && solta_modelos   # o gerador sai da memoria antes do revisor local
            v=$(SNX_NIVEL=$NIVEL python3 -I "$HERE/validate_step.py" plan "$RUN" "$SRC" 2>> "$RUN/valida.err")
            rel "4v. revisor nivel $NIVEL, plano: $v"
            case $v in PROBLEMA*)
                export SNX_REVISAO=$RUN/valida-plan.txt
                AUTO_PICK=1 etapa_plano
                unset SNX_REVISAO
                rel "4c. plano revisto: $(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])))" "$RUN/plano.json")" ;;
            esac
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
        # 7 a 9: ate 3 geradores. O teste e o jogo no iPhone julgam cada patch: uma falha igual passa para o proximo
        local tentativa modelo resultado=""
        local nger=3   # os geradores que faltam, para o painel
        # os numeros da lista MODELOS: nivel 1 qwen3.8, gpt-oss, qwen3.6; nivel 2 nemotron-3-ultra (OpenRouter, o que
        # achou o layout_for em 2026-10-30), kimi-k3 e qwen-3.8-max (apinex); nivel 3 o Claude Code Opus 5.5
        local geradores
        geradores=$(geradores_do_nivel)
        # AUTO_PATCH=<diff> (Fernando, 2026-10-31): a rodada usa esse diff no lugar de um gerador, e segue da etapa 8. Para
        # o replay da rodada de 2026-10-30 23:38, que parou antes da etapa 8 com o patch certo do layout_for
        [ -n "${AUTO_PATCH:-}" ] && geradores="11"
        # 3 respostas de cada gerador local, em temperaturas diferentes (2026-11-03): a 1a a 0.2, e a 2a e a 3a
        # (SNX_AMOSTRAS) so quando a de antes nao chegou ao jogo. Vai para o jogo so a 1a que aplica, compila e passa no
        # ctest. So o Ollama recebe a temperatura: o opencode e o Claude Code dao uma resposta
        local g lista="" temp no_jogo=""
        for g in $geradores; do
            lista="$lista $g"
            if [ -z "${AUTO_PATCH:-}" ] && ! remoto "${MODELOS[$((g - 1))]}"; then
                for temp in ${SNX_AMOSTRAS-0.5 0.8}; do lista="$lista $g@$temp"; done
            fi
        done
        geradores=${lista# }
        # a rodada de feature: a soma dos passos e o unico patch, sem a fila e sem geradores
        [ -n "${FEAT_DIFF:-}" ] && geradores="f:$FEAT_DIFF"
        local reais=$geradores filas cand_file="" feat_file="" feat_res=""
        filas=$(candidatos_da_falha)
        [ -n "$filas" ] && [ -z "${AUTO_PATCH:-}" ] && [ -z "${FEAT_DIFF:-}" ] && geradores="$filas$geradores" &&
            rel "7. fila: $(set -- $filas; echo $#) candidato(s) que passaram no ctest sem veredito do jogo vao antes dos geradores"
        nger=$(set -- $geradores; echo $#)
        for tentativa in $geradores; do
            cand_file="" temp="" feat_file=""
            case $tentativa in
            c:*) cand_file=${tentativa#c:}; tentativa=${reais%% *} ;;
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
            fi
            # Fernando, 2026-10-31: 106 respostas sem diff, muitas com o mecanismo em texto. O mesmo gerador recebe a
            # resposta dele e escreve so o diff, uma vez. O texto vai para tentativas.txt, para o gerador seguinte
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
            if ! novo patch.diff; then rel "7. $modelo: sem patch (patch-reply.md)"; continue; fi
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
            rel "7. $modelo: patch de $(git -C "$SRC" apply --numstat --recount "$RUN/patch.diff" 2>/dev/null | awk '{a+=$1;d+=$2} END{print a"+ "d"-"}') linhas"
            # 7v: o opencode confere o patch. Um PROBLEMA faz o mesmo gerador escrever de novo, com o problema no prompt.
            # Uma feature nao tem plano nesta rodada, e cada passo passou no proprio teste: o jogo e a revisao 9b decidem
            if [ -n "${VALIDA_OC:-}" ] && [ -z "$feat_file" ]; then
                painel 7 "o revisor (nivel $NIVEL) confere o patch do $modelo" "$nger"
                [ "$NIVEL" = 1 ] && solta_modelos   # o gerador sai da memoria antes do revisor local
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
                    if ! novo patch.diff; then rel "7c. $modelo: sem patch revisto"; continue; fi
                    cp "$RUN/patch.diff" "$RUN/patch-$modelo.diff"; cp "$RUN/patch-reply.md" "$RUN/patch-reply-$modelo.md"
                    rel "7c. $modelo: patch revisto de $(git -C "$SRC" apply --numstat --recount "$RUN/patch.diff" 2>/dev/null | awk '{a+=$1;d+=$2} END{print a"+ "d"-"}') linhas" ;;
                esac
            fi
            : > "$RUN/teste.txt"   # o resultado de um modelo antes nao vale para este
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
                  grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
                continue
            fi
            painel 8 "o build e o ctest com o patch do $modelo" "$nger"
            AUTO_REPLY=memory etapa_teste
            rel "8. $modelo: teste $(head -1 "$RUN/teste.txt" 2>/dev/null)"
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
                    SNX_TESTADOR_REUSA=1 AUTO_REPLY=memory etapa_teste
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
                mv "$RUN/patch.diff" "$RUN/patch-nome-errado-$modelo.diff"
                export SNX_REVISAO=$RUN/nomes.txt
                AUTO_MODELO=${MODELOS[$((tentativa - 1))]} etapa_patch
                unset SNX_REVISAO
                if novo patch.diff && git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2> "$RUN/patch-check.txt"; then
                    cp "$RUN/patch.diff" "$RUN/patch-$modelo.diff"; cp "$RUN/patch-reply.md" "$RUN/patch-reply-$modelo.md"
                    : > "$RUN/teste.txt"
                    painel 8 "o build e o ctest com o patch do $modelo, com os nomes da arvore" "$nger"
                    AUTO_REPLY=memory etapa_teste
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
                  grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
                continue
            fi
            # passou no ctest: entra na fila ate o jogo dar um veredito (um candidato ja esta nela)
            [ -z "$cand_file" ] && no_jogo="$no_jogo $tentativa"   # as outras respostas dele ficam de fora
            [ -z "$cand_file" ] && cand_file=$(candidato_guarda "$modelo")
            painel 9 "o jogo no $TARGET com o patch do $modelo: o objetivo mudou?" "$nger"
            rm -f "$RUN/jogo.txt"   # o veredito de um patch de antes nao vale para este
            AUTO_PROBES=$(lista_probes "$cat") etapa_jogo
            resultado=$(cat "$RUN/jogo.txt" 2>/dev/null)
            [ -n "$feat_file" ] && feat_res=$resultado
            rel "9. $modelo: ${resultado:-sem resultado do jogo}"
            if [ -n "$resultado" ]; then candidato_tira "$cand_file"
            else rel "9. $modelo: sem veredito, o patch fica na fila de candidatos ($(cand_dir))"; fi
            {   # o historico que o proximo gerador le (gen_patch.py): o que ja foi tentado e o que o jogo disse
                printf '## %s, %s: %s\n' "$(date '+%H:%M')" "$modelo" "${resultado:-sem resultado}"
                [ -s "$RUN/tela.txt" ] && cat "$RUN/tela.txt"   # as bibliotecas de shader, os pipelines e o brilho da tela
                grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20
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
                painel 10 "3 modelos do opencode revisam o patch do $modelo, cada um sem ver os outros. Se nenhum recusar, vira commit local" "$nger"
                revisao=$(python3 -I "$HERE/review_patch.py" "$RUN" "$SRC" 2>> "$RUN/revisao.err")
                printf '%s\n' "$revisao" > "$RUN/revisao.txt"
                rel "9b. revisao: $revisao"
                case $revisao in
                RECUSA*)
                    { printf '## %s, %s: o revisor recusou: %s\n' "$(date '+%H:%M')" "$modelo" "${revisao#RECUSA: }"
                      grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
                    resultado=""; continue ;;
                APROVA*) ;;
                *) registra_patch "$modelo" "$resultado (sem revisao)"
                   rel "PAROU: nenhum modelo do opencode revisou o patch de $modelo. Ele esta em PATCHES.md, sem revisao"; exit 1 ;;
                esac
                break ;;
            esac
            resultado=""
        done
        # o estado da feature: feita (MELHOROU ou MUDOU), testada (IGUAL ou PIOROU), ou mais uma vez sem veredito
        if [ -n "${FEAT_ISSUE:-}" ]; then
            python3 -I "$HERE/feature.py" marca "$FEAT_ISSUE" jogo "${feat_res:-sem veredito do jogo: $(tail -1 "$RUN/relatorio.md" | cut -c12-200)}" ||
                rel "feature: o estado da #$FEAT_ISSUE nao foi gravado"
            rel "feature #$FEAT_ISSUE: $(grep -m1 '^- estado:' "$HERE/features/estado/$FEAT_ISSUE.md" 2>/dev/null)"
        fi
        if [ -z "$resultado" ]; then
            # Fernando, 2026-10-31: um aviso passa pelos 3 niveis antes de ir para desistidos. Antes ia no nivel 1, o
            # status 3 zerava a contagem, e o opencode e o Claude Code nunca entravam (10 rodadas no nivel 1, 2026-10-31)
            if [ "$obj" = aviso ] && [ "${NIVEL:-1}" -lt 3 ]; then
                rel "PROXIMA: nenhum dos 3 geradores do nivel ${NIVEL:-1} tirou o aviso. A rodada seguinte tenta o mesmo aviso no nivel $(( ${NIVEL:-1} + 1 ))."; exit 4
            fi
            if [ "$obj" = aviso ] && [ -n "$idnow" ] && [ -s "$RUN/alvo.txt" ]; then
                mkdir -p "$HERE/desistidos"; cat "$RUN/alvo.txt" >> "$DESISTIDOS"
                rel "PROXIMA: nenhum dos 3 geradores tirou o aviso. Ele vai para desistidos/$idnow-$TARGET.txt (apague a linha para tentar de novo), e a rodada seguinte parte do aviso seguinte."; exit 3
            fi
            if [ -n "${SNX_ATE_CORRIGIR:-}" ]; then
                rel "PROXIMA: nenhum dos 3 geradores mudou a falha. Modo ate corrigir: a rodada seguinte tenta de novo, com estas tentativas no historico."; exit 4
            fi
            # a escala vale tambem fora do modo ate corrigir: os niveis 2 e 3 rodam so quando o de antes falhou
            if [ "${NIVEL:-1}" -lt 3 ]; then
                rel "PROXIMA: nenhum dos 3 geradores do nivel ${NIVEL:-1} mudou a falha. A rodada seguinte sobe para o nivel $(( ${NIVEL:-1} + 1 ))."; exit 4
            fi
            rel "FIM: nenhum dos 3 geradores mudou a falha. A investigacao e os valores ficam para uma pessoa."; exit 1
        fi
        printf '%s\n' "$RUN" > "$RODADAS/.ultima-aceita"
        registra_patch "$modelo" "$resultado"
        # Fernando, 2026-10-30: a patch that the judge and the opencode reviewer accept becomes a commit on the local
        # branch logcls/aceitos (~/snx-lab/wt-commits), for a PR that he opens with a person. Never a push
        local commit
        commit=$(python3 -I "$HERE/commit_patch.py" "$RUN" "$src0" "$modelo" "$resultado" "$(cat "$RUN/revisao.txt" 2>/dev/null)" "$TARGET" 2>> "$RUN/commit.err")
        rel "10. commit: ${commit:-PENDENTE: commit_patch.py nao respondeu (commit.err)}"
        # um commit PENDENTE (o 1Password travado, 2026-10-31): o patch vai para $PENDENTES, e as passadas seguintes o
        # poem na base depois dos de $ACEITOS_BRANCH. commita-pendentes.sh faz os commits com o Fernando no Mac
        case $commit in COMMIT*) ;; *)
            mkdir -p "$PENDENTES"
            cp "$RUN/patch.diff" "$PENDENTES/$(basename "$RUN").diff"
            printf '%q ' env SNX_COMMIT_BRANCH="$ACEITOS_BRANCH" SNX_COMMIT_WT="$ACEITOS_WT" python3 -I "$HERE/commit_patch.py" "$RUN" "$src0" "$modelo" "$resultado" "$(cat "$RUN/revisao.txt" 2>/dev/null)" "$TARGET" > "$PENDENTES/$(basename "$RUN").cmd"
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
    # seguidos: a passada roda a noite inteira. A 3a parada seguida encerra, porque a causa e fixa
    if [ -n "${SNX_EXPLORA:-}" ] && [ $status -eq 1 ]; then
        paradas=$((${paradas:-0} + 1))
        if [ $paradas -lt 3 ]; then
            aviso "Teste exploratorio: a rodada parou ($paradas seguida(s)). Tento de novo em 2 min."
            sleep 120
            # o app do iPhone pode ser o da etapa 9 de antes (sem o autorun, 2026-11-01 00:46): o da base vai de novo
            if [ "$TARGET" = ios ]; then
                instala_base_ios "$SRC" "$acum" || aviso "O app da base nao instalou de novo ($RODADAS/base-instalada.txt)."
            fi
            status=3
        else
            erro "Teste exploratorio: 3 paradas seguidas. Encerro a passada (veja o relatorio.md da ultima rodada)."
        fi
    else
        paradas=0
    fi
    if [ $status -eq 4 ]; then falhas=$((falhas + 1)); else falhas=0; fi
    RUN=$(ls -1d "$RODADAS"/*/ 2>/dev/null | tail -1); RUN=${RUN%/}
    # uma morte por memoria vai ao nivel 3 (o Opus) em cada rodada sem mudanca (2026-11-04, Fernando: "faca todas as
    # melhorias"): os geradores dos niveis 1 e 2 escrevem patches pequenos, nomes que nao existem e codigo que nao compila,
    # e o jogo precisa de centenas de MiB a menos. Antes era so depois de uma rodada, e a pasta simbolos em RODADAS fazia
    # este teste ler a rodada errada, e nenhuma rodada da noite de 2026-11-04 chegou ao Opus
    if [ $status -eq 4 ] && [ -n "$RUN" ] &&
        grep -qsE '"category": *"(GPU_OOM|KILLED_BY_SYSTEM|HOST_ABORT_OOM_OR_DRIVER)"' "$RUN/analysis.json"; then
        falhas=2   # NIVEL=$((falhas % 3 + 1)) da 3
        info "Morte por memoria: a rodada seguinte usa o nivel 3 (o Opus)."
    fi
    diario_junta   # as tentativas desta rodada entram no diario da falha
    # a etapa das melhorias (2026-11-02): o melhorias.py escreve em MELHORIAS.md as melhorias possiveis do pipeline, pelas
    # regras e por um modelo local. O aplica_melhoria.py implementa uma delas. Nunca param a rodada: um erro vira uma linha
    if [ -n "$RUN" ] && [ -d "$RUN" ]; then
        python3 -I "$HERE/melhorias.py" "$RUN" "$HERE/MELHORIAS.md" "$RODADAS" "${TEMPOS0:-}" > "$RUN/melhorias.txt" 2>&1 ||
            rel "melhorias: $(grep -m1 '^melhorias: erro' "$RUN/melhorias.txt" || tail -1 "$RUN/melhorias.txt" | cut -c1-200)"
        [ -s "$RUN/melhorias.txt" ] && ! grep -q '^melhorias: erro' "$RUN/melhorias.txt" &&
            rel "melhorias: $(grep -c '^M[0-9]' "$RUN/melhorias.txt") entrada(s) nova(s) em MELHORIAS.md"
        # o pipeline implementa uma entrada aberta por rodada (Fernando, 2026-11-02): o patch do modelo, a sintaxe e o
        # testa-pipeline.sh, e o commit so quando tudo passa. SNX_APLICA_MELHORIAS=0 desliga
        if [ "${SNX_APLICA_MELHORIAS:-1}" != 0 ]; then
            python3 -I "$HERE/aplica_melhoria.py" "$HERE/MELHORIAS.md" > "$RUN/aplica-melhoria.txt" 2>&1
            rel "$(tail -1 "$RUN/aplica-melhoria.txt" | cut -c1-220)"
        fi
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
    *) echo "" ;;
    esac
}

# ---- etapa 4: gerador de patch (modelo maior)
etapa_patch() {
    [ -z "$AUTO" ] && [ ! -e "$RUN/.historico" ] && { historico; diario_herda; }   # os fatos e o diario tambem no semi-automatico
    titulo "Etapa 7: gerador de patch"
    tem analysis.json || { aviso "Faca a etapa 3 antes."; pausa; return; }
    # a fila de candidatos (Fernando, 2026-11-01): patches que passaram no ctest e ficaram sem veredito do jogo
    rm -f "$RUN/.candidato"
    if [ -z "$AUTO" ] && tem scan.json; then
        local filas=() c
        for c in $(candidatos_da_falha); do filas+=("${c#c:}"); done
        if [ ${#filas[@]} -gt 0 ]; then
            local nomes=()
            for c in "${filas[@]}"; do nomes+=("Candidato da fila: $(basename "$c" .diff) ($(grep -c '^[-+][^-+]' "$c") linhas)"); done
            menu "Ha ${#filas[@]} patch(es) na fila: passaram no ctest e nao tiveram veredito do jogo" "${nomes[@]}" "Nao: gerar um patch novo"
            if [ "$ESCOLHA" -le ${#filas[@]} ]; then
                c=${filas[$((ESCOLHA - 1))]}
                cp "$c" "$RUN/patch.diff"; : > "$RUN/patch-reply.md"
                printf '%s\n' "$c" > "$RUN/.candidato"
                if git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2>"$RUN/patch-check.txt"; then
                    ok "O candidato aplica no $SRC."
                    sim "Seguir pra etapa 8 (testar)?" && etapa_teste
                else
                    erro "O candidato nao aplica mais na base: ele sai da fila."; head -3 "$RUN/patch-check.txt"
                    candidato_tira "$c"; pausa
                fi
                return
            fi
        fi
    fi
    tem plano.json || aviso "Sem plano (etapa 4). O gerador vai usar so a sugestao da categoria."
    local cat s
    cat=$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1]))['category'])" "$RUN/analysis.json")
    s=$(sugestao "$cat")
    if tem plano.json; then
        s=$(python3 -I -c "
import json,sys
p=json.load(open(sys.argv[1]))
print(' '.join('%s:%d-%d' % (x['file'], max(1, x['first'] - 20), x['last'] + 20) for x in p.get('places', [])))
" "$RUN/plano.json")
        info "Trechos do plano (etapa 4), com 20 linhas a mais de cada lado."
    fi
    info "Categoria: $cat"
    info "Diga os arquivos (caminho a partir de src/ do repo), separados por espaco."
    info "Opcional: um trecho por arquivo, como src/nx/memory/mem.c:200-420. Sem trecho = as primeiras 400 linhas."
    pergunta "Arquivos" "$s"
    local specs=$REPLY sp
    for sp in $specs; do
        [ -f "$SRC/${sp%%:*}" ] || { erro "Nao existe: $SRC/${sp%%:*}"; pausa; return; }
    done
    escolhe_modelo "Modelo do gerador:" 5 || return
    local m=$MODELO
    remoto "$m" || precisa_ollama || { pausa; return; }
    info "Gerando com $m (pode levar alguns minutos)..."
    # shellcheck disable=SC2086
    python3 -I -B "$HERE/gen_patch.py" "$m" "$RUN" "$SRC" $specs || { erro "O gerador falhou."; pausa; return; }
    sed -n '1,60p' "$RUN/patch-reply.md"
    info "(resposta inteira em $RUN/patch-reply.md)"
    if tem patch.diff; then
        if git -C "$SRC" apply --check --recount "$RUN/patch.diff" 2>"$RUN/patch-check.txt"; then
            ok "O patch aplica no $SRC."
            sim "Seguir pra etapa 8 (testar)?" && etapa_teste
            return
        fi
        erro "O patch nao aplica:"; head -5 "$RUN/patch-check.txt"
        info "Rode a etapa 4 de novo, com outro trecho ou outro modelo."
    fi
    pausa
}

# ---- etapa 5: testador (sem IA): aplica, compila e roda o ctest
# M080 (2026-11-04): o testador escreve um teste novo (write_test.py) para o mecanismo do plano, e o roda sem o patch
# (deve falhar) e com o patch (deve passar). O resultado vai para teste-novo.txt. Em 2026-10-31 um patch que so apagava
# o aviso passou no ctest, porque o ctest so roda os testes que ja existem. Um teste que nao compila, ou que passa sem o
# patch, so vira nota. Um teste que falha com o patch da FALHOU uma vez (o auto manda o patch de volta ao gerador com
# SNX_TESTADOR_REUSA=1). Na segunda vez o mesmo teste so vira nota: o teste de um modelo tambem pode estar errado
teste_novo_roda() {   # NAO_COMPILA, PASSA ou FALHA do lab_novo na $TESTE de agora
    (cd "$TESTE" && nice -n 10 cmake --build --preset macos --parallel "$JOBS" --target "$1") >> "$RUN/teste-novo-build.txt" 2>&1 < /dev/null || { echo NAO_COMPILA; return; }
    if ctest --test-dir "$TESTE/build/macos" -R '^lab_novo$' --output-on-failure >> "$RUN/teste-novo-ctest.txt" 2>&1; then echo PASSA; else echo FALHA; fi
}
testador_novo() {
    [ "${SNX_TESTADOR:-on}" = off ] && return 0
    tem plano.json || return 0
    # Opus writes the test, not the generator's local model: qwen3.6 looped before === CMAKE (Fernando, 2026-11-04)
    local modelo=${SNX_TESTADOR_MODELO:-claude/claude-opus-5-5} alvo sem com
    if [ -z "${SNX_TESTADOR_REUSA:-}" ] || [ ! -s "$RUN/teste-novo.diff" ]; then
        rm -f "$RUN/teste-novo.diff"
        if ! python3 -I -B "$HERE/write_test.py" "$modelo" "$RUN" "$TESTE" > "$RUN/teste-novo-gera.txt" 2>&1; then
            printf 'sem teste novo (%s)\n' "$(tail -1 "$RUN/teste-novo-gera.txt" | cut -c1-140)" > "$RUN/teste-novo.txt"; return 0
        fi
    fi
    alvo=$(cat "$RUN/teste-novo-alvo.txt")
    if ! git -C "$TESTE" apply --recount "$RUN/teste-novo.diff" 2> "$RUN/teste-novo-build.txt"; then
        printf 'sem teste novo (o diff do teste nao aplicou)\n' > "$RUN/teste-novo.txt"; return 0
    fi
    : > "$RUN/teste-novo-build.txt"; : > "$RUN/teste-novo-ctest.txt"
    # sem o patch primeiro: no fim o build fica com o patch, como a etapa 9 espera
    git -C "$TESTE" apply -R --recount "$RUN/patch.diff"
    sem=$(teste_novo_roda "$alvo")
    git -C "$TESTE" apply --recount "$RUN/patch.diff"
    com=$(teste_novo_roda "$alvo")
    git -C "$TESTE" apply -R --recount "$RUN/teste-novo.diff"
    case "$com/$sem" in
        PASSA/FALHA) echo "o teste novo prova o patch (falha sem ele, passa com ele)" ;;
        PASSA/PASSA) echo "nota: o teste novo passa tambem sem o patch, entao nao prova nada" ;;
        PASSA/NAO_COMPILA) echo "nota: o teste novo usa um nome novo do patch e nao compila sem ele" ;;
        NAO_COMPILA/*) echo "nota: o teste novo nao compila (teste-novo-build.txt)" ;;
        FALHA/*) if [ -n "${SNX_TESTADOR_REUSA:-}" ]; then echo "nota: o teste novo ainda falha com o patch novo (o jogo decide)"
                 else echo "FALHA COM O PATCH: o teste novo falha com o patch (sem o patch: $sem)"; fi ;;
    esac > "$RUN/teste-novo.txt"
    if grep -q '^FALHA COM O PATCH' "$RUN/teste-novo.txt"; then
        { printf 'A new test, tests/lab_novo.c, checks the mechanism of the plan. It fails with your patch. Its output:\n'
          grep -v '^[[:space:]]*$' "$RUN/teste-novo-ctest.txt" | tail -30
          printf '\nThe test:\n'; sed -n 's/^+//p' "$RUN/teste-novo.diff" | sed '/^++ b\//d' | head -200
          printf '\nWrite the change again so that this test passes, as blocks of old and new text (FILE:, <<<<<<< OLD, =======, >>>>>>> NEW).\n'; } > "$RUN/teste-novo-revisao.txt"
    fi
    return 0
}

etapa_teste() {
    titulo "Etapa 8: testador (compila e roda os testes)"
    tem patch.diff || { aviso "Faca a etapa 7 antes."; pausa; return; }
    # as hard rules do AGENTS.md antes de mexer na worktree (regras.py, 2026-11-02). O PR de uma pessoa (SNX_PR) e
    # testado mesmo assim: regras.txt vai para o relatorio do PR
    if ! python3 -I "$HERE/regras.py" "$RUN/patch.diff" > "$RUN/regras.txt" && [ -z "${SNX_PR:-}" ]; then
        printf 'FALHOU (o patch quebra uma regra do AGENTS.md)\n' > "$RUN/teste.txt"; cat "$RUN/regras.txt" >> "$RUN/teste.txt"
        erro "O patch quebra uma regra do AGENTS.md:"; head -3 "$RUN/regras.txt"; pausa; return
    fi
    local base
    base=$(git -C "$SRC" rev-parse HEAD)
    if [ ! -e "$TESTE/.git" ]; then
        info "Criando a worktree $TESTE (uma vez so)..."
        git -C "$SRC" worktree add --detach "$TESTE" "$base" >/dev/null || { erro "Nao criei a worktree."; pausa; return; }
    fi
    if [ -n "$(git -C "$TESTE" status --porcelain --untracked-files=no)" ]; then
        aviso "A $TESTE tem um patch de antes:"; git -C "$TESTE" diff --stat | tail -3
        sim "Desfazer esse patch e aplicar o desta rodada?" || return
        git -C "$TESTE" diff > "$RUN/wt-test-anterior.diff"
        limpa_teste
    fi
    git -C "$TESTE" checkout -q --detach "$base"
    apply_base
    if ! git -C "$TESTE" apply --recount "$RUN/patch.diff"; then
        # o motivo vai para o teste.txt: sem ele, o modo automatico mostrava "teste " vazio (2026-10-30)
        printf 'FALHOU (o patch nao aplicou)\nbase %s, patch %s\n' "$base" "$RUN/patch.diff" > "$RUN/teste.txt"
        erro "O patch nao aplicou."; pausa; return
    fi
    # segundos antes do build de minutos: em 2026-10-30 um "duplicate case value" custou um build inteiro
    if ! python3 -I "$HERE/check_compile.py" "$TESTE" > "$RUN/patch-compila.txt" 2>&1; then
        cp "$RUN/patch-compila.txt" "$RUN/build.txt"
        printf 'FALHOU (o build falhou)\nbase %s, patch %s: check_compile.py\n' "$base" "$RUN/patch.diff" > "$RUN/teste.txt"
        erro "O patch nao compila:"; grep -m3 'error:' "$RUN/patch-compila.txt"; pausa; return
    fi
    # Fernando, 2026-10-30: a pergunta nao dizia o que escolher. Agora diz o que cada escolha roda e quanto demora
    if [ -z "$AUTO" ]; then
        local ntot nmem
        ntot=$(ctest --test-dir "$TOOLS/build/macos" -N 2>/dev/null | sed -nE 's/^Total Tests: ([0-9]+)/\1/p')
        nmem=$(ctest --test-dir "$TOOLS/build/macos" -N -R memory 2>/dev/null | sed -nE 's/^Total Tests: ([0-9]+)/\1/p')
        info "Quais testes rodar depois do build:"
        info "  Enter (vazio): todos os ${ntot:-?} testes, uns 3 min. Recomendado: pega tambem os testes de fora da area do patch."
        info "  memory: os ${nmem:-?} testes de memoria, em segundos. E o que o modo automatico roda."
        info "  Outro filtro: uma parte do nome do teste (ctest -R), por exemplo swipc ou svc."
    fi
    pergunta "Filtro do ctest (-R), vazio = todos" ""
    local filtro=$REPLY
    # tempos.tsv:759: a etapa 8 levou 119 s, e a mediana das ultimas 20 e 31 s. A espera antes do build (wait_machine_free,
    # o lock e a memoria livre de antes_de_pesar) vai para espera-teste.txt, e uma espera de mais de 60 s vira um aviso
    local espera0 espera
    espera0=$(date +%s)
    rm -f "$RUN/.build-inicio"
    wait_machine_free
    info "Compilando (a primeira vez demora mais)..."
    local res=FALHOU motivo=
    if ! (cd "$TESTE" && antes_de_pesar "o build" && date +%s > "$RUN/.build-inicio" && stale_sdk_fix "$TESTE/build/macos" && cmake --preset macos -DLLVM_DIR="$LLVM_MACOS" >/dev/null &&
        nice -n 10 cmake --build --preset macos --parallel "$JOBS") > "$RUN/build.txt" 2>&1 < /dev/null; then
        motivo="o build falhou"
        # um build que falha numa biblioteca de fora (FFmpeg, OpenSSL) e sem erro de compilacao nosso e do lab, nao do
        # patch: em 2026-10-29 o Xcode trocou o SDK 27.0 pelo 27.2, e o make do FFmpeg pedia o SDKSettings.json antigo
        if ! grep -q 'error:' "$RUN/build.txt" && grep -qE '^FAILED: .*(ffmpeg|openssl|_build-)' "$RUN/build.txt"; then
            motivo="o build do lab falhou fora do patch"
            : > "$RUN/lab-build-falhou"
        fi
    else
        # shellcheck disable=SC2086
        if ctest --test-dir "$TESTE/build/macos" ${filtro:+-R "$filtro"} --output-on-failure > "$RUN/ctest.txt" 2>&1; then
            res=PASSOU
        else
            # cada teste que falhou roda de novo no build do main (sem patch): em 2026-10-29 o unit_cache falhava no
            # main e barrava um patch que nao tinha relacao com ele
            local falhos novos="" antigos="" t
            falhos=$(sed -nE 's/^[[:space:]]*[0-9]+ - ([A-game-A-z0-9_.-]+) \(Failed\).*/\1/p' "$RUN/ctest.txt")  # o ctest poe um tab antes
            for t in $falhos; do
                if ctest --test-dir "$SRC/build/macos" -R "^${t}\$" > /dev/null 2>&1; then novos="$novos $t"; else antigos="$antigos $t"; fi
            done
            printf 'falhas novas com o patch:%s\nfalhas que ja existem no main:%s\n' "${novos:- nenhuma}" "${antigos:- nenhuma}" > "$RUN/ctest-falhas.txt"
            # uma falha nova que so confere o valor que o patch mudou (o assert cita um nome das linhas "+" do
            # patch) e esperada: o teste fixa o comportamento antigo. O patch segue para o jogo como experimento, e
            # o teste fica para atualizar. Em 2026-10-29 o memory_accounting fixava o heap de 8 GiB do layout_for
            local fixa=""
            # num PR (SNX_PR) um teste que quebra e um achado para a pessoa, nunca um experimento
            if [ -n "$novos" ] && [ -z "${SNX_PR:-}" ]; then
                fixa=$(python3 -I - "$RUN/ctest.txt" "$RUN/patch.diff" $novos <<'PY'
import re, sys
ctest, patch, tests = open(sys.argv[1]).read(), open(sys.argv[2]).read(), sys.argv[3:]
names = set(re.findall(r"[A-game-A-z_][A-game-A-z0-9_.]{2,}", "\n".join(l[1:] for l in patch.split("\n") if l.startswith("+") and not l.startswith("+++"))))
names -= {"size", "GIB", "MIB", "u64", "u32", "int", "return", "static", "void", "const"}
ok = []
for t in tests:
    m = re.search(r"Test +#\d+: %s\b.*?(?=\n\s*Start \d+:|\Z)" % re.escape(t), ctest, re.S)
    asserts = [l for l in (m.group(0) if m else "").split("\n") if re.search(r"\.c:\d+: ", l)]
    if asserts and all(any(n in a for n in names) for a in asserts):
        ok.append(t)
print(" ".join(ok) if len(ok) == len(tests) else "")
PY
)
            fi
            if [ -z "$novos" ] && [ -n "$antigos" ]; then
                res=PASSOU; motivo="so falhas que ja existem no main:$antigos"
            elif [ -n "$fixa" ]; then
                res=PASSOU; motivo="experimento: $fixa fixa o valor que o patch muda (atualizar o teste)"
            else
                motivo="o patch quebrou:$novos"
            fi
        fi
    fi
    rm -f "$RUN/teste-novo.txt"
    if [ $res = PASSOU ]; then
        info "Testador: um teste novo para o mecanismo do plano (write_test.py)..."
        testador_novo
        grep -q '^FALHA COM O PATCH' "$RUN/teste-novo.txt" 2>/dev/null && { res=FALHOU; motivo="o teste novo falha com o patch"; }
    fi
    espera=$(( $(cat "$RUN/.build-inicio" 2>/dev/null || date +%s) - espera0 ))
    printf '%s s de espera antes do build (wait_machine_free e antes_de_pesar, as linhas dele em build.txt)\n' "$espera" > "$RUN/espera-teste.txt"
    if [ "$espera" -gt 60 ]; then
        aviso "A etapa 8 esperou $espera s antes do build (a outra passada, o lock ou a memoria livre: veja $RUN/build.txt)."
        [ -n "$AUTO" ] && rel "8. espera de $espera s antes do build (espera-teste.txt, build.txt)"
    fi
    {
        printf '%s %s\n' "$res" "${motivo:+($motivo)}"
        printf 'base %s, patch %s, filtro %s\n' "${base:0:8}" "$RUN/patch.diff" "${filtro:-todos}"
        [ -s "$RUN/teste-novo.txt" ] && head -1 "$RUN/teste-novo.txt"
    } > "$RUN/teste.txt"
    if [ $res = PASSOU ]; then
        ok "PASSOU: build e ctest."
        # no semi-automatico, o patch entra na fila ate a etapa 10 dar um veredito (o automatico faz isso no laco)
        if [ -z "$AUTO" ] && [ ! -s "$RUN/.candidato" ] && tem scan.json; then
            candidato_guarda "manual" > "$RUN/.candidato" && info "O patch entrou na fila de candidatos ate a etapa 10 dar um veredito."
        fi
        tail -3 "$RUN/ctest.txt"
        local pulados
        pulados=$(grep -c 'Skipped' "$RUN/ctest.txt" | tr -d ' ')
        [ "${pulados:-0}" -gt 0 ] && aviso "$((pulados / 2)) teste(s) pulado(s) neste host (codigo 77): $(grep -E '^\s+[0-9]+ - .*Skipped' "$RUN/ctest.txt" | sed -E 's/^ *[0-9]+ - //; s/ \(Skipped\)//' | tr '\n' ' ')"
        aviso "Isto nao prova o fix. Um build nao e um teste: rode o jogo na cena (etapa 9)."
    else
        erro "FALHOU: $motivo."
        if [ "$motivo" = "o build falhou" ]; then grep -nE 'error:' "$RUN/build.txt" | head -8
        else grep -nE 'Failed|\*\*\*' "$RUN/ctest.txt" | head -8; fi
        info "Log completo em $RUN/build.txt e $RUN/ctest.txt"
    fi
    pausa
}

# ---- etapa 6: rodar o jogo no iPhone com o build do teste
# Fernando, 2026-10-30: a etapa 9 se divide em duas. 9: instalar no iPhone o build do teste (com o patch e os
# diagnosticos). 10: rodar o jogo, com o script ou a mao, e comparar com a rodada sem o patch. O modo automatico faz as
# duas em seguida (etapa_jogo)
etapa_jogo() {
    # tempos.tsv:953: a etapa 9 levou 1017 s, e a mediana das ultimas 16 e 386 s. O tempo da instalacao (com a espera
    # de antes_de_pesar), o do jogo e o das 2 runs a mais de um veredito de uma run so (repete_tarde) vao para
    # tempo-jogo.txt, e uma etapa de mais de 800 s vira um aviso
    local t9 t9i t9f
    t9=$(date +%s)
    ESPERA_PESADO=0 T9_REPETE=0
    etapa_instalar_teste || return 0
    t9i=$(date +%s)
    etapa_jogar_teste
    t9f=$(date +%s)
    printf '%s s na instalacao (%s s de espera em antes_de_pesar), %s s no jogo, %s s nas runs a mais (repete_tarde)\n' \
        $((t9i - t9)) "${ESPERA_PESADO:-0}" $((t9f - t9i - T9_REPETE)) "$T9_REPETE" > "$RUN/tempo-jogo.txt"
    if [ $((t9f - t9)) -gt 800 ]; then
        aviso "A etapa 9 levou $((t9f - t9)) s: $(cat "$RUN/tempo-jogo.txt")"
        [ -n "$AUTO" ] && rel "9. etapa lenta, $((t9f - t9)) s: $(cat "$RUN/tempo-jogo.txt") (tempo-jogo.txt)"
    fi
    return 0
}
etapa_instalar_teste() {
    titulo "Etapa 9: instalar o build do teste ($TARGET)"
    tem teste.txt && grep -q '^PASSOU' "$RUN/teste.txt" || { aviso "Faca a etapa 8 com PASSOU antes."; pausa; return 1; }
    if [ "$TARGET" != ios ]; then
        info "No $TARGET nao ha o que instalar: a etapa 10 roda o build da wt-test, com o patch."
        return 0
    fi
    info "Isto compila o app de $TESTE (com o patch e os diagnosticos) e o instala no iPhone. O jogo nao abre."
    info "Precisa: iPhone desbloqueado, no Wi-Fi, sem cabo."
    sim "Instalar agora?" || return 1
    # os diagnosticos vao junto: o log com o patch mostra o que o jogo passou a ver (em 2026-10-29 um IGUAL nao
    # dizia se o patch tinha chegado ao ponto certo). Eles saem da worktree depois da instalacao
    # no modo semi-automatico, os diagnosticos da categoria tambem, como no automatico (lista_probes)
    local d2 aplicados="" probes=${AUTO_PROBES:-}
    if [ -z "$probes" ] && tem analysis.json; then
        probes=$(lista_probes "$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('category') or '')" "$RUN/analysis.json")")
    fi
    # os patches de lab (_autorun-ios, _vkcaps) tambem: sem o _autorun, o modo sem senha deixou o app no menu, e a
    # etapa 9 e as 3 rodadas seguintes de 2026-11-01 00:46 nao tiveram log
    local lab
    for lab in "$HERE"/probes/_*.patch; do
        [ -f "$lab" ] || continue
        git -C "$TESTE" apply "$lab" 2>/dev/null && aplicados="$aplicados $(basename "$lab" .patch)"
    done
    for d2 in $(probes_sempre) $probes; do
        case " $aplicados " in *" $d2 "*) continue ;; esac
        { git -C "$TESTE" apply "$HERE/probes/$d2.patch" 2>/dev/null || git -C "$TESTE" apply -C1 "$HERE/probes/$d2.patch" 2>/dev/null; } && aplicados="$aplicados $d2"
    done
    [ -n "$aplicados" ] && info "Diagnosticos no build:$aplicados"
    local ok=0
    echo desconhecido > "$RODADAS/.app-ios"
    { antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/ios"; antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/macos"
      instala_app_ios teste; } || ok=1
    [ $ok -eq 0 ] && echo teste > "$RODADAS/.app-ios"
    for d2 in $aplicados; do git -C "$TESTE" apply -R "$HERE/probes/$d2.patch" 2>/dev/null || :; done
    if [ $ok -ne 0 ]; then erro "A instalacao falhou."; pausa; return 1; fi
    printf '%s\n' "$(date +%s)" > "$RUN/.instalado"
    ok "O build do teste esta no iPhone. A etapa 10 roda o jogo."
}
etapa_jogar_teste() {
    titulo "Etapa 10: rodar o jogo com o build do teste ($TARGET)"
    tem teste.txt && grep -q '^PASSOU' "$RUN/teste.txt" || { aviso "Faca a etapa 8 com PASSOU antes."; pausa; return; }
    [ "$TARGET" != ios ] || tem .instalado || { aviso "Faca a etapa 9 (instalar) antes."; pausa; return; }
    pergunta_jogo || return
    local g=$JOGO gid antes d obj
    gid=$(game_id "$g")
    obj=$(cat "$RUN/objetivo.txt" 2>/dev/null || echo falha)
    if [ "$TARGET" != ios ]; then
        # o runtime da wt-test (o build da etapa 8, com o patch) roda o jogo neste Mac. Fora do fps, os diagnosticos
        # vao junto (um build a mais, de 1 a 3 minutos): em 2026-10-29 um IGUAL so se explicou pela linha de memoria
        local d2 aplicados=""
        if [ "$obj" != fps ]; then
            for d2 in ${AUTO_PROBES:-}; do { git -C "$TESTE" apply "$HERE/probes/$d2.patch" 2>/dev/null || git -C "$TESTE" apply -C1 "$HERE/probes/$d2.patch" 2>/dev/null; } && aplicados="$aplicados $d2"; done
            [ -n "$aplicados" ] && [ "$TARGET" = macos ] && antes_de_pesar "o build" && (cd "$TESTE" && nice -n 10 cmake --build --preset macos --parallel "$JOBS") > "$RUN/build-jogo.txt" 2>&1 < /dev/null
        fi
        antes=$(date +%s)
        if [ "$obj" = fps ]; then jogar_local "$gid" 60 "$TESTE" --fps_limit=0
        else jogar_local "$gid" 60 "$TESTE" --fps_limit=15; fi
        for d2 in $aplicados; do git -C "$TESTE" apply -R "$HERE/probes/$d2.patch" 2>/dev/null || :; done
    else
        local vazio
        vazio=$(mktemp)
        phone_put "$vazio" "Library/scarletnx/state/recompiled/$gid/$gid.log" || :
        rm -f "$vazio"
        antes=$(date +%s)
        # o jogo com o patch roda pelo menos o dobro do tempo em que a base falhou: em 2026-11-02 dois patches deram
        # MELHOROU em 71 e 77 s de jogo, e a base caia aos 70 s. Um veredito antes da hora da falha nao prova nada
        local secs_t
        secs_t=$(secs_do_teste "$RUN/jogo.log")
        [ "$secs_t" -gt 60 ] && info "O jogo com o patch roda $secs_t s: a base falhou aos $(t_falha "$RUN/jogo.log") s."
        jogar_com_toques "$gid" "$secs_t"
    fi
    if [ "$TARGET" = ios ]; then
        d=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1)
    else
        d=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-$RUNSUF/ 2>/dev/null | head -1)
    fi
    if [ ! -s "${d%/}/game.log" ] || [ "$(stat -f %m "${d%/}/game.log")" -lt "$antes" ]; then
        erro "O jogo nao abriu ou o log e antigo: sem resultado."; pausa; return
    fi
    cp "${d%/}/game.log" "$RUN/jogo-com-patch.log"
    "$SCAN_BIN" --scan-log "$RUN/jogo-com-patch.log" > "$RUN/jogo-com-patch.scan.json" 2>/dev/null
    python3 -I "$HERE/travamento.py" "$RUN/jogo-com-patch.scan.json" "$RUN/jogo-com-patch.log" > /dev/null 2>&1 || :
    python3 -I "$HERE/classify.py" --morte "$RUN/jogo-com-patch.scan.json" "$RUN/jogo-com-patch.log" "${d%/}" > /dev/null 2>&1 || :
    # o veredito (veredito.py, 2026-11-02): o mesmo de antes, e um MELHOROU com a tela preta ou com muitos pipelines que
    # falharam vira MUDOU, com o motivo. As contagens e o brilho vao para tela.txt
    rm -f "$RUN/tela.txt"
    SNX_REPETE=1 HERE="$HERE" TARGET="$TARGET" python3 -I "$HERE/veredito.py" "$RUN" "$obj" "$(cat "$RUN/alvo.txt" 2>/dev/null)" \
        "$(cat "$RUN/fps-antes.txt" 2>/dev/null)" "$(fps_do "$RUN/jogo-com-patch.log")" "${d%/}" > "$RUN/jogo.txt"
    # um MUDOU so por tempo vem de uma run so (2026-11-03): o jogo com o patch roda mais 2 vezes, e o veredito leva as 3
    # vezes (jogo.txt, e dele o diario). MUDOU so se 2 de 3 runs passam de 1,5 vezes o tempo da base
    if uma_run < "$RUN/jogo.txt"; then
        T9_REPETE=$(date +%s)
        info "$(cut -d: -f1 "$RUN/jogo.txt") de uma run so: o jogo com o patch roda mais 2 vezes. 2 de 3 runs tem de concordar."
        if [ "$TARGET" = ios ]; then
            repete_tarde 2 "$RUN/jogo-com-patch" "$gid" 'jogar_com_toques "$gid" "$secs_t"'
        else
            repete_tarde 2 "$RUN/jogo-com-patch" "$gid" 'jogar_local "$gid" 60 "$TESTE" --fps_limit=15'
        fi
        SNX_TEMPOS_EXTRA=$REPETE_TEMPOS SNX_LOGS_EXTRA=$REPETE_LOGS HERE="$HERE" TARGET="$TARGET" python3 -I "$HERE/veredito.py" "$RUN" "$obj" "$(cat "$RUN/alvo.txt" 2>/dev/null)" \
            "$(cat "$RUN/fps-antes.txt" 2>/dev/null)" "$(fps_do "$RUN/jogo-com-patch.log")" "${d%/}" > "$RUN/jogo.txt"
        T9_REPETE=$(( $(date +%s) - T9_REPETE ))
    fi
    [ -s "$RUN/tela.txt" ] && info "$(cat "$RUN/tela.txt")"
    cat "$RUN/jogo.txt"
    if [ -z "$AUTO" ] && [ -s "$RUN/jogo.txt" ]; then
        candidato_tira "$(cat "$RUN/.candidato" 2>/dev/null)"; rm -f "$RUN/.candidato"
        { printf '## %s, semi-automatico: %s\n' "$(date '+%H:%M')" "$(head -1 "$RUN/jogo.txt")"
          grep -E '^[-+][^-+]' "$RUN/patch.diff" | head -20; printf '\n'; } >> "$RUN/tentativas.txt"
        diario_junta
        stat -f %z "$RUN/tentativas.txt" > "$RUN/.herdado"   # a proxima junta so o que vier depois
        info "O veredito entrou no diario da falha ($(cat "$RUN/.diario" 2>/dev/null))."
    fi
    pausa
}

# ---- etapa 7: comparar os modelos pequenos no conjunto rotulado
etapa_avaliar() {
    titulo "Etapa 10: avaliar os modelos do analista (24 logs rotulados)"
    precisa_ollama || { pausa; return; }
    local m
    for m in hermes3:8b huihui_ai/qwen3.5-abliterated:9b granite4:1b; do
        (cd "$HERE" && python3 -I eval.py "$m")
    done
    pausa
}

trocar_rodada() {
    titulo "Rodadas"
    local lista=() d
    while IFS= read -r d; do lista+=("$(basename "$d")"); done < <(ls -1d "$RODADAS"/*/ 2>/dev/null | tail -8)
    [ ${#lista[@]} -eq 0 ] && { info "Nenhuma rodada."; pausa; return; }
    menu "Qual rodada?" "${lista[@]}" "Voltar"
    [ "$ESCOLHA" -le ${#lista[@]} ] && RUN=$RODADAS/${lista[$((ESCOLHA - 1))]}
}

# ---- o teste de um pull request aberto (Fernando, 2026-11-04: "testar os pull requests da galera e montar relatorios")
# O diff do PR e o patch, e a base e a main de agora, sem os patches aceitos do lab. As etapas 8 a 10 de sempre: o build
# e todos os testes, o jogo com o PR e o veredito contra a base. A execucao da base vale para todos os PRs da mesma main,
# do mesmo jogo e da mesma plataforma (prs/<TARGET>/base-<main>-<jogo>). O relatorio e o rascunho do comentario em
# ingles ficam em prs/<TARGET>/<data>-pr<N>-<jogo>/ (pr_relatorio.py). Nada vai ao GitHub: o Fernando le e posta
ghx() { GH_CONFIG_DIR=$HOME/.config/gh-odntht gh "$@"; }
# pr_mini PR MAIN: o mesmo teste no mini-server (Debian, HD 520), so com o game-A, o unico jogo de la. mini-pr.sh faz o
# build, o ctest e o jogo la (nohup, com DONE no fim), e o veredito e o relatorio saem aqui, dos logs que voltam
pr_mini() {
    local pr=$1 main=$2 rr=lab/scarletnx/results/prs o n=0
    o=$rr/pr$pr-$main
    ssh -o BatchMode=yes mini-server "mkdir -p $rr/inbox" && scp -q "$HERE/mini-pr.sh" mini-server:$rr/mini-pr.sh &&
        scp -q "$RUN/patch.diff" "mini-server:$rr/inbox/pr$pr.diff" &&
        ssh -o BatchMode=yes mini-server "nohup bash $rr/mini-pr.sh $pr $main > $rr/pr$pr.out 2>&1 < /dev/null &" ||
        { echo "o mini-server nao respondeu ao ssh" > "$RUN/pulado.txt"; python3 -I "$HERE/pr_relatorio.py" "$RUN" "$TARGET"; return; }
    info "PR #$pr no mini-server: o build, o ctest e o jogo (de 20 a 40 min, mais 40 min se o jogo tiver de ser recompilado)..."
    # um teto de 4 h: uma recompilacao, dois builds e duas execucoes cabem com folga
    until ssh -o BatchMode=yes mini-server "test -e $o/DONE" 2>/dev/null; do
        n=$((n + 1)); [ $n -gt 480 ] && { echo "o mini-server nao terminou em 4 h ($o)" > "$RUN/pulado.txt"; break; }
        sleep 30
    done
    local f
    # um arquivo por vez: o scp de agora usa o SFTP, que nao expande {a,b}
    for f in teste.txt build.txt ctest.txt run.log run2.log run3.log pulado.txt; do scp -q "mini-server:$o/$f" "$RUN/" 2>/dev/null; done
    scp -q "mini-server:$rr/base-$main/run.log" "$RUN/jogo.log" 2>/dev/null
    local k
    for k in 2 3; do scp -q "mini-server:$rr/base-$main/run$k.log" "$RUN/jogo-$k.log" 2>/dev/null; done
    [ -s "$RUN/teste.txt" ] && head -1 "$RUN/teste.txt"
    if [ -s "$RUN/jogo.log" ] && [ -s "$RUN/run.log" ]; then
        mv "$RUN/run.log" "$RUN/jogo-com-patch.log"
        "$SCAN_BIN" --scan-log "$RUN/jogo.log" > "$RUN/scan.json" 2>/dev/null
        "$SCAN_BIN" --scan-log "$RUN/jogo-com-patch.log" > "$RUN/jogo-com-patch.scan.json" 2>/dev/null
        python3 -I "$HERE/travamento.py" "$RUN/scan.json" "$RUN/jogo.log" > /dev/null 2>&1 || :
        python3 -I "$HERE/travamento.py" "$RUN/jogo-com-patch.scan.json" "$RUN/jogo-com-patch.log" > /dev/null 2>&1 || :
        fps_do "$RUN/jogo.log" > "$RUN/fps-antes.txt"; fps_do "$RUN/jogo-com-patch.log" > "$RUN/fps-depois.txt"
        # M102: 3 runs de cada lado. Com falha so em parte das runs de um lado, a falha e intermitente na maquina e
        # nenhum veredito vale (2026-11-04: o #1143, que so muda .github/, saiu "The game does better")
        local fa=0 fb=0 na=0 nb=0 l s
        for l in "$RUN/jogo.log" "$RUN/jogo-2.log" "$RUN/jogo-3.log" "$RUN/jogo-com-patch.log" "$RUN/run2.log" "$RUN/run3.log"; do
            [ -s "$l" ] || continue
            s=$("$SCAN_BIN" --scan-log "$l" 2>/dev/null | python3 -I -c 'import json,sys;print(json.load(sys.stdin).get("outcome"))' 2>/dev/null)
            case $l in "$RUN"/jogo.log | "$RUN"/jogo-[23].log) na=$((na + 1)); [ "$s" = "no failure logged" ] || fa=$((fa + 1)) ;;
            *) nb=$((nb + 1)); [ "$s" = "no failure logged" ] || fb=$((fb + 1)) ;; esac
        done
        if { [ $fa -gt 0 ] && [ $fa -lt $na ]; } || { [ $fb -gt 0 ] && [ $fb -lt $nb ]; }; then
            echo "INCERTO: a falha e intermitente nesta maquina (main $fa/$na, PR $fb/$nb runs com falha)" > "$RUN/jogo.txt"
        else
            HERE="$HERE" TARGET=mini python3 -I "$HERE/veredito.py" "$RUN" falha "" "$(cat "$RUN/fps-antes.txt")" "$(cat "$RUN/fps-depois.txt")" > "$RUN/jogo.txt"
            [ $na -gt 1 ] && sed -i '' "1s|\$| (main $fa/$na, PR $fb/$nb runs com falha)|" "$RUN/jogo.txt"
        fi
        cat "$RUN/jogo.txt"
    elif [ -s "$RUN/jogo.log" ]; then
        "$SCAN_BIN" --scan-log "$RUN/jogo.log" > "$RUN/scan.json" 2>/dev/null
    fi
    python3 -I "$HERE/pr_relatorio.py" "$RUN" "$TARGET"
}
etapa_pr() {
    local pr=$1 gid sha base d
    gid=$(game_id "$AUTO_JOGO") || { erro "Jogo desconhecido: $AUTO_JOGO"; return 1; }
    sha=$(git -C "$SRC" rev-parse --short=8 HEAD)
    RUN=$HERE/prs/$TARGET/$(date +%Y-%m-%d_%H%M%S)-pr$pr-$gid
    mkdir -p "$RUN"
    T0=$(date +%s)
    printf '%s\n' "$sha" > "$RUN/base-sha.txt"
    ghx pr view "$pr" -R scarletnx/ScarletNX --json number,title,author,headRefOid,isDraft,url > "$RUN/pr.json" &&
        ghx pr diff "$pr" -R scarletnx/ScarletNX > "$RUN/patch.diff" && [ -s "$RUN/patch.diff" ] ||
        { echo "o gh nao deu o PR ou o diff dele" > "$RUN/pulado.txt"; python3 -I "$HERE/pr_relatorio.py" "$RUN" "$TARGET"; return 1; }
    titulo "PR #$pr: $(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1]))['title'])" "$RUN/pr.json")"
    if [ "$TARGET" = mini ]; then pr_mini "$pr" "$(git -C "$SRC" rev-parse HEAD)"; return 0; fi
    # a base: o jogo sem o PR, uma vez por main
    base=$HERE/prs/$TARGET/base-$sha-$gid
    if [ ! -s "$base/scan.json" ]; then
        info "A base: o jogo na main $sha, sem o PR (uma vez para todos os PRs desta main)..."
        mkdir -p "$base"
        if [ "$TARGET" = ios ]; then
            instala_base_ios "$SRC" "" && jogar_com_toques "$gid" 60 ||
                { echo "a base nao rodou no iPhone: $(cat "$HOME/snx-lab/iphone/runs/.parou" 2>/dev/null)" > "$RUN/pulado.txt"; python3 -I "$HERE/pr_relatorio.py" "$RUN" "$TARGET"; return 1; }
            d=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1)
        else
            jogar_local "$gid" 60 "$SRC" --fps_limit=15 ||
                { echo "a base nao rodou no $TARGET" > "$RUN/pulado.txt"; python3 -I "$HERE/pr_relatorio.py" "$RUN" "$TARGET"; return 1; }
            d=$(ls -1dt "$HOME/snx-lab/iphone/runs"/*-$RUNSUF/ 2>/dev/null | head -1)
        fi
        cp "${d%/}/game.log" "$base/jogo.log" && printf '%s\n' "${d%/}/game.log" > "$base/fonte.txt"
        (RUN=$base; etapa_scan) > "$base/scan.txt" 2>&1
        [ -s "$base/scan.json" ] || { rm -rf "$base"; echo "a base nao deu log" > "$RUN/pulado.txt"; python3 -I "$HERE/pr_relatorio.py" "$RUN" "$TARGET"; return 1; }
    fi
    cp "$base"/jogo.log "$base"/fonte.txt "$base"/scan.json "$RUN/"
    fps_do "$RUN/jogo.log" > "$RUN/fps-antes.txt"
    # o veredito de um PR: a falha da base, ou nenhuma falha nova (veredito.py com obj falha)
    echo falha > "$RUN/objetivo.txt"
    : > "$RUN/alvo.txt"
    SNX_PR=1 AUTO_REPLY="" etapa_teste
    if grep -q '^PASSOU' "$RUN/teste.txt" 2>/dev/null; then
        # um PR que muda o SNX_ABI precisa do codigo do jogo recompilado com ele: o runtime recusaria o modulo de agora
        if grep -qE '^[-+].*#define SNX_ABI\b' "$RUN/patch.diff"; then
            echo "o PR muda o SNX_ABI, e o jogo precisa ser recompilado com ele (o jogo com o PR ficou de fora)" > "$RUN/pulado.txt"
        else
            etapa_jogo
            fps_do "$RUN/jogo-com-patch.log" > "$RUN/fps-depois.txt"
        fi
    fi
    limpa_teste
    python3 -I "$HERE/pr_relatorio.py" "$RUN" "$TARGET"
    return 0
}

# snx-etapas.sh --pr PR JOGO: o teste de um pull request, sem pergunta (o testar-prs.sh chama assim)
if [ "${1:-}" = --pr ]; then
    AUTO=1 AUTO_JOGO=${3:-game-A}
    etapa_pr "$2"
    exit $?
fi
# snx-etapas.sh --auto JOGO: a opcao 0 sem nenhuma pergunta, e sai no fim (o testar-macos.sh chama assim)
if [ "${1:-}" = --auto ]; then
    AUTO=1 AUTO_JOGO=${2:-game-A}
    etapa_auto
    exit 0
fi
# Fernando, 2026-10-31: toda opcao automatica pergunta antes se roda no modo normal ou em loop ate corrigir -> LOOP
# ("1" ou vazio). O loop antes so aparecia no fim, e so quando a frase dos 3 geradores saia (o simulador nunca a deu)
escolhe_loop() {
    menu "Quantas rodadas?" "Normal: no maximo ${SNX_MAX_RODADAS:-10} rodadas, ate o nivel 3 da escala" \
        "Ate corrigir: em loop ate o jogo passar da falha (no maximo ${SNX_MAX_RODADAS:-50} rodadas)" \
        "Exploratorio: sem teto, ate voce parar (Ctrl+C) ou nao haver mais nada. Falhas, depois avisos, depois fps (Mac). Cada correcao vira commit e a base da rodada seguinte"
    LOOP="" EXPLORA=""
    [ "$ESCOLHA" = 2 ] && LOOP=1
    [ "$ESCOLHA" = 3 ] && LOOP=1 EXPLORA=1
    # Fernando, 2026-11-02: no exploratorio, o jogo pode jogar sozinho com o roteiro (roteiros/<id>.ini: os botoes e o
    # nome), em todas as plataformas -> JOGA. Sem a pergunta (os outros modos), cada plataforma faz o de sempre
    JOGA=""
    if [ -n "$EXPLORA" ]; then
        menu "Jogar sozinho?" \
            "Sim: o roteiro do jogo aperta os botoes e digita o nome (roteiros/<id>.ini), e o jogo vai alem dos menus" \
            "Nao: sem entrada, o jogo fica na tela em que abre"
        JOGA=0
        [ "$ESCOLHA" = 1 ] && JOGA=1
    fi
    return 0
}
# escolhe_senha: no iPhone, como o script abre o jogo -> SEM_SENHA (Fernando, 2026-10-31). O driver de UI pede o codigo
# do iPhone a cada sessao, 3 vezes por execucao do jogo: sem ele, a passada roda a noite toda sozinha
escolhe_senha() {
    menu "Como abrir o jogo no iPhone?" \
        "Digitando a senha: o driver de UI confere a VPN, toca no JIT e no jogo (pede o codigo do iPhone a cada sessao)" \
        "Sem senha: o link do JIT e o autorun.txt, sem driver de UI (a VPN tem de estar ligada; roda a noite toda)" \
        "Sem JIT: o codigo do jogo dentro do app (sem StikDebug, sem VPN, sem senha; o app e refeito a cada patch)"
    SEM_SENHA="" SEM_JIT=""
    [ "$ESCOLHA" = 2 ] && SEM_SENHA=1
    [ "$ESCOLHA" = 3 ] && SEM_SENHA=1 SEM_JIT=1
    return 0
}
# o app do Dock (ScarletNX Etapas) abre aqui: primeiro onde testar o game-A, depois o script dessa plataforma (Fernando,
# 2026-10-30). Os scripts so usam modelos locais e do opencode, e esperam o testes/.lock de uma passada que ja roda
plataforma() {
    while true; do
        titulo "ScarletNX Etapas"
        # Fernando, 2026-10-30: o semi-automatico (a pessoa escolhe cada etapa) e o 1. Os automaticos vem depois
        menu "Onde testar?" "Etapas uma por uma  -  semi-automatico (voce escolhe a etapa e o modelo)" \
            "iPhone  -  automatico (testar-iphone.sh)" "Simulador de iOS  -  automatico (testar-simulador.sh)" \
            "macOS  -  automatico (testar-macos.sh)" "Switch 2 no macOS  -  automatico (testar-macos.sh, 15 fps, qualidade minima)" \
            "Pull requests abertos  -  automatico (testar-prs.sh: o build, os testes e o jogo com cada PR, e um rascunho de comentario)" "Sair"
        local onde=$ESCOLHA script
        case $onde in 2 | 3 | 4) escolhe_jogo || continue; escolhe_loop ;; 5) escolhe_jogo_sw2 || continue; escolhe_loop ;; esac
        # Fernando, 2026-11-04: os PRs da galera, na plataforma que ele escolhe. O comentario fica para ele postar
        if [ "$onde" = 6 ]; then
            menu "Onde testar os PRs?" "iPhone" "Simulador de iOS" "macOS" "mini-server (Debian, HD 520, so o game-A)" "Voltar"
            local alvo
            case $ESCOLHA in 1) alvo=ios ;; 2) alvo=sim ;; 3) alvo=macos ;; 4) alvo=mini ;; *) continue ;; esac
            if [ "$alvo" = mini ]; then
                # sem pedir OK (Fernando, 2026-11-04: "deixe ele rodar de forma automatizada")
                info "No mini-server: de 20 a 40 min por PR, e mais 40 min de recompilacao do game-A quando a main muda o ABI."
                JOGO=title-id-A
            else
                escolhe_jogo || continue
            fi
            menu "Quais PRs?" "Todos os abertos (sem rascunho) que ainda nao testei neste commit" "Um ou mais PRs (digito os numeros)" "Voltar"
            local lista=""
            case $ESCOLHA in 1) ;; 2) pergunta "Numeros dos PRs, separados por espaco"; lista=$REPLY ;; *) continue ;; esac
            SEM_SENHA="" SEM_JIT=""
            [ "$alvo" = ios ] && escolhe_senha
            # shellcheck disable=SC2086
            SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} bash "$HERE/testar-prs.sh" "$alvo" "$JOGO" $lista
            pausa; continue
        fi
        case $onde in
        1) return ;;
        2) script=testar-iphone.sh ;;
        3) script=testar-simulador.sh ;;
        4 | 5) script=testar-macos.sh ;;
        *) sair ;;
        esac
        if [ ! -x "$HERE/$script" ]; then aviso "Falta o $script."; pausa; continue; fi
        SEM_SENHA=""
        [ "$script" = testar-iphone.sh ] && escolhe_senha
        SNX_ATE_CORRIGIR=$LOOP SNX_EXPLORA=$EXPLORA SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} SNX_JOGA=${JOGA:-} bash "$HERE/$script" "$JOGO"
        # Fernando, 2026-10-30: quando nenhum gerador corrige a falha, perguntar se a passada segue em loop ate corrigir
        local ultima
        ultima=$(ls -1td "$HERE"/testes/20*/ 2>/dev/null | head -1)
        if [ -z "$LOOP" ] && grep -q 'nenhum dos 3 geradores mudou a falha' "${ultima}passada.log" 2>/dev/null &&
            sim "Nenhum gerador corrigiu a falha. Rodar em loop ate corrigir (no maximo ${SNX_MAX_RODADAS:-50} rodadas)?"; then
            SNX_ATE_CORRIGIR=1 bash "$HERE/$script" "$JOGO"
        fi
        pausa
    done
}
plataforma
while true; do
    estado
    MENU_MIN=0 menu "Qual etapa? (0 = tudo automatico)" \
        "$(marca jogo.log 'Pegar o log')" \
        "$(marca scan.json 'Resumo do log (--scan-log)')" \
        "$(marca analysis.json 'Analista: os modelos leves classificam o erro')" \
        "$(marca plano.json 'Planejador: onde mexer no codigo e o plano')" \
        "$(marca investigacao.json 'Investigador: o que o codigo do jogo confere')" \
        "$(marca valores.txt 'Medir: os valores que faltam, no iPhone')" \
        "$(marca patch.diff 'Gerador: propor um patch')" \
        "$(marca teste.txt 'Testador: compilar e rodar o ctest')" \
        "$(marca .instalado 'Instalar no iPhone o build do teste (o jogo nao abre)')" \
        "$(marca jogo.txt 'Rodar o jogo com o build do teste (o script ou voce)')" \
        "Avaliar os modelos do analista" \
        "Trocar de rodada" \
        "Sair"
    case $ESCOLHA in
    0) escolhe_loop; SEM_SENHA=""; [ "$TARGET" = ios ] && escolhe_senha
       SNX_ATE_CORRIGIR=$LOOP SNX_EXPLORA=$EXPLORA SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} SNX_JOGA=${JOGA:-} etapa_auto ;; 1) etapa_log ;; 2) etapa_scan ;; 3) etapa_analista ;; 4) etapa_plano ;; 5) etapa_investigar ;; 6) etapa_medir ;;
    7) etapa_patch ;; 8) etapa_teste ;; 9) etapa_instalar_teste; pausa ;; 10) etapa_jogar_teste ;; 11) etapa_avaliar ;;
    12) trocar_rodada ;; *) sair ;;
    esac
done
}
