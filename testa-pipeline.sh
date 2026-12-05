#!/bin/bash
# testa-pipeline.sh [--atualiza]: o teste do proprio pipeline, sem iPhone, sem jogo e sem modelo.
# Para cada caso em testes-pipeline/<caso>/ (jogo.log, um trecho de um log de verdade, e duracao.txt quando o caso
# precisa do tempo da execucao), roda as etapas que nao dependem do aparelho: o resumo (--scan-log, travamento.py e
# classify.py --morte), a classificacao so por regra (SNX_SO_REGRAS), o t_falha e o secs_do_teste, o memoria.py, os
# fatos do planejador (memoria_nos_fatos), o plan.py ate o prompt (SNX_PLAN_SO_PROMPT, sem modelo) e o veredito.py.
# Compara o resultado com testes-pipeline/<caso>/esperado.txt
# e sai com 1 numa diferenca. --atualiza grava o resultado de agora como o esperado.
# As funcoes do snx-etapas.sh vem do proprio script (awk), entao o teste confere o codigo que a passada roda.
# Os trechos dos logs (*.log) ficam fora do git (.gitignore). Cada um tem menos de 2 MB. Um log escrito a mao, sem nada
# do jogo, e jogo-sintetico.txt, e esse vai para o git.
set -uo pipefail
# 2026-11-15: the applier runs this test inside an exploratory round. The variables of the round and of the worker
# (SNX_EXPLORA, SNX_NOITE_INICIO, SNX_MELHORIA_WORKER, TARGET, ...) changed the cases noite-wt and juiz-claude, and
# each entry of the first night failed. The test runs in a clean environment, as from a terminal
if [ -z "${SNX_TESTA_LIMPO:-}" ]; then
    exec env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" USER="${USER:-}" LOGNAME="${LOGNAME:-}" \
        LANG="${LANG:-en_US.UTF-8}" TERM="${TERM:-dumb}" SHELL="${SHELL:-/bin/bash}" ${SCAN_BIN:+SCAN_BIN="$SCAN_BIN"} \
        SNX_TESTA_LIMPO=1 /bin/bash "$0" "$@"
fi
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib/parar.sh"   # parar_pedido: the cases eval etapa_teoria, and it checks the Ctrl+Esc (M544)
T=$HERE/testes-pipeline
SCAN_BIN=${SCAN_BIN:-$HOME/snx-lab/wt-main/build/macos/scarletnx}
ATUALIZA=""
[ "${1:-}" = --atualiza ] && ATUALIZA=1
[ -x "$SCAN_BIN" ] || { echo "testa-pipeline: sem o scanner $SCAN_BIN"; exit 2; }
OUT=$(mktemp -d)
export SNX_OC_CHAMADAS="$OUT/oc-chamadas.tsv"   # the fake opencode calls of the tests stay out of oc-chamadas.tsv
export SNX_CLAUDE=1   # the cases with a fake claude in PATH test the Claude paths (Claude is off by default, 2026-11-17)
export SNX_AGY=0   # M1282: um caso sem o agy falso nunca chama o agy de verdade (o caso M1282 liga)
export SNX_LLM_LOCAL_TRAVA="$OUT/llm-local.lock"   # a fake local call of a case does not wait for a real one (oc.um_local)
# Fernando, 2026-11-21: um caso sem o claude falso no PATH nunca chama o Claude Code de verdade
mkdir -p "$OUT/sem-claude" && printf '#!/bin/sh\necho "claude bloqueado no teste" >&2\nexit 97\n' > "$OUT/sem-claude/claude" &&
    chmod +x "$OUT/sem-claude/claude" && export PATH="$OUT/sem-claude:$PATH"
trap 'rm -rf "$OUT"' EXIT
# as funcoes de snx-etapas.sh que o teste usa, e um rel que nao escreve nada
eval "$(awk '/^(t_falha|secs_do_teste|memoria_nos_fatos|probes_sempre|probes_hash|probe_patch|uma_run)\(\) *\{/,/^}/' "$HERE/snx-etapas.sh" "$HERE"/lib/*.sh "$HERE"/etapas/*.sh)"
for f in t_falha secs_do_teste memoria_nos_fatos probes_sempre probes_hash probe_patch uma_run; do
    declare -F "$f" > /dev/null || { echo "testa-pipeline: a funcao $f nao esta no snx-etapas.sh, em lib/ nem em etapas/"; exit 2; }
done
rel() { :; }
AUTO=""
export HERE

resumo() {   # o resumo em uma linha por campo, sem o build nem os caminhos
    python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
for k in ("outcome", "signature", "seconds", "failure"):
    v = d.get(k)
    if k == "failure" and isinstance(v, dict):  # the scanner and the lab write a dict: its text is fatal
        v = v.get("fatal") or v.get("kind")
    print("%s: %s" % (k, v))
' "$1"
}
classifica() {
    SNX_SO_REGRAS=1 python3 -I "$HERE/classify.py" regras "$1" | python3 -I -c '
import json, sys
d = json.loads(sys.stdin.readline())
a = d.get("answer") or {}
print("category: %s" % (a.get("category") or "ERRO " + d.get("error", "")))
for e in a.get("evidence", []):
    print("evidence: %s" % e)
'
}
# o log de um caso: jogo.log (o trecho de um log de jogo, fora do git) ou jogo-sintetico.txt (escrito a mao, no git)
log_do_caso() { if [ -s "$1/jogo.log" ]; then printf '%s\n' "$1/jogo.log"; else printf '%s\n' "$1/jogo-sintetico.txt"; fi; }
prepara() {   # prepara CASO PASTA: o log do caso, o resumo e a morte, como a etapa 2
    local c=$1 r=$2
    mkdir -p "$r"
    cp "$(log_do_caso "$c")" "$r/jogo.log"
    [ -f "$c/duracao.txt" ] && cp "$c/duracao.txt" "$r/duracao.txt"
    "$SCAN_BIN" --scan-log "$r/jogo.log" > "$r/scan.json" 2> /dev/null
    python3 -I "$HERE/travamento.py" "$r/scan.json" "$r/jogo.log" > /dev/null 2>&1 || :
    python3 -I "$HERE/hang_scan.py" "$r/scan.json" "$r/jogo.log" "$r/fatos.txt" > /dev/null 2>&1 || :
    python3 -I "$HERE/classify.py" --morte "$r/scan.json" "$r/jogo.log" > /dev/null 2>&1 || :
}
veredito() {   # veredito SEM COM: o log de SEM como o sem patch, o de COM como o com patch
    local v=$OUT/veredito-$$-$RANDOM
    mkdir -p "$v"
    cp "$1/scan.json" "$v/scan.json"; cp "$1/jogo.log" "$v/jogo.log"
    cp "$2/scan.json" "$v/jogo-com-patch.scan.json"; cp "$2/jogo.log" "$v/jogo-com-patch.log"
    SNX_REPETE=${SNX_REPETE-1} HERE="$HERE" TARGET=ios python3 -I "$HERE/veredito.py" "$v" falha "" "" "" ""
    [ -s "$v/tela.txt" ] && cat "$v/tela.txt"
    return 0
}
_t0=$SECONDS
. "$T/compara.sh"   # plano autonomia, passos 3 e 4: a mesma funcao no roda-caso.sh

falhas=0 casos=0 pulados=0
for c in "$T"/*/; do
    c=${c%/}; n=$(basename "$c")
    case $n in rodada-*|casos) continue ;; esac   # uma rodada sintetica, para o caso das melhorias abaixo. casos/: os casos de cada entrada, no fim
    log=$(log_do_caso "$c")
    if [ ! -s "$log" ]; then
        if git -C "$HERE" check-ignore -q "$c/jogo.log" 2>/dev/null; then
            pulados=$((pulados + 1))
            echo "PULOU $n: sem $n/jogo.log (ignorado pelo git)"
            continue
        fi
        casos=$((casos + 1))
        echo "FALHOU $n: sem $n/jogo.log (o trecho do log fica fora do git)"; falhas=$((falhas + 1)); continue
    fi
    casos=$((casos + 1))
    RUN=$OUT/$n
    prepara "$c" "$RUN"
    {   echo "== resumo"; resumo "$RUN/scan.json"
        echo "== t_falha e secs_do_teste"; echo "t_falha: $(t_falha "$RUN/jogo.log")"; echo "secs_do_teste: $(secs_do_teste "$RUN/jogo.log")"
        echo "== classificacao"; classifica "$RUN/scan.json"
        echo "== memoria"; python3 -I "$HERE/memoria.py" "$RUN/jogo.log"
        echo "== fatos do planejador"; memoria_nos_fatos; cat "$RUN/fatos.txt" 2> /dev/null
        # o plan.py le o scan.json e monta os fatos e o prompt, sem modelo: um failure em texto parou a passada 9
        echo "== prompt do planejador (linhas do resumo)"
        [ -f "$RUN/analysis.json" ] || SNX_SO_REGRAS=1 python3 -I "$HERE/classify.py" regras "$RUN/scan.json" | python3 -I -c '
import json, sys
print(json.dumps(json.loads(sys.stdin.readline()).get("answer") or {}))
' > "$RUN/analysis.json"
        SNX_CRITIC=off SNX_PLAN_SO_PROMPT=1 python3 -I "$HERE/plan.py" nenhum "$RUN" "$HOME/snx-lab/wt-main" > /dev/null
        echo "saida: $?"; grep '^S[0-9]*: ' "$RUN/prompt.txt" 2> /dev/null
        echo "== veredito (o mesmo log com e sem o patch)"; veredito "$RUN" "$RUN"
    } > "$RUN/resultado.txt" 2>&1
    compara "$n" "$RUN/resultado.txt" "$c/esperado.txt" || falhas=$((falhas + 1))
done
# os casos cruzados: uma falha sem o patch e outra com ele
if [ -s "$T/gpu-oom/jogo.log" ] && [ -s "$T/morte-silenciosa/jogo.log" ]; then
    { echo "== veredito: sem o patch gpu-oom, com o patch morte-silenciosa"; veredito "$OUT/gpu-oom" "$OUT/morte-silenciosa"
      echo "== veredito: sem o patch morte-silenciosa, com o patch gpu-oom"; veredito "$OUT/morte-silenciosa" "$OUT/gpu-oom"
    } > "$OUT/cruzado.txt" 2>&1
    casos=$((casos + 1))
    compara cruzado "$OUT/cruzado.txt" "$T/cruzado.esperado.txt" || falhas=$((falhas + 1))
fi
# B1 (plano da sessao automatica, parte B, 2026-11-15): o analista so com as regras. Um resumo sem linha de falha da
# NO_FAILURE sem modelo, um resumo que nenhuma regra classifica da UNCLASSIFIED, e o melhorias.py escreve uma entrada
# para uma regra nova. Um claude e um opencode falsos e o registro do oc.py (SNX_OC_CHAMADAS) contam as chamadas
casos=$((casos + 1))
b1=$OUT/b1; mkdir -p "$b1/bin" "$b1/nf" "$b1/uc/rodadas/r1"
for b in claude opencode; do printf '#!/bin/sh\necho %s >> "%s/chamou"\n' "$b" "$b1" > "$b1/bin/$b"; chmod +x "$b1/bin/$b"; done
printf '{"outcome": "no failure logged", "signature": "no failure logged"}\n' > "$b1/nf/scan.json"
printf '{"outcome": "guest abort", "signature": "nn::x abort at 0x10"}\n' > "$b1/uc/rodadas/r1/scan.json"
{   for s in "$b1/nf/scan.json" "$b1/uc/rodadas/r1/scan.json"; do
        PATH=$b1/bin:$PATH SNX_OC_CHAMADAS=$b1/ch python3 -I "$HERE/classify.py" regras "$s" | python3 -I -c '
import json, sys
a = json.loads(sys.stdin.readline())["answer"]
print("%s: %s" % (a["category"], a["evidence"][0]))
'
    done
    printf '{"category": "UNCLASSIFIED", "evidence": ["nn::x abort at 0x10"]}\n' > "$b1/uc/rodadas/r1/analysis.json"
    SNX_MELHORIAS_VEZES=1 SNX_MELHORIAS_TETO=0 SNX_MELHORIAS_MODELO=nenhum python3 -I "$HERE/melhorias.py" "$b1/uc/rodadas/r1" "$b1/uc/MELHORIAS.md" "$b1/uc/rodadas" |
        sed -E 's/^M[0-9]+ /MNNN /'
    grep -c 'arquivo: classify.py' "$b1/uc/MELHORIAS.md"
    echo "chamadas de modelo: $(cat "$b1/chamou" "$b1/ch" 2> /dev/null | wc -l | tr -d ' ')"
} > "$OUT/b1.txt" 2>&1
printf '%s\n' "NO_FAILURE: no failure logged" "UNCLASSIFIED: nn::x abort at 0x10" \
    "MNNN (regra analista): nenhuma regra do classify.py classificou a falha: nn::x abort at 0x10" "1" "chamadas de modelo: 0" \
    > "$OUT/b1.esperado"
compara analista-so-regras "$OUT/b1.txt" "$OUT/b1.esperado" || falhas=$((falhas + 1))
# o veredito pela medida (2026-11-03): o pico do footprint nos 10 s antes da morte da base, numa run e em 3 runs (2 de 3)
if [ -d "$T/rodada-medida" ]; then
    casos=$((casos + 1))
    for n in base menos menos-2 mais pouco cena-base cena-vive cena-vive-2 cena-curta; do
        mkdir -p "$OUT/md/$n"; cp "$T/rodada-medida/$n/scan.json" "$OUT/md/$n/"
        cp "$T/rodada-medida/$n/jogo-sintetico.txt" "$OUT/md/$n/jogo.log"
    done
    {   echo "== numa run, 250 MiB a menos"; veredito "$OUT/md/base" "$OUT/md/menos"
        echo "== numa run, 200 MiB a mais"; veredito "$OUT/md/base" "$OUT/md/mais"
        echo "== numa run, 30 MiB a menos"; veredito "$OUT/md/base" "$OUT/md/pouco"
        echo "== numa run, 250 MiB a menos, para quem nao roda mais 2 vezes (sem SNX_REPETE)"; SNX_REPETE="" veredito "$OUT/md/base" "$OUT/md/menos"
        echo "== 3 runs, 2 com 100 MiB a menos"
        SNX_TEMPOS_EXTRA="79.5 80.5" SNX_LOGS_EXTRA="$OUT/md/menos-2/jogo.log $OUT/md/pouco/jogo.log" veredito "$OUT/md/base" "$OUT/md/menos"
        echo "== 3 runs, so 1 com 100 MiB a menos"
        SNX_TEMPOS_EXTRA="80.5 ?" SNX_LOGS_EXTRA="$OUT/md/pouco/jogo.log ?" veredito "$OUT/md/base" "$OUT/md/menos"
        echo "== a cena (2026-11-04): numa run, o jogo vive 16 s a mais depois de 3000 MiB"; veredito "$OUT/md/cena-base" "$OUT/md/cena-vive"
        echo "== a cena: 3 runs, 2 vivem 10 s a mais"
        SNX_TEMPOS_EXTRA="88.5 75.0" SNX_LOGS_EXTRA="$OUT/md/cena-vive-2/jogo.log $OUT/md/cena-curta/jogo.log" veredito "$OUT/md/cena-base" "$OUT/md/cena-vive"
        echo "== a cena: 3 runs, so 1 vive mais"
        SNX_TEMPOS_EXTRA="75.0 75.0" SNX_LOGS_EXTRA="$OUT/md/cena-curta/jogo.log $OUT/md/cena-curta/jogo.log" veredito "$OUT/md/cena-base" "$OUT/md/cena-vive"
        echo "== uma_run pede mais 2 runs"
        for v in "MELHOROU: o pico do footprint caiu de 1 para 2 MiB (-1 MiB) nos 10 s antes da morte da base, numa run: x" \
                 "MELHOROU: o pico do footprint caiu 100 MiB ou mais em 2 de 3 runs (x): x" "MUDOU: a mesma falha bem mais tarde (1 s contra 2 s): x" \
                 "MUDOU: na cena, 18.5 s contra 2.5 s da base, numa run: x"; do
            printf '%s: %s\n' "$(printf '%s\n' "$v" | uma_run && echo sim || echo nao)" "${v:0:60}"
        done
    } 2>&1 | sed "s#$OUT/#OUT/#g" > "$OUT/medida.txt"
    compara medida "$OUT/medida.txt" "$T/medida.esperado.txt" || falhas=$((falhas + 1))
fi
# os blocos de texto velho e novo dos geradores (gen_patch.py, 2026-11-03), sem modelo: o diff que sai deles aplica, o
# ```diff e o substituto, e um bloco que nao esta no arquivo nao da patch
if [ -d "$T/rodada-blocos" ]; then
    casos=$((casos + 1))
    B=$T/rodada-blocos
    {   for r in blocos diff errada nova; do
            rm -rf "$OUT/bl"; mkdir -p "$OUT/bl/run"; cp -R "$B/src" "$OUT/bl/src"; git -C "$OUT/bl" init -q
            cp "$B/scan.json" "$B/analysis.json" "$OUT/bl/run/"
            echo "== resposta $r"
            SNX_GEN_RESPOSTA=$B/resposta-$r.txt python3 -I -B "$HERE/gen_patch.py" nenhum "$OUT/bl/run" "$OUT/bl" src/nx/ring.c 2>&1 | grep -v '^$'
            if [ -s "$OUT/bl/run/patch.diff" ]; then
                cat "$OUT/bl/run/patch.diff"
                git -C "$OUT/bl" apply --check --recount "$OUT/bl/run/patch.diff" && echo "aplica: sim"
            fi
        done
    } > "$OUT/blocos.txt" 2>&1
    compara blocos "$OUT/blocos.txt" "$T/blocos.esperado.txt" || falhas=$((falhas + 1))
fi
# o modo feature (feature.py, 2026-11-03), sem modelo: a feature seguinte, o desenho, os passos, o prompt e o estado
if [ -d "$T/rodada-feature" ]; then
    casos=$((casos + 1))
    F=$OUT/ft; rm -rf "$F"; mkdir -p "$F/features" "$F/run"
    cp "$HERE/feature.py" "$HERE/memoria.py" "$F/"; cp "$T/rodada-feature/TESTE.txt" "$F/features/"
    {   fp() { SNX_FEATURE_RESPOSTA=$T/rodada-feature/desenho.txt python3 -I "$F/feature.py" "$@"; echo "saida: $?"; }
        echo "== proxima"; fp proxima TESTE
        echo "== desenho"; fp desenho 901 TESTE "$F/run" "$T/rodada-blocos"
        echo "== passo"; fp passo 901 "$T/rodada-blocos"
        echo "== prompt do passo 1, com o erro"; echo "error: x" > "$F/erro.txt"; fp prompt 901 1 "$F/erro.txt" > "$F/p.txt"; head -6 "$F/p.txt"; tail -4 "$F/p.txt"
        echo "== passo 1 feito, passo 2"; fp marca 901 ok 1 m5; fp passo 901 "$T/rodada-blocos"
        echo "== passo 2 feito, nenhum passo"; fp marca 901 ok 2 m6; fp passo 901 "$T/rodada-blocos"
        echo "== o jogo sem veredito, a feature continua"; fp marca 901 jogo "sem veredito do jogo"; fp proxima TESTE
        echo "== IGUAL: a feature seguinte"; fp marca 901 jogo "IGUAL: a mesma falha"; fp proxima TESTE
        echo "== o estado"; sed -E 's/^- [0-9-]+ [0-9:]+ /- DATA /' "$F/features/estado/901.md" | sed -n '1,7p;/## historico/,$p'
    } > "$OUT/feature.txt" 2>&1
    compara feature "$OUT/feature.txt" "$T/feature.esperado.txt" || falhas=$((falhas + 1))
fi
# as teorias da opcao 7 (teorias.py, 2026-11-05), sem jogo: a lista, os campos, as medidas de um log e o relatorio
if [ -d "$T/rodada-teorias" ]; then
    casos=$((casos + 1))
    R=$T/rodada-teorias TD=$OUT/teo; rm -rf "$TD"; mkdir -p "$TD/run" "$TD/res"
    {   tp() { SNX_TEORIAS=$R/teorias SNX_SETTINGS=$R/settings.txt python3 -I -B "$HERE/teorias.py" "$@"; echo "saida: $?"; }
        echo "== lista"; tp lista 2>&1 | sed "s|$R/||"
        echo "== le boa"; tp le boa
        echo "== le chave-ruim"; tp le chave-ruim 2>&1
        echo "== teste (o tipo app)"; tp teste 2>&1
        echo "== medidas, desempenho 1 (sem os 30 s do comeco)"
        cp "$R/run-sintetico.txt" "$TD/run/game.log"; cp "$R/run-sintetico.scan.json" "$TD/run/game.scan.json"
        tp medidas "$TD/run" 1; cat "$TD/run/medidas.json"; echo
        echo "== medidas, desempenho 0"; tp medidas "$TD/run" 0; python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["fps"])' "$TD/run/medidas.json"
        echo "== relatorio"
        cp "$R/teorias/boa.txt" "$TD/res/teoria.txt"
        mk() { mkdir -p "$TD/res/$1/$2"; printf '%s\n' "$3" > "$TD/res/$1/$2/medidas.json"; }
        mk v0-opt_2 r1 '{"fps": 40.0, "footprint_pico_mib": 2000, "falha": null}'
        mk v0-opt_2 r2 '{"fps": 41.0, "footprint_pico_mib": 2010, "falha": null}'
        mk v0-opt_2 r3 '{"fps": 42.0, "footprint_pico_mib": 2020, "falha": null}'
        mk v1-opt_s_resolution_0.5 r1 '{"fps": 50.0, "footprint_pico_mib": 2015, "falha": null}'
        mk v1-opt_s_resolution_0.5 r2 '{"fps": 51.0, "footprint_pico_mib": null, "falha": null}'
        mk v1-opt_s_resolution_0.5 r3 '{"fps": 52.0, "footprint_pico_mib": 2025, "falha": {"outcome": "fatal", "signature": "x", "t": 41}}'
        mk v1-opt_s_resolution_0.5 r4 '{"fps": null, "footprint_pico_mib": 2030, "falha": null}'
        mk v2-opt_z r1 '{"fps": 60.0, "footprint_pico_mib": 2500, "falha": null}'
        mk v2-opt_z r2 '{}'
        mk v2-opt_z r3 '{"fps": 61.0, "footprint_pico_mib": 2510, "falha": null}'
        echo '{"recompile_s": 600, "tamanho_mib": 210.5}' > "$TD/res/v1-opt_s_resolution_0.5/variante.json"
        tp relatorio "$TD/res" | sed "s|$TD/||"; cat "$TD/res/RELATORIO.md"
    } > "$OUT/teorias.txt" 2>&1
    compara teorias "$OUT/teorias.txt" "$T/teorias.esperado.txt" || falhas=$((falhas + 1))
fi
# a passada de uma teoria no Mac (etapas/teoria.sh, 2026-11-05), sem jogo: o recompile e o jogo sao stubs. Confere as
# corridas alternadas, as chaves de cada variante, o codigo da base de volta no fim, e de volta depois de um kill -9
if [ -d "$T/rodada-teoria-mac" ]; then
    casos=$((casos + 1))
    TM=$OUT/tm; rm -rf "$TM"; mkdir -p "$TM/here/testes" "$TM/home/snx-lab/iphone/runs" "$TM/tools/src/common/cpu/aarch64" "$TM/data/recompiled/G"
    ln -s "$HERE/teorias.py" "$TM/here/teorias.py"; cp -R "$T/rodada-teoria-mac/teorias" "$TM/here/teorias"
    echo '#define SNX_ABI 17' > "$TM/tools/src/common/cpu/aarch64/cpu.h"
    echo base > "$TM/data/recompiled/G/G_code.so"; echo 17 > "$TM/data/recompiled/G/G.abi"
    printf '#!/bin/bash\nd=$DATA/recompiled/$1; shift; echo "variante $*" > "$d/${d##*/}_code.so"\n' > "$TM/here/recompila-mac.sh"
    printf '#!/bin/bash\necho "{\\"outcome\\": \\"no failure logged\\"}"\n' > "$TM/scan.sh"
    chmod +x "$TM/here/recompila-mac.sh" "$TM/scan.sh"
    (   eval "$(awk '/^(etapa_teoria|teo_restaura|teo_ini_ios|teo_lc_solta|ultima_run)\(\) *\{/,/^}/' "$HERE/etapas/teoria.sh" "$HERE/lib/historico.sh")"
        export DATA=$TM/data SNX_TEO_CARGA=0
        HERE=$TM/here HOME=$TM/home TOOLS=$TM/tools SCAN_BIN=$TM/scan.sh TARGET=macos L=$TM/home/snx-lab
        TEO_MAC_MARCA=$HERE/testes/.teoria-mac TEO_IOS_MARCA=$HERE/testes/.teoria-ios
        game_id() { echo "$1"; }; is_sw2() { return 1; }; wait_machine_free() { :; }; antes_de_pesar() { :; }
        info() { :; }; aviso() { echo "aviso: $*"; }; erro() { echo "erro: $*"; }
        N=0
        jogar_local() {   # uma corrida: o codigo e as chaves que ela recebeu, e um fps que depende deles
            local d c fps=40; N=$((N + 1)); d=$HOME/snx-lab/iphone/runs/$RANDOM$RANDOM-mac; mkdir -p "$d"; sleep 1
            c=$(cat "$DATA/recompiled/$1/$1_code.so"); case "$c $*" in *opt=s* | *resolution=0.5*) fps=60 ;; esac
            echo "corrida $N: codigo [$c] args [${*:4}]"
            printf '[  40.00] perf: %s frames a second over 5.0 s (1 shown in all)\n' "$fps" > "$d/game.log"
            [ "$N" = "${MATA_NA:-0}" ] && sh -c 'kill -9 $PPID'
            return 0
        }
        echo "== recompile, 2 variantes x 3 corridas"
        ( etapa_teoria rec G "$TM/res-rec" ) | sed "s|$TM/||g"
        echo "o codigo da base no fim: $(cat "$DATA/recompiled/G/G_code.so"), marca: $([ -e "$TEO_MAC_MARCA" ] && echo sim || echo nao)"
        sed -n '/^| `/p' "$TM/res-rec/RELATORIO.md"
        echo "== ini, desempenho 1"
        ( etapa_teoria ini G "$TM/res-ini" ) | sed "s|$TM/||g"
        sed -n '/^| `/p' "$TM/res-ini/RELATORIO.md"
        echo "== kill -9 na corrida 2"
        N=0; ( ( MATA_NA=2; etapa_teoria rec G "$TM/res-kill" ) | sed "s|$TM/||g" ) 2>/dev/null
        echo "depois do kill: codigo [$(cat "$DATA/recompiled/G/G_code.so")], marca: $([ -e "$TEO_MAC_MARCA" ] && echo sim || echo nao)"
        teo_restaura
        echo "depois de teo_restaura (pendencias): codigo [$(cat "$DATA/recompiled/G/G_code.so")], marca: $([ -e "$TEO_MAC_MARCA" ] && echo sim || echo nao), restos: $(ls "$DATA/recompiled" | tr '\n' ' ')"
    ) > "$OUT/teoria-mac.txt" 2>&1
    # the recompile seconds of a table row (column 8) depend on the clock: N in place of the number
    awk -F' [|] ' 'BEGIN{OFS=" | "} /^[|] `/ && NF >= 10 && $8 ~ /^[0-9]+$/ {$8="N"} {print}' "$OUT/teoria-mac.txt" > "$OUT/teoria-mac.n" && mv "$OUT/teoria-mac.n" "$OUT/teoria-mac.txt"
    compara teoria-mac "$OUT/teoria-mac.txt" "$T/teoria-mac.esperado.txt" || falhas=$((falhas + 1))
fi
# a passada de uma teoria tipo app no iPhone (etapas/teoria.sh, 2026-11-06), sem iPhone: o xcrun, o afcclient, o
# phone_put, o phone_get e o jogo sao stubs. Confere a ordem de ida e volta, as instalacoes, o caminho do hospede do
# LiveContainer so nas corridas dele, o app da base de volta no fim, e de volta depois de um kill -9
if [ -d "$T/rodada-teoria-app" ]; then
    casos=$((casos + 1))
    TA=$OUT/ta; rm -rf "$TA"; mkdir -p "$TA/here/rodadas-ios" "$TA/home/snx-lab/iphone/runs" "$TA/tools/src/common/cpu/aarch64"
    mkdir -p "$TA/home/snx-lab/ios-signed/d1/scarletnx.app" "$TA/home/snx-lab/ios-signed-static/d2/scarletnx.app"
    ln -s "$HERE/teorias.py" "$TA/here/teorias.py"; cp -R "$T/rodada-teoria-app/teorias" "$TA/here/teorias"
    echo '#define SNX_ABI 17' > "$TA/tools/src/common/cpu/aarch64/cpu.h"
    printf '#!/bin/bash\necho "{\\"outcome\\": \\"no failure logged\\", \\"build\\": \\"B1\\"}"\n' > "$TA/scan.sh"; chmod +x "$TA/scan.sh"
    (   eval "$(awk '/^(etapa_teoria|teo_restaura|teo_ini_ios|teo_lc_liga|teo_lc_solta|teo_lc_guest|teo_marca_app|teo_instala|teo_validade|teo_app_checa|teo_app_poe|ultima_run)\(\) *\{/,/^}/' "$HERE/etapas/teoria.sh" "$HERE/lib/historico.sh")"
        export SNX_TEO_CARGA=0; HERE=$TA/here HOME=$TA/home TOOLS=$TA/tools SCAN_BIN=$TA/scan.sh TARGET=ios L=$TA/home/snx-lab RODADAS=$TA/here/rodadas-ios
        TEO_MAC_MARCA=$HERE/testes/.teoria-mac TEO_IOS_MARCA=$RODADAS/.teoria-pendente TEO_APP_MARCA=$RODADAS/.teoria-app
        LC_BUNDLE=lc.bundle UDID=u BUNDLE=snx.bundle
        J=$HOME/snx-lab/ios-signed/d1/scarletnx.app E=$HOME/snx-lab/ios-signed-static/d2/scarletnx.app
        game_id() { echo "$1"; }; is_sw2() { return 1; }; wait_machine_free() { :; }; antes_de_pesar() { :; }
        info() { :; }; aviso() { echo "aviso: $*"; }; erro() { echo "erro: $*"; }; exp_restaura() { :; }
        limite() { shift; "$@"; }; rede() { :; }; sink_copy() { echo "  sink_copy $1"; return 1; }
        security() { :; }; plutil() { echo 2099-01-01T00:00:00Z; }
        afcclient() {
            case "${*: -1}" in
            Documents/Data/Application) echo 0A1B2C3D-0000-1111-2222-333344445555 ;;
            */Library/scarletnx) printf 'config\nstate\n' ;;
            */Documents/recompiled/G) echo G.ini ;;
            esac
        }
        xcrun() {
            case "$*" in
            *"install app"*) echo "  instala ${*: -1}" | sed "s|$HOME/snx-lab/||"; [ -n "${MATA_NA_INSTALACAO:-}" ] && sh -c 'kill -9 $PPID' ;;
            *"info apps"*) echo "$LC_BUNDLE" ;;
            esac
            return 0
        }
        phone_put() { echo "  put $2 ($BUNDLE)"; }
        phone_get() { echo "  get $1 ($BUNDLE)"; return 1; }
        N=0
        jogar_com_toques() {
            local d; N=$((N + 1)); d=$HOME/snx-lab/iphone/runs/$N-G; mkdir -p "$d"; sleep 1
            echo "corrida $N: lc [${SNX_IOS_LC:-}] sem_jit [${SNX_IOS_SEM_JIT:-}] sem_senha [${SNX_IOS_SEM_SENHA:-}]"
            phone_put x Documents/autorun.txt
            printf '[   0.10] available memory before the first allocation: 4088 MiB\n[  40.00] perf: 30.0 frames a second over 5.0 s (1 shown in all)\n' > "$d/game.log"
        }
        estado() { echo "$1: .app-ios $(cat "$RODADAS/.app-ios"), marca: $([ -e "$TEO_APP_MARCA" ] && sed "s|$HOME/snx-lab/||" "$TEO_APP_MARCA" | tr '\n' ' ' || echo nao)"; }
        echo base > "$RODADAS/.app-ios"
        echo "== sem o registro do app da base"
        ( etapa_teoria app G "$TA/res-0" ) 2>&1 | grep -m1 'erro:' | sed "s|$TA/||g"
        echo "$J" > "$RODADAS/.app-ios-pasta"
        echo "== 3 modos x 4 corridas"
        ( etapa_teoria app G "$TA/res" ) 2>&1 | grep -v -E '^  get ' | sed "s|$TA/||g"
        estado "no fim"
        echo "instalacoes:"; grep '  instala' "$TA/res/instalacoes.txt"
        sed -n '/^| `/p;/Aviso/p' "$TA/res/RELATORIO.md"
        echo "== kill -9 na primeira instalacao"
        N=0; rm -rf "$HOME/snx-lab/iphone/runs"/*
        ( ( MATA_NA_INSTALACAO=1; etapa_teoria app G "$TA/res-kill" ) 2>&1 | grep -v -E '^  get ' | sed "s|$TA/||g" ) 2>/dev/null
        estado "depois do kill"
        TEO_RES=$TA/res-kill teo_restaura
        echo "instalacoes:"; grep '  instala' "$TA/res-kill/instalacoes.txt"
        estado "depois de teo_restaura (pendencias)"
        echo "redirecao desligada: $(declare -F teo_put_orig > /dev/null && echo nao || echo sim)"
    ) > "$OUT/teoria-app.txt" 2>&1
    compara teoria-app "$OUT/teoria-app.txt" "$T/teoria-app.esperado.txt" || falhas=$((falhas + 1))
fi
# o hash das probes da base (probes_hash): igual sem mudanca, igual com uma probe que nao vai na base (pcs-at, auto-*),
# outro com uma probe da base mudada ou nova
(   mkdir -p "$OUT/ph"; cp -R "$HERE/probes" "$OUT/ph/probes"; HERE=$OUT/ph
    h0=$(probes_hash); h1=$(probes_hash)
    printf '# lab\n' >> "$HERE/probes/pcs-at.patch"; h2=$(probes_hash)
    printf '# lab\n' >> "$HERE/probes/vma-heaps.patch"; h3=$(probes_hash)
    printf 'x\n' > "$HERE/probes/nova-probe.patch"; h4=$(probes_hash)
    echo "o mesmo hash duas vezes: $([ "$h0" = "$h1" ] && echo sim || echo nao)"
    echo "o mesmo hash com a pcs-at mudada: $([ "$h0" = "$h2" ] && echo sim || echo nao)"
    echo "outro hash com a vma-heaps mudada: $([ "$h2" != "$h3" ] && echo sim || echo nao)"
    echo "outro hash com uma probe nova: $([ "$h3" != "$h4" ] && echo sim || echo nao)"
    echo "o hash tem 16 caracteres: $([ ${#h0} = 16 ] && echo sim || echo nao)"
) > "$OUT/probes-hash.txt" 2>&1
casos=$((casos + 1))
compara probes-hash "$OUT/probes-hash.txt" "$T/probes-hash.esperado.txt" || falhas=$((falhas + 1))
# as probes portadas para a base do Switch 2 (probes/switch2, 2026-11-05): probe_patch escolhe a portada quando ha uma,
# e cada portada aplica na wt-switch2 de agora. Uma branch do Switch 2 que andou faz este caso falhar antes da rodada
(   PROBES_BASE=$HERE/probes/switch2
    echo "textures: $(basename "$(dirname "$(probe_patch textures)")")"
    echo "_probe-ns pelo caminho: $(basename "$(dirname "$(probe_patch "$HERE/probes/_probe-ns.patch")")")"
    echo "nvn, sem porte: $(basename "$(dirname "$(probe_patch nvn)")")"
    PROBES_BASE=; echo "textures fora do Switch 2: $(basename "$(dirname "$(probe_patch textures)")")"
    w=$HOME/snx-lab/wt-switch2 ruins=""
    if [ -d "$w" ]; then
        for p in "$HERE"/probes/switch2/*.patch; do git -C "$w" apply --check --recount "$p" 2>/dev/null || ruins="$ruins $(basename "$p")"; done
        # 2026-11-16: o estado do lab (as probes contra a wt-switch2 de agora) vai para um aviso no fim, sem reprovar. Com
        # todas as bases na apple, este caso reprovava cada entrada do aplicador, tambem as M1144-M1154 que portam as probes
        echo "as portadas aplicam na wt-switch2: todas"
        [ -n "$ruins" ] && echo "as portadas nao aplicam na wt-switch2:$ruins" >> "$OUT/probes-lab.txt"
        # as da main sem porte, que o probe_patch da ao Switch 2: o mesmo fallback -C1 do aplica_lab (etapas/medir.sh).
        # A linha sai so numa falha, para o esperado nao mudar
        da_main=""
        for p in "$HERE"/probes/*.patch; do
            case $(basename "$p") in auto-*) continue ;; esac
            [ -f "$HERE/probes/switch2/$(basename "$p")" ] && continue
            git -C "$w" apply --check --recount "$p" 2>/dev/null || git -C "$w" apply --check --recount -C1 "$p" 2>/dev/null || da_main="$da_main $(basename "$p")"
        done
        if [ -n "$da_main" ]; then echo "as da main falham na wt-switch2:$da_main" >> "$OUT/probes-lab.txt"; fi
    else echo "as portadas aplicam na wt-switch2: todas"; fi
) > "$OUT/probes-switch2.txt" 2>&1
casos=$((casos + 1))
compara probes-switch2 "$OUT/probes-switch2.txt" "$T/probes-switch2.esperado.txt" || falhas=$((falhas + 1))
# a etapa das melhorias (melhorias.py), sem modelo, numa rodada sintetica: as regras, e a segunda vez nao repete nada
if [ -f "$HERE/melhorias.py" ] && [ -d "$T/rodada-melhorias" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/rm"; cp -R "$T/rodada-melhorias" "$OUT/rm"
    r=$(ls -1d "$OUT/rm/rodadas-exemplo"/*/ | tail -1)
    {   for vez in 1 2; do
            echo "== vez $vez"
            SNX_MELHORIAS_VEZES=1 SNX_MELHORIAS_TETO=0 SNX_MELHORIAS_MODELO=nenhum python3 -I "$HERE/melhorias.py" "${r%/}" "$OUT/rm/MELHORIAS.md" "$OUT/rm/rodadas-exemplo"
            echo "saida: $?"
        done
        echo "== MELHORIAS.md"; sed -E 's/^  - data: [0-9-]+$/  - data: DATA/' "$OUT/rm/MELHORIAS.md"
    } 2>&1 | sed "s#$OUT/rm/#RM/#g" > "$OUT/melhorias.txt"
    compara melhorias "$OUT/melhorias.txt" "$T/melhorias.esperado.txt" || falhas=$((falhas + 1))
fi
# Fernando, 2026-11-21: uma candidata so vira entrada na segunda rodada que a ve, e a noite tem no maximo TETO entradas
if [ -f "$HERE/melhorias.py" ] && [ -d "$T/rodada-melhorias" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/rv"; cp -R "$T/rodada-melhorias" "$OUT/rv"
    r=$(ls -1d "$OUT/rv/rodadas-exemplo"/*/ | tail -1); r=${r%/}
    {   echo "== rodada 1"
        SNX_MELHORIAS_TETO=2 SNX_MELHORIAS_MODELO=nenhum python3 -I "$HERE/melhorias.py" "$r" "$OUT/rv/MELHORIAS.md" "$OUT/rv/rodadas-exemplo"
        echo "== a mesma rodada de novo"
        SNX_MELHORIAS_TETO=2 SNX_MELHORIAS_MODELO=nenhum python3 -I "$HERE/melhorias.py" "$r" "$OUT/rv/MELHORIAS.md" "$OUT/rv/rodadas-exemplo"
        cp -R "$r" "$OUT/rv/rodadas-exemplo/2026-01-01_130000"
        echo "== rodada 2"
        SNX_MELHORIAS_TETO=2 SNX_MELHORIAS_MODELO=nenhum python3 -I "$HERE/melhorias.py" "$OUT/rv/rodadas-exemplo/2026-01-01_130000" "$OUT/rv/MELHORIAS.md" "$OUT/rv/rodadas-exemplo"
        echo "== rodada 2 de novo, sem vaga"
        SNX_MELHORIAS_TETO=2 SNX_MELHORIAS_MODELO=nenhum python3 -I "$HERE/melhorias.py" "$OUT/rv/rodadas-exemplo/2026-01-01_130000" "$OUT/rv/MELHORIAS.md" "$OUT/rv/rodadas-exemplo"
        echo "entradas: $(grep -c '^- \*\*M' "$OUT/rv/MELHORIAS.md")"
    } > "$OUT/rv.txt" 2>&1
    compara melhorias-vezes "$OUT/rv.txt" "$T/melhorias-vezes.esperado.txt" || falhas=$((falhas + 1))
fi
# os lugares do plano numa morte por memoria (alvos.txt): as funcoes das linhas de probe vem primeiro, sem modelo
if [ -d "$T/rodada-plano-alvos" ] && [ -d "$HOME/snx-lab/wt-main/src" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/pa"; mkdir -p "$OUT/pa"
    cp "$T/rodada-plano-alvos/scan.json" "$T/rodada-plano-alvos/analysis.json" "$OUT/pa/"
    cp "$T/rodada-plano-alvos/jogo-sintetico.txt" "$OUT/pa/jogo.log"
    SNX_CRITIC=off SNX_PLAN_SO_PROMPT=1 python3 -I "$HERE/plan.py" nenhum "$OUT/pa" "$HOME/snx-lab/wt-main" > /dev/null 2>&1
    python3 -I -c '
import json, sys
for p in json.load(open(sys.argv[1]))[:3]:
    print(p["file"], p["why"].split(":")[1].strip())
' "$OUT/pa/locais.json" > "$OUT/plano-alvos.txt" 2>&1
    compara plano-alvos "$OUT/plano-alvos.txt" "$T/plano-alvos.esperado.txt" || falhas=$((falhas + 1))
fi
# a entrada que o aplica_melhoria.py pega: nem feita, nem decisao, nem com 2 tentativas, nem sem arquivo
if [ -f "$T/rodada-aplica/MELHORIAS.md" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/ap"; mkdir -p "$OUT/ap"; cp "$T/rodada-aplica/MELHORIAS.md" "$OUT/ap/"
    python3 -I "$HERE/aplica_melhoria.py" "$OUT/ap/MELHORIAS.md" --escolhe > "$OUT/aplica.txt" 2>&1
    printf '%s\n' "M006 plan.py" > "$OUT/aplica.esperado"
    compara aplica "$OUT/aplica.txt" "$OUT/aplica.esperado" || falhas=$((falhas + 1))
fi
# M124 e a opcao 8 (2026-11-06): um MOVE do modelo troca os arquivos da entrada e pergunta de novo, e --id escolhe a
# entrada. A resposta do arquivo diz MOVE as duas vezes, entao nenhum arquivo do lab muda
casos=$((casos + 1))
rm -rf "$OUT/mv"; mkdir -p "$OUT/mv"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a ideia de teste" "  - arquivo: plan.py" "  - mudanca: x" \
    "- **M901**, aberta: outra ideia" "  - arquivo: critic.py" > "$OUT/mv/MELHORIAS.md"
printf 'MOVE: critic.py, etapas/auto.sh\n' > "$OUT/mv/resposta.txt"
# a clean tree of HEAD with the aplica_melhoria.py of now: the case checks git status of plan.py, critic.py and
# etapas/auto.sh, and the patch of an entry on one of them made this case fail (2026-11-06: M141, M146, M147, M312)
git -C "$HERE" worktree add -q --detach "$OUT/mv/wt" HEAD
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$OUT/mv/wt/"
{   python3 -I "$OUT/mv/wt/aplica_melhoria.py" "$OUT/mv/MELHORIAS.md" --escolhe --id M901
    SNX_MELHORIA_RESPOSTA=$OUT/mv/resposta.txt python3 -I "$OUT/mv/wt/aplica_melhoria.py" "$OUT/mv/MELHORIAS.md" --id 900
    grep -A3 '^- \*\*M900' "$OUT/mv/MELHORIAS.md"; } > "$OUT/aplica-move.txt" 2>&1
git -C "$HERE" worktree remove --force "$OUT/mv/wt"
printf '%s\n' "M901 critic.py" "aplica_melhoria: M900: o lugar certo e critic.py etapas/auto.sh, e nao plan.py" \
    "aplica_melhoria: M900: sem patch, o modelo apontou de novo um lugar que ja veio: critic.py etapas/auto.sh" \
    "- **M900**, aberta: a ideia de teste" "  - arquivo: critic.py, etapas/auto.sh (antes: plan.py)" "  - mudanca: x" \
    "  - tentativas: 1 (a ultima: o modelo apontou de novo um lugar que ja veio: critic.py etapas/auto.sh)" > "$OUT/aplica-move.esperado"
compara aplica-move "$OUT/aplica-move.txt" "$OUT/aplica-move.esperado" || falhas=$((falhas + 1))
# 2026-11-13 (Fernando): um MOVE com mais de 3 arquivos grava todos no arquivo: e nao conta a tentativa. A proxima vez
# divide a entrada. Antes, o corte em 3 tirou o etapas/medir.sh da M967, e o segundo MOVE terminou a tentativa
casos=$((casos + 1))
rm -rf "$OUT/m4"; mkdir -p "$OUT/m4"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a ideia de teste" "  - arquivo: plan.py" "  - mudanca: x" > "$OUT/m4/MELHORIAS.md"
printf 'MOVE: plan.py, critic.py, etapas/auto.sh, lib/jogar.sh\n' > "$OUT/m4/resposta.txt"
git -C "$HERE" worktree add -q --detach "$OUT/m4/wt" HEAD
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$OUT/m4/wt/"
{   SNX_MELHORIA_RESPOSTA=$OUT/m4/resposta.txt python3 -I "$OUT/m4/wt/aplica_melhoria.py" "$OUT/m4/MELHORIAS.md" --id 900
    grep -c tentativas "$OUT/m4/MELHORIAS.md"
    python3 -I "$OUT/m4/wt/aplica_melhoria.py" "$OUT/m4/MELHORIAS.md" --escolhe; } > "$OUT/aplica-move4.txt" 2>&1
git -C "$HERE" worktree remove --force "$OUT/m4/wt"
printf '%s\n' "aplica_melhoria: M900: o lugar certo tem 4 arquivos (plan.py critic.py etapas/auto.sh lib/jogar.sh), a proxima vez divide a entrada" \
    "0" "M900 plan.py critic.py etapas/auto.sh lib/jogar.sh" > "$OUT/aplica-move4.esperado"
compara aplica-move4 "$OUT/aplica-move4.txt" "$OUT/aplica-move4.esperado" || falhas=$((falhas + 1))
# 2026-11-10 (Fernando): um NEED do modelo deixa a entrada aberta e abre uma entrada de prioridade alta que pede o que
# falta, uma vez so. E porta_probes.py: a probe que o merge de 3 vias porta, e a que vira entrada
casos=$((casos + 1))
rm -rf "$OUT/nd"; mkdir -p "$OUT/nd"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a ideia de teste" "  - arquivo: plan.py" "  - mudanca: x" > "$OUT/nd/MELHORIAS.md"
nd_need="read the ScarletNX tree$(printf ' because%.0s' $(seq 40)) FIM"   # mais de 300 caracteres, nada cortado (2026-11-16)
printf 'NEED: %s\n' "$nd_need" > "$OUT/nd/resposta.txt"
git -C "$HERE" worktree add -q --detach "$OUT/nd/wt" HEAD
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$OUT/nd/wt/"
{   for i in 1 2; do SNX_MELHORIA_RESPOSTA=$OUT/nd/resposta.txt python3 -I "$OUT/nd/wt/aplica_melhoria.py" "$OUT/nd/MELHORIAS.md" --id 900; done
    grep -c 'need:M900' "$OUT/nd/MELHORIAS.md"; grep -E '^- \*\*M9|prioridade' "$OUT/nd/MELHORIAS.md"
    grep -E '^- \*\*M9' "$OUT/nd/MELHORIAS-DECIDIR.md"   # 2 tries: M900 waits for Fernando (para_decidir)
    # M1174: a need:M902 that went out sends M902 to decidir, and no need:M902 comes again
    printf '%s\n' "# MELHORIAS" "- **M902**, aberta: outra ideia" "  - arquivo: plan.py" "  - mudanca: x" > "$OUT/nd/MELHORIAS.md"
    printf '%s\n' "- **M950**, descartada (pelo pipeline, vaga): Ampliar" "  - chave: need:M902" > "$OUT/nd/MELHORIAS-DESCARTADAS.md"
    printf 'NEED: `lib/jogar.sh` a probe\n' > "$OUT/nd/resposta.txt"
    SNX_MELHORIA_RESPOSTA=$OUT/nd/resposta.txt python3 -I "$OUT/nd/wt/aplica_melhoria.py" "$OUT/nd/MELHORIAS.md" --id 902
    grep -c 'need:M902' "$OUT/nd/MELHORIAS.md"; grep -E '^- \*\*M902' "$OUT/nd/MELHORIAS-DECIDIR.md"
    python3 -I "$HERE/porta_probes.py" --self-test | tail -1; } > "$OUT/aplica-need.txt" 2>&1
git -C "$HERE" worktree remove --force "$OUT/nd/wt"
printf '%s\n' "aplica_melhoria: M900: fica aberta, o pipeline precisa de: $nd_need (M901)" \
    "aplica_melhoria: M900: fica aberta, o pipeline precisa de: $nd_need" "1" \
    "- **M901**, aberta: Ampliar o pipeline para que a M900 possa ser feita: ${nd_need:0:150}" \
    "  - prioridade: 9" "- **M900**, aberta: decidir (2 tentativas): a ideia de teste" \
    "aplica_melhoria: M902: vai para decidir, a need:M902 saiu: descartada (pelo pipeline, vaga): Ampliar" "0" \
    "- **M902**, aberta: decidir (pede uma decisao): outra ideia" "porta_probes self-test: ok aplica: True, entrada do conflito: True, uma vez so: True" > "$OUT/aplica-need.esperado"
compara aplica-need "$OUT/aplica-need.txt" "$OUT/aplica-need.esperado" || falhas=$((falhas + 1))
# M1041 (2026-11-15): um DONE do modelo descarta a entrada com o lugar do codigo que ja faz o que ela pede
casos=$((casos + 1))
rm -rf "$OUT/dn"; mkdir -p "$OUT/dn"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a ideia de teste" "  - arquivo: plan.py" "  - mudanca: x" > "$OUT/dn/MELHORIAS.md"
printf 'DONE: plan.py:10, the check is there\n' > "$OUT/dn/resposta.txt"
git -C "$HERE" worktree add -q --detach "$OUT/dn/wt" HEAD
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$OUT/dn/wt/"
{   SNX_MELHORIA_RESPOSTA=$OUT/dn/resposta.txt python3 -I "$OUT/dn/wt/aplica_melhoria.py" "$OUT/dn/MELHORIAS.md" --id 900
    grep -h '^- \*\*M900' "$OUT/dn"/MELHORIAS*.md; } > "$OUT/aplica-done.txt" 2>&1
git -C "$HERE" worktree remove --force "$OUT/dn/wt"
printf '%s\n' "aplica_melhoria: M900: descartada, o codigo ja faz o que ela pede: plan.py:10, the check is there" \
    "- **M900**, descartada (pelo pipeline, o codigo ja faz o que ela pede: plan.py:10, the check is there): a ideia de teste" > "$OUT/aplica-done.esperado"
compara aplica-done "$OUT/aplica-done.txt" "$OUT/aplica-done.esperado" || falhas=$((falhas + 1))
# o plano da sessao automatica, parte C (C1 e C2, 2026-11-15), num repositorio de rascunho com um testa-pipeline.sh falso
# (o caso a confere o a.sh, e cada run grava o nome do script em $MARCA). C1: o patch de um modelo online ao juiz fica de
# fora. C2: o mesmo patch do Claude passa, e o testa-pipeline.sh do commit base roda tambem. Um patch do Claude que tira o
# caso a, com o a.sh quebrado, passa nos casos novos e falha nos do commit base
casos=$((casos + 2))
jz=$OUT/jz; rm -rf "$jz"; mkdir -p "$jz/main"
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$HERE/repair_diff.py" "$jz/main/"
printf '%s\n' '#!/bin/bash' 'echo "$(basename "$0")" >> "$MARCA"' \
    '[ "$(bash "$(dirname "$0")/a.sh")" = a ] || { echo "FALHOU a: a.sh"; exit 1; }   # caso a' 'exit 0' > "$jz/main/testa-pipeline.sh"
chmod +x "$jz/main/testa-pipeline.sh"; echo 'echo a' > "$jz/main/a.sh"
printf 'testes/\n__pycache__/\nMELHORIAS.md.lock\n' > "$jz/main/.gitignore"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: online" "  - arquivo: testa-pipeline.sh" "- **M901**, aberta: tira o caso a" \
    "  - arquivo: testa-pipeline.sh" "- **M902**, aberta: claude" "  - arquivo: testa-pipeline.sh" > "$jz/main/MELHORIAS.md"
printf '%s\n' "FILE: testa-pipeline.sh" "<<<<<<< OLD" "exit 0" "=======" "exit 0   # fim" ">>>>>>> NEW" > "$jz/bom.txt"
printf '%s\n' "FILE: testa-pipeline.sh" "<<<<<<< OLD" \
    '[ "$(bash "$(dirname "$0")/a.sh")" = a ] || { echo "FALHOU a: a.sh"; exit 1; }   # caso a' "=======" "" ">>>>>>> NEW" > "$jz/tira.txt"
(   export GIT_CONFIG_GLOBAL=/dev/null MARCA=$jz/marca SNX_CLAUDE=1   # o juiz com o Claude ligado (sem ele, os online mudam o juiz)
    g() { git -C "$jz/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste
    g add -A; g commit -q -m base
    aplica() { SNX_MELHORIA_QUEM=$1 SNX_MELHORIA_RESPOSTA=$jz/$2 python3 -I "$jz/main/aplica_melhoria.py" "$jz/main/MELHORIAS.md" --id "$3" 2>/dev/null | sed 's/commit [0-9a-f]\{7,\}/commit H/'; }
    aplica opencode/x bom.txt 900
    echo "marca depois do online: $(cat "$MARCA" 2>/dev/null | tr '\n' ' ')"
    echo 'echo b' > "$jz/main/a.sh"
    aplica claude/claude-sonnet-5-5 tira.txt 901
    echo "marca: $(tr '\n' ' ' < "$MARCA")"; rm -f "$MARCA"; g checkout -q -- a.sh
    aplica claude/claude-sonnet-5-5 bom.txt 902
    echo "marca: $(tr '\n' ' ' < "$MARCA")"
    g log --format=%s | head -2 | sed 's/([0-9a-f]*)/(H)/'
    grep -h '^  - tentativas' "$jz/main/MELHORIAS.md"
    echo "sem commit: [$(g status --porcelain | tr '\n' ' ')]"
) > "$OUT/juiz.txt" 2>&1
printf '%s\n' "aplica_melhoria: M900: sem patch, o juiz so muda pelo Claude (o patch veio de opencode/x)" \
    "marca depois do online: " \
    "aplica_melhoria: M901: desfeito, os casos do commit base falham: a" \
    "marca: testa-pipeline.sh .testa-pipeline-base.sh " \
    "aplica_melhoria: M902 feita pelo pipeline, commit H (testa-pipeline.sh)" \
    "marca: testa-pipeline.sh .testa-pipeline-base.sh " \
    "melhorias: M902 feita (H)" "melhorias: M902 by the pipeline, claude" \
    "  - tentativas: 1 (a ultima: o juiz so muda pelo Claude (o patch veio de opencode/x))" \
    "  - tentativas: 1 (a ultima: os casos do commit base falham: a)" "sem commit: []" > "$OUT/juiz.esperado"
head -2 "$OUT/juiz.txt" > "$OUT/juiz-online.txt"; head -2 "$OUT/juiz.esperado" > "$OUT/juiz-online.esperado"
tail -n +3 "$OUT/juiz.txt" > "$OUT/juiz-claude.txt"; tail -n +3 "$OUT/juiz.esperado" > "$OUT/juiz-claude.esperado"
compara juiz-online "$OUT/juiz-online.txt" "$OUT/juiz-online.esperado" || falhas=$((falhas + 1))
compara juiz-claude "$OUT/juiz-claude.txt" "$OUT/juiz-claude.esperado" || falhas=$((falhas + 1))
# o oc.py da o "quem" do juiz_ok: um modelo online que mudasse o oc.py podia dizer claude/ na resposta dele. O patch de um
# modelo online ao oc.py fica de fora. Os arquivos dos casos (testes-pipeline/) e os outros do JUIZ so mudam pelo Claude
casos=$((casos + 1))
jo=$OUT/jo; rm -rf "$jo"; mkdir -p "$jo/main"
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$HERE/repair_diff.py" "$jo/main/"
printf '#!/bin/bash\nexit 0\n' > "$jo/main/testa-pipeline.sh"; chmod +x "$jo/main/testa-pipeline.sh"
printf 'def em_cascata():\n    return "", "opencode/x"\n' > "$jo/main/oc.py"
printf 'testes/\n__pycache__/\nMELHORIAS.md.lock\n' > "$jo/main/.gitignore"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: o quem" "  - arquivo: oc.py" > "$jo/main/MELHORIAS.md"
printf '%s\n' "FILE: oc.py" "<<<<<<< OLD" '    return "", "opencode/x"' "=======" '    return "", "claude/claude-opus-5-5"' ">>>>>>> NEW" > "$jo/oc.txt"
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_CLAUDE=1
    g() { git -C "$jo/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    SNX_MELHORIA_QUEM=opencode/x SNX_MELHORIA_RESPOSTA=$jo/oc.txt python3 -I "$jo/main/aplica_melhoria.py" "$jo/main/MELHORIAS.md" --id 900 2>/dev/null
    echo "oc.py: $(sed -n 2p "$jo/main/oc.py"), commits: $(g log --format=%s | tr '\n' ' ')"
    python3 -I - "$jo/main" <<'PY'
import sys, importlib.util
sys.argv = ["aplica_melhoria.py", sys.argv[1] + "/MELHORIAS.md", "--escolhe"]   # on import main() only prints the entry
spec = importlib.util.spec_from_file_location("am", sys.argv[1].rsplit("/", 1)[0] + "/aplica_melhoria.py")
am = importlib.util.module_from_spec(spec); spec.loader.exec_module(am)
print([f for f in ("oc.py", "repair_diff.py", "arquiva_melhorias.py", "seguro.py", "testes-pipeline/c/esperado.txt", "plan.py") if am.do_juiz(f)])
PY
) 2>&1 | grep -v "^M900 " > "$OUT/juiz-oc.txt"
printf '%s\n' "aplica_melhoria: M900: sem patch, o juiz so muda pelo Claude (o patch veio de opencode/x)" \
    "oc.py:     return \"\", \"opencode/x\", commits: base " \
    "['oc.py', 'repair_diff.py', 'arquiva_melhorias.py', 'seguro.py', 'testes-pipeline/c/esperado.txt']" > "$OUT/juiz-oc.esperado"
compara juiz-oc "$OUT/juiz-oc.txt" "$OUT/juiz-oc.esperado" || falhas=$((falhas + 1))
# a entrada feita com uma IA externa (externa.sh, Fernando 2026-11-23): o prompt sai com o arquivo inteiro e sem linha
# de log do jogo, um SKIP da IA nao muda nada, um arquivo que mudou depois do prompt pede outro, e a resposta boa vira
# feita com o commit "by externo/teste". Num repositorio de rascunho, com um oc.py falso (o revisor responde OK)
casos=$((casos + 1))
ex=$OUT/ex; rm -rf "$ex"; mkdir -p "$ex/main"
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$HERE/repair_diff.py" "$ex/main/"
printf '#!/bin/bash\nexit 0\n' > "$ex/main/testa-pipeline.sh"; chmod +x "$ex/main/testa-pipeline.sh"
printf '%s\n' 'import re' 'CLAUDE_SEM_COTA = ""' 'def em_cascata(*a, **k):' '    return "OK", "teste/x"' \
    'def sem_jogo(t):' '    return "\n".join(l for l in t.split("\n") if "LINHA_DO_JOGO" not in l)' > "$ex/main/oc.py"
printf 'echo um\n' > "$ex/main/x.sh"
printf 'testes/\n__pycache__/\nMELHORIAS.md.lock\n' > "$ex/main/.gitignore"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: o x.sh diz dois" "  - arquivo: x.sh" "  - evidencia: LINHA_DO_JOGO 4.42" \
    "  - teste: nenhum" > "$ex/main/MELHORIAS.md"
printf '%s\n' '```' "FILE: x.sh" "<<<<<<< OLD" "echo um" "=======" "echo dois" ">>>>>>> NEW" '```' > "$ex/bom.txt"
printf 'SKIP: nao sei\n' > "$ex/skip.txt"
(   export GIT_CONFIG_GLOBAL=/dev/null; unset SNX_CLAUDE
    g() { git -C "$ex/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    am() { python3 -I "$ex/main/aplica_melhoria.py" "$ex/main/MELHORIAS.md" --id 900 2>/dev/null | sed "s#$ex#EX#g; s/commit [0-9a-f]\{7,\}/commit H/"; }
    d=$ex/main/testes/externa/M900; mkdir -p "$d"
    SNX_MELHORIA_EXTERNA_PROMPT=$d/prompt.md am
    echo "prompt: arquivo inteiro $(grep -c '^echo um$' "$d/prompt.md"), log do jogo $(grep -c 'LINHA_DO_JOGO' "$d/prompt.md")"
    SNX_MELHORIA_EXTERNA=$ex/skip.txt SNX_MELHORIA_QUEM=externo/teste am
    echo 'echo outro' > "$ex/main/x.sh"; g commit -q -am outro
    SNX_MELHORIA_EXTERNA=$ex/bom.txt SNX_MELHORIA_QUEM=externo/teste am
    g reset -q --hard HEAD~1
    SNX_MELHORIA_EXTERNA=$ex/bom.txt SNX_MELHORIA_QUEM=externo/teste am
    echo "x.sh: $(cat "$ex/main/x.sh")"
    g log --format=%s | head -2 | sed 's/([0-9a-f]*)/(H)/'
) > "$OUT/externa.txt" 2>&1
printf '%s\n' "aplica_melhoria: M900: prompt em EX/main/testes/externa/M900/prompt.md" "prompt: arquivo inteiro 1, log do jogo 0" \
    "aplica_melhoria: M900: a IA externa respondeu: SKIP: nao sei" "aplica_melhoria: M900: os arquivos mudaram, gere outro prompt" \
    "aplica_melhoria: M900 feita por externo/teste, commit H (x.sh)" "x.sh: echo dois" "melhorias: M900 feita (H)" \
    "melhorias: M900 by externo/teste, o x.sh diz dois" > "$OUT/externa.esperado"
compara externa "$OUT/externa.txt" "$OUT/externa.esperado" || falhas=$((falhas + 1))
# externa_varias (Fernando, 2026-11-23: a IA externa com as escolhas das categorias): 5 segue a ordem do --escolhe e
# pula as que ja deu, todas para quando o --escolhe nao da mais nenhuma, e o Voltar (melhoria_externa da 1) para a lista
casos=$((casos + 1))
(   ev=$OUT/ev; rm -rf "$ev"; mkdir -p "$ev"
    printf '%s\n' 'import sys' 'a = sys.argv' 'p = set(a[a.index("--pula") + 1].split(",")) if "--pula" in a else set()' \
        'l = [m for m in ("M3", "M1", "M2") if m[1:] not in p]' \
        'print("%s x.sh" % l[0] if l else "aplica_melhoria: nenhuma entrada aberta para o pipeline")' > "$ev/aplica_melhoria.py"
    . "$HERE/externa.sh"
    HERE=$ev
    info() { echo "$*"; }
    melhoria_externa() { echo "fez $1"; [ "$1" != M9 ]; }
    externa_varias 9 "" --categoria iOS 2
    externa_varias 3 ""
    externa_varias 0 1 M7 M9 M8
) > "$OUT/externa-varias.txt" 2>&1
printf '%s\n' "[1 de 2] M3" "fez M3" "[2 de 2] M1" "fez M1" \
    "[1 de 3] M3" "fez M3" "[2 de 3] M1" "fez M1" "[3 de 3] M2" "fez M2" "Nenhuma entrada aberta a mais." \
    "[1 de 3] M7" "fez M7" "[2 de 3] M9" "fez M9" > "$OUT/externa-varias.esperado"
compara externa-varias "$OUT/externa-varias.txt" "$OUT/externa-varias.esperado" || falhas=$((falhas + 1))
# o limite das tentativas externas (Fernando, 2026-11-23): com 3 feitas, o prompt nao sai, e SNX_MELHORIA_EXTERNA_MAX=6
# (o "Mais 3 tentativas" do externa.sh) da o prompt de novo
casos=$((casos + 1))
(   el=$OUT/el; rm -rf "$el"; mkdir -p "$el/testes/externa/M901"
    cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$HERE/repair_diff.py" "$HERE/oc.py" "$HERE/oc_andamento.py" "$el/"
    printf 'echo um\n' > "$el/x.sh"
    printf '%s\n' "# MELHORIAS" "- **M901**, aberta: o x.sh diz dois" "  - arquivo: x.sh" "  - evidencia: teste" \
        "  - externa: 3 (o caso nao tem a forma)" > "$el/MELHORIAS.md"
    pr=$el/testes/externa/M901/prompt.md
    SNX_MELHORIA_EXTERNA_PROMPT=$pr python3 -I "$el/aplica_melhoria.py" "$el/MELHORIAS.md" --id 901 2>/dev/null | tail -1
    echo "prompt com 3: $([ -s "$pr" ] && echo sim || echo nao)"
    SNX_MELHORIA_EXTERNA_MAX=6 SNX_MELHORIA_EXTERNA_PROMPT=$pr python3 -I "$el/aplica_melhoria.py" "$el/MELHORIAS.md" --id 901 \
        > /dev/null 2>&1
    echo "prompt com 6: $([ -s "$pr" ] && echo sim || echo nao)"
) > "$OUT/externa-limite.txt" 2>&1
printf '%s\n' "aplica_melhoria: M901: ja teve 3 tentativas externas" "prompt com 3: nao" "prompt com 6: sim" \
    > "$OUT/externa-limite.esperado"
compara externa-limite "$OUT/externa-limite.txt" "$OUT/externa-limite.esperado" || falhas=$((falhas + 1))
# o plano da sessao automatica, parte C, item 9 (2026-11-15): um arquivo fora do logcls, numa pasta de FORA_OK (aqui uma
# pasta de rascunho). So um arquivo que se pode escrever vai ao modelo. O bloco dele vira o texto novo, sem diff do git,
# e so o Claude o muda (juiz_ok)
casos=$((casos + 1))
rm -rf "$OUT/fo"; mkdir -p "$OUT/fo"; printf 'echo a\n' > "$OUT/fo/x.sh"; printf 'echo r\n' > "$OUT/fo/ro.sh"; chmod 444 "$OUT/fo/ro.sh"
printf '%s\n' "# x" "- **M005**, aberta: um" "  - arquivo: plan.py" > "$OUT/fo/MELHORIAS.md"
python3 -I - "$OUT/fo" "$HERE" 2>&1 <<'PY' | sed "s#$OUT/fo#FO#g" > "$OUT/fora.txt"
import sys, os, importlib.util
d, here = sys.argv[1], sys.argv[2]
sys.argv = ["aplica_melhoria.py", d + "/MELHORIAS.md", "--escolhe"]   # on import main() only prints the entry
spec = importlib.util.spec_from_file_location("am", here + "/aplica_melhoria.py")
am = importlib.util.module_from_spec(spec); spec.loader.exec_module(am)
am.FORA_OK[:] = [d + os.sep]
print(am.valid_files("%s/x.sh, %s/ro.sh, plan.py" % (d, d)), am.so_leitura({"arquivo": d + "/ro.sh"}))
diff = am.blocks_to_diff("FILE: %s/x.sh\n<<<<<<< OLD\necho a\n=======\necho b\n>>>>>>> NEW\n" % d, [d + "/x.sh"])
print(repr(diff), list(am.BODIES.values()), "online:", am.juiz_ok(diff, "opencode/x"), "claude:", am.juiz_ok(diff, "claude/claude-opus-5-5"))
PY
printf '%s\n' "M005 plan.py" "['FO/x.sh', 'plan.py'] ['FO/ro.sh']" "'' ['echo b\\n'] online: False claude: True" > "$OUT/fora.esperado"
compara fora-do-logcls "$OUT/fora.txt" "$OUT/fora.esperado" || falhas=$((falhas + 1))
# 2026-11-13 (Fernando): o decidir.py auto da a cada entrada a decidir a abordagem recomendada, sem pergunta
casos=$((casos + 1))
python3 -I "$HERE/decidir.py" --teste 2>&1 | grep -v "^# decidir " > "$OUT/decidir.txt"
echo "decidir: ok" > "$OUT/decidir.esperado"
compara decidir "$OUT/decidir.txt" "$OUT/decidir.esperado" || falhas=$((falhas + 1))
# o plano da sessao automatica, parte C, item 7 (C3, 2026-11-15): uma entrada com decisao: que falhou ganha decisoes: 2,
# a falha: e uma abordagem nova. Quando ela volta ao Decidir melhorias, vai para as descartadas, com os motivos
casos=$((casos + 1))
rm -rf "$OUT/dd"; mkdir -p "$OUT/dd"; printf '# x\n' > "$OUT/dd/MELHORIAS.md"
printf '%s\n' "# d" "" "- **M900**, aberta: decidir (2 tentativas): a ideia" "  - arquivo: plan.py" "  - decisao: fazer A" \
    "  - tentativas: 2 (a ultima: revisao: PROBLEM: A quebra o plano)" > "$OUT/dd/MELHORIAS-DECIDIR.md"
python3 -I - "$OUT/dd/MELHORIAS.md" "$HERE" 2>&1 <<'PY' | grep -v "^# decidir " > "$OUT/decidir-2.txt"
import sys
md, here = sys.argv[1], sys.argv[2]
sys.path.insert(0, here)
import decidir
perguntas = []
print(decidir.auto(md, ask=lambda u: perguntas.append(u) or ["fazer B", "fazer C"]))
print("a pergunta tem a falha:", "falha: revisao: PROBLEM: A quebra o plano" in perguntas[0])
t = open(md).read()
print([l for l in t.split("\n") if l.startswith(("- **M900", "  - decis", "  - falha"))])
# two more failed tries: the entry comes back to MELHORIAS-DECIDIR.md, as aplica_melhoria.py moves it
b = t[t.index("- **M900**"):].replace("- **M900**, aberta: ", "- **M900**, aberta: decidir (2 tentativas): ")
open(md, "w").write(t[:t.index("- **M900**")])
open(decidir.arquivo(md), "a").write(b + "  - tentativas: 2 (a ultima: revisao: PROBLEM: B tambem)\n")
print(decidir.auto(md, ask=lambda u: 1 / 0))
print([l for l in open(md.replace("MELHORIAS.md", "MELHORIAS-DESCARTADAS.md")).read().split("\n") if l.startswith("- **M900")])
PY
printf '%s\n' "['M900 volta para o MELHORIAS.md com a abordagem: fazer B']" "a pergunta tem a falha: True" \
    "['- **M900**, aberta: a ideia', '  - decisao antes: fazer A', '  - decisoes: 2', '  - falha: revisao: PROBLEM: A quebra o plano', '  - decisao (auto): fazer B']" \
    "['M900 descartada']" \
    "['- **M900**, descartada (pelo pipeline, 2 decisoes falharam: revisao: PROBLEM: B tambem, antes: revisao: PROBLEM: A quebra o plano): a ideia']" \
    > "$OUT/decidir-2.esperado"
compara decidir-2 "$OUT/decidir-2.txt" "$OUT/decidir-2.esperado" || falhas=$((falhas + 1))
# 2026-11-13 (Fernando): uma entrada com mais de 3 arquivos vira partes de 1 a 3 arquivos, pela divisao do modelo. Sem uma
# divisao que cubra todos os arquivos, uma entrada por arquivo
casos=$((casos + 1))
rm -rf "$OUT/dv"; mkdir -p "$OUT/dv"
for l in a b; do printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a ideia de teste" \
    "  - arquivo: plan.py, critic.py, etapas/auto.sh, lib/jogar.sh" "  - mudanca: x" "  - chave: k900" > "$OUT/dv/$l.md"; done
printf 'PART: plan.py, critic.py | a\nPART: etapas/auto.sh, lib/jogar.sh | b\n' > "$OUT/dv/boa.txt"
printf 'PART: plan.py | a\n' > "$OUT/dv/ruim.txt"
git -C "$HERE" worktree add -q --detach "$OUT/dv/wt" HEAD
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$OUT/dv/wt/"
{   python3 -I "$OUT/dv/wt/aplica_melhoria.py" "$OUT/dv/a.md" --escolhe
    SNX_MELHORIA_DIVISAO=$OUT/dv/boa.txt python3 -I "$OUT/dv/wt/aplica_melhoria.py" "$OUT/dv/a.md"
    grep -E '^- |arquivo|parte:' "$OUT/dv/a.md"
    SNX_MELHORIA_DIVISAO=$OUT/dv/ruim.txt python3 -I "$OUT/dv/wt/aplica_melhoria.py" "$OUT/dv/b.md" --id 900 2>/dev/null
    grep -c '^  - arquivo: [^,]*$' "$OUT/dv/b.md"; } > "$OUT/aplica-divide.txt" 2>&1
git -C "$HERE" worktree remove --force "$OUT/dv/wt"
printf '%s\n' "M900 plan.py critic.py etapas/auto.sh lib/jogar.sh" \
    "aplica_melhoria: M900 dividida em M901, M902 (mais de 3 arquivos, divisao de SNX_MELHORIA_DIVISAO)" \
    "- **M901**, aberta: a ideia de teste (parte 1 de 2 da M900)" "  - arquivo: plan.py, critic.py" \
    "  - parte: 1 de 2, junto com M902" "- **M902**, aberta: a ideia de teste (parte 2 de 2 da M900)" \
    "  - arquivo: etapas/auto.sh, lib/jogar.sh" "  - parte: 2 de 2, junto com M901" \
    "aplica_melhoria: M900 dividida em M901, M902, M903, M904 (mais de 3 arquivos, divisao de uma por arquivo)" "4" \
    > "$OUT/aplica-divide.esperado"
compara aplica-divide "$OUT/aplica-divide.txt" "$OUT/aplica-divide.esperado" || falhas=$((falhas + 1))
# 2026-11-11: a run que nao testou o patch e INVALIDA (veredito.py), e as linhas probe: viram fatos (probe_facts.py)
casos=$((casos + 1))
rm -rf "$OUT/inv"; mkdir -p "$OUT/inv"
printf '{"outcome": "no failure logged", "seconds": 200}\n' > "$OUT/inv/scan.json"
cp "$OUT/inv/scan.json" "$OUT/inv/jogo-com-patch.scan.json"
printf '[ 0.02] memory: memory_fit_mode=0 (Auto): the game is told 10240 MiB\n' > "$OUT/inv/jogo.log"
{   printf '[ 0.02] memory: memory_fit_mode=0 (Auto): the game is told 6011 MiB\n' > "$OUT/inv/jogo-com-patch.log"
    HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/inv" falha "" "" ""
    cp "$OUT/inv/jogo.log" "$OUT/inv/jogo-com-patch.log"; printf 'present-targets\n' > "$OUT/inv/probes-jogo.txt"
    HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/inv" falha "" "" ""
    rm "$OUT/inv/probes-jogo.txt"; printf 'x\n' > "$OUT/inv/probes-jogo-falhou.txt"
    HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/inv" falha "" "" ""
    python3 -I "$HERE/probe_facts.py" --self-test; } > "$OUT/invalida.txt" 2>&1
printf '%s\n' "INVALIDA: o jogo com o patch recebeu 6011 MiB, e a base 10240 MiB" \
    "INVALIDA: as probes (present-targets) estavam no build, e o log nao tem nenhuma linha probe:" \
    "INVALIDA: o build com as probes falhou (build-jogo.txt)" "self-test OK" > "$OUT/invalida.esperado"
compara invalida "$OUT/invalida.txt" "$OUT/invalida.esperado" || falhas=$((falhas + 1))
# M697 (2026-11-10): imagem.py, a imagem quase toda branca ou preta depois do primeiro frame com conteudo
casos=$((casos + 1))
python3 -I "$HERE/imagem.py" --self-test 2>&1 | tail -1 > "$OUT/imagem.txt"
printf '%s\n' "imagem self-test: boot preto: no failure logged, branco: image wrong: almost all white, fade curto: no failure logged" > "$OUT/imagem.esperado"
compara imagem "$OUT/imagem.txt" "$OUT/imagem.esperado" || falhas=$((falhas + 1))
# o video de referencia do exploratorio (2026-11-10): referencia.py casa as capturas com os frames do video pela forma,
# acha a cena com a exposicao errada, e mede o brilho a parte
casos=$((casos + 1))
python3 -I "$HERE/referencia.py" --self-test 2>&1 | tail -1 > "$OUT/referencia.txt"
printf '%s\n' "referencia self-test: branco: True, escuro casa: True, escuro falha: True, texto: True, png e cenas: True, juiz: True, porcentagem: True, saturacao: True" > "$OUT/referencia.esperado"
compara referencia "$OUT/referencia.txt" "$OUT/referencia.esperado" || falhas=$((falhas + 1))
# 2026-11-19: a passada da noite roda o /usr/bin/python3 (3.9), e o bisect com key= (3.10) quebrou o vigia a noite toda.
# O self-test roda tambem nele
if [ -x /usr/bin/python3 ]; then
    casos=$((casos + 1))
    /usr/bin/python3 -I "$HERE/referencia.py" --self-test 2>&1 | tail -1 > "$OUT/referencia39.txt"
    compara referencia-python39 "$OUT/referencia39.txt" "$OUT/referencia.esperado" || falhas=$((falhas + 1))
fi
# o exploratorio comeca sem save (sem_save de lib/jogar.sh, 2026-11-10): os saves vao para save-explora/, e ficam o
# primeiro e os 3 mais novos
casos=$((casos + 1))
rm -rf "$OUT/sv"; mkdir -p "$OUT/sv/save/user.x/AAA" "$OUT/sv/recompiled/AAA/AAA_data/save"
echo s > "$OUT/sv/save/user.x/AAA/f"; echo p > "$OUT/sv/recompiled/AAA/AAA_data/save/p"
( . "$HERE/lib/jogar.sh" 2>/dev/null; info() { :; }; DATA=$OUT/sv
  sem_save AAA; primeiro=$(ls "$DATA/save-explora/AAA" | head -1)
  for i in 1 2 3 4 5; do mkdir -p "$DATA/save-explora/AAA/2099-01-0${i}_000000"; done
  mkdir -p "$DATA/save/user.x/AAA"; echo n > "$DATA/save/user.x/AAA/f"; sem_save AAA
  echo "guardados: $(ls "$DATA/save-explora/AAA" | wc -l | tr -d ' ')"
  echo "o primeiro fica: $([ -d "$DATA/save-explora/AAA/$primeiro" ] && echo sim || echo nao)"
  echo "o jogo sem save: $([ -e "$DATA/save/user.x/AAA" ] || [ -e "$DATA/recompiled/AAA/AAA_data/save" ] && echo nao || echo sim)"
) > "$OUT/sem-save.txt" 2>&1
printf '%s\n' "guardados: 4" "o primeiro fica: sim" "o jogo sem save: sim" > "$OUT/sem-save.esperado"
compara sem-save "$OUT/sem-save.txt" "$OUT/sem-save.esperado" || falhas=$((falhas + 1))
# as categorias das melhorias (categoria.py, 2026-11-06): o teste do classificador, e --categoria no aplica_melhoria.py
casos=$((casos + 1))
rm -rf "$OUT/cat"; mkdir -p "$OUT/cat"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a ideia do script" "  - arquivo: plan.py" "  - categoria: Script" \
    "- **M901**, aberta: a ideia do iPhone" "  - arquivo: critic.py" "  - categoria: iOS" > "$OUT/cat/MELHORIAS.md"
{   python3 -I "$HERE/categoria.py" teste && echo "classificador: ok"
    for c in iOS Script SW2; do echo "$c: $(python3 -I "$HERE/aplica_melhoria.py" "$OUT/cat/MELHORIAS.md" --escolhe --categoria $c)"; done
} > "$OUT/categorias.txt" 2>&1
printf '%s\n' "classificador: ok" "iOS: M901 critic.py" "Script: M900 plan.py" "SW2: aplica_melhoria: nenhuma entrada aberta para o pipeline" > "$OUT/categorias.esperado"
compara categorias "$OUT/categorias.txt" "$OUT/categorias.esperado" || falhas=$((falhas + 1))
# M365 (2026-11-07): um arquivo do portao do commit (veredito.py) so entrava numa entrada com "decisao:" do Fernando.
# Desde 2026-11-15 (o plano da sessao automatica, parte C, item 4) toda entrada pode nomear o portao, e o juiz_ok deixa
# so o Claude mudar o arquivo (os casos juiz-online e juiz-claude, abaixo)
casos=$((casos + 1))
rm -rf "$OUT/gate"; mkdir -p "$OUT/gate"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: sem decisao" "  - arquivo: veredito.py" \
    "- **M901**, aberta: com decisao" "  - arquivo: veredito.py, plan.py" "  - decisao: x" > "$OUT/gate/MELHORIAS.md"
python3 -I "$HERE/aplica_melhoria.py" "$OUT/gate/MELHORIAS.md" --escolhe > "$OUT/gate.txt" 2>&1
printf '%s\n' "M900 veredito.py" > "$OUT/gate.esperado"
compara portao "$OUT/gate.txt" "$OUT/gate.esperado" || falhas=$((falhas + 1))
# M1175 (2026-11-17): com o Claude desligado, uma etapa com ferramentas da aos modelos online o agente so-leitura, numa
# copia dos arquivos que o git segue (nunca a arvore viva). Sem ferramentas, o sem-tools numa pasta vazia
casos=$((casos + 1))
rm -rf "$OUT/sl"; mkdir -p "$OUT/sl/bin"
cat > "$OUT/sl/bin/opencode" <<'SH'
#!/bin/sh
a=""; while [ $# -gt 0 ]; do [ "$1" = --agent ] && a=$2; shift; done
echo "$a $( [ -f plan.py ] && echo com-plan.py || echo vazia ) $( [ -d .git ] && echo com-git || echo sem-git ) $( [ "$(pwd -P)" = "$(cd "$SL_HERE" && pwd -P)" ] && echo viva || echo copia )" >> "$SL_LOG"
echo resposta
SH
chmod +x "$OUT/sl/bin/opencode"
( unset SNX_CLAUDE; export PATH=$OUT/sl/bin:$PATH SL_LOG=$OUT/sl/log SL_HERE=$HERE SNX_OC_MODEL=teste/x
  copias() { find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'snx-oc-ler-*' 2>/dev/null | wc -l | tr -d ' '; }; antes=$(copias)
  python3 -I - "$HERE" 2> /dev/null <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import oc
oc.FREE = ["teste/x"]; oc.ordena = lambda f: list(f)
ok = lambda t: None
print(oc.em_cascata("nenhum", "s", "u", ok, tools="Read,Grep,Glob", cwd=sys.argv[1])[1])
print(oc.em_cascata("nenhum", "s", "u", ok)[1])
PY
  cat "$SL_LOG"; echo "copias que ficaram: $(( $(copias) - antes ))" ) > "$OUT/so-leitura.txt" 2>&1
printf '%s\n' "teste/x" "teste/x" "so-leitura com-plan.py sem-git copia" "sem-tools vazia sem-git copia" "copias que ficaram: 0" > "$OUT/so-leitura.esperado"
compara so-leitura "$OUT/so-leitura.txt" "$OUT/so-leitura.esperado" || falhas=$((falhas + 1))
# M1036 (2026-11-17): com a cascata vazia, a linha diz o motivo da ultima recusa. Um bloco para um arquivo fora da
# entrada vira um MOVE (uma falha da entrada, nao do sistema)
casos=$((casos + 1))
rm -rf "$OUT/rc"; mkdir -p "$OUT/rc"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: x" "  - arquivo: plan.py" > "$OUT/rc/MELHORIAS.md"
python3 -I - "$HERE" "$OUT/rc/MELHORIAS.md" > "$OUT/recusa.txt" 2>&1 <<'PY'
import importlib.util, sys
here, md = sys.argv[1], sys.argv[2]
sys.argv = ["aplica_melhoria.py", md, "--escolhe"]
spec = importlib.util.spec_from_file_location("am", here + "/aplica_melhoria.py")
am = importlib.util.module_from_spec(spec); spec.loader.exec_module(am)
e = {"id": 900, "ideia": "x", "arquivo": "plan.py"}
for resposta in ("FILE: critic.py\n<<<<<<< OLD\na\n=======\nb\n>>>>>>> NEW\n", "sem blocos"):
    def falsa(*a, check=None, **k):
        try:
            check(resposta)
        except Exception:
            pass
        return None, None
    sys.path.insert(0, here); import oc; oc.em_cascata = falsa   # diff_of imports oc inside: the same module
    try:
        am.diff_of(e, ["plan.py"])
    except Exception as x:
        print(type(x).__name__, str(x)[:90])
PY
printf '%s\n' "M900 plan.py" "Move o modelo apontou um arquivo fora da entrada: a block for critic.py, which is not a file of" \
    "RuntimeError no usable answer, the last one was refused: the answer has no block" > "$OUT/recusa.esperado"
compara recusa "$OUT/recusa.txt" "$OUT/recusa.esperado" || falhas=$((falhas + 1))
# a linha DOC (Fernando, 2026-11-07): o modelo nao muda doc. Uma doc desatualizada vira entrada nova. Desde 2026-11-15
# (o plano da sessao automatica, parte C, item 4) um .md vai ao modelo como arquivo da entrada, e so o Claude o muda
casos=$((casos + 1))
rm -rf "$OUT/doc"; mkdir -p "$OUT/doc"
printf '%s\n' "# x" "" "- **M005**, aberta: um" "  - arquivo: plan.py" > "$OUT/doc/MELHORIAS.md"
python3 -I - "$OUT/doc/MELHORIAS.md" "$HERE" > "$OUT/doc.txt" 2>&1 <<'PY'
import sys, importlib.util
md, here = sys.argv[1], sys.argv[2]
sys.argv = ["aplica_melhoria.py", md, "--escolhe"]   # on import main() only prints the entry
spec = importlib.util.spec_from_file_location("am", here + "/aplica_melhoria.py")
am = importlib.util.module_from_spec(spec); spec.loader.exec_module(am)
old = open(here + "/plan.py").read().split("\n")[0]
am.blocks_to_diff("FILE: plan.py\n<<<<<<< OLD\n%s\n=======\n#!/x\n>>>>>>> NEW\nDOC: README.md: o passo do plano\n" % old, ["plan.py"])
am.md = md
print(am.DOCS, am.doc_entries({"id": 5}, "abc1234"), am.valid_files("README.md, plan.py:10-12"))
print([l for l in open(md).read().split("\n") if l.startswith(("- **M006", "  - arquivo: README"))])
PY
printf '%s\n' "M005 plan.py" "['README.md: o passo do plano'] [6] ['README.md', 'plan.py']" \
    "['- **M006**, aberta: a documentacao ficou desatualizada: o passo do plano', '  - arquivo: README.md']" > "$OUT/doc.esperado"
compara doc "$OUT/doc.txt" "$OUT/doc.esperado" || falhas=$((falhas + 1))
# a ordem do aplica_melhoria.py (2026-11-03): as entradas das regras e das sessoes antes das ideias do modelo local
if [ -f "$T/rodada-aplica-ordem/MELHORIAS.md" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/ao"; mkdir -p "$OUT/ao"; cp "$T/rodada-aplica-ordem/MELHORIAS.md" "$OUT/ao/"
    python3 -I "$HERE/aplica_melhoria.py" "$OUT/ao/MELHORIAS.md" --escolhe > "$OUT/aplica-ordem.txt" 2>&1
    printf '%s\n' "M003 critic.py" > "$OUT/aplica-ordem.esperado"
    compara aplica-ordem "$OUT/aplica-ordem.txt" "$OUT/aplica-ordem.esperado" || falhas=$((falhas + 1))
fi
# a trava de memoria (memoria_mac.py): um modelo de 9B ou menos nao espera, um nome desconhecido tambem nao, e um modelo
# grande roda abaixo de 19 GB de pico ou quando o Ollama ja o tem
if [ -f "$HERE/memoria_mac.py" ]; then
    casos=$((casos + 1))
    {   t0=$(date +%s)
        # sem o Ollama (um Mac que acabou de ligar) a trava tambem nao espera, e diz isso numa linha a mais: o caso nao
        # pode depender do Ollama (2026-11-04: a M110 perdeu as 2 tentativas so por isso)
        { SNX_MEM_JANELA_S=60 python3 -I "$HERE/memoria_mac.py" hermes3:8b 2>&1
          SNX_MEM_JANELA_S=60 python3 -I "$HERE/memoria_mac.py" nao-existe:70b 2>&1; } | grep -v 'sem resposta do Ollama'
        echo "esperou: $([ $(( $(date +%s) - t0 )) -lt 10 ] && echo nao || echo sim)"
        python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import memoria_mac as m; print("usada > 1 GB:", m.usada() > 1e9); G = 1e9
print("cabe:", m.cabe(18 * G, False), m.cabe(19 * G, False), m.cabe(25 * G, True))' "$HERE"
        # M108: com um limite de janelas a trava desiste (False), e sem limite ela espera ate caber (True)
        SNX_MEM_JANELA_S=0.1 SNX_MEM_AMOSTRA_S=0.02 python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import memoria_mac as m
m.modelo = lambda n: (27, 17e9, False); m.tecla = lambda s: False; m.destaque = lambda *a: None; m.desligada = lambda: False
m.log = lambda *a: None; m.usada = lambda: 30e9; a = m.espera("x:27b", 2); m.usada = lambda: 1e9
print("desiste:", a, m.espera("x:27b", 2), m.espera("x:27b"))' "$HERE"
        # 2026-11-18: parar.py takes the keys i and j, and the workers read its files
        rm -f "$OUT/pa.mem-i" "$OUT/pa.mem-j"
        ( sleep 0.5; : > "$OUT/pa.mem-i" ) &
        PARAR_ARQ=$OUT/pa SNX_MEM_JANELA_S=0.1 SNX_MEM_AMOSTRA_S=0.02 python3 -I -c 'import sys, time; sys.path.insert(0, sys.argv[1]); import memoria_mac as m
m.modelo = lambda n: (27, 17e9, False); m.tecla = lambda s: (time.sleep(s), "")[1]; m.destaque = lambda *a: None
m.log = lambda *a: None; m.na_tela = lambda *a: None; m.usada = lambda: 30e9
t0 = time.time(); print("tecla i:", m.espera("x:27b"), time.time() - t0 < 5)
open(sys.argv[2] + ".mem-j", "w").close(); print("tecla j:", m.desligada())' "$HERE" "$OUT/pa"
        wait
    } > "$OUT/memoria-mac.txt" 2>&1
    printf '%s\n' "esperou: nao" "usada > 1 GB: True" "cabe: True False True" "desiste: False True True" "tecla i: True True" "tecla j: True" > "$OUT/memoria-mac.esperado"
    compara memoria-mac "$OUT/memoria-mac.txt" "$OUT/memoria-mac.esperado" || falhas=$((falhas + 1))
fi
# lib/hora.pl: a hora na primeira linha do bloco e em cada secao (== e +--), nada na linha vazia, e "ainda rodando"
# depois de um tempo sem texto, mas nunca numa pergunta sem fim de linha
if [ -f "$HERE/lib/hora.pl" ]; then
    casos=$((casos + 1))
    { ( printf 'a\nb\n  == secao\n\n'; sleep 3; printf 'pergunta: '; sleep 3; printf 'x\n' ) | SNX_HORA_QUIETO=2 perl "$HERE/lib/hora.pl" |
        sed -E 's/^[0-9]{2}:[0-9]{2} /HH:MM /; s/ha [0-9]+ min/ha N min/'; } > "$OUT/hora.txt" 2>&1
    printf '%s\n' "HH:MM a" "      b" "HH:MM   == secao" "" "HH:MM ainda rodando, sem saida ha N min" "HH:MM pergunta: HH:MM x" > "$OUT/hora.esperado"
    sed -i '' -E 's/pergunta: [0-9]{2}:[0-9]{2} x/pergunta: HH:MM x/' "$OUT/hora.txt"
    compara hora "$OUT/hora.txt" "$OUT/hora.esperado" || falhas=$((falhas + 1))
fi
# lib/hora.pl com SNX_ANDAMENTO: a ultima linha do log do passo longo (depois do ultimo \r, sem cor), so quando o log
# cresceu. O tempo decide quantas linhas saem, entao o caso confere a ultima e que nenhuma se repete
if [ -f "$HERE/lib/hora.pl" ]; then
    casos=$((casos + 1))
    : > "$OUT/and.log"; echo "$OUT/and.log" > "$OUT/and"
    { ( printf 'a\n'; for i in 1 2 3; do sleep 2.5; printf 'linha %s\r\033[1mfase %s\033[0m\n' $i $i >> "$OUT/and.log"; done; sleep 2.5 ) |
        SNX_HORA_QUIETO=2 SNX_ANDAMENTO=$OUT/and perl "$HERE/lib/hora.pl" | grep 'ainda rodando, and.log:' | sed -E 's/^[0-9]{2}:[0-9]{2} //' |
        awk '{ if (seen[$0]++) print "repetida: " $0; u = $0 } END { print "ultima: " u }'; } > "$OUT/hora-and.txt" 2>&1
    printf '%s\n' "ultima: ainda rodando, and.log: fase 3" > "$OUT/hora-and.esperado"
    compara hora-and "$OUT/hora-and.txt" "$OUT/hora-and.esperado" || falhas=$((falhas + 1))
fi
# M1272: o ask do oc.py grava a linha do modelo (n de N, limite) num log de andamento e o caminho dele em SNX_ANDAMENTO,
# e o lib/hora.pl mostra a ultima linha na tela (SNX_HORA_QUIETO=2). Um opencode falso dorme 3 s. Depois da chamada o
# resultado vai no log e o caminho de antes volta para SNX_ANDAMENTO
if [ -f "$HERE/lib/hora.pl" ] && [ -f "$HERE/oc_andamento.py" ]; then
    casos=$((casos + 1))
    mkdir -p "$OUT/M1272-bin"; printf '#!/bin/sh\nsleep 3\necho resposta\n' > "$OUT/M1272-bin/opencode"; chmod +x "$OUT/M1272-bin/opencode"
    rm -f "$OUT/M1272-oc-andamento.log" "$OUT/M1272-ch.tsv"; mkdir -p "$OUT/M1272-d"; rm -f "$OUT/M1272-d/oc-andamento.log"
    echo "$OUT/M1272-d/antes.log" > "$OUT/M1272-d/and"
    { ( printf 'a\n'; ( cd "$HERE" && PATH="$OUT/M1272-bin:$PATH" SNX_OC_CHAMADAS="$OUT/M1272-ch.tsv" SNX_OC_ESGOTADOS="$OUT/M1272-es.tsv" \
            SNX_ETAPA=aplica_melhoria SNX_ANDAMENTO="$OUT/M1272-d/and" SNX_OC_ANDAMENTO_PASSO=1 \
            python3 -c "import oc; oc.ask('oi', ['m/um', 'm/dois'], timeout=600)" ); sleep 2.5 ) |
        SNX_HORA_QUIETO=2 SNX_ANDAMENTO="$OUT/M1272-d/and" perl "$HERE/lib/hora.pl" | grep 'ainda rodando, oc-andamento.log:' |
        sed -E 's/^[0-9]{2}:[0-9]{2} //; s/log: [0-9:]{8} /log: HH:MM:SS /' | sort -u
      echo "ultima do log: $(tail -1 "$OUT/M1272-d/oc-andamento.log" | sed -E 's/^[0-9:]{8} //')"
      echo "caminho de antes: $(sed "s|$OUT|OUT|" "$OUT/M1272-d/and")"; } > "$OUT/M1272.txt" 2>&1
    printf '%s\n' "ainda rodando, oc-andamento.log: HH:MM:SS aplica_melhoria: m/um (1 de 2), 0 min de 600 s" \
        "ultima do log: aplica_melhoria: m/um ok em 3 s" "caminho de antes: OUT/M1272-d/antes.log" > "$OUT/M1272.esperado"
    compara M1272 "$OUT/M1272.txt" "$OUT/M1272.esperado" || falhas=$((falhas + 1))
fi
# feature.py pendente: uma resposta que deixa blocos para depois volta para o modelo (2026-11-05, #836 passo 4)
if [ -f "$HERE/feature.py" ]; then
    casos=$((casos + 1))
    fp=$OUT/pendente; mkdir -p "$fp"
    printf 'FILE: a.c\n<<<<<<< OLD\nx\n=======\ny\n>>>>>>> NEW\n\nThe change keeps the old behavior.\n' > "$fp/ok.md"
    printf 'FILE: a.c\n<<<<<<< OLD\nx\n=======\ny\n>>>>>>> NEW\n\nAinda pendente neste passo (1 bloco):\n1. o include\n' > "$fp/pt.md"
    printf 'FILE: a.c\n<<<<<<< OLD\nx\n=======\ny\n>>>>>>> NEW\n\nStill to do: the include of errno.h.\n' > "$fp/en.md"
    { echo "ok: [$(python3 -I "$HERE/feature.py" pendente "$fp/ok.md")]"
      echo "pt: [$(python3 -I "$HERE/feature.py" pendente "$fp/pt.md" | head -1)]"
      echo "en: [$(python3 -I "$HERE/feature.py" pendente "$fp/en.md")]"; } > "$OUT/pendente.txt" 2>&1
    printf '%s\n' "ok: []" "pt: [Ainda pendente neste passo (1 bloco):]" "en: [Still to do: the include of errno.h.]" > "$OUT/pendente.esperado"
    compara pendente "$OUT/pendente.txt" "$OUT/pendente.esperado" || falhas=$((falhas + 1))
fi
# M274: base_confere desfaz o que um gerador escreveu numa base limpa, e so avisa numa base que ja estava suja
casos=$((casos + 1))
bc=$OUT/base-confere; rm -rf "$bc"; mkdir -p "$bc/src" "$bc/run"
{   git -C "$bc" init -q && git -C "$bc" config user.email lab@localhost && git -C "$bc" config user.name lab
    git -C "$bc" config commit.gpgsign false   # a assinatura global (1Password) falha com o Mac travado
    echo a > "$bc/src/x.c"; git -C "$bc" add -A && git -C "$bc" commit -qm base
    bash -c '. "$1/lib/historico.sh" 2>/dev/null; B= N= RUN=$2/run
        e0=$(base_estado "$2"); echo b > "$2/src/x.c"; echo novo > "$2/src/y.c"
        base_confere "$2" "$e0" "o gerador g1" > /dev/null
        echo "limpa: [$(base_estado "$2")] x=$(cat "$2/src/x.c") diff=$(grep -c "^+b" "$2/run/base-mudou.diff")"
        echo c > "$2/src/x.c"; e1=$(base_estado "$2"); echo d > "$2/src/x.c"
        base_confere "$2" "$e1" "o gerador g2" > /dev/null
        echo "suja: [$(git -C "$2" status --porcelain -- src)] x=$(cat "$2/src/x.c")"
        sed -E "s/^- [0-9:]+ /- /; s|$2|BASE|" "$2/run/relatorio.md"' _ "$HERE" "$bc"; } > "$OUT/base-confere.txt" 2>&1
printf '%s\n' "limpa: [] x=a diff=1" "suja: [ M src/x.c] x=d" \
    "- AVISO: o gerador g1 mudou arquivos na base (BASE). O diff esta em base-mudou.diff, e a base voltou ao commit." \
    "- AVISO: o gerador g2 mudou arquivos na base (BASE), que ja estava suja. O diff esta em base-mudou.diff. Limpe a base a mao." > "$OUT/base-confere.esperado"
compara base-confere "$OUT/base-confere.txt" "$OUT/base-confere.esperado" || falhas=$((falhas + 1))
# M198, M210: alvo_aviso pula um aviso sem texto, e uma linha vazia em desistidos nao tira aviso nenhum
casos=$((casos + 1))
av=$OUT/alvo-vazio; rm -rf "$av"; mkdir -p "$av"
printf '{"warnings": [{"message": ""}, {"message": "  "}, {"message": "texture format 0 at image 0x11f9ba080"}]}' > "$av/scan.json"
printf '\n\n' > "$av/desistidos.txt"
{   bash -c '. "$1/lib/jogar.sh" 2>/dev/null; DESISTIDOS=$2/desistidos.txt alvo_aviso "$2/scan.json"' _ "$HERE" "$av"
    printf 'texture format 0 at image\n' >> "$av/desistidos.txt"
    echo "[$(bash -c '. "$1/lib/jogar.sh" 2>/dev/null; DESISTIDOS=$2/desistidos.txt alvo_aviso "$2/scan.json"' _ "$HERE" "$av")]"; } > "$OUT/alvo-vazio.txt" 2>&1
printf '%s\n' "texture format 0 at image" "[]" > "$OUT/alvo-vazio.esperado"
compara alvo-vazio "$OUT/alvo-vazio.txt" "$OUT/alvo-vazio.esperado" || falhas=$((falhas + 1))
# M149, M217: o limite de tempo do gerador inteiro (SNX_GERADOR_LIMITE) corta um modelo que nao responde
if [ -d "$T/rodada-blocos" ]; then
    casos=$((casos + 1))
    gl=$OUT/gl; rm -rf "$gl"; mkdir -p "$gl/bin" "$gl/w/run"; cp -R "$T/rodada-blocos/src" "$gl/w/src"; git -C "$gl/w" init -q
    cp "$T/rodada-blocos/scan.json" "$T/rodada-blocos/analysis.json" "$gl/w/run/"
    printf '#!/bin/sh\nexec sleep 30\n' > "$gl/bin/opencode"; chmod +x "$gl/bin/opencode"
    t0=$(date +%s)
    PATH=$gl/bin:$PATH SNX_GERADOR_LIMITE=2 SNX_OC_MODEL=teste/x python3 -I -B "$HERE/gen_patch.py" teste/x "$gl/w/run" "$gl/w" src/nx/ring.c > /dev/null 2>&1
    { cat "$gl/w/run/patch-reply.md"; [ $(( $(date +%s) - t0 )) -lt 10 ] && echo "cortou antes de 10 s"; } > "$OUT/limite.txt" 2>&1
    printf '%s\n' "no answer: the generator time limit of 2 s (SNX_GERADOR_LIMITE)" "cortou antes de 10 s" > "$OUT/limite.esperado"
    compara limite-gerador "$OUT/limite.txt" "$OUT/limite.esperado" || falhas=$((falhas + 1))
fi
# M153, M160: um passo da feature com blocos que nao aplicam chama o mesmo modelo de novo (_call_again) sem o
# UnboundLocalError do oc de 2026-11-05 (um "import oc" dentro da funcao tornava o oc local)
if [ -d "$T/rodada-blocos" ]; then
    casos=$((casos + 1))
    sd=$OUT/sd; rm -rf "$sd"; mkdir -p "$sd/bin" "$sd/w/run"; cp -R "$T/rodada-blocos/src" "$sd/w/src"; git -C "$sd/w" init -q
    cp "$T/rodada-blocos/scan.json" "$T/rodada-blocos/analysis.json" "$sd/w/run/"; echo "passo 1: x" > "$sd/w/run/feature-passo.txt"
    printf '#!/bin/sh\necho x >> "$CHAMADAS"\nprintf "FILE: src/nx/ring.c\\n<<<<<<< OLD\\nnot in the file\\n=======\\nint y;\\n>>>>>>> NEW\\n"\n' > "$sd/bin/opencode"
    chmod +x "$sd/bin/opencode"
    PATH=$sd/bin:$PATH CHAMADAS=$sd/ch SNX_GERADOR_LIMITE=60 SNX_OC_MODEL=opencode/x SNX_PASSO=$sd/w/run/feature-passo.txt \
        python3 -I -B "$HERE/gen_patch.py" opencode/x "$sd/w/run" "$sd/w" src/nx/ring.c > "$sd/out.txt" 2>&1
    echo "chamadas=$(wc -l < "$sd/ch" | tr -d ' ') traceback=$(grep -c Traceback "$sd/out.txt")" > "$OUT/passo-sem-diff.txt"
    echo "chamadas=2 traceback=0" > "$OUT/passo-sem-diff.esperado"
    compara passo-sem-diff "$OUT/passo-sem-diff.txt" "$OUT/passo-sem-diff.esperado" || falhas=$((falhas + 1))
fi
# gen_patch._best_hit: de duas definicoes do mesmo nome, a do arquivo que o modelo recebeu, depois a da mesma pasta
# (2026-11-05: o bar_room do menu, src/gui, no lugar do da GPU, src/nx/gpu/vk/cmd.c)
if [ -f "$HERE/gen_patch.py" ]; then
    casos=$((casos + 1))
    python3 -I - "$HERE/gen_patch.py" > "$OUT/best-hit.txt" 2>&1 <<'PY'
import os, sys
src = open(sys.argv[1]).read()
g = {"os": os, "given": [("src/nx/gpu/vk/cmd.c", 265, 316)]}
exec(src[src.index("def _best_hit"):src.index("def _code_it_asks_for")], g)
h = ["src/gui/main.c:3048:static int bar_room(const App* app) {", "src/nx/gpu/vk/cmd.c:225:static int bar_room(void) {"]
print("arquivo recebido:", g["_best_hit"](h).split(":")[0])
g["given"][:] = [("src/nx/gpu/vk/memory.c", 1, 9)]
print("mesma pasta:", g["_best_hit"](h).split(":")[0])
g["given"][:] = [("src/nx/hle/svc/svc_mem.c", 1, 9)]
print("nenhum:", g["_best_hit"](h).split(":")[0], g["_best_hit"]([]))
PY
    printf '%s\n' "arquivo recebido: src/nx/gpu/vk/cmd.c" "mesma pasta: src/nx/gpu/vk/cmd.c" "nenhum: src/gui/main.c None" > "$OUT/best-hit.esperado"
    compara best-hit "$OUT/best-hit.txt" "$OUT/best-hit.esperado" || falhas=$((falhas + 1))
fi
# o receptor do log por HTTP (logsink.py): token, nomes, offsets, 409 com X-Size, corpo curto, e a saida sem o pid
if [ -f "$HOME/snx-lab/iphone/logsink_test.py" ]; then
    casos=$((casos + 1))
    /usr/bin/python3 -I "$HOME/snx-lab/iphone/logsink_test.py" > "$OUT/logsink.txt" 2>&1
    printf '%s\n' "logsink_test: OK" > "$OUT/logsink.esperado"
    compara logsink "$OUT/logsink.txt" "$OUT/logsink.esperado" || falhas=$((falhas + 1))
fi
# o terceiro canal do log (probes/_logsink-ios.patch): com o afcclient e o devicectl falhando, o phone_get usa a copia
# HTTP desta run e escreve canal.txt, e recusa uma copia mais velha que o .inicio da run
if [ -f "$HOME/snx-lab/iphone/common.sh" ] && [ -f "$HOME/snx-lab/iphone/logsink.py" ]; then
    casos=$((casos + 1))
    sk=$OUT/sink; mkdir -p "$sk/bin" "$sk/run" "$sk/copias"
    for b in afcclient xcrun idevice_id; do printf '#!/bin/sh\nexit 1\n' > "$sk/bin/$b"; chmod +x "$sk/bin/$b"; done
    {   PATH="$sk/bin:$PATH" bash -c '
            . "$HOME/snx-lab/iphone/common.sh" >/dev/null 2>&1
            SINK=$1/copias; r=Library/scarletnx/state/recompiled/title-id-A/title-id-A.log
            sleep() { :; }
            limite() { return 1; }; env() { return 1; }; afcclient() { return 1; }; xcrun() { return 1; }
            : > "$1/run/.inicio"; touch -t 202601010000 "$1/run/.inicio"
            printf "[   1.00] this run\n" > "$SINK/title-id-A.log"
            phone_get "$r" "$1/run/game.log" && echo "nova: $(cat "$1/run/game.log")"; cat "$1/run/canal.txt" | cut -c10-
            echo "hora: $([ "$(phone_mtime "$r")" = "$(stat -f %m "$SINK/title-id-A.log")" ] && echo da copia)"
            touch -t 202501010000 "$SINK/title-id-A.log"; rm -f "$1/run/game.log"
            phone_get "$r" "$1/run/game.log" || echo "velha: recusada"
            phone_get Library/outro.txt "$1/run/x.txt" || echo "outro arquivo: sem copia"' _ "$sk"
    } > "$OUT/sink.txt" 2>/dev/null
    printf '%s\n' "nova: [   1.00] this run" "log: from the HTTP copy (title-id-A.log)" "hora: da copia" \
        "velha: recusada" "outro arquivo: sem copia" > "$OUT/sink.esperado"
    compara sink "$OUT/sink.txt" "$OUT/sink.esperado" || falhas=$((falhas + 1))
fi
# M112: um critico sem memoria para o modelo local vai para o Opus, o segundo critico sem memoria fica de fora, e o modo
# programa do critic.py (que testa o modelo que ele nomeia) espera sem limite e nunca troca o modelo
if [ -f "$HERE/critic.py" ]; then
    casos=$((casos + 1))
    python3 -I - "$HERE" 2>/dev/null > "$OUT/criticos.txt" <<'PY'
import sys; sys.path.insert(0, sys.argv[1])
import memoria_mac as mm, oc
calls = []
mm.log = lambda *a: None; mm.na_tela = lambda *a: None
oc.ask_claude = lambda p, models, **k: (calls.append(models[0]) or '{"contradictions": [{"item": "step 1", "line": "L1", "why": "x"}], "values_agree_with_log": true, "values_reason": "r", "changed_code_runs": true, "runs_reason": "r"}', models[0])
oc.ask = lambda p, models, **k: (None, None)   # no opencode model answers: Opus reads
import critic
mm.espera = lambda name, max_janelas=None: False if max_janelas else True
plan = {"hypothesis": "h", "steps": ["s"], "verify": "v"}
kept, each = critic.critique_all(["big:35b", "other:26b"], plan, {"L1": "a line"})
print("plano: leram", list(each), "opus", calls, "contradicoes", len(kept))
votes = critic.critique_patch(["big:35b", "other:26b"], "v", "diff", "code", {"L1": "x"})
print("patch: votaram", list(votes), "opus", len(calls))
seen = []
mm.espera = lambda name, max_janelas=None: seen.append(max_janelas) or True
critic.ask = lambda *a: {"contradictions": []}
critic.critique_all(["big:35b"], plan, {"L1": "a"}, fallback=False)
print("modo programa: limite", seen)
# oc.ask_fora: the opencode models first, with no log line in the text, and Opus only when none answers
sent, claude = [], []
oc.ask = lambda p, models, **k: (sent.append((models[0], p)) or ("ok" if models[0] == oc.FREE[1] else None), None)
oc.ask_claude = lambda p, models, **k: (claude.append(1) or "opus", models[0])
oc._ONLINE_FALHOU = False   # the critics above asked online_primeiro, and its stubs left the mark of "all failed"
t, who = oc.ask_fora("question\n[  64.80] memory: a log line\nend")
print("fora: respondeu", who == oc.FREE[1], "tentou", len(sent), "opus", len(claude), "log vai", all("64.80" in p for _, p in sent))
import os; os.environ["SNX_FILTRA_JOGO"] = "1"; sent.clear(); oc._ONLINE_FALHOU = False
oc.ask_fora("question\n[  64.80] memory: a log line\nend")
print("com SNX_FILTRA_JOGO=1, log fora:", all("64.80" not in p for _, p in sent)); del os.environ["SNX_FILTRA_JOGO"]
# a local model that fails (the Ollama down, a timeout) after the key i or j: opencode, then Opus, and not a lost step
import urllib.request, classify
def caiu(*a, **k):
    raise OSError("connection refused")
urllib.request.urlopen = caiu
mm.espera = lambda name, max_janelas=None: True
got = []
oc.ask_fora = lambda p, **k: (got.append(1) or '{"contradictions": []}', "opencode/x")
print("local caiu: critico", critic.ask_patch("big:35b", "u", True), "analista", classify.ask("big:35b", {}, user="u")[0], "fora", len(got))
PY
    printf '%s\n' "plano: leram ['big:35b'] opus ['claude-sonnet-5-5'] contradicoes 1" "patch: votaram ['big:35b'] opus 2" \
        "modo programa: limite [None]" "fora: respondeu True tentou 2 opus 0 log vai True" "com SNX_FILTRA_JOGO=1, log fora: True" \
        "local caiu: critico {'contradictions': []} analista {\"contradictions\": []} fora 2" > "$OUT/criticos.esperado"
    compara criticos "$OUT/criticos.txt" "$OUT/criticos.esperado" || falhas=$((falhas + 1))
fi
# o que o iOS disse da run (sistema_ios.py): o kill do log do sistema uma vez, o JetsamEvent, o MetricKit, o console
if [ -f "$T/rodada-sistema/esperado.txt" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/sis"; cp -R "$T/rodada-sistema" "$OUT/sis"   # .txt in git: .gitignore takes every *.log
    mv "$OUT/sis/console.txt" "$OUT/sis/console.log"; mv "$OUT/sis/error.txt" "$OUT/sis/error.log"
    SNX_SIMBOLOS=$OUT/sis/simbolos python3 -I "$HERE/sistema_ios.py" "$OUT/sis" > "$OUT/sistema.txt" 2>&1
    compara sistema "$OUT/sistema.txt" "$T/rodada-sistema/esperado.txt" || falhas=$((falhas + 1))
fi
# o testador (write_test.py, M080): uma resposta pronta vira um diff que aplica na wt-main, com o alvo do CMake
if [ -f "$T/rodada-testador/resposta.txt" ] && [ -d "$HOME/snx-lab/wt-main/tests" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/tt"; cp -R "$T/rodada-testador" "$OUT/tt"
    mv "$OUT/tt/patch.txt" "$OUT/tt/patch.diff"   # .gitignore takes every *.diff
    {   SNX_TESTADOR_RESPOSTA=$OUT/tt/resposta.txt python3 -I "$HERE/write_test.py" nenhum "$OUT/tt" "$HOME/snx-lab/wt-main" > /dev/null 2>&1
        echo "saida: $?"
        git -C "$HOME/snx-lab/wt-main" apply --check "$OUT/tt/teste-novo.diff" 2>&1 && echo "aplica: sim"
        cat "$OUT/tt/teste-novo-alvo.txt"
    } > "$OUT/testador.txt" 2>&1
    printf '%s\n' "saida: 0" "aplica: sim" "snx-test-lab-novo" > "$OUT/testador.esperado"
    compara testador "$OUT/testador.txt" "$OUT/testador.esperado" || falhas=$((falhas + 1))
fi
# B2 (plano 2026-11-15, parte B, linha 9): o clang -fsyntax-only compila o teste com as flags do vizinho, na arvore
# falsa tt2. A primeira resposta tem um erro de sintaxe, e a segunda resposta recebe o texto do erro. Sem o
# compile_commands.json, uma linha diz que a checagem nao roda
if [ -f "$T/rodada-testador/resposta.txt" ] && command -v clang > /dev/null; then
    casos=$((casos + 1))
    rm -rf "$OUT/tt2"; mkdir -p "$OUT/tt2/run" "$OUT/tt2/tree/tests" "$OUT/tt2/tree/build/macos"
    cp "$T/rodada-testador/plano.json" "$OUT/tt2/run/"; cp "$T/rodada-testador/patch.txt" "$OUT/tt2/run/patch.diff"
    printf '// mem.c\nint main(void) { return 0; }\n' > "$OUT/tt2/tree/tests/vizinho.c"
    printf 'add_executable(snx-test-vizinho vizinho.c)\nadd_test(NAME vizinho COMMAND snx-test-vizinho)\n' > "$OUT/tt2/tree/tests/CMakeLists.txt"
    printf '[{"directory": "%s", "file": "%s", "command": "clang -std=c99 -Wall -Werror -o x.o -c %s"}]\n' "$OUT/tt2/tree/build/macos" \
        "$OUT/tt2/tree/tests/vizinho.c" "$OUT/tt2/tree/tests/vizinho.c" > "$OUT/tt2/tree/build/macos/compile_commands.json"
    sed 's/return 0; }/return 0 }/' "$T/rodada-testador/resposta.txt" > "$OUT/tt2/ruim.txt"
    wt2() { SNX_TESTADOR_RESPOSTA=$1 python3 -I "$HERE/write_test.py" nenhum "$OUT/tt2/run" "$OUT/tt2/tree" 2>&1; echo "saida: $?"; }
    {   echo "== erro, depois a resposta boa"; wt2 "$OUT/tt2/ruim.txt:$T/rodada-testador/resposta.txt" | sed 's/ (vizinho.*//'
        ls "$OUT/tt2/run" | grep -c '^teste-novo-reply-'
        grep -c "tests/lab_novo.c:2:.*error:" "$OUT/tt2/run/teste-novo-pedido-compila.md"
        rm -f "$OUT/tt2/run/teste-novo"*
        echo "== erro duas vezes"; wt2 "$OUT/tt2/ruim.txt"
        echo "== sem compile_commands.json"; rm "$OUT/tt2/tree/build/macos/compile_commands.json"
        wt2 "$OUT/tt2/ruim.txt" | sed -e "s#$OUT/tt2/tree#TREE#" -e 's/ (vizinho.*//'
    } > "$OUT/testador-compila.txt"
    printf '%s\n' "== erro, depois a resposta boa" "teste novo: tests/lab_novo.c" "saida: 0" 2 1 \
        "== erro duas vezes" "write_test.py: the test does not compile after one more answer (teste-novo-compila.txt)" "saida: 1" \
        "== sem compile_commands.json" "write_test.py: no TREE/build/macos/compile_commands.json, the compile check of the test is skipped" \
        "teste novo: tests/lab_novo.c" "saida: 0" > "$OUT/testador-compila.esperado"
    compara testador-compila "$OUT/testador-compila.txt" "$OUT/testador-compila.esperado" || falhas=$((falhas + 1))
fi
# a memoria dos rings e das imagens (memoria.py): o uso da memoria do VMA e cada ring que cresceu nos ultimos 30 s
if [ -f "$T/rodada-memoria-rings/esperado.txt" ]; then
    casos=$((casos + 1))
    cp "$T/rodada-memoria-rings/jogo.txt" "$OUT/rings.log"   # .txt in git: .gitignore takes every *.log
    python3 -I "$HERE/memoria.py" "$OUT/rings.log" > "$OUT/rings.txt" 2>&1
    compara memoria-rings "$OUT/rings.txt" "$T/rodada-memoria-rings/esperado.txt" || falhas=$((falhas + 1))
fi
# o revisor (validate_step.py): as lentes rodam juntas, e os problemas de todas entram num veredito so. Um oc falso
# responde no lugar dos modelos. Desde 2026-11-15 o nivel 1 e o dos modelos online (antes o 2), e o nivel 2 o do modelo
# local. O modelo que escreveu o patch (online-usados.txt) nao revisa: sem outro modelo online, nenhum revisor responde
if [ -f "$T/rodada-revisor/esperado.txt" ]; then
    casos=$((casos + 1))
    rm -rf "$OUT/rv"; cp -R "$T/rodada-revisor" "$OUT/rv"
    cp "$HERE/validate_step.py" "$HERE/memoria_mac.py" "$OUT/rv/"
    mv "$OUT/rv/run/patch.txt" "$OUT/rv/run/patch.diff"   # .gitignore takes every *.diff
    rv() { SNX_FILA=$OUT/rv/fila SNX_RECUSAS=$OUT/rv/recusas.txt python3 -I "$OUT/rv/validate_step.py" "$1" "$OUT/rv/run" "$OUT/rv/src" 2> /dev/null; echo "saida: $?"; }
    {   printf 'plan nivel 1: '; SNX_NIVEL=1 rv plan
        printf 'patch nivel 1: '; SNX_NIVEL=1 rv patch
        printf 'patch geral com problema: '; MOCK_GERAL="PROBLEM: wrong place" SNX_NIVEL=1 rv patch
        printf 'plan so a pergunta geral: '; SNX_NIVEL=1 SNX_LENTES=geral rv plan
        echo x/fake > "$OUT/rv/run/online-usados.txt"
        printf 'patch do proprio revisor: '; SNX_NIVEL=1 SNX_LENTES=geral rv patch
        # nivel 2 (2026-11-15): o gen_patch.py grava tambem o gerador local no online-usados.txt, e o revisor local pula ele
        echo loc-a >> "$OUT/rv/run/online-usados.txt"
        printf 'patch local de outro modelo: '; SNX_MEM_GATE=0 SNX_REVISOR_LOCAL=loc-b SNX_REVISOR_LOCAL_ALT=loc-a SNX_NIVEL=2 SNX_LENTES=geral rv patch
        printf 'patch do proprio revisor local: '; SNX_MEM_GATE=0 SNX_REVISOR_LOCAL=loc-a SNX_REVISOR_LOCAL_ALT=loc-b SNX_NIVEL=2 SNX_LENTES=geral rv patch
    } > "$OUT/revisor.txt" 2>&1
    compara revisor "$OUT/revisor.txt" "$T/rodada-revisor/esperado.txt" || falhas=$((falhas + 1))
fi
# melhorias-trava: o tipo de cada falha de aplica_melhoria.py, que decide quando o melhorias-todas.sh para (linhas reais)
casos=$((casos + 1))
(   eval "$(awk '/^tipo_falha\(\) *\{/,/^}/' "$HERE/melhorias-todas.sh")"
    while IFS= read -r l; do echo "$(tipo_falha "$l") | $l"; done << 'LINHAS'
aplica_melhoria: M280 feita pelo pipeline, commit 07c7334 (oc.py)
aplica_melhoria: M140: desfeito, testa-pipeline: testa-pipeline: 2 de 32 caso(s) com diferenca
aplica_melhoria: M275: desfeito, testa-pipeline: mudou o esperado de casos fora de esperados: x.esperado.txt
aplica_melhoria: M277: desfeito, revisao: PROBLEM: check_compile.py:13 reads SNX_SRC
aplica_melhoria: M279: descartada pelo modelo, Tirar a contagem quebra o memoria.py
aplica_melhoria: M281: sem patch, o modelo apontou outro lugar que nao existe aqui: MELHORIAS.md
aplica_melhoria: M275: sem patch, o lugar certo (base_main.sh) tem mudancas sem commit
aplica_melhoria: M200: sem patch, Command '['claude', '-p']' timed out after 600 seconds
aplica_melhoria: M201: desfeito, o patch muda arquivos fora da entrada (a.sh)
aplica_melhoria: M202: o commit falhou (index.lock exists), desfeito
aplica_melhoria: M203: sem patch, o juiz so muda pelo Claude (o patch veio de opencode/x)
aplica_melhoria: M204: desfeito, os casos do commit base falham: a
LINHAS
) > "$OUT/melhorias-trava.txt" 2>&1
compara melhorias-trava "$OUT/melhorias-trava.txt" "$T/melhorias-trava.esperado.txt" || falhas=$((falhas + 1))
# o plano da sessao automatica, parte C, item 2 (C4, 2026-11-15): com o SNX_MELHORIA_ATE no passado, o melhorias-todas.sh
# aplica 0 entradas, e nao sobe o Ollama. A copia do script roda numa pasta de rascunho, e o log fica la
casos=$((casos + 1))
rm -rf "$OUT/pz"; mkdir -p "$OUT/pz"; cp "$HERE/melhorias-todas.sh" "$OUT/pz/"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a" "  - arquivo: plan.py" > "$OUT/pz/MELHORIAS.md"; cp "$OUT/pz/MELHORIAS.md" "$OUT/pz/antes.md"
{   SNX_MELHORIA_ATE=$(( $(date +%s) - 1 )) "$OUT/pz/melhorias-todas.sh" --lista "$OUT/pz/MELHORIAS.md" 3 | sed 's/^[0-9:]* //'
    echo "saida: ${PIPESTATUS[0]}, a lista igual: $(cmp -s "$OUT/pz/MELHORIAS.md" "$OUT/pz/antes.md" && echo sim || echo nao)"
} > "$OUT/prazo.txt" 2>&1
printf '%s\n' "fim: 0 entrada(s), o prazo SNX_MELHORIA_ATE ja passou" "saida: 0, a lista igual: sim" > "$OUT/prazo.esperado"
compara prazo "$OUT/prazo.txt" "$OUT/prazo.esperado" || falhas=$((falhas + 1))
# o plano da sessao automatica, parte C, item 11 (C5, 2026-11-15): o melhorias.py confere cada entrada nova por script.
# Um arquivo que nao existe, ou um nome entre crases que nao esta nos arquivos, da prioridade baixa e a linha triagem:
casos=$((casos + 1))
python3 -I - "$HERE" > "$OUT/triagem.txt" 2>&1 <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import melhorias
melhorias.run = "/x/2026-11-15_000000"
for arq, mud in (("nao_ha.py", "x"), ("plan.py", "mudar a `funcao_que_nao_existe`"), ("plan.py", "mudar a `hang_places`")):
    b = melhorias.render(900, melhorias.entry("k", "a ideia", arq, "e", mud, "regra"))
    print(arq, [l for l in b.split("\n") if l.startswith(("  - prioridade", "  - triagem"))])
PY
printf '%s\n' "nao_ha.py ['  - prioridade: 2', '  - triagem: nao_ha.py nao existe']" \
    "plan.py ['  - prioridade: 2', '  - triagem: \`funcao_que_nao_existe\` nao esta em plan.py']" "plan.py []" > "$OUT/triagem.esperado"
compara triagem "$OUT/triagem.txt" "$OUT/triagem.esperado" || falhas=$((falhas + 1))
# o alvo de cada passada (Switch 2 no iOS, revisao EGM 2026-11-06): lib/config.sh num HOME e num HERE de mentira, com o
# common.sh de verdade. Confere as pastas, a trava, a base, a branch e os 240 s do Switch 2 no iOS, que o iPhone do
# Switch 1 nao mudou, e o limite do phone_put para um arquivo de 434 MB
FH=$OUT/home FHERE=$OUT/logcls
mkdir -p "$FH/snx-lab/wt-iphone/build/macos" "$FHERE/testes"
ln -s "$HOME/snx-lab/iphone" "$FH/snx-lab/iphone"
: > "$FH/snx-lab/wt-iphone/build/macos/scarletnx"; chmod +x "$FH/snx-lab/wt-iphone/build/macos/scarletnx"
ln -s "$HERE/lib" "$FHERE/lib"; ln -s "$HERE/pesado.sh" "$FHERE/pesado.sh"
alvo() {   # alvo TARGET SNX_SW2: as variaveis que lib/config.sh da a esse alvo
    ( export HOME=$FH TARGET=$1 SNX_SW2=$2; unset SNX_COMMIT_BRANCH SNX_COMMIT_WT SNX_IOS_SECS SRC PACKS
      HERE=$FHERE; . "$FHERE/lib/config.sh" > /dev/null 2>&1
      for v in RODADAS TESTE ACUM SRC MEU_LOCK ACEITOS_BRANCH ACEITOS_WT PROBES_BASE SNX_GENCHECK LAB_HOME; do
          printf '%s %s=%s\n' "$1/$2" "$v" "$(eval "printf '%s' \"\${$v:-}\"" | sed "s#$FH#~#; s#$FHERE#.#")"
      done
      printf '%s secs=%s alvo=%s\n' "$1/$2" "$(secs_do_teste /nenhum)" "$(alvo_nome)" )
}
{ alvo ios 1; alvo ios 0; alvo macos 1
  n=454557696   # 434 MB
  echo "phone_put limite para 434 MB: $((30 + n / 524288)) s ($(grep -c 't=$((30 + n / 524288))' "$HOME/snx-lab/iphone/common.sh") no common.sh)"
} > "$OUT/alvos.txt" 2>&1
compara alvos "$OUT/alvos.txt" "$T/alvos.esperado.txt" || falhas=$((falhas + 1))
# o desenho de uma issue (feature.py desenho-issue, plano issues-option.md revisao 4, fase 2), sem modelo: as respostas
# vem de uma pasta (1.txt, 2.txt, ...). NENHUM sai com 3, o JSON decisao com 5, uma linha de chave com 6, e o caso ok
# faz o desenho de 2 passos, as 3 revisoes e o desenho de novo
if [ -d "$T/rodada-issue" ]; then
    casos=$((casos + 1))
    for c in nenhum decisao ok chave; do
        I=$OUT/id-$c; rm -rf "$I"; mkdir -p "$I/run"
        cp "$HERE/feature.py" "$HERE/oc.py" "$HERE/seguro.py" "$HERE/regras.py" "$HERE/memoria.py" "$I/"
        md=$T/rodada-issue/issue.md; [ -f "$T/rodada-issue/$c/issue.md" ] && md=$T/rodada-issue/$c/issue.md
        echo "== $c"
        SNX_FEATURE_RESPOSTA=$T/rodada-issue/$c python3 -I -B "$I/feature.py" desenho-issue 901 "$md" "$I/run" "$T/rodada-blocos" 2> /dev/null
        echo "saida: $?"
        [ -f "$I/run/feature-fim.txt" ] && echo "fim: $(cat "$I/run/feature-fim.txt")"
        if [ -f "$I/features/estado/i901.md" ]; then
            sed -E 's/^- [0-9-]+ [0-9:]+ /- DATA /' "$I/features/estado/i901.md"
            grep '^## ' "$I/features/estado/i901-revisao.md"
        fi
    done > "$OUT/issue-desenho.txt" 2>&1
    compara issue-desenho "$OUT/issue-desenho.txt" "$T/issue-desenho.esperado.txt" || falhas=$((falhas + 1))
fi
# o commit de uma issue (issue_commit.sh, fase 3) num repositorio de rascunho: ACEITO no macos e FALHOU no ios dao um
# commit na branch issue-901-<data>, com " (partial)" no assunto e "Verified on: macOS" no corpo. GIT_CONFIG_GLOBAL=
# /dev/null: o gpgsign = true global nao pede o 1Password
casos=$((casos + 1))
IC=$OUT/ic; rm -rf "$IC"; mkdir -p "$IC/here/features/estado" "$IC/home" "$IC/repo/src/nx" "$IC/ri/macos" "$IC/ri/ios"
cp "$HERE/issue_commit.sh" "$HERE/commit_patch.py" "$IC/here/"
printf 'int ring_count(void)\n{\n    return 4;\n}\n' > "$IC/repo/src/nx/ring.c"
{   export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    git -C "$IC/repo" init -q -b main && git -C "$IC/repo" add -A && git -C "$IC/repo" commit -q -m base
    printf '# Issue #901: Make ring_count follow ring_size\n\n- categoria: ISSUE\n\n## desenho\n\nSTEP 1: one slot count\nfile: src/nx/ring.c\n\nSTEP 2: ring_count from ring_size\nfile: src/nx/ring.c\n\n## historico\n' > "$IC/here/features/estado/i901.md"
    printf '# #901: The ring count does not follow the ring size\n\nbody\n' > "$IC/ri/issue.md"
    printf -- '--- a/src/nx/ring.c\n+++ b/src/nx/ring.c\n@@ -2,3 +2,3 @@\n {\n-    return 4;\n+    return 2 * 2;\n }\n' > "$IC/ri/macos/patch.diff"
    echo "ACEITO APROVA: ok (m)" > "$IC/ri/macos/resultado.txt"; echo "$IC/repo" > "$IC/ri/macos/src.txt"
    echo "FALHOU FALHOU (o build falhou)" > "$IC/ri/ios/resultado.txt"
    HOME=$IC/home bash "$IC/here/issue_commit.sh" 901 "$IC/ri" | sed -E 's/COMMIT [0-9a-f]+ /COMMIT SHA /'
    git -C "$IC/repo" branch --list 'issue-901-*' --format='%(refname:short)' | sed -E 's/[0-9]{8}-[0-9]{4}$/DATA/'
    git -C "$IC/home/snx-lab/wt-issues"/issue-901-* log -1 --format=%B
    echo "== sem ACEITO"; echo "FALHOU x" > "$IC/ri/macos/resultado.txt"; HOME=$IC/home bash "$IC/here/issue_commit.sh" 901 "$IC/ri"
    unset GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
} > "$OUT/issue-commit.txt" 2>&1
compara issue-commit "$OUT/issue-commit.txt" "$T/issue-commit.esperado.txt" || falhas=$((falhas + 1))
# o resultado de uma plataforma (issue_resultado de etapas/issue.sh, R5), sem jogo: arquivos falsos de teste.txt,
# jogo.txt e lab-build-falhou, e um review_patch.py falso que responde pela variavel FAKE
casos=$((casos + 1))
IE=$OUT/ie; rm -rf "$IE"; mkdir -p "$IE/here"
printf '#!/usr/bin/env python3\nimport os, sys\nv, rc = os.environ["FAKE"].split("|")\nprint(v)\nsys.exit(int(rc))\n' > "$IE/here/review_patch.py"
(   eval "$(awk '/^issue_resultado\(\) *\{/,/^}/' "$HERE/etapas/issue.sh")"
    HERE=$IE/here SNX_ISSUE_RUN=$IE
    caso() {   # caso NOME TESTE JOGO FAKE [lab|semlog]
        local r=$IE/$1; mkdir -p "$r"
        [ -n "$2" ] && echo "$2" > "$r/teste.txt"; [ -n "$3" ] && echo "$3" > "$r/jogo.txt"
        [ "${5:-}" = lab ] && : > "$r/lab-build-falhou"; [ "${5:-}" = semlog ] && : > "$r/jogo-sem-log"
        FAKE=$4 issue_resultado "$r" /nenhum; echo "$1: $(cat "$r/resultado.txt")"
    }
    caso lab "FALHOU (o build falhou)" "" "x|0" lab
    caso sem-log "PASSOU (ctest)" "" "x|0" semlog
    caso build "FALHOU (o build falhou)" "" "x|0"
    caso piorou "PASSOU (ctest)" "PIOROU: uma falha nova" "x|0"
    caso mudou-outra "PASSOU (ctest)" "MUDOU: outra falha" "x|0"
    caso igual "PASSOU (ctest)" "IGUAL: a mesma falha" "APROVA: ok (m)|0"
    caso melhorou-recusa "PASSOU (ctest)" "MELHOROU: x" "RECUSA: a linha + x (m; 1 de 1 recusaram)|1"
    caso mais-tarde "PASSOU (ctest)" "MUDOU: a mesma falha bem mais tarde (1 s contra 2 s): x" "SEM REVISAO: nenhum modelo do opencode respondeu|2"
    caso sensivel "PASSOU (ctest)" "IGUAL: a mesma falha" "SENSIVEL: a line in the format of a key file|3"
    caso traceback "PASSOU (ctest)" "IGUAL: a mesma falha" "Traceback|1"
) > "$OUT/issue-etapa.txt" 2>&1
compara issue-etapa "$OUT/issue-etapa.txt" "$T/issue-etapa.esperado.txt" || falhas=$((falhas + 1))
# a opcao "Issues abertas" (plano issues-option.md revisao 4, fase 1): o --teste de cada script, com caches falsos numa
# pasta temporaria (SNX_ISSUES_DIR), sem gh e sem modelo
for t in issues:issues.py issues-plataforma:issues_plataforma.py seguro:seguro.py; do
    casos=$((casos + 1))
    SNX_ISSUES_DIR=$OUT/issues-dir python3 -I -B "$HERE/${t#*:}" --teste > "$OUT/${t%%:*}.txt" 2>&1
    printf '%s: teste OK\n' "${t#*:}" > "$OUT/${t%%:*}.esperado"
    compara "${t%%:*}" "$OUT/${t%%:*}.txt" "$OUT/${t%%:*}.esperado" || falhas=$((falhas + 1))
done
# plano explora-60fps passo 1 (2026-11-13): a ordem falha, aviso, fps, imagem. Um "image differs" e falha fora do
# exploratorio. No exploratorio ele espera o fps (o resumo volta a "no failure logged"), e depois do fps_feito e a imagem
casos=$((casos + 1))
rm -rf "$OUT/ob"; mkdir -p "$OUT/ob/run"
( . "$HERE/lib/jogar.sh" 2>/dev/null; rel() { echo "rel: ${*%% (*}"; }
  RUN=$OUT/ob/run RODADAS=$OUT/ob TARGET=macos AUTO_JOGO=title-id-B DESISTIDOS=""; : > "$RUN/jogo.log"
  dif='{"outcome": "image differs", "signature": "image differs from the reference video", "failure": {"kind": "image"}, "missed": [], "warnings": []}'
  saida() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["outcome"])' "$RUN/scan.json"; }
  printf '%s\n' "$dif" > "$RUN/scan.json"; echo "fora do exploratorio: $(SNX_EXPLORA="" objetivo), $(saida)"
  echo "exploratorio, sem o fps feito: $(SNX_EXPLORA=1 objetivo), $(saida)"
  printf '%s\n' "${dif/\"missed\": []/\"referencia\": {\"cenas\": [{\"capturas\": 20}]}, \"missed\": []}" > "$RUN/scan.json"
  echo "exploratorio, 20 capturas erradas, sem o fps feito: $(SNX_EXPLORA=1 objetivo), $(saida)"
  printf '%s\n' "${dif/\"missed\": []/\"referencia\": {\"cenas\": [{\"capturas\": 19}]}, \"missed\": []}" > "$RUN/scan.json"
  echo "exploratorio, 19 capturas erradas, sem o fps feito: $(SNX_EXPLORA=1 objetivo), $(saida)"
  printf '%s\n' "$dif" > "$RUN/scan.json"; fps_feito "$AUTO_JOGO" "3 rodadas de fps seguidas sem patch aceito"
  echo "exploratorio, com o fps feito: $(SNX_EXPLORA=1 objetivo), $(saida)"
  printf '%s\n' "${dif/\"warnings\": []/\"warnings\": [{\"message\": \"gpu: a warning\"}]}" > "$RUN/scan.json"
  echo "exploratorio, com um aviso: $(SNX_EXPLORA=1 objetivo)"
  printf '{"outcome": "no failure logged", "missed": [], "warnings": []}\n' > "$RUN/scan.json"
  echo "exploratorio, sem falha e com o fps feito: $(SNX_EXPLORA=1 objetivo)"
  # 2026-11-13: the only warning is in desistidos, and DESISTIDOS is not exported yet (etapa 2 runs before historico)
  HERE=$OUT/ob; unset DESISTIDOS; mkdir -p "$HERE/desistidos"; rm -f "$(fps_feito_arq "$AUTO_JOGO")"
  printf 'gpu: a warning\n' > "$HERE/desistidos/$AUTO_JOGO-macos.txt"; printf '[ 0.00] title %s\n' "$AUTO_JOGO" > "$RUN/jogo.log"
  printf '{"outcome": "no failure logged", "missed": [], "warnings": [{"message": "gpu: a warning"}]}\n' > "$RUN/scan.json"
  echo "exploratorio, o aviso em desistidos: $(SNX_EXPLORA=1 objetivo)"
  # 2026-11-18: a imagem antes do fps. Com a imagem feita, o fps. Com os dois feitos, fim. O simulador sem imagem
  printf '%s\n' "$dif" > "$RUN/scan.json"; imagem_feito "$AUTO_JOGO" "sem diferenca"
  echo "exploratorio, a imagem feita: $(SNX_EXPLORA=1 objetivo), $(saida)"
  fps_feito "$AUTO_JOGO" "sem queda"
  echo "exploratorio, a imagem e o fps feitos: $(SNX_EXPLORA=1 objetivo)"
  rm -f "$(imagem_feito_arq "$AUTO_JOGO")" "$(fps_feito_arq "$AUTO_JOGO")"
  printf '{"outcome": "no failure logged", "missed": [], "warnings": []}\n' > "$RUN/scan.json"
  echo "exploratorio, o simulador: $(TARGET=sim SNX_EXPLORA=1 objetivo)"
) > "$OUT/objetivo-ordem.txt" 2>&1
printf '%s\n' "fora do exploratorio: falha, image differs" "exploratorio, sem o fps feito: imagem, image differs" \
    "exploratorio, 20 capturas erradas, sem o fps feito: imagem, image differs" \
    "exploratorio, 19 capturas erradas, sem o fps feito: imagem, image differs" \
    "rel: PROXIMA: o objetivo fps esta feito" "exploratorio, com o fps feito: imagem, image differs" \
    "exploratorio, com um aviso: aviso" "exploratorio, sem falha e com o fps feito: imagem" \
    "exploratorio, o aviso em desistidos: imagem" "rel: PROXIMA: o objetivo imagem esta feito" \
    "exploratorio, a imagem feita: fps, no failure logged" "rel: PROXIMA: o objetivo fps esta feito" \
    "exploratorio, a imagem e o fps feitos: fim" "exploratorio, o simulador: fps" > "$OUT/objetivo-ordem.esperado"
compara objetivo-ordem "$OUT/objetivo-ordem.txt" "$OUT/objetivo-ordem.esperado" || falhas=$((falhas + 1))
# o vigia do modo "Ate o erro" (plano modos-de-teste, 2026-11-18): logs feitos a mao, o que ele imprime e o codigo de saida
casos=$((casos + 1))
rm -rf "$OUT/vg"; mkdir -p "$OUT/vg/desistidos"
( . "$HERE/lib/jogar.sh" 2>/dev/null
  HERE=$OUT/vg TARGET=macos; id=title-id-B
  printf 'gpu: format 7 is unsupported\n' > "$HERE/desistidos/$id-macos.txt"
  caso() {   # caso NOME LINHA: um log com o title ID e LINHA
      printf '[   0.10] title %s\n[   1.00] %s\n' "$id" "$2" > "$OUT/vg/$1.log"
      local r; r=$(vigia_jogo "$OUT/vg/run-$1" "$OUT/vg/$1.log"); echo "$1: rc $? ${r:-nada}"
  }
  caso fatal 'FATAL: svcBreak reason 0x1 at 0x80001234'
  caso aviso 'gpu: shader op 12 is unsupported'
  caso desistido 'gpu: format 7 is unsupported'
  caso limpo 'vi: present 1'
  r=$(vigia_jogo "$OUT/vg/run-sem" "$OUT/vg/nenhum.log"); echo "sem log: rc $? ${r:-nada}"
) > "$OUT/vigia.txt" 2>&1
printf '%s\n' "fatal: rc 1 falha fatal svcBreak reason N at N" "aviso: rc 1 aviso gpu: shader op 12 is unsupported" \
    "desistido: rc 0 nada" "limpo: rc 0 nada" "sem log: rc 0 nada" > "$OUT/vigia.esperado"
compara vigia "$OUT/vigia.txt" "$OUT/vigia.esperado" || falhas=$((falhas + 1))
# a imagem no vigia (plano vigia-fps-imagem, parte A): capturas feitas a mao, a checagem em segundo plano e o problema
# na chamada seguinte. A captura mais nova fica de fora, e sem SHOTS nao ha checagem
casos=$((casos + 1))
rm -rf "$OUT/vi"; mkdir -p "$OUT/vi/referencias/title-id-B"
( . "$HERE/lib/jogar.sh" 2>/dev/null
  L=$HERE HERE=$OUT/vi TARGET=macos SCAN_BIN=$OUT/vi/scan.sh
  cp "$L/imagem.py" "$HERE/imagem.py"
  printf '#!/bin/sh\necho %s\n' "'{\"outcome\": \"no failure logged\", \"title_id\": \"title-id-B\"}'" > "$SCAN_BIN"
  chmod +x "$SCAN_BIN"; : > "$OUT/vi/j.log"
  cenas() {   # cenas PASTA LETRAS: uma captura de 10x10 por letra (c conteudo, b preta), com 1 min de idade
      mkdir -p "$1"; python3 -I - "$1" "$2" <<'PY'
import os, sys, time
for i, c in enumerate(sys.argv[2]):
    p = os.path.join(sys.argv[1], "shot_%04d.ppm" % i)
    px = b"".join(bytes((120, 60, 200) if c == "c" and j % 2 else (0, 0, 0)) for j in range(100))
    open(p, "wb").write(b"P6\n10 10\n255\n" + px)
    os.utime(p, (time.time() - 60, time.time() - 60))
PY
  }
  caso() {    # caso NOME [SHOTS]: duas chamadas do vigia, com a espera da checagem em segundo plano entre elas
      local d=$OUT/vi/run-$1 r n=0
      vigia_jogo "$d" "$OUT/vi/j.log" ${2:+"$2"} > /dev/null
      while [ -e "$d/vigia/imagem.rodando" ] && [ $n -lt 100 ]; do sleep 0.2; n=$((n + 1)); done
      rm -f "$d/vigia/imagem-t"
      r=$(vigia_jogo "$d" "$OUT/vi/j.log" ${2:+"$2"}); echo "$1: rc $? ${r:-nada}"
  }
  cenas "$OUT/vi/run-dez" c$(printf 'b%.0s' 1 2 3 4 5 6 7 8 9 10 11); caso dez "$OUT/vi/run-dez"
  cenas "$OUT/vi/run-nove" c$(printf 'b%.0s' 1 2 3 4 5 6 7 8 9 10); caso nove "$OUT/vi/run-nove"
  cenas "$OUT/vi/run-sem" c$(printf 'b%.0s' 1 2 3 4 5 6 7 8 9 10 11); caso sem
  [ -e "$OUT/vi/run-sem/vigia/imagem-t" ] && echo "sem: checou a imagem"
  # o video de referencia: um referencia.py falso que da "image differs"
  printf '{}\n' > "$HERE/referencias/title-id-B/index.json"
  cat > "$HERE/referencia.py" <<'PY'
import json, sys
d = json.load(open(sys.argv[2])); d["outcome"] = "image differs"; d["failure"] = {"fatal": "image differs: 12 s"}
json.dump(d, open(sys.argv[2], "w"))
PY
  cenas "$OUT/vi/run-ref" cccc; caso ref "$OUT/vi/run-ref"
) > "$OUT/vigia-imagem.txt" 2>&1
printf '%s\n' "dez: rc 1 imagem image wrong: 10 captures in a row almost all black (shot_0001.ppm to shot_0010.ppm, of 11), no failure in the log" \
    "nove: rc 0 nada" "sem: rc 0 nada" "ref: rc 1 imagem image differs: 12 s" > "$OUT/vigia-imagem.esperado"
compara vigia-imagem "$OUT/vigia-imagem.txt" "$OUT/vigia-imagem.esperado" || falhas=$((falhas + 1))
# o juiz de imagem (plano juiz-imagem v2, 2026-11-18): a imagem que o juiz nao julgou nao esta feita (imagem_sem_juiz),
# e a run com o patch que ele nao julgou, contra uma base que ele reprovou, e INVALIDA (veredito.py)
casos=$((casos + 1))
rm -rf "$OUT/jz"; mkdir -p "$OUT/jz"
( . "$HERE/lib/jogar.sh" 2>/dev/null
  j() { printf '%s\n' "$1" > "$OUT/jz/s.json"; echo "$2: [$(imagem_sem_juiz "$OUT/jz/s.json")]"; }
  j '{"outcome": "no failure logged", "referencia": {"juiz": {"rodou": false, "causa": "sem memoria em 2 janelas"}}}' "nao rodou"
  j '{"outcome": "no failure logged", "referencia": {"juiz": {"rodou": true, "sim": 1}}}' "rodou"
  j '{"outcome": "image differs", "referencia": {"juiz": {"rodou": false, "causa": "x"}}}' "falha das miniaturas"
  j '{"outcome": "no failure logged", "referencia": {}}' "sem video de referencia"
  b='{"outcome": "image differs", "signature": "image differs from the reference video", "failure": {"kind": "image", "fatal": "image differs from the reference: the image judge (m) saw a wrong drawing"}, "referencia": {"juiz": {"rodou": true, "sim": 2}}}'
  printf '%s\n' "$b" > "$OUT/jz/scan.json"
  printf '%s\n' '{"outcome": "no failure logged", "referencia": {"juiz": {"rodou": false, "causa": "sem o modelo"}}}' > "$OUT/jz/jogo-com-patch.scan.json"
  HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/jz" falha "" "" "" | grep -m1 INVALIDA
  printf '%s\n' '{"outcome": "no failure logged", "referencia": {"juiz": {"rodou": true, "sim": 0}}}' > "$OUT/jz/jogo-com-patch.scan.json"
  HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/jz" falha "" "" "" | grep -c INVALIDA
) > "$OUT/juiz.txt" 2>&1
printf '%s\n' "nao rodou: [sem memoria em 2 janelas]" "rodou: []" "falha das miniaturas: []" "sem video de referencia: []" \
    "INVALIDA: o juiz de imagem nao julgou a run com o patch: sem o modelo" "0" > "$OUT/juiz.esperado"
compara juiz "$OUT/juiz.txt" "$OUT/juiz.esperado" || falhas=$((falhas + 1))
# os 3 modos (plano modos-de-teste, 2026-11-18): o menu, o tempo da base e os argumentos do jogo no Mac em cada modo
casos=$((casos + 1))
rm -rf "$OUT/md"; mkdir -p "$OUT/md/tools/src/common/cpu/aarch64" "$OUT/md/rod"
printf '#define SNX_ABI 7\n' > "$OUT/md/tools/src/common/cpu/aarch64/cpu.h"
printf '#!/bin/sh\necho "args: $*"\n' > "$OUT/md/rt"; chmod +x "$OUT/md/rt"
( eval "$(awk '/^escolhe_loop\(\) *\{/,/^}/' "$HERE/snx-etapas.sh")"
  . "$HERE/lib/jogar.sh" 2>/dev/null
  RESP=()   # as respostas da pessoa, uma por pergunta
  le() { REPLY=${RESP[0]}; RESP=("${RESP[@]:1}"); }
  menu() { le; ESCOLHA=$REPLY; [ "$ESCOLHA" = 99 ] && ESCOLHA=$(($# - 1)); }
  pergunta() { le; [ "$REPLY" = 99 ] && return 1; return 0; }
  titulo_mais() { :; }; erro() { echo "erro: $*"; }
  for r in "1" "2 10" "2 0 121 abc 5" "2 99 3" "3" "99"; do
      read -ra RESP <<< "$r"; MODO="" MINUTOS="" LOOP="" EXPLORA="" JOGA=""
      escolhe_loop; echo "respostas $r: rc $? MODO=$MODO MINUTOS=$MINUTOS LOOP=$LOOP EXPLORA=$EXPLORA JOGA=$JOGA"
  done
  for m in "" erro minutos manual; do
      echo "SNX_MODO=$m: base 1 '$(SNX_MODO=$m base_modo 1)', base 2 '$(SNX_MODO=$m base_modo 2)', secs $(SNX_MODO=$m SNX_MINUTOS=3 secs_base 60)"
  done
  echo "secs_roteiro: $(secs_roteiro '600f:1,1500f:2' 60 15) $(secs_roteiro '600f:1' 60 15) $(secs_roteiro '20000f:1' 60 15) $(secs_roteiro '1000:1' 60 15)"
  info() { :; }; aviso() { echo "aviso: $*"; }; limite() { shift; "$@"; }
  antes_de_pesar() { :; }; wait_machine_free() { :; }; sem_save() { :; }; is_sw2() { return 1; }
  codigo_velho() { return 1; }   # M1305: o jogo de mentira e do codigo de agora; o caso M1305 testa o carimbo
  HOME=$OUT/md/home DATA=$OUT/md/data TOOLS=$OUT/md/tools RODADAS=$OUT/md/rod L=/nenhum LAB_HOME=/nenhum RUNS_DIR=$OUT/md/home/snx-lab/iphone/runs
  HERE=$OUT/md; mkdir -p "$HERE/roteiros" "$HOME/snx-lab/iphone"; printf 'script=600f:1,1500f:2\ntipo=Ana\n' > "$HERE/roteiros/title-id-B.ini"
  joga() {   # joga MODO_DA_BASE: os argumentos que o runtime recebeu, sem --shot
      local id=title-id-B
      mkdir -p "$DATA/recompiled/$id" "$DATA/state/recompiled/$id"; cp "$OUT/md/rt" "$DATA/recompiled/$id/$id"; : > "$DATA/recompiled/$id/${id}_code.so"
      echo 7 > "$DATA/recompiled/$id/$id.abi"
      # o modo Eu jogo sem a gravacao para com erro (jogar.sh, 2026-11-19): sem game.log, so o rc. O caminho temporario sai
      local rc=0
      SNX_JOGA=1 SNX_BASE_MODO=$1 jogar_mac "$id" 60 "$OUT/md/rt" --fps_limit=15 > "$OUT/md/joga.txt" 2>&1 || rc=$?
      sed "s|$DATA|DATA|g" "$OUT/md/joga.txt"
      [ "$rc" = 0 ] || { echo "rc $rc"; return 0; }
      sed -E 's/ --shot=[^ ]*//' "$JOGO_DIR/game.log"
  }
  echo "== sem modo"; joga ""
  echo "== minutos (3)"; SNX_MODO=minutos joga minutos 2>&1 | sed 's/--seconds=60/--seconds=60 (o secs da base)/'
  echo "== manual"; SNX_MODO=manual joga manual
  echo "== manual, a run do patch sem a gravacao"; SNX_MODO=manual joga ""
  mkdir -p "$DATA/recompiled/title-id-B/tas"; : > "$DATA/recompiled/title-id-B/tas/title-id-B.9.snxtas"
  echo "== manual, a gravacao vazia"; SNX_MODO=manual joga ""
  echo x > "$DATA/recompiled/title-id-B/tas/title-id-B.9.snxtas"
  echo "== manual, a run do patch com a gravacao"; SNX_MODO=manual joga ""
) > "$OUT/modos.txt" 2>&1
cat > "$OUT/modos.esperado" <<'EOF'
respostas 1: rc 0 MODO=erro MINUTOS= LOOP=1 EXPLORA=1 JOGA=1
respostas 2 10: rc 0 MODO=minutos MINUTOS=10 LOOP=1 EXPLORA=1 JOGA=1
erro: Um numero de 1 a 120.
erro: Um numero de 1 a 120.
erro: Um numero de 1 a 120.
respostas 2 0 121 abc 5: rc 0 MODO=minutos MINUTOS=5 LOOP=1 EXPLORA=1 JOGA=1
respostas 2 99 3: rc 0 MODO=manual MINUTOS= LOOP=1 EXPLORA=1 JOGA=1
respostas 3: rc 0 MODO=manual MINUTOS= LOOP=1 EXPLORA=1 JOGA=1
respostas 99: rc 1 MODO= MINUTOS= LOOP= EXPLORA= JOGA=
SNX_MODO=: base 1 '', base 2 '', secs 60
SNX_MODO=erro: base 1 'erro', base 2 'erro', secs 60
SNX_MODO=minutos: base 1 'minutos', base 2 'minutos', secs 180
SNX_MODO=manual: base 1 'manual', base 2 '', secs 60
secs_roteiro: 120 60 900 60
== sem modo
args: --seconds=120 --stats=2 --script=600f:1,1500f:2 --press_len=300 --swkbd_text=Ana --fps_limit=15
== minutos (3)
args: --seconds=60 (o secs da base) --stats=2 --script=600f:1,1500f:2 --press_len=300 --swkbd_text=Ana --fps_limit=15
== manual
args: --stats=2 --input_record=9 --fps_limit=15
== manual, a run do patch sem a gravacao
erro: Modo Eu jogo: sem a gravacao DATA/recompiled/title-id-B/tas/title-id-B.9.snxtas. Jogue a run da base primeiro.
rc 1
== manual, a gravacao vazia
erro: Modo Eu jogo: sem a gravacao DATA/recompiled/title-id-B/tas/title-id-B.9.snxtas. Jogue a run da base primeiro.
rc 1
== manual, a run do patch com a gravacao
args: --seconds=60 --stats=2 --input_replay=9 --fps_limit=15
EOF
compara modos "$OUT/modos.txt" "$OUT/modos.esperado" || falhas=$((falhas + 1))
# plano explora-60fps passo 2 (2026-11-13): os argumentos do jogo no Mac (um runtime falso que escreve os seus), os inis
# que o ios_fps escreve num iPhone falso, e a INVALIDA de uma run com outra resolution
casos=$((casos + 1))
rm -rf "$OUT/fa"; mkdir -p "$OUT/fa/tools/src/common/cpu/aarch64" "$OUT/fa/home/snx-lab/iphone" "$OUT/fa/rod"
printf '#define SNX_ABI 7\n' > "$OUT/fa/tools/src/common/cpu/aarch64/cpu.h"
printf '#!/bin/sh\necho "args: $*"\n' > "$OUT/fa/rt"; chmod +x "$OUT/fa/rt"
( . "$HERE/lib/jogar.sh" 2>/dev/null
  info() { :; }; aviso() { echo "aviso: $*"; }; erro() { echo "erro: $*"; }; limite() { shift; "$@"; }
  antes_de_pesar() { :; }; wait_machine_free() { echo "wait_machine_free"; }
  codigo_velho() { return 1; }   # M1305, como no caso modos
  is_sw2() { case $1 in 04*) return 0 ;; esac; return 1; }
  SW2_ARGS="--resolution=0.25 --docked=0 --shadows=0 --anisotropy=0 --log=2"
  HOME=$OUT/fa/home DATA=$OUT/fa/data TOOLS=$OUT/fa/tools RODADAS=$OUT/fa/rod L=/nenhum LAB_HOME=/nenhum SNX_JOGA="" RUNS_DIR=$OUT/fa/home/snx-lab/iphone/runs
  joga() {   # joga ID ARGS...: os argumentos que o runtime recebeu, sem --seconds e --shot
      local id=$1; shift
      mkdir -p "$DATA/recompiled/$id" "$DATA/state/recompiled/$id"; cp "$OUT/fa/rt" "$DATA/recompiled/$id/$id"; : > "$DATA/recompiled/$id/${id}_code.so"
      echo 7 > "$DATA/recompiled/$id/$id.abi"
      jogar_mac "$id" 60 "$OUT/fa/rt" "$@"; sed -E 's/ --seconds=[0-9]+ --shot=[^ ]*//' "$JOGO_DIR/game.log"
  }
  echo "== Switch 1, fps"; SNX_FPS_ALVO=60 SNX_EXPLORA=1 SNX_SEM_CAPTURAS=1 joga title-id-B --fps_limit=0 --resolution=1
  echo "== Switch 1, aviso"; SNX_FPS_ALVO=60 SNX_EXPLORA=1 joga title-id-B --fps_limit=15
  # 2026-11-16: o Switch 2 com os argumentos do Switch 1, sem o SW2_ARGS, mais memory_fit_mode=1 e log=2
  echo "== Switch 2, fps"; SNX_FPS_ALVO=60 SNX_EXPLORA=1 SNX_SEM_CAPTURAS=1 joga title-id-D --fps_limit=0 --resolution=1
  echo "== Switch 2, aviso"; SNX_FPS_ALVO=60 SNX_EXPLORA=1 joga title-id-D --fps_limit=15
  # o iPhone falso: ini_le e phone_put leem e escrevem em PH
  PH=$OUT/fa/ph
  ini_le() { if [ -f "$PH/$1" ]; then cp "$PH/$1" "$2"; else : > "$2"; fi; }
  phone_put() { mkdir -p "$(dirname "$PH/$2")" && cp "$1" "$PH/$2"; }
  for id in title-id-B title-id-D; do
      rm -rf "$PH"; mkdir -p "$PH/Library/scarletnx/config/recompiled/$id"
      printf '[Graphics]\nresolution=0.25\n[Performance]\nfps_limit=10\n' > "$PH/Library/scarletnx/config/settings.ini"
      printf 'script=1000:1\n[Graphics]\nresolution=0.5\n' > "$PH/Library/scarletnx/config/recompiled/$id/$id.ini"
      ios_fps 30 "$id" 1; echo "== ios_fps 30 $id 1: rc $?"
      for f in Library/scarletnx/config/settings.ini "Library/scarletnx/config/recompiled/$id/$id.ini" "Documents/recompiled/$id/$id.ini"; do
          echo "-- ${f%%/*}/.../${f##*/}"; grep . "$PH/$f"
      done
  done
  echo "copias de antes: $([ -n "$(ls "$HOME/snx-lab/iphone/ini-backups")" ] && echo sim || echo nao)"
) > "$OUT/fps-args.txt" 2>&1
mkdir -p "$OUT/fa/v"
printf '{"outcome": "no failure logged", "seconds": 600}\n' > "$OUT/fa/v/scan.json"; cp "$OUT/fa/v/scan.json" "$OUT/fa/v/jogo-com-patch.scan.json"
: > "$OUT/fa/v/jogo.log"
{   printf '[  14.94] settings: fullscreen=1 (default 0), resolution=0.25 (default 1), fps_limit=30 (default "game")\n' > "$OUT/fa/v/jogo-com-patch.log"
    SNX_RESOLUCAO=1 HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/fa/v" fps "" 30 30
    printf '[  14.94] settings: fullscreen=1 (default 0), ctr_top_resolution=2 (default 1)\n' > "$OUT/fa/v/jogo-com-patch.log"
    SNX_RESOLUCAO=1 HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/fa/v" fps "" 30 30; } >> "$OUT/fps-args.txt" 2>&1
# fps_jogo imagem (plano explora-60fps 1.1, ca6f713): as capturas, 1 por segundo, so no modo imagem
( . "$HERE/lib/jogar.sh" 2>/dev/null
  wait_machine_free() { :; }; antes_de_pesar() { :; }; phone_put() { :; }
  is_sw2() { case $1 in 04*) return 0 ;; esac; return 1; }
  jogar_local() { echo "local $* sem=${SNX_SEM_CAPTURAS:-}"; }
  jogar_com_toques() { echo "toques $* sem=${SNX_SEM_CAPTURAS:-} shot=$SNX_IOS_SHOT_S fps=$SNX_IOS_FPS res=$SNX_IOS_RES"; }
  for TARGET in macos ios; do for id in title-id-B title-id-D; do for m in "" imagem; do
      echo "== $TARGET $id ${m:-fps}"; SNX_FPS_ALVO=60 SNX_JOGA=1 fps_jogo "$id" RAIZ $m
  done; done; done
) >> "$OUT/fps-args.txt" 2>&1
cat > "$OUT/fps-args.esperado" <<'EOF'
== Switch 1, fps
wait_machine_free
args: --stats=2 --fps_limit=60 --vsync=0 --resolution=1
== Switch 1, aviso
args: --stats=2 --fps_limit=15 --shot_every=15
== Switch 2, fps
wait_machine_free
args: --stats=2 --fps_limit=60 --vsync=0 --resolution=1 --memory_fit_mode=1 --log=2
== Switch 2, aviso
args: --stats=2 --fps_limit=15 --memory_fit_mode=1 --log=2 --shot_every=15
== ios_fps 30 title-id-B 1: rc 0
-- Library/.../settings.ini
[Graphics]
[Performance]
fps_limit=30
-- Library/.../title-id-B.ini
script=1000:1
[Graphics]
resolution=1
[Performance]
fps_limit=30
[Graphics]
vsync=0
-- Documents/.../title-id-B.ini
[Performance]
fps_limit=30
[Graphics]
resolution=1
[Graphics]
vsync=0
== ios_fps 30 title-id-D 1: rc 0
-- Library/.../settings.ini
[Graphics]
[Performance]
fps_limit=30
-- Library/.../title-id-D.ini
script=1000:1
[Graphics]
resolution=1
[Performance]
fps_limit=30
[Performance]
memory_fit_mode=1
[Debug]
log=2
[Graphics]
vsync=0
-- Documents/.../title-id-D.ini
[Performance]
fps_limit=30
[Performance]
memory_fit_mode=1
[Debug]
log=2
[Graphics]
resolution=1
[Graphics]
vsync=0
copias de antes: sim
INVALIDA: a run jogo-com-patch.log rodou com resolution=0.25, e o objetivo fps pede 1 (o settings.ini global do iPhone vence o ini do jogo)
IGUAL: 30 fps para 30 fps (menos de 5%)
== macos title-id-B fps
local title-id-B 600 RAIZ --fps_limit=0 --resolution=1 sem=1
== macos title-id-B imagem
local title-id-B 600 RAIZ --fps_limit=0 --resolution=1 --shot_every=60 sem=
== macos title-id-D fps
local title-id-D 600 RAIZ --fps_limit=0 --resolution=1 sem=1
== macos title-id-D imagem
local title-id-D 600 RAIZ --fps_limit=0 --resolution=1 --shot_every=60 sem=
== ios title-id-B fps
toques title-id-B 600 sem=1 shot=10 fps=60 res=1
== ios title-id-B imagem
toques title-id-B 600 sem= shot=1 fps=60 res=1
== ios title-id-D fps
toques title-id-D 600 sem=1 shot=10 fps=60 res=1
== ios title-id-D imagem
toques title-id-D 600 sem= shot=1 fps=60 res=1
EOF
compara fps-args "$OUT/fps-args.txt" "$OUT/fps-args.esperado" || falhas=$((falhas + 1))
# plano explora-60fps passo 3 (2026-11-13): as quedas da probe _frame-time (uma linha por janela de 1 s). Uma parada de
# 3 s depois dos 60 s sao 3 quedas, uma janela lenta antes dos 60 s fica de fora, e um log sem a probe nao mede nada
casos=$((casos + 1))
ftl() {   # ftl SEGUNDO JANELA_MS FRAMES LENTO_MS: uma linha da probe
    printf '[ %6.2f] probe: frame-time %s ms (present 9, the game had the buffer 1.0 ms): GPU thread cpu 1.0 ms, idle 1.0 ms, waits for the GPU: recycle 0.0, finish 0.0, submit 0.0 ms, vk_finish 0.0 ms, compute 80.0 ms; pace waits 0.0 ms, process cpu 1.0 ms, 300 draws, 2 submits. In the last %s ms: %s frames, 1 above 40 ms, 1 above 22.2 ms, the slowest %s ms, GPU thread cpu 1 ms, idle 1 ms, waits 1 ms, pace waits 1 ms, process cpu 1 ms\n' "$1" "$4" "$2" "$3" "$4"
}
{ ftl 10.00 1000 2 600.0; ftl 70.00 1001 60 17.0; ftl 74.02 3020 2 3005.0; ftl 75.02 1000 50 25.0; } > "$OUT/quedas.log"
printf '[  70.00] perf: 60.0 frames a second over 5.0 s\n' > "$OUT/sem-probe.log"
( . "$HERE/lib/jogar.sh" 2>/dev/null
  echo "quedas a 45: $(fps_quedas "$OUT/quedas.log" 45 "$OUT/quedas.txt")"; cut -c1-60 "$OUT/quedas.txt"
  echo "quedas a 25: $(fps_quedas "$OUT/quedas.log" 25)"
  echo "sem a probe: [$(fps_quedas "$OUT/sem-probe.log" 45)]"
  python3 -I "$HERE/travamento.py" --self-test
  python3 -I "$HERE/tamanho.py" --self-test
  for p in "$HERE"/probes/_frame-time.patch "$HERE"/probes/switch2/_frame-time.patch "$HERE"/probes/switch2-ios/_frame-time.patch; do
      grep -c 'said < 3600' "$p"; done
) > "$OUT/quedas-res.txt" 2>&1
printf '%s\n' "quedas a 45: 3" "at 71 s: 3 s under 45 fps (2 frames in 3020 ms), the slowest" "quedas a 25: 3" \
    "sem a probe: []" "self-test OK" "self-test OK" 1 1 1 > "$OUT/quedas-res.esperado"
compara quedas "$OUT/quedas-res.txt" "$OUT/quedas-res.esperado" || falhas=$((falhas + 1))
# plano explora-60fps passo 4 (2026-11-13): o veredito do fps pelas quedas (as medianas de 3 runs de cada lado). Menos
# quedas com a media no maximo 2% abaixo e MELHOROU, mais quedas e PIOROU, as mesmas quedas e a media perto e IGUAL, e o
# resto e MUDOU. Tambem a mediana, o piso de fps-alvo/ e um log da base com outra resolution
casos=$((casos + 1))
rm -rf "$OUT/vq"; mkdir -p "$OUT/vq"
printf '{"outcome": "no failure logged", "seconds": 600}\n' > "$OUT/vq/scan.json"; cp "$OUT/vq/scan.json" "$OUT/vq/jogo-com-patch.scan.json"
: > "$OUT/vq/jogo.log"; : > "$OUT/vq/jogo-com-patch.log"
{   for c in "50 49.5 12 4" "50 50 12 15" "50 50.5 12 12" "50 45 12 4" "50 50 12 12x"; do
        set -- $c; SNX_RESOLUCAO=1 HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/vq" fps "" "$1" "$2" "" "$3" "$4"
    done
    printf '[   1.00] settings: resolution=0.5 (default 1)\n' > "$OUT/vq/fps-base-2.log"
    SNX_RESOLUCAO=1 HERE="$HERE" python3 -I "$HERE/veredito.py" "$OUT/vq" fps "" 50 50 "" 12 4
    ( . "$HERE/lib/jogar.sh" 2>/dev/null; HERE=$OUT/vq
      echo "mediana: $(mediana 7 ? 3 9), $(mediana 4 2), [$(mediana ?)]"
      TARGET=macos; echo "piso: $(fps_piso title-id-B)"; TARGET=ios; echo "piso: $(fps_piso title-id-B)"
      mkdir -p "$HERE/fps-alvo"; echo 50 > "$HERE/fps-alvo/title-id-B-ios.txt"; echo "piso: $(fps_piso title-id-B)" )
} > "$OUT/veredito-quedas.txt" 2>&1
printf '%s\n' "MELHOROU: 12 para 4 quedas (a mediana de 3 runs), media de 50 para 49.5 fps" \
    "PIOROU: 12 para 15 quedas (a mediana de 3 runs), media de 50 para 50 fps" \
    "IGUAL: 12 para 12 quedas (a mediana de 3 runs), media de 50 para 50.5 fps" \
    "MUDOU: 12 para 4 quedas (a mediana de 3 runs), media de 50 para 45 fps" \
    "IGUAL: 50 fps para 50 fps (menos de 5%)" \
    "INVALIDA: a run fps-base-2.log rodou com resolution=0.5, e o objetivo fps pede 1 (o settings.ini global do iPhone vence o ini do jogo)" \
    "mediana: 7, 2, []" "piso: 60" "piso: 60" "piso: 50" > "$OUT/veredito-quedas.esperado"
compara veredito-quedas "$OUT/veredito-quedas.txt" "$OUT/veredito-quedas.esperado" || falhas=$((falhas + 1))
# o Ctrl+Esc (M544): o leitor de teclas num pseudo-terminal, sem passada
casos=$((casos + 1))
python3 -I -B "$HERE/testa_parar.py" > "$OUT/parar.txt" 2>&1
printf 'testa_parar: ok\n' > "$OUT/parar.esperado"
compara parar "$OUT/parar.txt" "$OUT/parar.esperado" || falhas=$((falhas + 1))
# plano explora-60fps 1.1 e o 3 do "depois" (2026-11-13): decidir_sem_jogo.py --tipo fps e imagem, a entrada de uma
# queda ou de uma cena que nenhum patch corrigiu, uma vez so para cada jogo
casos=$((casos + 1))
python3 -I "$HERE/decidir_sem_jogo.py" --teste 2>&1 | tail -1 > "$OUT/decidir-tipo.txt"
printf 'decidir_sem_jogo self-test: ok\n' > "$OUT/decidir-tipo.esperado"
compara decidir-tipo "$OUT/decidir-tipo.txt" "$OUT/decidir-tipo.esperado" || falhas=$((falhas + 1))
# plano melhorias-3workers, passo 1 (2026-11-13): um modelo local acima de 9B por vez (oc.um_local), tambem de dois
# processos. Um de 9B ou menos nao espera. awk conta quantas chamadas estavam abertas ao mesmo tempo
casos=$((casos + 1))
um_local() {   # um_local NOME BILHOES: segura oc.um_local por 2 s, com uma linha no inicio e outra no fim
    python3 -I -c '
import sys, time, types
sys.modules["memoria_mac"] = types.SimpleNamespace(modelo=lambda m: (float(sys.argv[3]), 0, False), MAX_B=9.0)
sys.path.insert(0, sys.argv[1])
import oc
with oc.um_local("x"):
    print(sys.argv[2], "inicio", flush=True); time.sleep(2); print(sys.argv[2], "fim", flush=True)
' "$HERE" "$1" "$2"
}
juntas() { awk '$2 == "inicio" {n++; if (n > m) m = n} $2 == "fim" {n--} END {print m}'; }
{   echo "27B: $( { um_local a 27 & sleep 0.5; um_local b 27; wait; } | juntas) aberta(s) por vez"
    echo "4B: $( { um_local c 4 & sleep 0.5; um_local d 4; wait; } | juntas) aberta(s) por vez"; } > "$OUT/local-trava.txt" 2>&1
printf '%s\n' "27B: 1 aberta(s) por vez" "4B: 2 aberta(s) por vez" > "$OUT/local-trava.esperado"
compara local-trava "$OUT/local-trava.txt" "$OUT/local-trava.esperado" || falhas=$((falhas + 1))
# plano melhorias-3workers, passo 2 (2026-11-13): a reserva dos arquivos de uma entrada (claim). Um worker segura a M900
# (plan.py). Outro pula a M901, que tambem tem o plan.py, e pega a M902. Um MOVE da M903 para o plan.py fica para outra
# passada, sem tentativa. Depois do kill -9 do primeiro, o plan.py fica livre
casos=$((casos + 1))
rm -rf "$OUT/cl"; mkdir -p "$OUT/cl/main"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a" "  - arquivo: plan.py" "- **M901**, aberta: b" "  - arquivo: plan.py, critic.py" \
    "- **M902**, aberta: c" "  - arquivo: classify.py" "- **M903**, aberta: d" "  - arquivo: critic.py" > "$OUT/cl/MELHORIAS.md"
printf 'MOVE: plan.py\n' > "$OUT/cl/resposta.txt"
git -C "$HERE" worktree add -q --detach "$OUT/cl/wt" HEAD
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$OUT/cl/wt/"
(   export SNX_MELHORIA_MAIN=$OUT/cl/main
    SNX_MELHORIA_WORKER=w1 python3 -I -u -c '
import importlib.util, sys, time
here, md = sys.argv[1], sys.argv[2]
sys.argv = ["aplica_melhoria.py", md, "--escolhe"]   # main() runs on import: it prints the entry and keeps its claim
spec = importlib.util.spec_from_file_location("am", here + "/aplica_melhoria.py")
spec.loader.exec_module(importlib.util.module_from_spec(spec))
time.sleep(120)
' "$OUT/cl/wt" "$OUT/cl/MELHORIAS.md" > "$OUT/cl/w1.txt" 2>&1 &
    w1=$!
    for _ in $(seq 1 100); do [ -s "$OUT/cl/w1.txt" ] && break; sleep 0.1; done
    echo "w1: $(cat "$OUT/cl/w1.txt")"
    echo "w2: $(SNX_MELHORIA_WORKER=w2 python3 -I "$OUT/cl/wt/aplica_melhoria.py" "$OUT/cl/MELHORIAS.md" --escolhe 2>&1 | tr '\n' ' ')"
    SNX_MELHORIA_WORKER=w2 SNX_MELHORIA_RESPOSTA=$OUT/cl/resposta.txt python3 -I "$OUT/cl/wt/aplica_melhoria.py" "$OUT/cl/MELHORIAS.md" --id 903
    grep -A2 '^- \*\*M903' "$OUT/cl/MELHORIAS.md"
    kill -9 "$w1"; wait "$w1" 2>/dev/null
    echo "depois do kill: $(SNX_MELHORIA_WORKER=w2 python3 -I "$OUT/cl/wt/aplica_melhoria.py" "$OUT/cl/MELHORIAS.md" --escolhe 2>&1)"
) > "$OUT/claim.txt" 2>&1
git -C "$HERE" worktree remove --force "$OUT/cl/wt"
printf '%s\n' "w1: M900 plan.py" "w2: aplica_melhoria: 2 entrada(s) puladas, com um arquivo de outro worker (M900 M901) M902 classify.py " \
    "aplica_melhoria: M903: o lugar certo (plan.py) esta com outro worker, fica para outra passada" \
    "- **M903**, aberta: d" "  - arquivo: critic.py" "depois do kill: M900 plan.py" > "$OUT/claim.esperado"
compara claim "$OUT/claim.txt" "$OUT/claim.esperado" || falhas=$((falhas + 1))
# 2026-11-19 (Fernando: todas as categorias nos workers): um arquivo de FORA_OK, com caminho absoluto, segura tambem a
# trava FORA. Os workers nao tem copia dessas pastas, entao um segundo worker nao pega outro arquivo de la, mas pega um
# arquivo do logcls
casos=$((casos + 1))
rm -rf "$OUT/cf"; mkdir -p "$OUT/cf/main"; printf '# MELHORIAS\n' > "$OUT/cf/MELHORIAS.md"
printf '%s\n' 'import importlib.util, sys, time' 'here, md, f, segura = sys.argv[1:5]' \
    'sys.argv = ["aplica_melhoria.py", md, "--escolhe"]' \
    'spec = importlib.util.spec_from_file_location("am", here + "/aplica_melhoria.py")' \
    'm = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)' \
    'print("%s %s" % (f, m.claim([f])), flush=True)' 'time.sleep(60 if segura == "1" else 0)' > "$OUT/cf/c.py"
(   export SNX_MELHORIA_MAIN=$OUT/cf/main
    SNX_MELHORIA_WORKER=w1 python3 -I "$OUT/cf/c.py" "$HERE" "$OUT/cf/MELHORIAS.md" /fora/a.sh 1 > "$OUT/cf/w1.txt" 2>/dev/null &
    w1=$!
    for _ in $(seq 1 100); do grep -q True "$OUT/cf/w1.txt" 2>/dev/null && break; sleep 0.1; done
    cat "$OUT/cf/w1.txt"
    SNX_MELHORIA_WORKER=w2 python3 -I "$OUT/cf/c.py" "$HERE" "$OUT/cf/MELHORIAS.md" /fora/b.sh 0 2>/dev/null
    SNX_MELHORIA_WORKER=w2 python3 -I "$OUT/cf/c.py" "$HERE" "$OUT/cf/MELHORIAS.md" plan.py 0 2>/dev/null
    kill -9 "$w1"; wait "$w1" 2>/dev/null
) | grep -v '^aplica_melhoria:' > "$OUT/claim-fora.txt" 2>&1
printf '%s\n' "/fora/a.sh True" "/fora/b.sh False" "plan.py True" > "$OUT/claim-fora.esperado"
compara claim-fora "$OUT/claim-fora.txt" "$OUT/claim-fora.esperado" || falhas=$((falhas + 1))
# plano melhorias-3workers, passo 3 (2026-11-13): a integracao no main, num repositorio de rascunho com um
# testa-pipeline.sh falso (roda o gancho $GANCHO uma vez, e falha quando $FALHA existe). Um patch bom chega ao main uma
# vez, com o commit da lista. Um patch que conflita com um commit do main feito no meio da aplicacao conta uma
# tentativa. O main com uma mudanca no arquivo deixa a entrada para outra passada, sem tentativa. Um SKIP faz so o
# commit da lista, no main. Um main que andou em outro arquivo roda o teste de novo, e a falha dele conta uma tentativa
casos=$((casos + 1))
ig=$OUT/ig; rm -rf "$ig"; mkdir -p "$ig/main"
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$ig/main/"
printf '%s\n' '#!/bin/bash' '[ -f "${FALHA:-}" ] && { echo "falhou de proposito"; exit 1; }' \
    '[ -f "${GANCHO:-}" ] && { mv "$GANCHO" "$GANCHO.feito"; bash "$GANCHO.feito"; }' 'exit 0' > "$ig/main/testa-pipeline.sh"
chmod +x "$ig/main/testa-pipeline.sh"
printf 'testes/\n__pycache__/\nMELHORIAS.md.lock\n' > "$ig/main/.gitignore"
for f in a b c; do printf 'echo %s\n' "$f" > "$ig/main/$f.sh"; done
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a" "  - arquivo: a.sh" "- **M901**, aberta: b" "  - arquivo: b.sh" \
    "- **M902**, aberta: c" "  - arquivo: c.sh" "- **M903**, aberta: d" "  - arquivo: a.sh" \
    "- **M904**, aberta: e" "  - arquivo: b.sh" "  - decisao: z" > "$ig/main/MELHORIAS.md"
patch_de() { printf -- '--- a/%s.sh\n+++ b/%s.sh\n@@ -1 +1 @@\n-echo %s\n+echo %s novo\n' "$1" "$1" "$1" "$1" > "$ig/$1.diff"; }
for f in a b c; do patch_de "$f"; done
printf 'SKIP: vaga demais\n' > "$ig/skip.txt"
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_MELHORIA_MAIN=$ig/main
    g() { git -C "$ig/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste
    g add -A; g commit -q -m base
    g worktree add -q -b melhorias/w1 "$ig/w1"; g worktree add -q -b melhorias/w2 "$ig/w2"
    aplica() { SNX_MELHORIA_WORKER=$1 python3 -I "$ig/$1/aplica_melhoria.py" "$ig/main/MELHORIAS.md" --id "$2" | sed 's/commit [0-9a-f]\{7,\}/commit H/'; }
    SNX_MELHORIA_PATCH=$ig/a.diff aplica w1 900
    printf 'echo b outro\n' > "$ig/main/b.sh"; printf '%s\n' "cd '$ig/main' && git commit -q -m outro -- b.sh" > "$ig/gancho"
    GANCHO=$ig/gancho SNX_MELHORIA_PATCH=$ig/b.diff aplica w2 901
    printf 'echo c sujo\n' > "$ig/main/c.sh"
    SNX_MELHORIA_PATCH=$ig/c.diff aplica w1 902
    g checkout -q -- c.sh
    SNX_MELHORIA_QUEM=claude/claude-opus-5-5 SNX_MELHORIA_RESPOSTA=$ig/skip.txt aplica w2 903   # so o SKIP do Claude descarta (2026-11-20)
    SNX_MELHORIA_QUEM=claude/claude-sonnet-5-5 SNX_MELHORIA_RESPOSTA=$ig/skip.txt aplica w2 904   # 2026-11-16: com a abordagem do Fernando, o SKIP e uma tentativa
    printf 'echo b mais\n' > "$ig/main/b.sh"
    printf '%s\n' "cd '$ig/main' && git commit -q -m mais -- b.sh && touch '$ig/falha'" > "$ig/gancho"
    GANCHO=$ig/gancho FALHA=$ig/falha SNX_MELHORIA_PATCH=$ig/c.diff aplica w1 902
    g log --format=%s | sed 's/([0-9a-f]*)/(H)/'
    echo "a.sh: $(cat "$ig/main/a.sh"), b.sh: $(cat "$ig/main/b.sh"), c.sh: $(cat "$ig/main/c.sh"), sem commit: [$(g status --porcelain | tr '\n' ' ')]"
    grep -E '^(- |  - )' "$ig/main/MELHORIAS.md"
    grep -c -E '^- \*\*M90[03]' "$ig/main/MELHORIAS-FEITAS.md" "$ig/main/MELHORIAS-DESCARTADAS.md" | sed "s|$ig/main/||"
) > "$OUT/integra.txt" 2>&1
printf '%s\n' "aplica_melhoria: M900 feita pelo pipeline, commit H (a.sh)" \
    "aplica_melhoria: M901: desfeito, o patch nao aplica sobre o main de agora (conflito em b.sh)" \
    "aplica_melhoria: M902: o main tem mudancas sem commit em c.sh, fica para outra passada" \
    "aplica_melhoria: M903: descartada pelo modelo, vaga demais" \
    "aplica_melhoria: M904: fica aberta, SKIP com a abordagem do Fernando: vaga demais" \
    "aplica_melhoria: M902: desfeito, sobre o main de agora: testa-pipeline: falhou de proposito" \
    "mais" "melhorias: M903 descartada pelo modelo" "outro" "melhorias: M900 feita (H)" "melhorias: M900 by the pipeline, a" "base" \
    "a.sh: echo a novo, b.sh: echo b mais, c.sh: echo c, sem commit: [ M MELHORIAS.md ]" \
    "- **M901**, aberta: b" "  - arquivo: b.sh" "  - tentativas: 1 (a ultima: o patch nao aplica sobre o main de agora (conflito em b.sh))" \
    "- **M902**, aberta: c" "  - arquivo: c.sh" "  - tentativas: 1 (a ultima: sobre o main de agora: testa-pipeline: falhou de proposito)" \
    "- **M904**, aberta: e" "  - arquivo: b.sh" "  - decisao: z" "  - tentativas: 1 (a ultima: SKIP com a abordagem do Fernando: vaga demais)" \
    "MELHORIAS-FEITAS.md:1" "MELHORIAS-DESCARTADAS.md:1" > "$OUT/integra.esperado"
compara integra "$OUT/integra.txt" "$OUT/integra.esperado" || falhas=$((falhas + 1))
# no modo worker, a integracao que falha no main (no_main) devolve o texto velho ao arquivo fora do logcls: o COPIAS.clear()
# de antes do no_main deixava a mudanca la, sem o commit dela no main. Um patch do Claude muda o a.sh e um arquivo de
# FORA_OK (o HOME de rascunho), e o main que andou falha o teste de novo
casos=$((casos + 1))
fi5=$OUT/fi5; rm -rf "$fi5"; mkdir -p "$fi5/main" "$fi5/home/snx-lab/iphone"
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$HERE/repair_diff.py" "$fi5/main/"
printf '%s\n' '#!/bin/bash' '[ -f "${FALHA:-}" ] && { echo "falhou de proposito"; exit 1; }' \
    '[ -f "${GANCHO:-}" ] && { mv "$GANCHO" "$GANCHO.feito"; bash "$GANCHO.feito"; }' 'exit 0' > "$fi5/main/testa-pipeline.sh"
chmod +x "$fi5/main/testa-pipeline.sh"
printf 'testes/\n__pycache__/\nMELHORIAS.md.lock\n' > "$fi5/main/.gitignore"
printf 'echo a\n' > "$fi5/main/a.sh"; printf 'echo b\n' > "$fi5/main/b.sh"; printf 'echo x\n' > "$fi5/home/snx-lab/iphone/x.sh"
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a e x" "  - arquivo: a.sh, $fi5/home/snx-lab/iphone/x.sh" > "$fi5/main/MELHORIAS.md"
printf '%s\n' "FILE: a.sh" "<<<<<<< OLD" "echo a" "=======" "echo a novo" ">>>>>>> NEW" \
    "FILE: $fi5/home/snx-lab/iphone/x.sh" "<<<<<<< OLD" "echo x" "=======" "echo x novo" ">>>>>>> NEW" > "$fi5/resposta.txt"
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_MELHORIA_MAIN=$fi5/main
    g() { git -C "$fi5/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    g worktree add -q -b melhorias/w1 "$fi5/w1"
    printf 'echo b mais\n' > "$fi5/main/b.sh"
    printf '%s\n' "cd '$fi5/main' && git commit -q -m mais -- b.sh && touch '$fi5/falha'" > "$fi5/gancho"
    HOME=$fi5/home GANCHO=$fi5/gancho FALHA=$fi5/falha SNX_MELHORIA_WORKER=w1 SNX_MELHORIA_QUEM=claude/claude-sonnet-5-5 \
        SNX_MELHORIA_RESPOSTA=$fi5/resposta.txt python3 -I "$fi5/w1/aplica_melhoria.py" "$fi5/main/MELHORIAS.md" --id 900
    echo "x.sh: $(cat "$fi5/home/snx-lab/iphone/x.sh"), copias: [$(ls "$fi5/home/snx-lab/iphone" | grep antes | tr '\n' ' ')]"
    echo "a.sh no main: $(cat "$fi5/main/a.sh"), main: $(g log --format=%s | tr '\n' ' ')"
) 2>&1 | sed "s|$fi5/||g" > "$OUT/fora-integra.txt"
printf '%s\n' "aplica_melhoria: M900: desfeito, sobre o main de agora: testa-pipeline: falhou de proposito" \
    "x.sh: echo x, copias: []" "a.sh no main: echo a, main: mais base " > "$OUT/fora-integra.esperado"
compara fora-integra "$OUT/fora-integra.txt" "$OUT/fora-integra.esperado" || falhas=$((falhas + 1))
# plano melhorias-3workers, passo 4 (2026-11-13): melhorias-paralelo.sh --so-prepara num repositorio de rascunho. Cada
# worktree tem os 2 jogo.log (fora do git) e os 4 links das rodadas do main, tambem na segunda vez
casos=$((casos + 1))
pp=$OUT/pp; rm -rf "$pp"; mkdir -p "$pp/main/testes-pipeline/gpu-oom" "$pp/main/testes-pipeline/morte-silenciosa"
cp "$HERE/melhorias-paralelo.sh" "$pp/main/"
mkdir -p "$pp/main/lib"; cp "$HERE/lib/worktree.sh" "$pp/main/lib/"   # prepara e confere_main (kanban-fila, 2026-11-23)
for c in gpu-oom morte-silenciosa; do echo e > "$pp/main/testes-pipeline/$c/esperado.txt"; echo "log $c" > "$pp/main/testes-pipeline/$c/jogo.log"; done
for c in rodadas rodadas-ios rodadas-sim rodadas-switch2; do mkdir -p "$pp/main/$c"; done
printf '*.log\nrodadas*/\n' > "$pp/main/.gitignore"
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_MELHORIA_WT=$pp/wt
    g() { git -C "$pp/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    "$pp/main/melhorias-paralelo.sh" 2 --so-prepara && "$pp/main/melhorias-paralelo.sh" 2 --so-prepara && echo "prepara: ok"
    for w in w1 w2; do
        echo "$w: $(git -C "$pp/wt/$w" branch --show-current), $(cat "$pp/wt/$w/testes-pipeline/gpu-oom/jogo.log"), $(cat "$pp/wt/$w/testes-pipeline/morte-silenciosa/jogo.log")"
        for c in rodadas rodadas-ios rodadas-sim rodadas-switch2; do echo "  $c -> $(readlink "$pp/wt/$w/$c" | sed "s|$pp/||")"; done
    done
    [ -e "$pp/wt/w3" ] && echo "w3 sobrou"
    g worktree list | wc -l | tr -d ' '
) > "$OUT/paralelo.txt" 2>&1
printf '%s\n' "prepara: ok" "w1: melhorias/w1, log gpu-oom, log morte-silenciosa" "  rodadas -> main/rodadas" "  rodadas-ios -> main/rodadas-ios" \
    "  rodadas-sim -> main/rodadas-sim" "  rodadas-switch2 -> main/rodadas-switch2" \
    "w2: melhorias/w2, log gpu-oom, log morte-silenciosa" "  rodadas -> main/rodadas" "  rodadas-ios -> main/rodadas-ios" \
    "  rodadas-sim -> main/rodadas-sim" "  rodadas-switch2 -> main/rodadas-switch2" "3" > "$OUT/paralelo.esperado"
compara paralelo "$OUT/paralelo.txt" "$OUT/paralelo.esperado" || falhas=$((falhas + 1))
# duas runs do melhorias-paralelo.sh ao mesmo tempo: a segunda fazia o reset --hard da w1 da primeira. Com a trava de
# testes/.melhorias-paralelo.lock na mao de outra run, a run escreve uma linha e sai com 0, sem tocar nas worktrees
casos=$((casos + 1))
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_MELHORIA_WT=$pp/wt
    echo "trabalho da primeira" > "$pp/wt/w1/testes-pipeline/gpu-oom/esperado.txt"
    exec 8> "$pp/main/testes/.melhorias-paralelo.lock"
    python3 -I -c 'import fcntl; fcntl.flock(8, fcntl.LOCK_EX)'   # a trava fica com o fd 8 deste subshell, a "primeira run"
    "$pp/main/melhorias-paralelo.sh" 2 --so-prepara; echo "saida: $?"
    echo "w1: $(cat "$pp/wt/w1/testes-pipeline/gpu-oom/esperado.txt")"
    exec 8>&-
    "$pp/main/melhorias-paralelo.sh" 1 --so-prepara; echo "sem a trava: $?, w1: $(cat "$pp/wt/w1/testes-pipeline/gpu-oom/esperado.txt")"
) > "$OUT/paralelo-trava.txt" 2>&1
printf '%s\n' "melhorias-paralelo: outra run ja roda (testes/.melhorias-paralelo.lock), esta sai sem fazer nada" "saida: 0" \
    "w1: trabalho da primeira" "sem a trava: 0, w1: e" > "$OUT/paralelo-trava.esperado"
compara paralelo-trava "$OUT/paralelo-trava.txt" "$OUT/paralelo-trava.esperado" || falhas=$((falhas + 1))
# plano melhorias-3workers, passo 5 (2026-11-13): o laco de um worker de ponta a ponta. O melhorias-todas.sh de uma
# worktree de rascunho roda com --lista do main e --categoria Script, com um curl falso (o Ollama "no ar", sem subir
# nada) e um testa-pipeline.sh falso. A M900 tem o arquivo sujo no main: fica para outra passada, e o laco pula a
# entrada, sem tentativa. O patch de a.sh nao e da M901: duas tentativas, e o laco acaba sem entrada
casos=$((casos + 1))
lw=$OUT/lw; rm -rf "$lw"; mkdir -p "$lw/main/lib" "$lw/bin"
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$HERE/melhorias-todas.sh" "$lw/main/"
cp "$HERE/lib/parar.sh" "$lw/main/lib/"
printf '#!/bin/bash\nexit 0\n' > "$lw/main/testa-pipeline.sh"; printf '#!/bin/sh\nexit 0\n' > "$lw/bin/curl"
chmod +x "$lw/main/testa-pipeline.sh" "$lw/bin/curl"
printf 'testes/\n__pycache__/\nMELHORIAS.md.lock\n*.log\n' > "$lw/main/.gitignore"
for f in a b; do printf 'echo %s\n' "$f" > "$lw/main/$f.sh"; done
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a" "  - arquivo: a.sh" "- **M901**, aberta: b" "  - arquivo: b.sh" \
    "- **M902**, aberta: c" "  - arquivo: b.sh" "  - categoria: iOS" > "$lw/main/MELHORIAS.md"
printf -- '--- a/a.sh\n+++ b/a.sh\n@@ -1 +1 @@\n-echo a\n+echo a novo\n' > "$lw/a.diff"
(   export GIT_CONFIG_GLOBAL=/dev/null
    g() { git -C "$lw/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    g worktree add -q -b melhorias/w1 "$lw/w1"
    printf 'echo a sujo\n' > "$lw/main/a.sh"
    PATH=$lw/bin:$PATH SNX_MELHORIA_WORKER=w1 SNX_MELHORIA_MAIN=$lw/main SNX_MELHORIA_PATCH=$lw/a.diff \
        "$lw/w1/melhorias-todas.sh" --categoria Script --lista "$lw/main/MELHORIAS.md" < /dev/null |
        grep -v 'as etapas:' | sed 's/^[0-9:]* //'
    g checkout -q -- a.sh
    echo "main: $(g log --format=%s | tr '\n' ' ')"
    grep -E '^(- |  - )' "$lw/main/MELHORIAS.md"
    grep -E '^- ' "$lw/main/MELHORIAS-DECIDIR.md"   # 2 tries: M901 waits for Fernando (para_decidir)
) > "$OUT/worker.txt" 2>&1
printf '%s\n' "1 M900 a.sh: aplica_melhoria: M900: o main tem mudancas sem commit em a.sh, fica para outra passada" \
    "pulada: M900, fica para outra passada" \
    "1 M901 b.sh: aplica_melhoria: M901: desfeito, o patch muda arquivos fora da entrada (a.sh)" \
    "2 M901 b.sh: aplica_melhoria: M901: desfeito, o patch muda arquivos fora da entrada (a.sh)" \
    "fim: aplica_melhoria: nenhuma entrada aberta para o pipeline" "main: base " \
    "- **M900**, aberta: a" "  - arquivo: a.sh" "- **M902**, aberta: c" "  - arquivo: b.sh" \
    "  - categoria: iOS" "- **M901**, aberta: decidir (2 tentativas): b" > "$OUT/worker.esperado"
compara worker "$OUT/worker.txt" "$OUT/worker.esperado" || falhas=$((falhas + 1))
# o plano da sessao automatica, parte D (D1, 2026-11-15): noite.sh --dry mostra as respostas da noite e o comando, e sai
# com 0. Sem alvo, a noite de antes (o iPhone, sem senha e sem JIT)
casos=$((casos + 1))
{   bash "$HERE/noite.sh" macos --dry; echo "saida: $?"
    bash "$HERE/noite.sh" 07:30 --dry; echo "saida: $?"
} > "$OUT/noite-dry.txt" 2>&1
printf '%s\n' "alvo: macos" "jogos: cada jogo de macOS (testar-macos.sh sem jogo)" "Jogar sozinho?: Sim" "ate: 08:00" \
    "comando: SNX_ATE_CORRIGIR=1 SNX_EXPLORA=1 SNX_JOGA=1 caffeinate -dims ./testar-macos.sh" "saida: 0" \
    "alvo: iphone" "jogos: game-A" "Jogar sozinho?: Sim" "Como abrir o jogo no iPhone?: Sem senha, sem JIT" "ate: 07:30" \
    "comando: SNX_ATE_CORRIGIR=1 SNX_EXPLORA=1 SNX_JOGA=1 SNX_IOS_SEM_SENHA=1 SNX_IOS_SEM_JIT=1 caffeinate -dims ./testar-iphone.sh game-A" \
    "saida: 0" > "$OUT/noite-dry.esperado"
compara noite-dry "$OUT/noite-dry.txt" "$OUT/noite-dry.esperado" || falhas=$((falhas + 1))
# parte D, item 5 (D2): a conferencia do iPhone de antes de cada jogo (espera_iphone do testar-iphone.sh). Um iPhone que
# nao responde tem 3 tentativas, com 10 min entre elas (um sleep falso), e a passada para com a mensagem. Um iPhone que
# responde na 2a tentativa segue
casos=$((casos + 1))
(   eval "$(awk '/^espera_iphone\(\) *\{/,/^}/' "$HERE/testar-iphone.sh")"
    limite() { shift; "$@"; }; sleep() { echo "sleep $1"; }
    UDID=x BUNDLE=org.scarletnx; rm -f "$OUT/ie.n"
    xcrun() { echo "ERROR: CoreDeviceError error 4016"; }
    espera_iphone "$OUT/ie.log"; echo "saida: $?"
    # $(xcrun) e um subshell: a contagem das tentativas fica num arquivo
    xcrun() { echo x >> "$OUT/ie.n"; if [ "$(wc -l < "$OUT/ie.n")" -eq 1 ]; then echo "not connected"; else echo "$BUNDLE"; fi; }
    espera_iphone "$OUT/ie.log"; echo "saida: $?"
    # antes de cada jogo: a chamada fica dentro do laco dos jogos
    awk '/^for g in "\$@"; do/{l=1} l && /espera_iphone "\$passada\/passada.log" \|\| exit 1/{print "no laco: sim"; exit}' "$HERE/testar-iphone.sh"
) 2>&1 | sed 's/^== [0-9:]* /== /' > "$OUT/iphone-espera.txt"
printf '%s\n' "== o iPhone nao responde (tentativa 1 de 3): espero 10 min" "sleep 600" \
    "== o iPhone nao responde (tentativa 2 de 3): espero 10 min" "sleep 600" \
    "== PAROU: o iPhone nao responde (bloqueado, tela apagada ou fora do Wi-Fi) em 3 tentativas: desbloqueie o iPhone e deixe o Bloqueio Automatico em Nunca" \
    "saida: 1" "== o iPhone nao responde (tentativa 1 de 3): espero 10 min" "sleep 600" "saida: 0" "no laco: sim" > "$OUT/iphone-espera.esperado"
compara iphone-espera "$OUT/iphone-espera.txt" "$OUT/iphone-espera.esperado" || falhas=$((falhas + 1))
# decisao D6 (D3): uma passada falsa do exploratorio, do main de rascunho, roda da worktree de rascunho (SNX_NOITE_WT-passa,
# no lugar da ~/snx-lab/logcls-noite-<alvo>) e escreve os arquivos de uma passada. Cada um fica no main. Um commit do main entre
# as duas passadas chega a worktree antes da segunda, e um arquivo novo da primeira vai para o main. O link de um arquivo
# que esse commit poe no git (nova.txt) sai, e o fast-forward passa. Sem SNX_EXPLORA, a
# passada roda do main. Os 3 testar-*.sh entram na worktree e fazem o fast-forward antes de cada jogo
casos=$((casos + 1))
nw=$OUT/nw; rm -rf "$nw"; mkdir -p "$nw/main/lib" "$nw/main/probes" "$nw/main/testes-pipeline/c" "$nw/main/rodadas"
cp "$HERE/lib/noite-wt.sh" "$nw/main/lib/"
cat > "$nw/main/passa.sh" <<'PASSA'
#!/bin/bash
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib/noite-wt.sh"; noite_entra "$0" "$@"
noite_avanca "$HERE/testes/passada.log"
echo "passada $1: de ${HERE#"$SNX_RASCUNHO"/}, $(cat "$HERE/versao.txt"), $(cat "$HERE/testes-pipeline/c/jogo.log")"
mkdir -p "$HERE/rodadas/r$1" "$HERE/noites/n"; echo fim > "$HERE/rodadas/r$1/relatorio.md"
echo "$1" >> "$HERE/testes/passada.log"; echo "$1" >> "$HERE/noites/n/noite.log"
printf 'x\t%s\n' "$1" >> "$HERE/oc-chamadas.tsv"; echo "$1" >> "$HERE/tempos.tsv"
echo "- **M90$1**, aberta: b" >> "$HERE/MELHORIAS.md"; echo "## patch $1" >> "$HERE/PATCHES.md"
echo "nova $1" > "$HERE/probes/nova-$1.patch"; echo "$1" > "$HERE/novo-$1.txt"
PASSA
chmod +x "$nw/main/passa.sh"
printf '# MELHORIAS\n' > "$nw/main/MELHORIAS.md"; printf '# PATCHES\n' > "$nw/main/PATCHES.md"; printf '# DECIDIR\n' > "$nw/main/MELHORIAS-DECIDIR.md"; echo a > "$nw/main/probes/a.patch"
echo v1 > "$nw/main/versao.txt"; echo nova > "$nw/main/nova.txt"; echo e > "$nw/main/testes-pipeline/c/esperado.txt"; echo "log c" > "$nw/main/testes-pipeline/c/jogo.log"
printf '%s\n' rodadas/ testes/ noites/ oc-chamadas.tsv tempos.tsv '*.log' __pycache__/ > "$nw/main/.gitignore"; : > "$nw/main/tempos.tsv"
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_NOITE_WT=$nw/noite SNX_RASCUNHO=$nw
    g() { git -C "$nw/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    SNX_EXPLORA=1 "$nw/main/passa.sh" 1 | grep -v "o exploratorio roda da worktree"
    echo v2 > "$nw/main/versao.txt"; g add versao.txt nova.txt; g commit -q -m "o aplicador"
    SNX_EXPLORA=1 "$nw/main/passa.sh" 2 | grep -v "o exploratorio roda da worktree"
    echo "nova.txt na worktree: $([ -f "$nw/noite-passa/nova.txt" ] && [ ! -L "$nw/noite-passa/nova.txt" ] && echo arquivo do git || echo link)"
    "$nw/main/passa.sh" 3 | sed 's/, v2.*//'
    echo "rodadas: $(ls "$nw/main/rodadas" | tr '\n' ' ')"
    for f in testes/passada.log noites/n/noite.log oc-chamadas.tsv tempos.tsv MELHORIAS.md PATCHES.md; do
        echo "$f: $(tr '\t\n' ' |' < "$nw/main/$f")"
    done
    echo "probes: $(ls "$nw/main/probes" | tr '\n' ' ')"
    echo "novo-1.txt no main: $([ -f "$nw/main/novo-1.txt" ] && [ ! -L "$nw/main/novo-1.txt" ] && echo sim || echo nao)"
    echo "a worktree: $(git -C "$nw/noite-passa" branch --show-current), no main: $([ "$(git -C "$nw/noite-passa" rev-parse HEAD)" = "$(g rev-parse HEAD)" ] && echo sim || echo nao), mudancas: [$(git -C "$nw/noite-passa" status --porcelain -uno | tr '\n' ' ')]"
    echo "o main: [$(g status --porcelain -uno | tr '\n' ' ')]"
) > "$OUT/noite-wt.txt" 2>&1
for f in testar-macos.sh testar-iphone.sh testar-simulador.sh; do
    echo "$f: $(grep -c '^\. "\$HERE/lib/noite-wt.sh"; noite_entra "\$0" "\$@"$' "$HERE/$f") $(grep -c '^    noite_avanca "\$passada/passada.log"$' "$HERE/$f")"
done >> "$OUT/noite-wt.txt"
printf '%s\n' "passada 1: de noite-passa, v1, log c" "passada 2: de noite-passa, v2, log c" "nova.txt na worktree: arquivo do git" \
    "passada 3: de main" "rodadas: r1 r2 r3 " \
    "testes/passada.log: 1|2|3|" "noites/n/noite.log: 1|2|3|" "oc-chamadas.tsv: x 1|x 2|x 3|" "tempos.tsv: 1|2|3|" \
    "MELHORIAS.md: # MELHORIAS|- **M901**, aberta: b|- **M902**, aberta: b|- **M903**, aberta: b|" \
    "PATCHES.md: # PATCHES|## patch 1|## patch 2|## patch 3|" "probes: a.patch nova-1.patch nova-2.patch nova-3.patch " \
    "novo-1.txt no main: sim" "a worktree: noite-passa, no main: sim, mudancas: []" "o main: [ M MELHORIAS.md  M PATCHES.md ]" \
    "testar-macos.sh: 1 1" "testar-iphone.sh: 1 1" "testar-simulador.sh: 1 1" > "$OUT/noite-wt.esperado"
compara noite-wt "$OUT/noite-wt.txt" "$OUT/noite-wt.esperado" || falhas=$((falhas + 1))
# a lista da worktree da noite e um link para o main: cada escritor de uma lista grava pelo link com um os.replace, e o
# arquivo do main muda, e o link fica link (o os.replace no link punha um arquivo no lugar dele, e o main nao mudava)
casos=$((casos + 1))
python3 -I - "$nw/noite-passa" "$HERE" 2>&1 <<'PY' > "$OUT/noite-link.txt"
import sys, os, importlib.util
w, here = sys.argv[1], sys.argv[2]
sys.path.insert(0, here)
import arquiva_melhorias, decidir, categoria, melhorias
md = w + "/MELHORIAS.md"
arquiva_melhorias.escreve(md, open(md).read() + "- **M910**, aberta: arquiva\n")
decidir.escreve(w + "/MELHORIAS-DECIDIR.md", "# DECIDIR\n- **M911**, aberta: decidir (x): decidir\n")
os.environ["SNX_MELHORIAS_MODELO"] = "nenhum"
melhorias.adiciona(md, [{"chave": "t:912", "arquivo": "x.sh", "evidencia": "e", "render": lambda i: "- **M%03d**, aberta: melhorias\n" % i}])
categoria.preenche(md)
sys.argv = ["aplica_melhoria.py", md, "--escolhe"]   # on import main() only prints the entry
spec = importlib.util.spec_from_file_location("am", here + "/aplica_melhoria.py")
am = importlib.util.module_from_spec(spec); spec.loader.exec_module(am)
am.write(open(md).read().rstrip("\n").split("\n") + ["- **M914**, aberta: aplica", ""])
for f in ("MELHORIAS.md", "MELHORIAS-DECIDIR.md"):
    print("%s: link %s, %s" % (f, os.path.islink(w + "/" + f), open(os.path.realpath(w + "/" + f)).read().replace("\n", "|")))
PY
printf '%s\n' "iOS 0 MacOS 0 SW2 0 Simulador 0 Mini 0 Script 5" "aplica_melhoria: nenhuma entrada aberta para o pipeline" \
    "MELHORIAS.md: link True, # MELHORIAS|- **M901**, aberta: b|  - categoria: Script|- **M902**, aberta: b|  - categoria: Script|- **M903**, aberta: b|  - categoria: Script|- **M910**, aberta: arquiva|  - categoria: Script|- **M912**, aberta: melhorias|  - categoria: Script|- **M914**, aberta: aplica|" \
    "MELHORIAS-DECIDIR.md: link True, # DECIDIR|- **M911**, aberta: decidir (x): decidir|" > "$OUT/noite-link.esperado"
compara noite-link "$OUT/noite-link.txt" "$OUT/noite-link.esperado" || falhas=$((falhas + 1))
# cada alvo tem a sua worktree (logcls-noite-<alvo>, branch noite-<alvo>): o fast-forward da passada de um alvo nao muda
# os scripts da passada do outro no meio de um jogo. Na sincronizacao, um link num caminho que o main nao poe no git fica
# (sair e voltar deixava uma escrita entre os dois passos fazer um arquivo de verdade). Um arquivo de verdade no lugar de
# um link esconde o arquivo do main: uma linha AVISO em cada sincronizacao (a do noite_entra e a do noite_avanca)
casos=$((casos + 1))
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_NOITE_WT=$nw/noite SNX_RASCUNHO=$nw
    g() { git -C "$nw/main" "$@"; }
    cp "$nw/main/passa.sh" "$nw/main/testar-a.sh"; cp "$nw/main/passa.sh" "$nw/main/testar-b.sh"
    g add testar-a.sh testar-b.sh; g commit -q -m alvos
    SNX_EXPLORA=1 "$nw/main/testar-a.sh" 4 | grep -v "o exploratorio roda da worktree"
    SNX_EXPLORA=1 "$nw/main/testar-b.sh" 5 | grep -v "o exploratorio roda da worktree"
    echo v3 > "$nw/main/versao.txt"; g commit -q -m "o aplicador 2" -- versao.txt
    SNX_EXPLORA=1 "$nw/main/testar-a.sh" 6 | grep -v "o exploratorio roda da worktree"
    echo "a worktree b: $(git -C "$nw/noite-b" branch --show-current), $(cat "$nw/noite-b/versao.txt")"
    echo "a worktree a: $(git -C "$nw/noite-a" branch --show-current), $(cat "$nw/noite-a/versao.txt")"
    i=$(stat -f %i "$nw/noite-a/oc-chamadas.tsv")
    rm "$nw/noite-a/tempos.tsv"; echo real > "$nw/noite-a/tempos.tsv"   # uma escrita entre a saida e a volta do link
    SNX_EXPLORA=1 "$nw/main/testar-a.sh" 7 | grep -v "o exploratorio roda da worktree"
    echo "o link de oc-chamadas.tsv ficou: $([ -L "$nw/noite-a/oc-chamadas.tsv" ] && [ "$(stat -f %i "$nw/noite-a/oc-chamadas.tsv")" = "$i" ] && echo sim || echo nao)"
    echo "AVISO no passada.log: $(grep -c 'AVISO: o arquivo .*/noite-a/tempos.tsv esconde o .*/main/tempos.tsv' "$nw/main/testes/passada.log")"
    echo "worktrees: $(g worktree list --porcelain | sed -n 's|^worktree .*/||p' | tr '\n' ' ')"
) 2>&1 | sed -e 's/^== [0-9:]* /== /' -e "s|$nw/||g" -e "s|/private||g" > "$OUT/noite-alvos.txt"
printf '%s\n' "passada 4: de noite-a, v2, log c" "passada 5: de noite-b, v2, log c" "passada 6: de noite-a, v3, log c" \
    "a worktree b: noite-b, v2" "a worktree a: noite-a, v3" \
    "== AVISO: o arquivo noite-a/tempos.tsv esconde o main/tempos.tsv, a passada nao escreve no main" \
    "== AVISO: o arquivo noite-a/tempos.tsv esconde o main/tempos.tsv, a passada nao escreve no main" \
    "passada 7: de noite-a, v3, log c" "o link de oc-chamadas.tsv ficou: sim" "AVISO no passada.log: 1" \
    "worktrees: main noite-a noite-b noite-passa " > "$OUT/noite-alvos.esperado"
compara noite-alvos "$OUT/noite-alvos.txt" "$OUT/noite-alvos.esperado" || falhas=$((falhas + 1))
# a decisao D4 (2026-11-15): o melhorias-paralelo.sh conta o prazo antes da espera pela maquina livre, e a espera para
# no prazo. Um wait_machine_free falso espera 5 s, e o prazo e de 1 s: nem o Ollama nem o worker sobem
casos=$((casos + 1))
mp=$OUT/mp; rm -rf "$mp"; mkdir -p "$mp/main" "$mp/home/snx-lab/iphone"
cp "$HERE/melhorias-paralelo.sh" "$mp/main/"
mkdir -p "$mp/main/lib"; cp "$HERE/lib/worktree.sh" "$mp/main/lib/"   # prepara e confere_main (kanban-fila, 2026-11-23)
printf '#!/bin/bash\nexit 0\n' > "$mp/main/testa-pipeline.sh"; chmod +x "$mp/main/testa-pipeline.sh"   # o teste do main passa
printf 'testes/\n' > "$mp/main/.gitignore"
printf 'wait_machine_free() { /bin/sleep 5; }\n' > "$mp/home/snx-lab/iphone/common.sh"
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_MELHORIA_WT=$mp/wt
    g() { git -C "$mp/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    t0=$(date +%s)
    HOME=$mp/home SNX_MELHORIA_ATE=$((t0 + 1)) "$mp/main/melhorias-paralelo.sh" 1 --todas; echo "saida: $?"
    echo "antes dos 5 s: $([ $(( $(date +%s) - t0 )) -lt 5 ] && echo sim || echo nao)"
    HOME=$mp/home "$mp/main/melhorias-paralelo.sh" 1 --todas --prazo=0; echo "saida: $?"
) 2>&1 | sed -E 's/o teste do main \([0-9a-f]+\)/o teste do main (H)/' > "$OUT/prazo-espera.txt"
printf '%s\n' "melhorias-paralelo: o teste do main (H), uns 4 min..." \
    "melhorias-paralelo: fim: 0 entrada(s), o prazo SNX_MELHORIA_ATE passou na espera pela maquina livre" "saida: 0" \
    "antes dos 5 s: sim" "melhorias-paralelo: fim: 0 entrada(s), o prazo SNX_MELHORIA_ATE passou na espera pela maquina livre" \
    "saida: 0" > "$OUT/prazo-espera.esperado"
compara prazo-espera "$OUT/prazo-espera.txt" "$OUT/prazo-espera.esperado" || falhas=$((falhas + 1))
# plano autonomia, passo 1 (2026-11-20): um teste que falha no main para a passada antes dos workers, com uma linha e
# uma entrada de prioridade 10. Um teste que passa grava o HEAD em testes/.teste-main-ok, e o mesmo HEAD nao roda o
# teste de novo (a marca do teste falso nao aparece na 3a run)
casos=$((casos + 1))
tm=$OUT/tm; rm -rf "$tm"; mkdir -p "$tm/main" "$tm/home/snx-lab/iphone"
cp "$HERE/melhorias-paralelo.sh" "$HERE/teste_main.py" "$HERE/melhorias.py" "$HERE/arquiva_melhorias.py" "$HERE/categoria.py" "$tm/main/"
mkdir -p "$tm/main/lib"; cp "$HERE/lib/worktree.sh" "$tm/main/lib/"   # prepara e confere_main (kanban-fila, 2026-11-23)
printf '#!/bin/bash\necho rodou >> "$(dirname "$0")/testes/marca"; [ -f "$(dirname "$0")/passa" ] && exit 0\necho "FALHOU x:"; exit 1\n' > "$tm/main/testa-pipeline.sh"
chmod +x "$tm/main/testa-pipeline.sh"; printf 'testes/\npassa\n__pycache__/\n*.lock\n' > "$tm/main/.gitignore"
printf '# Melhorias\n' > "$tm/main/MELHORIAS.md"
printf 'wait_machine_free() { :; }\n' > "$tm/home/snx-lab/iphone/common.sh"
(   export GIT_CONFIG_GLOBAL=/dev/null SNX_MELHORIA_WT=$tm/wt
    g() { git -C "$tm/main" "$@"; }
    g init -q -b main; g config user.name teste; g config user.email teste@teste; g add -A; g commit -q -m base
    mkdir -p "$tm/main/testes"
    HOME=$tm/home "$tm/main/melhorias-paralelo.sh" 1 --todas --prazo=0; echo "saida: $?"
    grep -c '^- \*\*M' "$tm/main/MELHORIAS.md"; grep -o 'chave: teste-main:x:' "$tm/main/MELHORIAS.md"
    grep -o 'prioridade: 10' "$tm/main/MELHORIAS.md"; ls "$tm/wt/w1/melhorias-todas.log" 2>/dev/null || echo "sem worker"
    touch "$tm/main/passa"; rm -f "$tm/main/testes/marca"
    HOME=$tm/home "$tm/main/melhorias-paralelo.sh" 1 --todas --prazo=0 > /dev/null; echo "saida: $?"
    [ "$(cat "$tm/main/testes/.teste-main-ok")" = "$(g rev-parse HEAD)" ] && echo "cache: o HEAD"
    rm -f "$tm/main/testes/marca"
    HOME=$tm/home "$tm/main/melhorias-paralelo.sh" 1 --todas --prazo=0 > /dev/null
    [ -f "$tm/main/testes/marca" ] && echo "o teste rodou de novo" || echo "o teste nao rodou de novo"
) 2>&1 | sed -E 's/o teste do main \([0-9a-f]+\)/o teste do main (H)/; s/A entrada: M[0-9]+/A entrada: MN/' > "$OUT/teste-main.txt"
printf '%s\n' "melhorias-paralelo: o teste do main (H), uns 4 min..." \
    "PAROU: o teste falha no main (x). Corrija antes da passada. A entrada: MN." "saida: 1" "1" "chave: teste-main:x:" \
    "prioridade: 10" "sem worker" "saida: 0" "cache: o HEAD" "o teste nao rodou de novo" > "$OUT/teste-main.esperado"
compara teste-main "$OUT/teste-main.txt" "$OUT/teste-main.esperado" || falhas=$((falhas + 1))
# plano autonomia, passo 2 (2026-11-20): relatorio_passada.py le os logs de tentativa depois do INICIO (o de antes fica
# fora), a origem de cada entrada e o oc-chamadas.tsv da passada (ok +1, sem-uso -1, e a linha de outro passo fica fora)
casos=$((casos + 1))
rp=$OUT/rp; rm -rf "$rp"; mkdir -p "$rp/main" "$rp/wt/w1/testes/melhorias" "$rp/wt/w2/testes/melhorias"
printf -- '- **M1**, aberta: a\n  - origem: modelo x\n- **M2**, aberta: b\n  - origem: sessao Claude\n' > "$rp/main/MELHORIAS.md"
printf 'aplica_melhoria: M1: velho\n' > "$rp/wt/w1/testes/melhorias/2020-01-01_000000-M1.log"
printf 'linha\naplica_melhoria: M1: comeca\naplica_melhoria: M1: desfeito, testa-pipeline: 2 de 91 caso(s)\n' > "$rp/wt/w1/testes/melhorias/2030-01-01_000000-M1.log"
printf 'aplica_melhoria: M2 feita pelo pipeline, commit abc (x.py)\n' > "$rp/wt/w2/testes/melhorias/2030-01-01_000100-M2.log"
printf '2030-01-01\t00:00:10\tm/a\t5\tok\taplica_melhoria\n2030-01-01\t00:00:20\tm/a\t5\tok\taplica_melhoria\n2030-01-01\t00:00:30\tm/b\t120\ttimeout\taplica_melhoria\n2030-01-01\t00:00:40\tm/c\t5\tok\ttriagem\n2020-01-01\t00:00:00\tm/b\t5\tok\taplica_melhoria\n' > "$rp/main/oc-chamadas.tsv"
python3 -I "$HERE/relatorio_passada.py" "$(python3 -c 'import time; print(int(time.mktime(time.strptime("2029-12-31", "%Y-%m-%d"))))')" "$rp/wt" "$rp/main" 2>&1 |
    sed -E 's/\([0-9.-]+ h\)/(H h)/; s/\(([0-9.]+|-[0-9.]+) por hora\)/(N por hora)/; s#\(o relatorio: .*/#(o relatorio: #' > "$OUT/relatorio.txt"
printf '%s\n' "# Passada de 2029-12-31 00:00 (H h)" "- commits: 1, tentativas: 2 (N por hora)" \
    "- falhas mais comuns: desfeito, testa-pipeline (1)" "- por origem (commits/tentativas): modelo 0/1, sessao 1/1" \
    "- modelos com mais respostas usadas: m/a (2)" "- modelos com mais respostas sem uso: m/b (1)" \
    "(o relatorio: 2029-12-31_0000.md)" > "$OUT/relatorio.esperado"
compara relatorio "$OUT/relatorio.txt" "$OUT/relatorio.esperado" || falhas=$((falhas + 1))
# plano autonomia, passo 4 (2026-11-20): com o Claude desligado, a resposta traz antes o caso novo
# testes-pipeline/casos/MNNN.sh. Um caso fora da forma (exit) e um caso que passa sem a mudanca desfazem a tentativa. Um
# caso que falha antes e passa depois vai no commit. Uma entrada com teste: nenhum segue sem caso. O testa-pipeline.sh
# da worktree e falso (exit 0): o caso confere os passos do caso novo, e o teste todo tem os seus casos
casos=$((casos + 1))
cf=$OUT/cf; rm -rf "$cf"; mkdir -p "$cf"
git -C "$HERE" worktree add -q --detach "$cf/wt" HEAD
cp "$HERE/aplica_melhoria.py" "$HERE/arquiva_melhorias.py" "$cf/wt/"
mkdir -p "$cf/wt/testes-pipeline"; cp "$T/roda-caso.sh" "$T/compara.sh" "$cf/wt/testes-pipeline/"
printf '#!/bin/bash\nexit 0\n' > "$cf/wt/testa-pipeline.sh"
git -C "$cf/wt" add -A . > /dev/null; git -C "$cf/wt" -c user.name=t -c user.email=t@t commit -q -m base
printf '%s\n' "# MELHORIAS" "- **M900**, aberta: a marca" "  - arquivo: categoria.py" "  - mudanca: x" \
    "- **M901**, aberta: outra marca" "  - arquivo: categoria.py" "  - mudanca: y" "  - teste: nenhum" \
    "- **M902**, aberta: a marca, de novo" "  - arquivo: categoria.py" "  - mudanca: z" > "$cf/MELHORIAS.md"
resposta() {   # resposta ARQUIVO LINHA_DO_CASO ESPERADO [MARCA]: um caso que conta a marca no categoria.py, e a mudanca
    { printf '%s\n' "FILE: testes-pipeline/casos/M900.sh" "<<<<<<< OLD" "=======" "# caso M900: a marca no categoria.py" \
        'casos=$((casos + 1))' '(   unset SNX_CLAUDE' "    $2" ') > "$OUT/M900.txt" 2>&1' \
        "printf '%s\\n' \"$3\" > \"\$OUT/M900.esperado\"" \
        'compara M900 "$OUT/M900.txt" "$OUT/M900.esperado" || falhas=$((falhas + 1))' ">>>>>>> NEW"
      printf '%s\n' "FILE: categoria.py" "<<<<<<< OLD" "$(head -1 "$HERE/categoria.py")" "=======" \
        "$(head -1 "$HERE/categoria.py")" "# ${4:-marca-M900}" ">>>>>>> NEW"; } > "$1"
}
resposta "$cf/exit.txt" 'grep -c marca-M900 "$HERE/categoria.py"; exit 0' 1
resposta "$cf/passa.txt" 'grep -c marca-M900 "$HERE/categoria.py"' 0
resposta "$cf/bom.txt" 'grep -c marca-M900 "$HERE/categoria.py"' 1
sed -i '' 's/M900/M902/g' "$cf/bom.txt"   # a entrada M900 ja tem 2 tentativas
printf '%s\n' "FILE: categoria.py" "<<<<<<< OLD" "$(head -1 "$HERE/categoria.py")" "=======" \
    "$(head -1 "$HERE/categoria.py")" "# marca-M901" ">>>>>>> NEW" > "$cf/nenhum.txt"
(   unset SNX_CLAUDE; export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    for r in exit passa exit; do   # 3 tentativas: o limite de uma entrada que falha no caso (MAX_TRIES_CASO)
        SNX_MELHORIA_RESPOSTA=$cf/$r.txt python3 -I "$cf/wt/aplica_melhoria.py" "$cf/MELHORIAS.md" --id 900 2>/dev/null
        git -C "$cf/wt" status --porcelain | tr '\n' ' '; echo "(o status)"
    done
    SNX_MELHORIA_RESPOSTA=$cf/nenhum.txt python3 -I "$cf/wt/aplica_melhoria.py" "$cf/MELHORIAS.md" --id 901 2>/dev/null
    SNX_MELHORIA_RESPOSTA=$cf/bom.txt python3 -I "$cf/wt/aplica_melhoria.py" "$cf/MELHORIAS.md" --id 902 2>/dev/null
    git -C "$cf/wt" show --name-only --format= HEAD
    grep -h '^- \*\*M900\*\*' "$cf/MELHORIAS-DECIDIR.md"   # 3 tentativas do caso: vai para o decidir
) 2>&1 | sed -E 's/commit [0-9a-f]{7,}/commit H/' > "$OUT/caso-novo.txt"
git -C "$HERE" worktree remove --force "$cf/wt"
printf '%s\n' "aplica_melhoria: M900: desfeito, o caso nao tem a forma: exit" "(o status)" \
    "aplica_melhoria: M900: desfeito, o caso novo passa sem a mudanca" "(o status)" \
    "aplica_melhoria: M900: desfeito, o caso nao tem a forma: exit" "(o status)" \
    "aplica_melhoria: M901 feita pelo pipeline, commit H (categoria.py)" \
    "aplica_melhoria: M902 feita pelo pipeline, commit H (testes-pipeline/casos/M902.sh categoria.py)" \
    "categoria.py" "testes-pipeline/casos/M902.sh" \
    "- **M900**, aberta: decidir (nenhum modelo gratis conseguiu fazer o caso de teste, 3 tentativas): a marca" > "$OUT/caso-novo.esperado"
compara caso-novo "$OUT/caso-novo.txt" "$OUT/caso-novo.esperado" || falhas=$((falhas + 1))
# M275 (2026-11-16): limpa_runs de base_main.sh. Uma pasta de 8 dias sai, a citada no MELHORIAS.md fica, uma de 2 dias
# fica com 3 shots (o primeiro, o do meio e o ultimo), uma de agora fica inteira, e uma segunda chamada nao faz nada
casos=$((casos + 1))
lr=$OUT/lr; rm -rf "$lr"; mkdir -p "$lr/home/snx-lab/logcls" "$lr/runs" "$lr/shots"
printf -- '- **M1**, aberta: x\n  - evidencia: runs/2026-01-01_000000-citada\n' > "$lr/home/snx-lab/logcls/MELHORIAS.md"
for n in 2026-01-01_000000-velha 2026-01-01_000000-citada 2026-01-02_000000-fina 2026-01-03_000000-nova; do
    mkdir -p "$lr/runs/$n"
    for i in 1 2 3 4 5; do printf 'P6\n' > "$lr/runs/$n/shot_000$i.ppm"; done
    printf 'log\n' > "$lr/runs/$n/game.log"
done
mkdir -p "$lr/shots/ab-velha"
touch -t "$(date -v-8d +%Y%m%d%H%M)" "$lr/runs/2026-01-01_000000-velha" "$lr/runs/2026-01-01_000000-citada" "$lr/shots/ab-velha"
touch -t "$(date -v-2d +%Y%m%d%H%M)" "$lr/runs/2026-01-02_000000-fina"
(   . "$HERE/base_main.sh"
    HOME=$lr/home limpa_runs "$lr/log" "$lr/runs" "$lr/shots" > /dev/null
    HOME=$lr/home limpa_runs "$lr/log" "$lr/runs" > /dev/null; echo "segunda chamada: $?"
    (cd "$lr" && find runs shots -mindepth 1 | sort)
    sed 's/[0-9][0-9]:[0-9][0-9] limpeza/HH:MM limpeza/; s/, [0-9]* MB livres/, N MB livres/' "$lr/log" | sed "s|$lr/||"
) > "$OUT/limpa-runs.txt" 2>&1
printf '%s\n' "segunda chamada: 0" runs/2026-01-01_000000-citada runs/2026-01-01_000000-citada/game.log \
    runs/2026-01-01_000000-citada/shot_0001.ppm runs/2026-01-01_000000-citada/shot_0002.ppm \
    runs/2026-01-01_000000-citada/shot_0003.ppm runs/2026-01-01_000000-citada/shot_0004.ppm \
    runs/2026-01-01_000000-citada/shot_0005.ppm runs/2026-01-02_000000-fina runs/2026-01-02_000000-fina/game.log \
    runs/2026-01-02_000000-fina/shot_0001.ppm runs/2026-01-02_000000-fina/shot_0003.ppm \
    runs/2026-01-02_000000-fina/shot_0005.ppm runs/2026-01-03_000000-nova runs/2026-01-03_000000-nova/game.log \
    runs/2026-01-03_000000-nova/shot_0001.ppm runs/2026-01-03_000000-nova/shot_0002.ppm \
    runs/2026-01-03_000000-nova/shot_0003.ppm runs/2026-01-03_000000-nova/shot_0004.ppm \
    runs/2026-01-03_000000-nova/shot_0005.ppm \
    "== HH:MM limpeza de runs: 1 pasta(s) com mais de 7 dias, 1 com so 3 shots, N MB livres" \
    "== HH:MM limpeza de shots: 1 pasta(s) com mais de 7 dias, 0 com so 3 shots, N MB livres" > "$OUT/limpa-runs.esperado"
compara limpa-runs "$OUT/limpa-runs.txt" "$OUT/limpa-runs.esperado" || falhas=$((falhas + 1))
# 2026-11-18: no bash 3.2, cada "done < <(...)" de uma funcao deixa um descritor aberto, e a limpa_runs de 323 pastas
# passou do limite de 256. Nenhum script do lab usa mais < <(...). A limpa_runs roda com 120 pastas num limite de 64
casos=$((casos + 1))
{   ps_pat='< <''('   # partido em dois: esta linha nao conta como um uso
    grep -nF "$ps_pat" "$HERE"/*.sh "$HERE"/lib/*.sh "$HERE"/etapas/*.sh | grep -v ':[0-9]*: *#' | sed "s|$HERE/||" | sed 's/^/process substitution: /'
    rm -rf "$OUT/fd"; mkdir -p "$OUT/fd/runs"
    for i in $(seq -w 1 120); do
        mkdir "$OUT/fd/runs/fd-teste-$i"; for k in 1 2 3 4 5; do : > "$OUT/fd/runs/fd-teste-$i/shot_000$k.ppm"; done
        touch -t "$(date -v-2d +%Y%m%d%H%M)" "$OUT/fd/runs/fd-teste-$i"
    done
    ( ulimit -n 64; eval "$(awk '/^limpa_runs\(\) *\{/,/^}/' "$HERE/base_main.sh")"; limpa_runs "$OUT/fd/log" "$OUT/fd/runs" ) 2>&1 |
        sed -E 's/^== [0-9:]+ /== HH:MM /; s|'"$OUT"'|OUT|; s/, [0-9]+ MB livres/, N MB livres/'
    echo "shots que ficaram: $(ls "$OUT"/fd/runs/*/shot_*.ppm | wc -l | tr -d ' '), os da pasta 001: $(ls "$OUT/fd/runs/fd-teste-001" | tr '\n' ' ')"
} > "$OUT/descritores.txt" 2>&1
printf '%s\n' "== HH:MM limpeza de OUT/fd/runs: 0 pasta(s) com mais de 7 dias, 120 com so 3 shots, N MB livres" \
    "shots que ficaram: 360, os da pasta 001: shot_0001.ppm shot_0003.ppm shot_0005.ppm " > "$OUT/descritores.esperado"
compara descritores "$OUT/descritores.txt" "$OUT/descritores.esperado" || falhas=$((falhas + 1))
# 2026-11-16: atualiza_main move a wt-main para a origin/main quando ela esta limpa e nenhuma outra passada vive. Com a
# trava de uma passada viva (um sleep), ela fica e avisa
casos=$((casos + 1))
am=$OUT/am; rm -rf "$am"; mkdir -p "$am/home/snx-lab/logcls/testes"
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
mkdir -p "$HERE/testes" && sort -k3 -rn "$OUT/tempos.txt" > "$HERE/testes/tempos-pipeline.txt"   # o $OUT sai no EXIT
if [ "$falhas" -gt 0 ]; then echo "testa-pipeline: $falhas de $casos caso(s) com diferenca"; exit 1; fi
msg="testa-pipeline: $casos caso(s), todos iguais ao esperado"
[ "$pulados" -gt 0 ] && msg="$msg ($pulados pulado(s))"
echo "$msg"
exit 0
