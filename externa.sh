# externa.sh: one entry of MELHORIAS.md done with an external AI (Gemini, ChatGPT), Fernando 2026-11-23. The script
# writes the prompt of the entry and copies it, Fernando pastes it into the AI and copies its answer, and the script
# runs a real try with that answer (aplica_melhoria.py, SNX_MELHORIA_EXTERNA). snx-etapas.sh sources this file. The
# design: the .context/egm/melhoria-externa/design.md of the raleigh workspace.

# externa_segredo FILE: the lines that look like a key (32 hex digits, a key file) or a game dump (design R5). A SHA-1
# (40) or a SHA-256 (64) is no key. Nothing: the prompt can go out
externa_segredo() {
    grep -nE 'prod\.keys|title\.keys|(^|[^0-9a-fA-F])[0-9a-fA-F]{32}([^0-9a-fA-F]|$)|/[A-game-A-z0-9 ._-]+\.(xci|nsp|nca)([^A-game-A-z]|$)' "$1" | cut -c1-120 | head -3
}

# externa_resposta PROMPT -> REPLY: the answer on the clipboard, or return 1 when it is not an answer (empty, the
# prompt itself, or no FILE, SKIP, MOVE, NEED or DONE line)
externa_resposta() {
    REPLY=$(pbpaste)
    [ -n "$REPLY" ] || return 1
    [ "$REPLY" != "$(cat "$1")" ] || return 1
    printf '%s\n' "$REPLY" | grep -qE '^[[:space:]`]*(FILE|SKIP|MOVE|NEED|DONE):' || return 1
}

melhoria_externa() {
    local prox mid dir prompt quem resp n linha log ap=$HERE/aplica_melhoria.py
    prox=$(python3 -I "$ap" "$HERE/MELHORIAS.md" --escolhe 2>/dev/null | awk 'NR==1{print $1}')
    pergunta "Numero da entrada (MNNN)" "$prox" || return 0
    mid=${REPLY#[Mm]}
    case $mid in '' | *[!0-9]*) aviso "Numero invalido: $REPLY"; return 0 ;; esac
    mid=$((10#$mid))
    dir=$(printf '%s/testes/externa/M%03d' "$HERE" "$mid")
    mkdir -p "$dir"
    log=$dir/etapas.log
    while true; do
        prompt=$dir/prompt.md
        rm -f "$prompt"
        linha=$(SNX_MELHORIA_EXTERNA_PROMPT=$prompt python3 -I "$ap" "$HERE/MELHORIAS.md" --id "$mid" 2>>"$log" | tail -1)
        [ -s "$prompt" ] || { aviso "${linha:-o aplica_melhoria.py nao escreveu o prompt (veja $log)}"; return 0; }
        local seg
        seg=$(externa_segredo "$prompt")
        [ -z "$seg" ] || { aviso "O prompt tem algo que parece chave ou dump, e nao sai daqui:"; printf '%s\n' "$seg"; return 0; }
        pbcopy < "$prompt"
        info "M$mid: o prompt esta na area de transferencia (uns $(( $(wc -c < "$prompt") / 4 )) tokens): $prompt"
        info "Cole na IA externa. Copie a resposta inteira (o botao de copiar da IA) e escolha a IA abaixo."
        info "Depois a checagem leva de 5 a 15 min (os testes e a revisao)."
        while true; do
            menu "Qual IA respondeu?" "gemini" "chatgpt" "outra" "Voltar"
            case $ESCOLHA in
            1) quem=gemini ;; 2) quem=chatgpt ;;
            3) pergunta "Nome da IA" || continue; quem=$(printf '%s' "$REPLY" | tr -cd 'A-game-A-z0-9._-') ;;
            *) return 0 ;;
            esac
            [ -n "$quem" ] || continue
            externa_resposta "$prompt" && break
            aviso "A area de transferencia nao tem uma resposta (vazia, o proprio prompt, ou sem FILE, SKIP, MOVE, NEED ou DONE). Copie a resposta e escolha de novo."
        done
        n=$(( $(find "$dir" -name 'resposta-*.md' | wc -l) + 1 ))
        resp=$dir/resposta-$n.md
        printf '%s\n' "$REPLY" > "$resp"
        while true; do
            info "M$mid: checando a resposta de externo/$quem ($resp)..."
            linha=$(SNX_MELHORIA_EXTERNA=$resp SNX_MELHORIA_QUEM=externo/$quem python3 -I "$ap" "$HERE/MELHORIAS.md" \
                --id "$mid" 2>>"$log" | tail -1)
            info "${linha:-sem resultado (veja $log)}"
            case $linha in
            *" feita "*) return 0 ;;
            *"nenhum revisor respondeu"*)
                menu "E agora?" "Rodar a mesma resposta de novo" "Voltar"
                [ "$ESCOLHA" = 1 ] || return 0 ;;
            *"desfeito"* | *"sem patch"* | *"respondeu:"* | *"mudaram"*)
                menu "E agora?" "Gerar outro prompt (com o erro, se houver)" "Voltar"
                [ "$ESCOLHA" = 1 ] || return 0
                break ;;
            *) return 0 ;;
            esac
        done
    done
}
