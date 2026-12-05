#!/bin/bash
# snx-etapas.sh: assistente interativo das etapas log -> analise -> patch -> teste do ScarletNX.
# Cada rodada fica numa pasta em ~/snx-lab/logcls/rodadas/<data>/. O menu mostra o que a rodada atual ja tem.
# Uso: ~/snx-lab/logcls/snx-etapas.sh   (ou o app "ScarletNX Etapas" em ~/Applications)
set -uo pipefail
# Fernando, 2026-11-21: o script nunca chama o Claude Code. So uma sessao liga o SNX_CLAUDE, quando ele pede no chat
unset SNX_CLAUDE

# O script inteiro fica dentro de { }: o bash le tudo antes de executar.
# Assim, editar este arquivo com uma rodada aberta nao quebra a rodada.
{

HERE=$(cd "$(dirname "$0")" && pwd)
# o Terminal do Dock da 256 descritores por processo. Em 2026-11-18 a limpa_runs passou disso ("Too many open files"), e
# o fetch da passada falhou. A causa saiu (sem < <(...) em lacos), e o teto sobe para 4096 para os filhos tambem
ulimit -n 4096 2>/dev/null || :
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
. "$HERE/externa.sh"
. "$HERE/etapas/log-scan.sh"
. "$HERE/etapas/analista-plano.sh"
. "$HERE/etapas/investigar.sh"
. "$HERE/lib/jogar.sh"
. "$HERE/lib/jogar-sim.sh"
. "$HERE/lib/jogar-mac.sh"
. "$HERE/lib/jogar-vigia.sh"
. "$HERE/lib/jogar-fps.sh"
. "$HERE/lib/jogar-ios.sh"
. "$HERE/lib/jogar-toques.sh"
. "$HERE/etapas/medir.sh"
. "$HERE/lib/historico.sh"
. "$HERE/lib/historico-diario.sh"
. "$HERE/lib/historico-candidatos.sh"
. "$HERE/lib/historico-ios.sh"
. "$HERE/lib/historico-final.sh"
. "$HERE/lib/experimentos.sh"
. "$HERE/lib/experimentos-feature.sh"
. "$HERE/etapas/auto.sh"
. "$HERE/etapas/patch-teste.sh"
. "$HERE/etapas/jogo.sh"
. "$HERE/etapas/teoria.sh"
. "$HERE/etapas/teoria-parte2.sh"
. "$HERE/etapas/pr.sh"
. "$HERE/etapas/issue.sh"
# escolhe_loop: como testar (Fernando, 2026-11-18, plano modos-de-teste). Os 3 modos rodam sem teto de rodadas, ate o
# Ctrl+Esc ou o Ctrl+C, e o mesmo laco de antes: LOOP=1 (SNX_ATE_CORRIGIR, as rodadas sem mudanca tentam de novo),
# EXPLORA=1 (capturas, imagem, aplicador), JOGA=1. MODO diz como a base joga (SNX_MODO): erro (o roteiro, e o vigia para
# o jogo no primeiro erro do log), minutos (o roteiro por MINUTOS) ou manual (a pessoa joga). 99 = voltar
escolhe_loop() {
  while true; do
    menu "Como testar?" \
        "Ate o erro: o roteiro joga, o jogo para no primeiro erro do log, a rodada corrige ou abre uma melhoria, e joga de novo" \
        "Por X minutos: o roteiro joga X minutos, e a passada corrige os problemas um por um (ou abre melhorias)" \
        "Eu jogo: o script abre o jogo, voce joga, e depois a passada corrige os problemas um por um (ou abre melhorias)" \
        "Voltar"
    [ "$ESCOLHA" = 4 ] && return 1
    LOOP=1 EXPLORA=1 JOGA=1 MINUTOS=""
    case $ESCOLHA in
    1) MODO=erro; titulo_mais "Until Error" ;;
    2) MODO=minutos
       while true; do
           pergunta "Quantos minutos? (1 a 120; cada rodada roda a base por esse tempo)" || continue 2
           case $REPLY in '' | *[!0-9]*) ;; *) [ "$REPLY" -ge 1 ] && [ "$REPLY" -le 120 ] && break ;; esac
           erro "Um numero de 1 a 120."
       done
       MINUTOS=$REPLY; titulo_mais "$MINUTOS Minutes" ;;
    3) MODO=manual; titulo_mais "Manual Play" ;;
    esac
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
    menu "Como abrir o jogo no iPhone?" "${itens[@]}" "Voltar"
    [ "$ESCOLHA" = $((${#itens[@]} + 1)) ] && return 1
    SEM_SENHA="" SEM_JIT=""
    [ "$ESCOLHA" = 2 ] && SEM_SENHA=1
    [ "$ESCOLHA" = 3 ] && SEM_SENHA=1 SEM_JIT=1
    case $ESCOLHA in 2) titulo_mais "No Passcode" ;; 3) titulo_mais "No JIT" ;; *) titulo_mais Passcode ;; esac
    return 0
}
# o app do Dock (ScarletNX Etapas) abre aqui: primeiro onde testar o game-A, depois o script dessa plataforma (Fernando,
# 2026-10-30). Os scripts usam os modelos online e os locais, nunca o Claude Code (2026-11-21), e cada alvo espera o lock dele
plataforma() {
    while true; do
        titulo_zera
        titulo "ScarletNX Etapas"
        # Fernando, 2026-11-21: 6 alvos, sem o semi-automatico e sem as ideias. Nenhum alvo e de Switch 1 ou de Switch 2:
        # o jogo escolhido diz isso (is_sw2, o title ID). "evite rodar com": as opcoes sem trava entre si (2026-11-07).
        # A 6 muda os scripts que as outras leem, e duas 3 (dois jogos no Mac) dividem a GPU do Mac (o fps)
        menu "Onde testar?" "iPhone  -  automatico (evite rodar com 6)" "Simulador de iOS  -  automatico (evite rodar com 6)" \
            "macOS  -  automatico (evite rodar com outra 3 se o fps importa, 6)" \
            "Pull requests abertos  -  automatico (evite rodar com 6)" \
            "Issues abertas  -  automatico (evite rodar com 6)" \
            "Melhorias e pendencias  -  MELHORIAS.md (evite rodar com qualquer outra opcao)" \
            "Matriz: Mac e iPhone, Switch 1 e Switch 2, um alvo depois do outro  -  automatico (evite rodar com 1, 3 e 6)" \
            "Abrir pastas" "Sair"
        local onde=$ESCOLHA script
        # Fernando, 2026-11-12: a opcao "Abrir pastas" de todos os scripts do app Scripts
        if [ "$onde" = 8 ]; then sh ~/Downloads/02-Pessoal/scripts/lib/pastas.sh "Rodadas=$HERE/rodadas" "Testes=$HERE/testes" "Lab=$HERE"; continue; fi
        case $onde in 1) titulo_mais iOS ;; 2) titulo_mais Simulador ;; 3) titulo_mais MacOS ;;
        4) titulo_mais PRs ;; 5) titulo_mais Issues ;; 6) titulo_mais Melhorias ;; 7) titulo_mais Matriz ;; esac
        # 99 = voltar (2026-11-13): cada pergunta volta para a anterior, e a primeira volta para este menu
        SEM_SENHA="" SEM_JIT=""
        case $onde in
        1) passos escolhe_jogo escolhe_loop escolhe_senha || continue ;;
        2 | 3) passos escolhe_jogo escolhe_loop || continue ;;
        7)  # M1301: um jogo de Switch 1 e um de Switch 2, nos 4 alvos da matriz (testar-matriz.sh)
            local m_sw1="" m_rod=3
            matriz_jogos() {
                while true; do
                    info "Primeiro o jogo de Switch 1, depois o de Switch 2."
                    escolhe_jogo || return 1
                    is_sw2 "$JOGO" && { erro "Esse jogo e de Switch 2. Escolha primeiro um de Switch 1."; continue; }
                    m_sw1=$JOGO
                    escolhe_jogo || continue
                    is_sw2 "$JOGO" || { erro "Esse jogo e de Switch 1. O segundo jogo e de Switch 2."; continue; }
                    return 0
                done
            }
            matriz_rodadas() {
                while true; do
                    pergunta "Quantas rodadas em cada alvo? (1 a 20)" 3 || return 1
                    case $REPLY in '' | *[!0-9]*) ;; *) [ "$REPLY" -ge 1 ] && [ "$REPLY" -le 20 ] && { m_rod=$REPLY; return 0; } ;; esac
                    erro "Um numero de 1 a 20."
                done
            }
            # escolhe_senha mostra o "Sem JIT" so para um jogo de Switch 1: o alvo de Switch 2 da matriz o ignora
            matriz_senha() { local j=$JOGO; JOGO=$m_sw1; escolhe_senha; local r=$?; JOGO=$j; return $r; }
            passos matriz_jogos escolhe_loop matriz_rodadas matriz_senha || continue
            SNX_MAX_RODADAS=$m_rod SNX_ATE_CORRIGIR=$LOOP SNX_EXPLORA=$EXPLORA SNX_MODO=$MODO SNX_MINUTOS=$MINUTOS \
                SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} SNX_JOGA=${JOGA:-} bash "$HERE/testar-matriz.sh" "$m_sw1" "$JOGO"
            pausa; continue ;;
        esac
        # Fernando, 2026-11-04: os PRs da galera, na plataforma que ele escolhe. O comentario fica para ele postar
        if [ "$onde" = 4 ]; then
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
        if [ "$onde" = 5 ]; then
            local icats=() iconts=() irodas=() inums=() ic ik ir ins ilinhas=() i
            while IFS=$'\t' read -r ic ik ir ins; do [ -n "$ic" ] || continue; icats+=("$ic"); iconts+=("$ik"); irodas+=("$ir"); inums+=("$ins"); done \
                <<< "$(python3 -I "$HERE/issues_plataforma.py" lista)"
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
                    # Fernando, 2026-11-21: a categoria SW2 roda no macOS. O jogo escolhido diz se e de Switch 2
                    local inome k
                    for p in macos sim ios; do
                        case $p in macos) inome="macOS SW2" ;; sim) inome=Simulador ;; ios) inome=iOS ;; esac
                        for k in $inome; do
                            case " + $icat + " in *" + $k + "*) iplats+=("$p"); break ;; esac
                        done
                    done
                    return 2
                fi
                menu "Onde testar?" "macOS" "Simulador de iOS" "iPhone" "Voltar"
                case $ESCOLHA in 1) iplats=(macos) ;; 2) iplats=(sim) ;; 3) iplats=(ios) ;; *) return 1 ;; esac
            }
            # iss_jogo N PLAT: o jogo da plataforma N da lista, no lugar N de iargs (a volta nao repete a entrada).
            # Um jogo de Switch 2 no macOS vira a plataforma sw2 do testar-issues.sh
            iss_jogo() {
                info "O jogo para $2:"
                escolhe_jogo || return 1
                local p=$2
                [ "$p" = macos ] && is_sw2 "$JOGO" && p=sw2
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
        # Fernando, 2026-11-06: o proprio script aplica as melhorias do pipeline (aplica_melhoria.py: opencode, depois o local), uma
        # por vez, cada uma com o testa-pipeline.sh e um commit. Para em 2 seguidas sem commit e espera outra sessao
        if [ "$onde" = 6 ]; then
            local abertas args=() cats=(Script iOS MacOS SW2 Simulador Mini) c contas=() nums=() nc
            abertas=$(grep -cE '^- \*\*M[0-9]+\*\*, aberta' "$HERE/MELHORIAS.md")
            info "$abertas entradas abertas em MELHORIAS.md. Cada uma leva de 2 a 10 min do modelo (opencode, depois o local), mais uns 2 min do teste."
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
            while IFS=$'\t' read -r dn dt; do [ -n "$dn" ] && decs+=("$dn: $dt"); done <<< "$(python3 -I "$HERE/decidir.py" lista "$HERE/MELHORIAS.md" | sort -t$'\t' -k1.2n)"
            # 99 = voltar (2026-11-13): "Quais aplicar?" volta para "Qual categoria?", e esta volta para o menu de cima
            local externa="" extra=()
            while true; do
            extra=("Decidir melhorias (${#decs[@]} a decidir)" "Fazer entradas fora do script, com uma IA externa (Gemini, ChatGPT)")
            [ -n "$externa" ] && extra=()
            menu "Qual categoria?${externa:+ (IA externa)}" "Todas" "${contas[@]}" ${extra[@]+"${extra[@]}"} "Voltar"
            args=()
            # Fernando, 2026-11-23: o script da o prompt, ele cola numa IA externa, e o script checa a resposta (externa.sh).
            # A IA externa tem as mesmas escolhas das categorias: a categoria, e depois 5, todas ou os numeros
            if [ -z "$externa" ] && [ "$ESCOLHA" = $(( ${#cats[@]} + 3 )) ]; then
                externa=1; continue
            fi
            if [ -z "$externa" ] && [ "$ESCOLHA" = $(( ${#cats[@]} + 2 )) ]; then
                [ ${#decs[@]} -gt 0 ] || { info "Nenhuma melhoria a decidir."; pausa; continue 2; }
                # Fernando, 2026-11-09: por ordem numerica, uma depois da outra, ate ele cancelar
                local d mid ops=() op i=0
                for d in "${decs[@]}"; do
                    i=$((i + 1)); mid=${d%%:*}; ops=()
                    info "[$i de ${#decs[@]}] $d"
                    info "$mid: as abordagens (a primeira vez, um modelo as escreve: uns 1 a 5 min)..."
                    while IFS= read -r op; do [ -n "$op" ] && ops+=("$op"); done <<< "$(python3 -I "$HERE/decidir.py" opcoes "$HERE/MELHORIAS.md" "$mid")"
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
            # o Voltar da lista da IA externa volta para a lista de sempre
            if ! { [ "$ESCOLHA" -ge 1 ] 2>/dev/null && [ "$ESCOLHA" -le $(( ${#cats[@]} + 1 )) ]; }; then
                [ -n "$externa" ] && { externa=""; continue; }
                continue 2
            fi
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
            if [ -n "$externa" ]; then
                externa_varias "$nc" "$escolhidos" ${args[@]+"${args[@]}"}
                pausa; continue
            fi
            # o Ollama no ar antes da primeira entrada, como a etapa 3 e o modo automatico (etapas/auto.sh:16). Sem ele, a
            # rodada segue: os modelos online ainda servem. O sair() para o ollama serve que este script ligou
            precisa_ollama || aviso "Sigo sem o modelo local: os modelos online ainda servem."
            # Fernando, 2026-11-19: todas as categorias no melhorias-paralelo.sh, com 1 worker desde 2026-11-21 (antes 3). Antes (2026-11-14) so as Script,
            # e iOS, MacOS e SW2 uma por vez. Os numeros escolhidos seguem no melhorias-todas.sh
            local m_cada=() k m_log=${SNX_MELHORIA_WT:-$HOME/snx-lab/logcls-wt}/wN/melhorias-todas.log
            case " ${args[*]-} " in *" 5 "*) m_cada=(--cada=2) ;; esac
            if [ -z "$escolhidos" ]; then   # uma categoria, ou Todas (sem --categoria): nos workers
                bash "$HERE/melhorias-paralelo.sh" ${args[1]:+"--categoria=${args[1]}"} ${m_cada[@]+"${m_cada[@]}"}
                info "O registro de cada worker: $m_log"
            else
                bash "$HERE/melhorias-todas.sh" ${args[@]+"${args[@]}"}
                info "O registro de cada uma: $HERE/melhorias-todas.log"
            fi
            pausa; continue
        fi
        case $onde in
        1) script=testar-iphone.sh ;;
        2) script=testar-simulador.sh ;;
        3) script=testar-macos.sh ;;
        *) sair ;;
        esac
        if [ ! -x "$HERE/$script" ]; then aviso "Falta o $script."; pausa; continue; fi
        SNX_ATE_CORRIGIR=$LOOP SNX_EXPLORA=$EXPLORA SNX_MODO=$MODO SNX_MINUTOS=$MINUTOS SNX_IOS_SEM_SENHA=$SEM_SENHA SNX_IOS_SEM_JIT=${SEM_JIT:-} SNX_JOGA=${JOGA:-} bash "$HERE/$script" "$JOGO"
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
# Fernando, 2026-11-21: sem o menu das etapas uma por uma. O plataforma() so sai pelo Sair
plataforma
}
