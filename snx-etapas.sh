#!/bin/bash
# snx-etapas.sh: assistente interativo das etapas log -> analise -> patch -> teste do ScarletNX.
# Cada rodada fica numa pasta em ~/snx-lab/logcls/rodadas/<data>/. O menu mostra o que a rodada atual ja tem.
# Uso: ~/snx-lab/logcls/snx-etapas.sh   (ou o app "ScarletNX Etapas" em ~/Applications)
set -uo pipefail

# O script inteiro fica dentro de { }: o bash le tudo antes de executar.
# Assim, editar este arquivo com uma rodada aberta nao quebra a rodada.
{

HERE=$(cd "$(dirname "$0")" && pwd)
# o Mac acordado enquanto o script roda, tambem no menu e nas etapas uma por uma (Fernando, 2026-11-04). -w: o
# caffeinate sai junto com o script. Os testar-*.sh ja tem o deles, e dois juntos nao fazem mal
# 2026-11-12: o caffeinate numa janela "☕ acordado", como nos outros apps do Scripts (acordado.sh). Sem permissao,
# o helper roda o mesmo caffeinate -w $$ em segundo plano. O titulo da aba continua com titulo_mais
# so o primeiro snx-etapas.sh abre a janela: os de dentro (--auto) rodam enquanto o primeiro espera
if [ -z "${SNX_ACORDADO:-}" ]; then export SNX_ACORDADO=1; sh ~/Downloads/02-Pessoal/scripts/lib/acordado.sh $$ "ScarletNX Etapas"; fi
# HH:MM no comeco de cada linha da tela e dos logs dos testar-*.sh (Fernando, 2026-11-04: saber se roda ou se travou).
# So o primeiro snx-etapas.sh liga o filtro, e os de dentro herdam SNX_HORA. O filtro passa na hora um texto sem fim de
# linha (as perguntas dos menus), e a hora entra quando a linha seguinte comeca
# o receptor do log por HTTP (logsink.py) sai junto com o primeiro snx-etapas.sh
export SNX_SINK_PID=${SNX_SINK_PID:-$$}
if [ -z "${SNX_HORA:-}" ]; then
    export SNX_HORA=1
    # o titulo da janela sem o tamanho e sem o caminho do shell (Fernando, 2026-11-05): so a aba deste tty. O nome do
    # processo e a pasta so saem no perfil do Terminal (Ajustes > Perfis > Janela > Titulo)
    T_TTY=$(tty 2>/dev/null)
    case $T_TTY in /dev/*) osascript -e 'on run a' -e 'tell application "Terminal"' -e 'repeat with w in windows' \
        -e 'repeat with t in tabs of w' -e 'if tty of t is item 1 of a then' -e 'set title displays window size of t to false' \
        -e 'set title displays shell path of t to false' -e 'set title displays device name of t to false' \
        -e 'set title displays custom title of t to true' -e 'end if' -e 'end repeat' -e 'end repeat' -e 'end tell' -e 'end run' \
        "$T_TTY" > /dev/null 2>&1 & ;; esac
    # uma linha sem fim (uma pergunta) e meio segundo sem texto: a pessoa respondeu, e o Enter dela foi direto para o
    # Terminal. O texto seguinte comeca uma linha nova. A hora vai so na primeira linha de um bloco (um menu, um painel):
    # as linhas que chegam no mesmo segundo levam espacos no lugar dela (Fernando, 2026-11-04)
    export SNX_ANDAMENTO=${TMPDIR:-/tmp}/snx-andamento.$$
    : > "$SNX_ANDAMENTO"
    exec > >(perl "$HERE/lib/hora.pl") 2>&1
fi
# a tecla j na espera da trava de memoria (memoria_mac.py): este arquivo desliga a trava ate este script sair. So o
# primeiro snx-etapas.sh cria o nome, e os de dentro (--auto, os testar-*.sh) herdam. Os de um script que ja saiu vao
if [ -z "${SNX_MEM_PULA:-}" ]; then
    for f in "$HERE"/testes/.memoria-pulada-*; do
        [ -e "$f" ] && ! kill -0 "${f##*-}" 2>/dev/null && rm -f "$f"
    done
    export SNX_MEM_PULA="$HERE/testes/.memoria-pulada-$$"
    # o j que valia para este Terminal (memoria_mac.py, PULA_TTY) e de um script de antes
    rm -f "$HERE/testes/.memoria-pulada-tty-$(ps -o tty= -p $$ | tr -d ' ?')"
fi
. "$HERE/lib/config.sh"
. "$HERE/lib/parar.sh"
. "$HERE/lib/menu.sh"
. "$HERE/etapas/log-scan.sh"
. "$HERE/etapas/analista-plano.sh"
. "$HERE/etapas/investigar.sh"
. "$HERE/lib/jogar.sh"
. "$HERE/etapas/medir.sh"
. "$HERE/lib/historico.sh"
. "$HERE/lib/experimentos.sh"
. "$HERE/etapas/auto.sh"
. "$HERE/etapas/patch-teste.sh"
. "$HERE/etapas/jogo.sh"
. "$HERE/etapas/teoria.sh"
. "$HERE/etapas/pr.sh"
. "$HERE/etapas/issue.sh"
# Fernando, 2026-10-31: toda opcao automatica pergunta antes se roda no modo normal ou em loop ate corrigir -> LOOP
# ("1" ou vazio). O loop antes so aparecia no fim, e so quando a frase dos 3 geradores saia (o simulador nunca a deu)
# 99 = voltar (2026-11-13): "Jogar sozinho?" volta para "Quantas rodadas?", e "Quantas rodadas?" sai com 1
# escolhe_loop ALVO (macos, iphone ou simulador): tambem o modo Noite (o plano da sessao automatica, parte D, item 3,
# 2026-11-15) -> NOITE=ALVO. O menu roda o noite.sh ALVO 08:00 no lugar da passada, sem as outras perguntas. Sem ALVO
# (a etapa 0 de uma rodada), so os 3 modos
escolhe_loop() {
  local alvo=${1:-} modos=()
  while true; do
    modos=("Normal: no maximo ${SNX_MAX_RODADAS:-10} rodadas, ate o nivel 3 da escala" \
        "Ate corrigir: em loop ate o jogo passar da falha (no maximo ${SNX_MAX_RODADAS:-50} rodadas)" \
        "Exploratorio: sem teto, ate voce parar (Ctrl+Esc ou Ctrl+C) ou nao haver mais nada. Falhas, depois avisos, depois fps (Mac). Cada correcao vira commit e a base da rodada seguinte")
    [ -n "$alvo" ] && modos+=("Noite: exploratorio sem perguntas ate as 08:00 (jogando sozinho$([ "$alvo" = iphone ] && echo ', sem senha'), noite.sh $alvo)")
    menu "Quantas rodadas?" "${modos[@]}" "Voltar"
    [ "$ESCOLHA" = $((${#modos[@]} + 1)) ] && return 1
    LOOP="" EXPLORA="" NOITE=""
    [ "$ESCOLHA" = 2 ] && LOOP=1
    [ "$ESCOLHA" = 3 ] && LOOP=1 EXPLORA=1
    [ "$ESCOLHA" = 4 ] && { NOITE=$alvo LOOP=1 EXPLORA=1 JOGA=1; titulo_mais Night; return 0; }
    case $ESCOLHA in 2) titulo_mais "Fix Round" ;; 3) titulo_mais "Explore Round" ;; *) titulo_mais "Normal Round" ;; esac
    # Fernando, 2026-11-02: no exploratorio, o jogo pode jogar sozinho com o roteiro (roteiros/<id>.ini: os botoes e o
    # nome), em todas as plataformas -> JOGA. Sem a pergunta (os outros modos), cada plataforma faz o de sempre
    JOGA=""
    if [ -n "$EXPLORA" ]; then
        menu "Jogar sozinho?" \
            "Sim: o roteiro do jogo aperta os botoes e digita o nome (roteiros/<id>.ini), e o jogo vai alem dos menus" \
            "Nao: sem entrada, o jogo fica na tela em que abre" "Voltar"
        [ "$ESCOLHA" = 3 ] && continue
        JOGA=0
        [ "$ESCOLHA" = 1 ] && JOGA=1
        if [ "$JOGA" = 1 ]; then titulo_mais AutoPlay; else titulo_mais "Manual Play"; fi
    fi
    return 0
  done
}
# escolhe_senha: no iPhone, como o script abre o jogo -> SEM_SENHA (Fernando, 2026-10-31). O driver de UI pede o codigo
# do iPhone a cada sessao, 3 vezes por execucao do jogo: sem ele, a passada roda a noite toda sozinha
# um jogo de Switch 2 (JOGO 04...) nao tem o item 3: no iOS ele roda so com JIT (Fernando, 2026-11-06)
escolhe_senha() {
    local itens=("Digitando a senha: o driver de UI confere a VPN, toca no JIT e no jogo (pede o codigo do iPhone a cada sessao)"
        "Sem senha: o link do JIT e o autorun.txt, sem driver de UI (a VPN tem de estar ligada; roda a noite toda)")
    is_sw2 "${JOGO:-}" ||
        itens+=("Sem JIT: o codigo do jogo dentro do app (sem StikDebug, sem VPN, sem senha; o app e refeito a cada patch)")
    # o modo Noite (escolhe_loop): sem senha, sem a pergunta. O codigo 2 de passos() pula o passo
    [ -n "${NOITE:-}" ] && { SEM_SENHA=1 SEM_JIT=""; return 2; }
    menu "Como abrir o jogo no iPhone?" "${itens[@]}" "Voltar"
    [ "$ESCOLHA" = $((${#itens[@]} + 1)) ] && return 1
    SEM_SENHA="" SEM_JIT=""
    [ "$ESCOLHA" = 2 ] && SEM_SENHA=1
    [ "$ESCOLHA" = 3 ] && SEM_SENHA=1 SEM_JIT=1
    case $ESCOLHA in 2) titulo_mais "No Passcode" ;; 3) titulo_mais "No JIT" ;; *) titulo_mais Passcode ;; esac
    return 0
}
# o app do Dock (ScarletNX Etapas) abre aqui: primeiro onde testar o game-A, depois o script dessa plataforma (Fernando,
# 2026-10-30). Os scripts usam a escala de modelos (locais, online gratis, Claude Code), e cada alvo espera o lock dele
plataforma() {
    while true; do
        titulo_zera
        titulo "ScarletNX Etapas"
        # Fernando, 2026-10-30: o semi-automatico (a pessoa escolhe cada etapa) e o 1. Os automaticos vem depois
        # "evite rodar com": as opcoes sem trava entre si (Fernando, 2026-11-07). A 1 nao pega a .lock-ios, a 8 muda
        # os scripts que as outras leem, e duas 4 (um jogo de Switch 1 e um de Switch 2) dividem a GPU do Mac (o fps). As
        # outras esperam na trava sozinhas
        # 2026-11-16: sem as opcoes do Switch 2. O jogo diz se ele e de Switch 1 ou de Switch 2 (is_sw2, o title ID)
        menu "Onde testar?" "Etapas uma por uma  -  semi-automatico (evite rodar com 2, 5-7 no iPhone, 8)" \
            "iPhone  -  automatico (evite rodar com 1, 8)" "Simulador de iOS  -  automatico (evite rodar com 8)" \
            "macOS  -  automatico (evite rodar com outra 4 se o fps importa, 8)" \
            "Pull requests abertos  -  automatico (evite rodar com 1 se for no iPhone, 8)" \
            "Issues abertas  -  automatico (evite rodar com 1 se for no iPhone, 8)" \
            "Ideias e testes  -  so o relatorio (evite rodar com 1 se for no iPhone, 8)" \
            "Melhorias e pendencias  -  MELHORIAS.md (evite rodar com qualquer outra opcao)" "Abrir pastas" "Sair"
        local onde=$ESCOLHA script
        # Fernando, 2026-11-12: a opcao "Abrir pastas" de todos os scripts do app Scripts
        if [ "$onde" = 9 ]; then sh ~/Downloads/02-Pessoal/scripts/lib/pastas.sh "Rodadas=$HERE/rodadas" "Testes=$HERE/testes" "Lab=$HERE"; continue; fi
        case $onde in 1) titulo_mais iOS-Semi ;; 2) titulo_mais iOS ;; 3) titulo_mais Simulador ;; 4) titulo_mais MacOS ;;
        5) titulo_mais PRs ;; 6) titulo_mais Issues ;; 7) titulo_mais Ideias ;; 8) titulo_mais Melhorias ;; esac
        # 99 = voltar (2026-11-13): cada pergunta volta para a anterior, e a primeira volta para este menu
        SEM_SENHA="" SEM_JIT="" NOITE=""
        case $onde in
        2) passos escolhe_jogo "escolhe_loop iphone" escolhe_senha || continue ;;
        3) passos escolhe_jogo "escolhe_loop simulador" || continue ;;
        4) passos escolhe_jogo "escolhe_loop macos" || continue ;;
        esac
        # Fernando, 2026-11-04: os PRs da galera, na plataforma que ele escolhe. O comentario fica para ele postar
        if [ "$onde" = 5 ]; then
            # 99 = voltar (2026-11-13): os passos de passos(), cada um volta para o anterior
            local alvo lista=""
            pr_alvo() {
                menu "Onde testar os PRs?" "iPhone" "Simulador de iOS" "macOS" "mini-server (Debian, HD 520, so o game-A)" "Voltar"
                case $ESCOLHA in 1) alvo=ios ;; 2) alvo=sim ;; 3) alvo=macos ;; 4) alvo=mini ;; *) return 1 ;; esac
                case $alvo in ios) titulo_mais iOS ;; sim) titulo_mais Simulador ;; macos) titulo_mais MacOS ;; mini) titulo_mais "mini-server · game-A" ;; esac
            }
            pr_jogo() {
                [ "$alvo" = mini ] || { escolhe_jogo; return; }
                # sem pedir OK (Fernando, 2026-11-04: "deixe ele rodar de forma automatizada")
                info "No mini-server: de 20 a 40 min por PR, e mais 40 min de recompilacao do game-A quando a main muda o ABI."
                JOGO=title-id-A
                return 2
            }
            pr_quais() {
                lista=""
                while true; do
                    menu "Quais PRs?" "Todos os abertos (sem rascunho) que ainda nao testei neste commit" "Um ou mais PRs (digito os numeros)" "Voltar"
                    case $ESCOLHA in 1) return 0 ;; 2) pergunta "Numeros dos PRs, separados por espaco" && { lista=$REPLY; return 0; } ;; *) return 1 ;; esac
                done
            }
            pr_senha() { SEM_SENHA="" SEM_JIT=""; [ "$alvo" = ios ] || return 2; escolhe_senha; }
            passos pr_alvo pr_jogo pr_quais pr_senha || continue
            # shellcheck disable=SC2086
            SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} bash "$HERE/testar-prs.sh" "$alvo" "$JOGO" $lista
            pausa; continue
        fi
        # Fernando, 2026-11-06: as issues abertas do GitHub, por categoria de plataforma (plano issues-option.md
        # revisao 4). O menu le so o cache (issues_plataforma.py lista), e testar-issues.sh classifica as novas
        if [ "$onde" = 6 ]; then
            local icats=() iconts=() irodas=() inums=() ic ik ir ins ilinhas=() i
            while IFS=$'\t' read -r ic ik ir ins; do icats+=("$ic"); iconts+=("$ik"); irodas+=("$ir"); inums+=("$ins"); done \
                < <(python3 -I "$HERE/issues_plataforma.py" lista)
            [ ${#icats[@]} -gt 0 ] || { aviso "Nenhuma issue com categoria (issues/categorias.json)."; pausa; continue; }
            for i in "${!icats[@]}"; do
                ilinhas+=("${icats[$i]} (${iconts[$i]} issues)$([ "${irodas[$i]}" = nao ] && printf ' (nao roda aqui)')")
            done
            # 99 = voltar (2026-11-13): os passos de passos(), cada um volta para o anterior
            local icat ilista iplats=() p imodo iargs=()
            iss_cat() {
                while true; do
                    menu "Qual categoria?" "${ilinhas[@]}" "Voltar"
                    [ "$ESCOLHA" -le ${#icats[@]} ] || return 1
                    i=$((ESCOLHA - 1))
                    [ "${irodas[$i]}" = sim ] && break
                    aviso "${icats[$i]}: uma plataforma desta categoria nao roda neste lab."
                done
                icat=${icats[$i]}
            }
            iss_quais() {
                ilista=${inums[$i]}
                while true; do
                    menu "Quais issues?" "Uma (escolho da lista)" "Todas da categoria (da mais nova para a mais velha)" "Voltar"
                    case $ESCOLHA in 2) return 0 ;; 1) ;; *) return 1 ;; esac
                    local ins2=() its=() itit n iab
                    iab=$(python3 -I "$HERE/issues.py" abertas 2>/dev/null)
                    for n in $ilista; do
                        itit=$(printf '%s\n' "$iab" | awk -F'\t' -v n="$n" '$1 == n {print $4}')
                        ins2+=("$n"); its+=("#$n ${itit:-?}")
                    done
                    menu "Qual issue?" "${its[@]}" "Voltar"
                    [ "$ESCOLHA" -le ${#ins2[@]} ] && { ilista=${ins2[$((ESCOLHA - 1))]}; return 0; }
                done
            }
            iss_modo() {
                menu "Como rodar?" "Automatico (todas em seguida)" "Confirmar cada uma (rodar, pular ou parar)" "Voltar"
                case $ESCOLHA in 1) imodo=auto ;; 2) imodo=confirma ;; *) return 1 ;; esac
            }
            iss_onde() {
                iplats=()
                if [ "$icat" != Qualquer ]; then
                    local inome
                    for p in macos sw2 sim ios; do
                        case $p in macos) inome=macOS ;; sw2) inome=SW2 ;; sim) inome=Simulador ;; ios) inome=iOS ;; esac
                        case " + $icat + " in *" + $inome + "*) iplats+=("$p") ;; esac
                    done
                    return 2
                fi
                # sem o Switch 2 no menu (2026-11-16): um jogo de Switch 2 no macOS vira a plataforma sw2 (iss_jogo)
                menu "Onde testar?" "macOS" "Simulador de iOS" "iPhone" "Voltar"
                case $ESCOLHA in 1) iplats=(macos) ;; 2) iplats=(sim) ;; 3) iplats=(ios) ;; *) return 1 ;; esac
            }
            # iss_jogo N PLAT: o jogo da plataforma N da lista, no lugar N de iargs (a volta nao repete a entrada)
            iss_jogo() {
                info "O jogo para $2:"
                # a categoria SW2 pede um jogo de Switch 2. Na Qualquer, o jogo diz se o macOS e o sw2
                if [ "$2" = sw2 ]; then escolhe_jogo_sw2 || return 1; else escolhe_jogo || return 1; fi
                local p=$2
                [ "$p" = macos ] && [ "$icat" = Qualquer ] && is_sw2 "$JOGO" && p=sw2
                iargs[$1]="$p=$JOGO"
            }
            iss_jogos() {
                local k=0 ps=()
                iargs=() SEM_SENHA="" SEM_JIT=""
                for p in "${iplats[@]}"; do
                    ps+=("iss_jogo $k $p"); k=$((k + 1))
                    [ "$p" = ios ] && ps+=(escolhe_senha)
                done
                passos "${ps[@]}"
            }
            passos iss_cat iss_quais iss_modo iss_onde iss_jogos || continue
            info "Cada issue leva de 1 a 3 h por plataforma (o desenho EGM, os passos nos 3 niveis, o build e o jogo). Limite: ${SNX_ISSUES_MAX:-10} issues ou ${SNX_ISSUES_HORAS:-8} h."
            # shellcheck disable=SC2086
            SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} bash "$HERE/testar-issues.sh" "$imodo" "${iargs[@]}" -- $ilista
            pausa; continue
        fi
        # Fernando, 2026-11-06: o proprio script aplica as melhorias do pipeline (aplica_melhoria.py: opencode, o local, depois o Opus), uma
        # por vez, cada uma com o testa-pipeline.sh e um commit. Para em 2 seguidas sem commit e espera outra sessao
        if [ "$onde" = 8 ]; then
            local abertas args=() cats=(Script iOS MacOS SW2 Simulador Mini) c contas=() nums=() nc
            abertas=$(grep -cE '^- \*\*M[0-9]+\*\*, aberta' "$HERE/MELHORIAS.md")
            info "$abertas entradas abertas em MELHORIAS.md. Cada uma leva de 2 a 10 min do modelo (opencode, depois o local, depois o Opus), mais uns 2 min do teste."
            # a categoria de cada entrada (categoria.py, Fernando 2026-11-06): o script em si ou uma plataforma
            for c in "${cats[@]}"; do
                nc=$(awk -v c="$c" '/^- \*\*M[0-9]+\*\*, /{a=($0 ~ /, aberta/)} a && $0 == "  - categoria: " c {n++} END{print n+0}' "$HERE/MELHORIAS.md")
                nums+=("$nc"); contas+=("$c ($nc abertas)")
            done
            # as entradas "decidir" esperam o Fernando (MELHORIAS-DECIDIR.md, decidir.py, 2026-11-06)
            local decs=() dn dt sug
            # Fernando, 2026-11-13: cada uma recebe a primeira abordagem (a recomendada), sem pergunta. O modelo escreve as
            # abordagens das que nao tem (decidir.py auto, uns 1 a 5 min cada). Ficam aqui so as que ja falharam depois de uma
            # decisao e as que nenhum modelo respondeu
            info "Decidir melhorias: cada uma recebe a abordagem recomendada (uns 1 a 5 min por entrada sem abordagem)..."
            # cada entrada aparece na hora, no stderr ("# decidir [3 de 25] M170: decidida ...")
            python3 -I "$HERE/decidir.py" auto "$HERE/MELHORIAS.md" > /dev/null
            while IFS=$'\t' read -r dn dt; do decs+=("$dn: $dt"); done < <(python3 -I "$HERE/decidir.py" lista "$HERE/MELHORIAS.md" | sort -t$'\t' -k1.2n)
            # 99 = voltar (2026-11-13): "Quais aplicar?" volta para "Qual categoria?", e esta volta para o menu de cima
            while true; do
            menu "Qual categoria?" "Todas" "${contas[@]}" "Decidir melhorias (${#decs[@]} a decidir)" "Voltar"
            args=()
            if [ "$ESCOLHA" = $(( ${#cats[@]} + 2 )) ]; then
                [ ${#decs[@]} -gt 0 ] || { info "Nenhuma melhoria a decidir."; pausa; continue 2; }
                # Fernando, 2026-11-09: por ordem numerica, uma depois da outra, ate ele cancelar
                local d mid ops=() op i=0
                for d in "${decs[@]}"; do
                    i=$((i + 1)); mid=${d%%:*}; ops=()
                    info "[$i de ${#decs[@]}] $d"
                    info "$mid: as abordagens (a primeira vez, um modelo as escreve: uns 1 a 5 min)..."
                    while IFS= read -r op; do [ -n "$op" ] && ops+=("$op"); done < <(python3 -I "$HERE/decidir.py" opcoes "$HERE/MELHORIAS.md" "$mid")
                    [ ${#ops[@]} -gt 0 ] || { aviso "Nenhum modelo deu abordagens para $mid. Passo para a proxima."; continue; }
                    menu "Qual abordagem para $mid? (a primeira e a recomendada)" "${ops[@]}" "Descartar a $mid" "Decidir depois (passa para a proxima)" "Cancelar"
                    if [ "$ESCOLHA" -ge 1 ] 2>/dev/null && [ "$ESCOLHA" -le ${#ops[@]} ]; then
                        info "$(python3 -I "$HERE/decidir.py" escolhe "$HERE/MELHORIAS.md" "$mid" "$ESCOLHA")"
                    elif [ "$ESCOLHA" = $(( ${#ops[@]} + 1 )) ]; then
                        info "$(python3 -I "$HERE/decidir.py" escolhe "$HERE/MELHORIAS.md" "$mid" descartar)"
                    elif [ "$ESCOLHA" = $(( ${#ops[@]} + 2 )) ]; then
                        :
                    else
                        break
                    fi
                done
                pausa; continue 2
            fi
            [ "$ESCOLHA" -ge 1 ] 2>/dev/null && [ "$ESCOLHA" -le $(( ${#cats[@]} + 1 )) ] || continue 2
            nc=$abertas
            [ "$ESCOLHA" -gt 1 ] && { args=(--categoria "${cats[$((ESCOLHA - 2))]}"); nc=${nums[$((ESCOLHA - 2))]}; }
            # Fernando, 2026-11-07: com mais de 5, tambem a opcao de todas, na mesma ordem de prioridade. Com 5 ou menos, a
            # opcao 1 ja e todas
            local ordem="na ordem do aplica_melhoria.py (da prioridade 10 para a 0, depois as mais antigas)" ops_m=()
            if [ "$nc" -gt 5 ]; then
                ops_m=("5, $ordem" "Todas as $nc, $ordem (para em 10 seguidas com falha do sistema)")
            else
                ops_m=("Todas as $nc, $ordem")
            fi
            local volta="" escolhidos=""
            while true; do
                menu "Quais aplicar?" "${ops_m[@]}" "Escolher os numeros (M150 M151 ...)" "Voltar"
                [ ${#ops_m[@]} -eq 1 ] && [ "$ESCOLHA" -ge 2 ] 2>/dev/null && ESCOLHA=$((ESCOLHA + 1))
                case $ESCOLHA in
                1) [ ${#ops_m[@]} -eq 2 ] && args+=(5); break ;;
                2) break ;;
                3) pergunta "Numeros das entradas, separados por espaco (M150 M151)" || continue
                   # shellcheck disable=SC2206
                   args=($REPLY); [ ${#args[@]} -gt 0 ] && { escolhidos=1; break; } ;;
                *) volta=1; break ;;
                esac
            done
            [ -n "$volta" ] && continue
            break
            done
            # o Ollama no ar antes da primeira entrada, como a etapa 3 e o modo automatico (etapas/auto.sh:16). Sem ele, a
            # rodada segue: os modelos online e o Opus ainda servem. O sair() para o ollama serve que este script ligou
            precisa_ollama || aviso "Sigo sem o modelo local: os modelos online e o Opus ainda servem."
            # Fernando, 2026-11-14: as Script com 3 workers (melhorias-paralelo.sh, plano melhorias-3workers). iOS, MacOS e
            # SW2 seguem uma por vez (os testes delas fazem build do ScarletNX). Os numeros escolhidos seguem no melhorias-todas.sh
            local m_cada=() k m_log=${SNX_MELHORIA_WT:-$HOME/snx-lab/logcls-wt}/wN/melhorias-todas.log
            case " ${args[*]-} " in *" 5 "*) m_cada=(--cada=2) ;; esac
            if [ -z "$escolhidos" ] && [ "${args[1]:-}" = Script ]; then
                bash "$HERE/melhorias-paralelo.sh" ${m_cada[@]+"${m_cada[@]}"}
                info "O registro de cada worker: $m_log"
            elif [ -z "$escolhidos" ] && [ "${args[0]:-}" != --categoria ]; then
                # Todas: primeiro as Script com os workers, depois cada outra categoria com entradas abertas, uma por vez
                [ "${nums[0]}" -gt 0 ] && bash "$HERE/melhorias-paralelo.sh" ${m_cada[@]+"${m_cada[@]}"}
                for k in "${!cats[@]}"; do
                    [ "$k" -gt 0 ] && [ "${nums[$k]}" -gt 0 ] || continue
                    bash "$HERE/melhorias-todas.sh" --categoria "${cats[$k]}" ${args[@]+"${args[@]}"}
                done
                info "O registro das Script: $m_log. O das outras: $HERE/melhorias-todas.log"
            else
                bash "$HERE/melhorias-todas.sh" ${args[@]+"${args[@]}"}
                info "O registro de cada uma: $HERE/melhorias-todas.log"
            fi
            pausa; continue
        fi
        # Fernando, 2026-11-05: as ideias e os testes futuros, uma teoria por arquivo em teorias/ (teorias.py)
        if [ "$onde" = 7 ]; then
            local nomes=() titulos=() n t teo alvo
            while IFS=$'\t' read -r n t; do nomes+=("$n"); titulos+=("$t"); done < <(python3 -I "$HERE/teorias.py" lista)
            if [ ${#nomes[@]} -eq 0 ]; then aviso "Nenhuma ideia valida em $HERE/teorias/ (veja teorias/README.md)."; pausa; continue; fi
            # Fernando, 2026-11-06: as ideias do Switch 2 (teorias/sw2-*.txt) em fila, para deixar rodando sozinho
            local sw2s=() k
            for k in "${nomes[@]}"; do case $k in sw2-*) sw2s+=("$k") ;; esac; done
            # 99 = voltar (2026-11-13): os passos de passos(), cada um volta para o anterior. fila = as sw2-* em fila
            local fila=""
            teo_ideia() {
                while true; do
                    menu "Qual ideia ou teste?" "Todas as do Switch 2 em fila (${#sw2s[@]} ideias sw2-*, uma depois da outra)" \
                        "${titulos[@]}" "Voltar"
                    [ "$ESCOLHA" -le $(( ${#nomes[@]} + 1 )) ] || return 1
                    fila=""
                    if [ "$ESCOLHA" = 1 ]; then
                        [ ${#sw2s[@]} -gt 0 ] && { fila=1; titulo_mais "Switch 2"; return 0; }
                        aviso "Nenhuma ideia sw2-* valida."; continue
                    fi
                    teo=${nomes[$((ESCOLHA - 2))]}
                    titulo_mais "$teo"
                    eval "$(python3 -I "$HERE/teorias.py" le "$teo")"
                    return 0
                done
            }
            teo_onde() {
                [ -n "$fila" ] && { alvo=sw2; return 2; }
                # o tipo app compara os jeitos de rodar o jogo no iPhone (2026-11-06): so iPhone, e a passada escolhe a
                # senha e o JIT de cada variante
                [ "$TEO_TIPO" = app ] && { alvo=ios; return 2; }
                # sem o Switch 2 no menu (2026-11-16): com um jogo de Switch 2, o testar-teorias.sh usa a base wt-switch2
                menu "Onde testar?" "iPhone" "macOS" "Voltar"
                case $ESCOLHA in 1) alvo=ios ;; 2) alvo=macos ;; *) return 1 ;; esac
            }
            teo_jogo() {
                # a fila sw2-* pede um jogo de Switch 2
                case $alvo in sw2) titulo_mais "Switch 2"; escolhe_jogo_sw2; return ;; ios) titulo_mais iOS ;; *) titulo_mais MacOS ;; esac
                escolhe_jogo
            }
            teo_senha() { SEM_SENHA="" SEM_JIT=""; [ "$alvo" = ios ] && [ "$TEO_TIPO" != app ] || return 2; escolhe_senha; }
            passos teo_ideia teo_onde teo_jogo teo_senha || continue
            if [ -n "$fila" ]; then
                info "Fila: ${sw2s[*]}. Cada uma leva de 15 a 60 min (as com patch: compilam um runtime por variante)."
                local feitas=0 falhas=0
                parar_vigia corrida="no fim da corrida" ideia="no fim da ideia"
                for k in "${sw2s[@]}"; do
                    parar_pedido && { info "Ctrl+Esc: a fila para antes da ideia $k."; break; }
                    info "== ideia $((feitas + falhas + 1)) de ${#sw2s[@]}: $k"
                    if bash "$HERE/testar-teorias.sh" macos "$JOGO" "$k"; then feitas=$((feitas + 1)); else falhas=$((falhas + 1)); fi
                done
                parar_solta
                info "Fila do Switch 2: $feitas com relatorio, $falhas sem relatorio. Os relatorios: $HERE/teorias/resultados/<ideia>/"
                pausa; continue
            fi
            local s=60; [ "$TEO_DESEMPENHO" = 1 ] && s=90; [ -n "${TEO_SEGUNDOS:-}" ] && s=$TEO_SEGUNDOS
            info "Estimativa: ${#TEO_VARIANTES[@]} variantes x $TEO_CORRIDAS corridas de $s s = $(( ${#TEO_VARIANTES[@]} * TEO_CORRIDAS * (s + 60) / 60 )) min com a espera de cada corrida$([ "$TEO_TIPO" = recompile ] && printf ', mais de 4 a 60 min por recompile (o tempo depende do tamanho do jogo)')$([ "$TEO_TIPO" = runtime ] && printf ', mais de 2 a 20 min por build quando uma variante tem patch:')$([ "$alvo" = ios ] && [ "$TEO_TIPO" = recompile ] && printf ', mais uns 2 min para por o codigo de cada corrida no iPhone')."
            SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} bash "$HERE/testar-teorias.sh" "$alvo" "$JOGO" "$teo"
            pausa; continue
        fi
        case $onde in
        1) return ;;
        2) script=testar-iphone.sh ;;
        3) script=testar-simulador.sh ;;
        4) script=testar-macos.sh ;;
        *) sair ;;
        esac
        if [ ! -x "$HERE/$script" ]; then aviso "Falta o $script."; pausa; continue; fi
        # o modo Noite: o noite.sh do alvo ate as 08:00, com o caffeinate. Ele escreve as respostas no topo do noite.log
        if [ -n "${NOITE:-}" ]; then caffeinate -dims bash "$HERE/noite.sh" "$NOITE" 08:00 "$JOGO"; pausa; continue; fi
        SNX_ATE_CORRIGIR=$LOOP SNX_EXPLORA=$EXPLORA SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} SNX_JOGA=${JOGA:-} bash "$HERE/$script" "$JOGO"
        # Fernando, 2026-10-30: quando nenhum gerador corrige a falha, perguntar se a passada segue em loop ate corrigir
        # a pasta mais nova desta plataforma: as passadas rodam juntas desde 2026-11-05, e a mais nova de todas pode
        # ser a de outra (os nomes: <data>-ios, <data>-sim, <data>-sw2, e <data> do macOS)
        local ultima suf=""
        case $onde in 2) suf=-ios ;; 3) suf=-sim ;; esac
        # um jogo de Switch 2 tem as passadas dele: <data>-sw2 (testar-macos.sh) e <data>-ios-sw2 (testar-iphone.sh)
        is_sw2 "$JOGO" && case $onde in 2) suf=-ios-sw2 ;; 4) suf=-sw2 ;; esac
        ultima=$(ls -1td "$HERE"/testes/20*_[0-9][0-9][0-9][0-9]$suf/ 2>/dev/null | head -1)
        if [ -z "$LOOP" ] && grep -q 'nenhum dos 3 geradores mudou a falha' "${ultima}passada.log" 2>/dev/null &&
            sim "Nenhum gerador corrigiu a falha. Rodar em loop ate corrigir (no maximo ${SNX_MAX_RODADAS:-50} rodadas)?"; then
            SNX_ATE_CORRIGIR=1 SNX_EXPLORA=$EXPLORA SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} SNX_JOGA=${JOGA:-} bash "$HERE/$script" "$JOGO"
        fi
        pausa
    done
}
# os snx-etapas.sh sem pai (PPID 1) com mais de 1 h: os de uma passada que morreu sem matar os filhos (2026-11-09: 8
# subshells de uma teoria vivos por 27 h). O etime "hh:mm:ss" ou "dd-hh:mm:ss" e de 1 h ou mais
orfaos=$(ps -axo pid=,ppid=,etime=,command= | awk -v eu=$$ '$2 == 1 && $1 != eu && $3 ~ /-|:.*:/ && $0 ~ /snx-etapas\.sh/ {print $1}')
if [ -n "$orfaos" ]; then
    aviso "Processos do snx-etapas.sh sem pai (PPID 1) ha mais de 1 h, de uma passada que acabou:"
    # shellcheck disable=SC2086
    ps -o pid=,etime=,command= -p "$(echo $orfaos | tr ' ' ',')"
    if sim "Matar esses processos?"; then
        for p in $orfaos; do mata_filhos "$p"; kill "$p" 2>/dev/null; done
    fi
fi
plataforma
while true; do
    parar_solta   # uma passada da opcao 0 que voltou cedo (um return antes do fim) deixa o leitor do Ctrl+Esc
    estado
    MENU_MIN=0 menu "Qual etapa? (0 = tudo automatico)" \
        "$(marca jogo.log 'Pegar o log')" \
        "$(marca scan.json 'Resumo do log (--scan-log)')" \
        "$(marca analysis.json 'Analista: as regras classificam o erro')" \
        "$(marca plano.json 'Planejador: onde mexer no codigo e o plano')" \
        "$(marca investigacao.json 'Investigador: o que o codigo do jogo confere')" \
        "$(marca valores.txt "Medir: os valores que faltam, no $(alvo_nome)")" \
        "$(marca patch.diff 'Gerador: propor um patch')" \
        "$(marca teste.txt 'Testador: compilar e rodar o ctest')" \
        "$(marca .instalado "$([ "$TARGET" = ios ] && echo 'Instalar no iPhone o build do teste (o jogo nao abre)' || echo "Instalar: nada a fazer no $(alvo_nome)")")" \
        "$(marca jogo.txt 'Rodar o jogo com o build do teste (o script ou voce)')" \
        "Avaliar os modelos do analista" \
        "Trocar de rodada" \
        "Voltar"
    case $ESCOLHA in
    0) SEM_SENHA="" SEM_JIT=""
       if [ "$TARGET" = ios ]; then passos escolhe_loop escolhe_senha || continue; else escolhe_loop || continue; fi
       SNX_ATE_CORRIGIR=$LOOP SNX_EXPLORA=$EXPLORA SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} SNX_JOGA=${JOGA:-} etapa_auto ;; 1) etapa_log ;; 2) etapa_scan ;; 3) etapa_analista ;; 4) etapa_plano ;; 5) etapa_investigar ;; 6) etapa_medir ;;
    7) etapa_patch ;; 8) etapa_teste ;; 9) etapa_instalar_teste; pausa ;; 10) etapa_jogar_teste ;; 11) etapa_avaliar ;;
    # 99 = voltar (2026-11-13): para o menu "Onde testar?". O "Sair" dele sai do script
    12) trocar_rodada ;; *) plataforma ;;
    esac
done
}
