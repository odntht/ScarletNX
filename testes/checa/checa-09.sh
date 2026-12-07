# testa-pipeline.sh, parte 09: as linhas 2278 a 2308 do script de antes (M1254).
# O testa-pipeline.sh carrega esta parte com `.`, na ordem dos nomes. Nao rodar sozinha.

(   export GIT_CONFIG_GLOBAL=/dev/null HOME=$am/home
    git init -q -b main "$am/origem"; git -C "$am/origem" config user.name t; git -C "$am/origem" config user.email t@t
    echo a > "$am/origem/f"; git -C "$am/origem" add f; git -C "$am/origem" commit -q -m um
    git clone -q "$am/origem" "$am/home/snx-lab/wt-main"; git -C "$am/home/snx-lab/wt-main" checkout -q --detach
    echo b > "$am/origem/f"; git -C "$am/origem" commit -q -am dois; novo=$(git -C "$am/origem" rev-parse --short=8 HEAD)
    mkdir -p "$am/home/snx-lab/wt-main/build/macos"; : > "$am/home/snx-lab/wt-main/build/macos/scarletnx"
    chmod +x "$am/home/snx-lab/wt-main/build/macos/scarletnx"; printf '%s\n' "$novo" > "$am/home/snx-lab/wt-main/build/macos/.base-main"
    mkdir -p "$am/bin"; printf '#!/bin/sh\nexit 0\n' > "$am/bin/cmake"; chmod +x "$am/bin/cmake"; export PATH=$am/bin:$PATH
    mkdir -p "$am/home/snx-lab/iphone"; echo LLVM_MACOS=x > "$am/home/snx-lab/iphone/common.sh"
    . "$HERE/base_main.sh"
    sleep 30 & vivo=$!; mkdir "$am/home/snx-lab/logcls/testes/.lock-ios"; printf 'x, PID %s, desde 00:00\n' "$vivo" > "$am/home/snx-lab/logcls/testes/.lock-ios/dono"
    atualiza_main "$am/log" > /dev/null; LIMPA_FEITO=1
    kill "$vivo"; wait "$vivo" 2>/dev/null
    atualiza_main "$am/log" > /dev/null
    [ "$(git -C "$am/home/snx-lab/wt-main" rev-parse --short=8 HEAD)" = "$novo" ] && echo "a wt-main esta na origin/main"
    sed -E 's/^== [0-9:]+ /== HH:MM /; s/\([0-9a-f]{8}\)/(H)/g; s/de [0-9a-f]{8} para/de H para/; s/origin\/main \([0-9a-f]{8},/origin\/main (H,/' "$am/log"
) > "$OUT/atualiza-main.txt" 2>&1
printf '%s\n' "a wt-main esta na origin/main" \
    "== HH:MM AVISO: a wt-main (H) esta 1 commits atras da origin/main e fica (a passada da .lock-ios roda). A passada usa a wt-main local" \
    "== HH:MM main: compilando a wt-main de macOS (H)..." \
    "== HH:MM main: a wt-main foi de H para a origin/main (H, 1 commits)" \
    "== HH:MM main: compilando a wt-main de macOS (H)..." > "$OUT/atualiza-main.esperado"
compara atualiza-main "$OUT/atualiza-main.txt" "$OUT/atualiza-main.esperado" || falhas=$((falhas + 1))
[ -s "$OUT/probes-lab.txt" ] && sed 's/^/testa-pipeline: AVISO do lab: /' "$OUT/probes-lab.txt"
# plano autonomia, passo 4 (2026-11-20): o caso de cada entrada que um modelo fez, testes-pipeline/casos/MNNN.sh. O
# aplica_melhoria.py confere a forma de cada um (forma_do_caso), e roda-caso.sh roda um so
for c in "$T"/casos/*.sh; do [ -f "$c" ] && . "$c"; done
casos=$((casos + 1))
python3 -I "$HERE/tamanho.py" > "$OUT/tamanho.txt" 2>&1
printf 'tamanho: ok\n' > "$OUT/tamanho.esperado"
compara tamanho "$OUT/tamanho.txt" "$OUT/tamanho.esperado" || falhas=$((falhas + 1))
# M646: o PAROU da etapa 1 diz qual log esperava e o estado dele contra o inicio da rodada
casos=$((casos + 1))
(   eval "$(awk '/^log_novo_diz\(\) *\{/,/^}/' "$HERE"/lib/*.sh)"
    RUN=$OUT/lnd; mkdir -p "$RUN"; T0=$(date -j -f %Y%m%d%H%M%S 20261201120000 +%s)
    log_novo_diz jogo.log | sed "s|$RUN|RUN|"
    : > "$RUN/jogo.log"; touch -t 202611301200 "$RUN/jogo.log"; log_novo_diz jogo.log | sed "s|$RUN|RUN|"
    echo x > "$RUN/jogo.log"; touch -t 202611301200 "$RUN/jogo.log"; log_novo_diz jogo.log | sed "s|$RUN|RUN|"
) > "$OUT/lnd.txt" 2>&1
printf '%s\n' "Log esperado: RUN/jogo.log (nao existe)." \
    "Log esperado: RUN/jogo.log (vazio, modificado em 12:00:00 30/11, inicio da rodada 12:00:00 01/12)." \
    "Log esperado: RUN/jogo.log (modificado em 12:00:00 30/11, antes do inicio da rodada em 12:00:00 01/12)." > "$OUT/lnd.esperado"
compara lnd "$OUT/lnd.txt" "$OUT/lnd.esperado" || falhas=$((falhas + 1))
