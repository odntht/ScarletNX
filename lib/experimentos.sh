# lib/experimentos.sh: the experiments of the failure and the rounds of a feature. snx-etapas.sh sources this file at this place, so its code runs in the same order as before the split
# (2026-11-04). It is not a program: run snx-etapas.sh.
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
    local gid=$2 f=$HERE/experimentos/$1.txt d linha kv chave motivo secs tb t1 antes dir rc v tmp remoto bk global
    [ -s "$f" ] || return 0
    if [ "$TARGET" = sim ]; then rel "3e. experimentos: o simulador nao recebe chaves de ini (so o iPhone e o Mac)"; return 0; fi
    d=$(cat "$RUN/.diario" 2>/dev/null)
    tb=$(t_falha "$RUN/jogo.log")
    secs=60
    [ "$TARGET" = ios ] && secs=$(secs_do_teste "$RUN/jogo.log")
            if [ "$TARGET" = ios ]; then
            exp_restaura || { rel "3e. experimentos: PAROU, o ini de um experimento de antes nao voltou ao iPhone ($RODADAS/.exp-ini)"; return 1; }
            if [ "$(cat "$RODADAS/.app-ios" 2>/dev/null)" != base ]; then
                rel "3e. experimentos: o app do iPhone nao e o da base ($(cat "$RODADAS/.app-ios" 2>/dev/null || echo 'sem marca')): ficam para a rodada que comeca com o app da base"
                return 0
            fi
        fi
    # e os tentativas.txt das rodadas de antes do mesmo jogo e plataforma: uma rodada que parou no meio nao chega ao
    # diario (diario_junta), e o resolution=0.5 rodou de novo com o mesmo IGUAL (2026-11-02_202808/tentativas.txt:24)
    local velhas=""
    for v in "$RODADAS"/*/; do
        [ "${v%/}" = "$RUN" ] && continue
        [ -s "${v}tentativas.txt" ] && mesma_plat "${v%/}" &&
            [ "$(grep -m1 -oE '0[14][0-9A-F]{11}000' "${v}jogo.log" 2>/dev/null | head -1)" = "${idnow:-$gid}" ] &&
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
            exp_restaura || { rel "3e. experimentos: PAROU, o ini do jogo nao voltou ao de antes ($RODADAS/.exp-ini)"; return 1; }
            dir=$(ls -1dt "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1)
        else
            jogar_local "$gid" "$secs" "$TOOLS" --fps_limit=15 "--$kv"; rc=0   # a idade do log decide, como na etapa 10
            dir=$(ls -1dt "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}"/*-$RUNSUF/ 2>/dev/null | head -1)
        fi
        if [ $rc -ne 0 ] || [ -z "$dir" ] || [ ! -s "${dir%/}/game.log" ] || [ "$(stat -f %m "${dir%/}/game.log")" -lt "$antes" ]; then
            rel "3e. experimento $kv: sem resultado (o jogo nao abriu ou o log e antigo). $(cat "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}/.parou" 2>/dev/null)"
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
        python3 -I "$HERE/travamento.py" "$tmp/jogo-com-patch.scan.json" "$tmp/jogo-com-patch.log" "${dir%/}" > /dev/null 2>&1 || :
        # M836 (2026-11-11): as checagens de imagem da etapa 2 nas capturas desta execucao
        python3 -I "$HERE/imagem.py" "$tmp/jogo-com-patch.scan.json" "${dir%/}" > /dev/null 2>&1 || :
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
# os geradores do nivel da rodada, pelos numeros da lista MODELOS: nivel 1 kilo-free (kilo-auto), ovh-free
# Qwen3.5-397B e ovh-free gpt-oss-120b, os online que mais respondem certo (Fernando, 2026-11-10: o nemotron-3-ultra, o
# kimi-k3 e o qwen-3.8-max deram uns 1% de MUDOU ou MELHOROU); nivel 2 qwen3.8, gpt-oss, qwen3.6 locais; nivel 3 o
# Claude Code, Sonnet 5.5 e depois Opus 5.5. Online antes de local desde 2026-11-15 (o plano da sessao automatica,
# decisao D1: online, local, Sonnet, Opus)
# numbers in MODELOS (analista-plano.sh): 32dd0e7 removed 6 apinex models and moved kilo-free and ovh-free from 22-24 to 16-18
geradores_do_nivel() { case ${NIVEL:-1} in 2) echo "5 6 4" ;; 3) echo 14 ;; *) echo "16 17 18" ;; esac; }
# geradores_da_feature: os geradores do nivel para um passo da feature. O nivel 3 tem so o Claude (14), e um build que
# falhava nele terminava a rodada com um unico modelo (rodadas-ios/2026-11-05_063921/relatorio.md:13). Ali o 22
# (kilo-free) e o segundo modelo, com o mesmo passo e o erro do compilador. Os niveis 1 e 2 ficam como estao
geradores_da_feature() { case ${NIVEL:-1} in 3) echo "14 16" ;; *) geradores_do_nivel ;; esac; }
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
# rodada_feature ISSUE iN (a opcao "Issues abertas", etapas/issue.sh): a chave iN no lugar da feature seguinte, e o
# desenho de feature.py desenho-issue, com o texto de $SNX_ISSUE_RUN/issue.md. As saidas 3, 5, 6 e 7 dele dao 1
rodada_feature() {
    local cat=$1 key=${2:-} issue est passo n file spec check g ok_passo m filtro
    if [ -n "$key" ]; then issue=$key; else
    issue=$(python3 -I "$HERE/feature.py" proxima "$cat" 2>> "$RUN/feature.err"); fi
    if [ -z "$issue" ]; then rel "4f. feature: nenhuma feature aberta em features/$cat.txt"; return 1; fi
    FEAT_ISSUE=$issue
    est=$HERE/features/estado/$issue
    # um passo bloqueado pelo lab (uma excecao do pipeline, feature.py marca lab): a feature espera o conserto, e a
    # rodada segue sem ela ate o estado voltar a "passos" (rodadas-ios/2026-11-05_050021/relatorio.md:19)
    if grep -qE '^- estado: *bloqueada' "$est.md" 2>/dev/null; then
        rel "4f. feature #$issue: bloqueada por uma falha do lab ($(grep 'bloqueado pelo lab' "$est.md" | tail -1 | cut -c1-200)). Depois do conserto, mude o estado para passos em features/estado/$issue.md"
        return 1
    fi
    feature_prepara "$est" || { rel "4f. feature #$issue: a worktree da feature nao ficou pronta ($FEATWT)"; return 1; }
    # um desenho novo: 3 revisores do EGM (o Opus, sem a conversa) o leem, e o Opus o escreve de novo uma vez (2026-11-03)
    painel 4 "o Opus escreve o desenho da feature #$issue, em passos pequenos (num desenho novo, 3 revisores o leem e ele o escreve de novo)"
    # a hora de inicio do desenho e o modelo: entre os experimentos e a primeira linha da feature passavam 18 min sem
    # nada no relatorio (rodadas-ios/2026-11-05_050021/relatorio.md:13). O modelo e o de feature.py (SNX_FEATURE_MODELO)
    local t_desenho
    t_desenho=$(date +%s)
    # M901: se o desenho ja existe no arquivo de estado, relata reaproveitamento
    if [ -s "$est.md" ] && grep -q '^## desenho' "$est.md" && [ -n "$(sed -n '/^## desenho/,/^## historico/p' "$est.md" | grep -v '^##' | grep -v '(nenhum ainda)' | grep .)" ]; then
        rel "4f. feature #$issue: desenho reaproveitado de $est.md"
    else
        rel "4f. feature #$issue: o desenho comeca, com $([ "${SNX_CLAUDE:-}" = 1 ] && echo "${SNX_FEATURE_MODELO:-claude/claude-sonnet-5-5}" || echo "online e local")"
    fi
    local desenho=(desenho "$issue" "$cat" "$RUN" "$FEATWT")
    [ "$cat" = ISSUE ] && desenho=(desenho-issue "${issue#i}" "$SNX_ISSUE_RUN/issue.md" "$RUN" "$FEATWT")
    if ! python3 -I "$HERE/feature.py" "${desenho[@]}" > "$RUN/feature-desenho.txt" 2>&1; then
        rel "4f. feature #$issue: sem desenho ($(tail -1 "$RUN/feature-desenho.txt" | cut -c1-200)), depois de $(( $(date +%s) - t_desenho )) s"; return 1
    fi
    rel "4f. feature #$issue: o desenho levou $(( $(date +%s) - t_desenho )) s"
    if [ -f "$est.md" ] && ! grep -q '^- morte-base:' "$est.md"; then
        mb=$(t_falha "$RUN/jogo.log")
        [ -n "$mb" ] && printf -- '- morte-base: %s s\n' "$mb" >> "$est.md"
    fi
    local morte_base=""
    [ -f "$est.md" ] && morte_base=$(sed -n 's/^- morte-base:[[:space:]]*//p' "$est.md" | head -1)
    local t_base_agora=""
    t_agora=$(t_falha "$RUN/jogo.log")
    if [ -n "$morte_base" ] || [ -n "$t_agora" ]; then
        t_base_agora=" [morte: ${t_agora:--}s, base: ${morte_base:--}]"
    fi
    rel "4f. feature #$issue: $(grep -m1 '^# ' "$est.md" | cut -c3- | sed -E "s/^Feature #$issue: *//"), $(grep -c '^STEP ' "$est.md") passos, $(grep -m1 '^- passos feitos:' "$est.md" | cut -d: -f2 | tr -d ' ') feitos"
    while passo=$(python3 -I "$HERE/feature.py" passo "$issue" "$FEATWT" 2>> "$RUN/feature.err") && [ -n "$passo" ]; do
        IFS='|' read -r n file spec check <<< "$passo"   # | e nao tab: o read junta tabs seguidos, e SPEC pode ser vazio
        local titulo_passo
        titulo_passo=$(sed -n "s/^STEP $n[[:space:]]*//p" "$est.md" | head -1)
        filtro=memory   # o filtro do ctest do modo automatico, quando o passo so tem de compilar
        case $check in ctest\ *) filtro=${check#ctest }; filtro=${filtro%% *} ;; esac
        ok_passo=""
        rm -f "$RUN/feature-erro.txt"
        # o erro da ultima tentativa deste passo, de uma rodada de antes: sem ele, o Opus deu 3 rodadas seguidas a mesma
        # resposta sem o #include <errno.h> (#836, passo 4, 2026-11-05). So vale para o mesmo passo
        [ -s "$est-erro-$n.txt" ] && cp "$est-erro-$n.txt" "$RUN/feature-erro.txt"
        # cada gerador tem uma volta a mais ("14r"), que so roda quando o build da volta dele falhou: o mesmo modelo recebe
        # o diff dele e o erro do compilador na mesma rodada (rodadas-ios/2026-11-05_054914/relatorio.md:13)
        local refaz="" de_novo
        for g in $(geradores_da_feature | sed -E 's/([0-9]+)/\1 \1r/g'); do
            de_novo=""
            case $g in *r) [ "$refaz" = "${g%r}" ] || continue; g=${g%r}; de_novo=1 ;; esac
            refaz=""
            m=$(printf '%s' "${MODELOS[$((g - 1))]}" | sed -E 's|.*/||; s|:.*||')
            painel 7 "o $m escreve o passo $n da feature #$issue ($file)"
            local volta pend
            for volta in 1 2; do
                python3 -I "$HERE/feature.py" prompt "$issue" "$n" "$RUN/feature-erro.txt" "$FEATWT" > "$RUN/feature-passo.txt"
                rm -f "$RUN/patch.diff" "$RUN/patch-reply.md"
                # shellcheck disable=SC2086
                SNX_PASSO=$RUN/feature-passo.txt python3 -I -B "$HERE/gen_patch.py" "${MODELOS[$((g - 1))]}" "$RUN" "$FEATWT" $spec \
                    > "$RUN/feature-gen-$n-$m.txt" 2>&1
                # uma resposta que deixa blocos para depois ("Ainda pendente neste passo (2 blocos)", 2026-11-05): o mesmo
                # modelo escreve o passo inteiro de novo, uma vez, com o que ele mesmo disse que faltou
                pend=$(python3 -I "$HERE/feature.py" pendente "$RUN/patch-reply.md" 2>/dev/null)
                [ -n "$pend" ] && [ "$volta" = 1 ] || break
                { printf 'Your last answer wrote only a part of this step. It said that these parts were still to do:\n%s\n' "$pend"
                  printf 'Write the whole step now, with a block for each change. Leave nothing for later.\n'; } > "$RUN/feature-erro.txt"
                rel "4f. passo $n, $m: a resposta deixou blocos para depois, o modelo escreve o passo de novo"
            done
            # a resposta bruta do modelo, antes de aplicar: separa uma resposta vazia de um erro do codigo (o UnboundLocalError
            # do oc parecia uma resposta sem mudanca, rodadas-ios/2026-11-05_054416/relatorio.md:13)
            # M695: o nome do arquivo inclui o modelo para nao sobrescrever a resposta da tentativa anterior
            local resp="$est-passo$n-$m-resposta.txt"
            cp "$RUN/patch-reply.md" "$resp" 2>/dev/null || : > "$resp"
            rel "4f. passo $n, $m: a resposta do modelo em $resp ($(grep -c '^[-+][^-+]' "$resp") linhas de diff)"
            # an exception of gen_patch.py is a failure of the lab, not a bad answer of the model: on 2026-11-05 the
            # UnboundLocalError of the oc became "The model gave no change that applies" (rodadas-ios/2026-11-05_050021/relatorio.md:18)
            if grep -q '^Traceback (most recent call last):' "$RUN/feature-gen-$n-$m.txt" 2>/dev/null; then
                { printf 'Lab failure: gen_patch.py stopped with a Python exception, not because of the answer of the model.\n'
                  sed -n '/^Traceback (most recent call last):/,$p' "$RUN/feature-gen-$n-$m.txt"; } > "$RUN/feature-erro.txt"
                rel "4f. passo $n, $m: falha do lab (uma excecao do Python em gen_patch.py, $(tail -1 "$RUN/feature-gen-$n-$m.txt" | cut -c1-120))"
                sed -n '/^Traceback (most recent call last):/,$p' "$RUN/feature-gen-$n-$m.txt" | sed 's/^/    /' >> "$RUN/relatorio.md"
                continue
            fi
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
            rm -f "$RUN/.build-inicio"   # etapa_teste so o escreve quando o build roda (nao no check_compile.py)
            painel 8 "o build e o ctest ($filtro) com os passos 1 a $n da feature #$issue"
            SNX_TESTADOR=off AUTO_REPLY=$filtro etapa_teste > "$RUN/feature-teste-$n-$m.txt" 2>&1
            if [ -e "$RUN/lab-build-falhou" ]; then
                rel "PAROU: o build do lab falhou numa biblioteca de fora, sem relacao com o passo ($RUN/build.txt)"; exit 1
            fi
            # o tempo do build e do ctest do passo e os arquivos que o build compilou: o passo 4 da #836 levou 14 min, e os
            # passos 1 a 3 menos de 1 min (rodadas-ios/2026-11-05_061036/relatorio.md:15). Muitos arquivos sao um build
            # completo. O build vai do .build-inicio de etapa_teste a ultima escrita de build.txt, e o ctest dai a de ctest.txt
            # M902: distinguir na etiqueta se foi check_compile.py ou se o patch nao aplicou
            local tempos="build nao rodou" bi bf cf
            if [ -s "$RUN/.build-inicio" ]; then
                bi=$(cat "$RUN/.build-inicio")
                bf=$(stat -f %m "$RUN/build.txt" 2>/dev/null || echo "$bi")
                tempos="build $((bf - bi)) s, $(grep -cE '^\[[0-9]+/[0-9]+\] Building' "$RUN/build.txt" 2>/dev/null) arquivos compilados"
                cf=$(stat -f %m "$RUN/ctest.txt" 2>/dev/null || echo 0)
                [ "$cf" -ge "$bf" ] && tempos="$tempos, ctest $((cf - bf)) s"
            elif [ -s "$RUN/build.txt" ] && grep -qi 'check_compile' "$RUN/build.txt"; then
                tempos="build nao rodou (check_compile.py recusou)"
            elif [ -s "$RUN/patch-check.txt" ]; then
                tempos="build nao rodou (o patch nao aplicou)"
            else
                tempos="build nao rodou (check_compile.py recusou)"
            fi
            # um passo que so cria ou muda um .h passa sem o header compilar: o build so compila os .c que o incluem (#388,
            # passo 2, 2026-11-15: time_map.h usava i64 e u64 de cpu.h, nenhum .c o incluia, e o passo 3 parou 14 vezes). Cada
            # .h do diff do passo vai num .c de uma linha, com as flags da entrada do compile_commands.json da base (SRC, ou
            # a TESTE) do .c mais perto dele. Uma falha conta como build que falhou, com o erro para o gerador
            if grep -q '^PASSOU' "$RUN/teste.txt"; then
                if ! python3 -I - "$FEATWT" "$SRC" "$TESTE" > "$RUN/header-erro.txt" 2>&1 <<'PY'
import json, os, shlex, subprocess, sys, tempfile
wt, src, teste = sys.argv[1:4]
changed = [p for p in subprocess.run(["git", "-C", wt, "diff", "--name-only"], capture_output=True, text=True).stdout.split()
           if p.endswith(".h") and os.path.exists(os.path.join(wt, p))]
db = next((os.path.join(d, "build/macos/compile_commands.json") for d in (src, teste)
           if d and os.path.exists(os.path.join(d, "build/macos/compile_commands.json"))), None)
if not changed or not db:
    sys.exit(0)
root = os.path.dirname(os.path.dirname(os.path.dirname(db)))
es = [e for e in json.load(open(db)) if e["file"].endswith(".c")]
if not es:
    sys.exit(0)
bad = 0
for p in changed:
    h = os.path.join(root, os.path.dirname(p))
    e = max(es, key=lambda x: len(os.path.commonpath([h, os.path.dirname(x["file"])])))
    a = shlex.split(e["command"]) if "command" in e else list(e["arguments"])
    a = [x for i, x in enumerate(a) if x not in ("-c", "-o") and not (i and a[i - 1] in ("-o", "-c"))]
    a = [x for x in a if x != e["file"]]
    a = [x.replace(root + "/src", wt + "/src") if x.startswith("-I" + root + "/src") else x for x in a]
    with tempfile.TemporaryDirectory() as t:
        f = os.path.join(t, "header.c")
        open(f, "w").write('#include "%s"\n' % os.path.join(wt, p))
        r = subprocess.run(a + ["-fsyntax-only", f], cwd=e["directory"], capture_output=True, text=True)
    if r.returncode:
        bad += 1
        print("\n".join([l for l in r.stderr.splitlines() if "error:" in l][:3] or
                        ["%s: error: %s" % (p, (r.stderr.strip().splitlines() or ["clang failed"])[-1])]))
sys.exit(1 if bad else 0)
PY
                then
                    printf 'FALHOU (o build falhou)\num .h do passo nao compila sozinho (clang -fsyntax-only num .c que o inclui)\n' > "$RUN/teste.txt"
                    cat "$RUN/header-erro.txt" >> "$RUN/build.txt"
                fi
            fi
            if grep -q '^PASSOU' "$RUN/teste.txt"; then
                cp "$RUN/patch.diff" "$est.diff"
                rm -f "$est-erro-$n.txt"
                # o que o passo checou para dar PASSOU: a linha "PASSOU " nao dizia se o passo compilou, passou no ctest ou
                # so aplicou (rodadas-ios/2026-11-05_050021/relatorio.md:14). O filtro e o de teste.txt (etapa_teste)
                local checou
                checou="aplica, compila, ctest $(sed -n '2s/.*, filtro //p' "$RUN/teste.txt"), $(grep -c '^[-+][^-+]' "$RUN/feature-passo-$n-$m.diff") linhas no diff do passo, $tempos"
                # um teste que ja falha no main e e da area da feature (uma palavra do nome dele no titulo ou nos arquivos
                # do desenho, como pipeline e cache) nao verificou o passo: o PASSOU dizia so "ja existem no main", e o
                # pipeline_file falhava nos passos do shader cache (rodadas-ios/2026-11-05_061036/relatorio.md:12)
                local res_passo semver="" t w desw
                res_passo=$(head -1 "$RUN/teste.txt")
                desw=$({ grep -m1 '^# ' "$est.md"; grep -iE '^[[:space:]]*file:' "$est.md"; } 2>/dev/null | tr -cs 'A-game-A-z0-9' '\n' | tr 'A-Z' 'a-z')
                for t in $(printf '%s\n' "$res_passo" | sed -n 's/.*so falhas que ja existem no main: *\([^)]*\).*/\1/p'); do
                    for w in $(printf '%s\n' "$t" | tr -cs 'A-game-A-z0-9' '\n' | tr 'A-Z' 'a-z'); do
                        if [ ${#w} -ge 4 ] && [ "$w" != test ] && [ "$w" != tests ] && grep -qxF "$w" <<< "$desw"; then
                            semver="$semver $t"; break
                        fi
                    done
                done
                semver=${semver# }
                case $semver in
                    '') ;;
                    *' '*) res_passo="PASSOU sem verificacao: $semver ja falham no main" ;;
                    *) res_passo="PASSOU sem verificacao: $semver ja falha no main" ;;
                esac
                python3 -I "$HERE/feature.py" marca "$issue" ok "$n" "$m, $res_passo [checou: $checou]"
                rel "4f. passo $n de $(grep -c '^STEP ' "$est.md") da feature #$issue ($titulo_passo, $file), $m: $res_passo [checou: $checou]${t_base_agora:-}"
                ok_passo=1; break
            fi
            { head -2 "$RUN/teste.txt"; grep -h -m8 -E 'error:|\*\*\*|Failed' "$RUN/build.txt" "$RUN/ctest.txt" 2>/dev/null; } > "$RUN/feature-erro.txt"
            # um build que falha: o primeiro erro do compilador (arquivo e linha) e o log do build do passo, no lugar do
            # texto fixo "o build falhou" (rodadas-ios/2026-11-05_054914/relatorio.md:13). O build.txt muda no gerador
            # seguinte, e por isso a copia por passo e modelo
                            local total_passos
                total_passos=$(grep -c '^STEP ' "$est.md")
                if grep -q '^FALHOU (o build falhou)' "$RUN/teste.txt"; then
                    local berr
                    cp "$RUN/build.txt" "$RUN/feature-build-$n-$m.txt" 2>/dev/null || :
                    # a causa do linker no lugar de "linker command failed": o primeiro erro que nao e essa linha, e sem ele o
                    # "Undefined symbols" ou "ld: " com o simbolo da linha seguinte (rodadas/2026-11-07_143130/relatorio.md:20)
                    berr=$(grep 'error:' "$RUN/build.txt" 2>/dev/null | grep -v -m1 'linker command failed')
                    [ -n "$berr" ] || berr=$(grep -m1 -A1 -E 'Undefined symbols|ld: ' "$RUN/build.txt" 2>/dev/null | tr '\n' ' ')
                    [ -n "$berr" ] || berr=$(grep -m1 'error:' "$RUN/build.txt" 2>/dev/null)
                    berr=$(printf '%s\n' "$berr" | sed 's/^[[:space:]]*//' | cut -c1-200)
                    rel "4f. passo $n de $total_passos da feature #$issue ($titulo_passo, $file), $m: FALHOU (${berr:-o build falhou}) ($RUN/feature-build-$n-$m.txt) [$tempos]${t_base_agora:-}"
                    # o primeiro erro num arquivo fora do diff do passo e da base com os passos feitos, nao do modelo
                    # (rodadas-ios/2026-11-05_070015/relatorio.md:13). O caminho do erro e absoluto (a worktree do teste) e
                    # o do diff e relativo (+++ b/...), por isso a comparacao pelo fim do caminho. Sem caminho no erro (o
                    # linker) ou sem arquivo no diff, a falha fica do modelo como antes
                    local efile p fora=1
                    efile=$(printf '%s\n' "$berr" | sed -nE 's/^([^: ]+):[0-9]+(:[0-9]+)?: (fatal )?error:.*/\1/p')
                    for p in $(sed -n 's|^+++ b/||p' "$RUN/feature-passo-$n-$m.diff"); do
                        case $efile in "$p" | */"$p") fora="" ;; esac
                    done
                    if [ -n "$efile" ] && [ -n "$fora" ] && grep -q '^+++ b/' "$RUN/feature-passo-$n-$m.diff"; then
                        rel "PAROU: a base com os passos feitos nao compila ($efile, fora do diff do passo $n da feature #$issue) ($RUN/feature-build-$n-$m.txt)"; exit 1
                    fi
                else
                    rel "4f. passo $n de $total_passos da feature #$issue ($titulo_passo, $file), $m: $(head -1 "$RUN/teste.txt") [$tempos]${t_base_agora:-}"
                fi
            if [ -z "$de_novo" ] && grep -q '^FALHOU (o build falhou)' "$RUN/teste.txt"; then
                { printf 'Your last answer for this step did not compile. The diff of that answer:\n'
                  cat "$RUN/feature-passo-$n-$m.diff"
                  printf 'The errors of the compiler:\n'
                  grep -h -m8 'error:' "$RUN/build.txt" 2>/dev/null; } > "$RUN/feature-erro.txt"
                refaz=$g
                rel "4f. passo $n, $m: o build falhou, o modelo escreve o passo de novo com o erro do compilador"
            fi
            feature_prepara "$est" || { rel "4f. feature #$issue: a worktree da feature nao voltou aos passos feitos"; return 1; }
        done
        if [ -z "$ok_passo" ]; then
            # o passo terminou numa excecao do pipeline, nao numa resposta ruim: a rodada seguinte continuava o mesmo passo
            # com o mesmo erro (rodadas-ios/2026-11-05_050021/relatorio.md:19). O estado fica bloqueado pelo lab, e a rodada para
            if grep -q '^Lab failure:' "$RUN/feature-erro.txt" 2>/dev/null; then
                python3 -I "$HERE/feature.py" marca "$issue" lab "$n" "$(tail -1 "$RUN/feature-erro.txt")"
                rel "PAROU: o passo $n da feature #$issue parou numa falha do lab ($(tail -1 "$RUN/feature-erro.txt" | cut -c1-200)). A feature fica bloqueada em features/estado/$issue.md ate o conserto"
                exit 1
            fi
            cp "$RUN/feature-erro.txt" "$est-erro-$n.txt" 2>/dev/null || :   # a proxima rodada le o erro deste passo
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
