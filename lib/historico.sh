# lib/historico.sh: the panel, the history of the failure, the diary and the base app. snx-etapas.sh sources this file at this place, so its code runs in the same order as before the split
# (2026-11-04). It is not a program: run snx-etapas.sh.
# lista_probes CATEGORIA: os diagnosticos de probes/ cuja descricao cita a categoria
lista_probes() {
    local f out=""
    for f in "$HERE"/probes/*.patch; do
        case $(basename "$f") in _*) continue ;; esac
        grep -q "$1" "${f%.patch}.txt" 2>/dev/null && out="$out $(basename "$f" .patch)"
    done
    printf '%s' "$out"
}

# idx_probe NOME: o numero de NOME no menu da etapa 6 (os probes/*.patch sem "_" na frente, na ordem do nome). A 6b
# e a 6d escolhem a sua probe com ele: uma categoria sem probe nao tem o numero de uma probe dela (2026-10-30)
idx_probe() {
    local f i=0
    for f in "$HERE"/probes/*.patch; do
        case $(basename "$f") in _*) continue ;; esac
        i=$((i + 1))
        [ "$(basename "$f" .patch)" = "$1" ] && { printf '%s\n' "$i"; return 0; }
    done
    return 1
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
# rodada_nova_sem_log JOGO: a etapa 1 nao pegou um log novo, e RUN ainda e a rodada de antes, que ja terminou. O PAROU
# entrava no relatorio dela (rodadas-switch2/2026-11-05_000707/relatorio.md:15, 7 h 26 min depois do primeiro PAROU).
# Uma rodada nova, com o cabecalho dela (a hora de inicio e o jogo), recebe o PAROU
rodada_nova_sem_log() {
    novo jogo.log && return 0
    nova_rodada
    printf '# Rodada automatica %s, %s\n\n' "$(date '+%Y-%m-%d %H:%M')" "$1" > "$RUN/relatorio.md"
}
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
    t=$(awk -F'\t' -v p="$TARGET${SNX_SW2:+$([ "$SNX_SW2" = 1 ] && echo -sw2)}" -v e="$1" '$1 == p && $2 == e {print $3}' "$HERE/tempos.tsv" 2>/dev/null | tail -10 |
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
        printf '%s\t%s\t%s\n' "$TARGET${SNX_SW2:+$([ "$SNX_SW2" = 1 ] && echo -sw2)}" "$PAINEL_ETAPA" $((agora - PAINEL_T)) >> "$HERE/tempos.tsv"
    fi
    # Ctrl+Esc, "no fim da etapa" (M544): a etapa de antes acabou, e a etapa $e nao comeca. Sem PAINEL_ETAPA, o
    # "painel fim" do EXIT nao grava em tempos.tsv uma etapa que nao rodou. Num subshell (a rodada de etapas/auto.sh), o
    # status 5 encerra a rodada, e o laco das rodadas limpa a maquina. Fora de um subshell, o sair parar limpa e sai
    if [ "$e" != fim ] && parar_pedido etapa; then
        rel "PAROU: Ctrl+Esc, no fim da etapa ${PAINEL_ETAPA:-?}. A etapa $e (${PAINEL_NOMES[$e]:-}) nao comecou."
        PAINEL_ETAPA="" PAINEL_T=""
        [ "$BASH_SUBSHELL" -gt 0 ] && exit 5
        sair parar
    fi
    PAINEL_ETAPA=$e PAINEL_T=$agora
    # a hora do inicio de cada etapa no relatorio, para uma parada mostrar qual ficou presa (2026-11-16)
    rel "$e. inicio"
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
    TITULO_RODADA="R${volta:-?}"
    titulo_janela "$e/10 $nome"
    printf '\n%s+-- %s | %s | rodada %s%s | %s%s\n' "$B" "${AUTO_JOGO:-?}" "$TARGET" "${volta:-?}" "$([ "${maxv:-10}" -lt 1000000 ] && echo " de ${maxv:-10}")" "$(date +%H:%M)" "$N"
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
# conta_feature ARQ: as entradas de uma rodada de feature ("## HH:MM, feature #N:" de lib/experimentos.sh, "## HH:MM,
# feature-N:" de etapas/auto.sh). O passo da feature nao tenta corrigir a falha: elas nao contam como tentativas
conta_feature() { grep -cE '^## [0-9:]+, feature( #|-)[0-9]' "$1" 2>/dev/null || :; }
# historico: as tentativas de uma rodada antiga com a mesma falha, e os fatos que as medicoes de antes provaram
# (fatos.txt). Fernando, 2026-10-30: tambem no modo semi-automatico, antes do planejador, do investigador e do
# gerador, e so com os fatos medidos no commit desta rodada (base8). Precisa de jogo.log e scan.json na rodada
historico() {
    # a linha das tentativas da rodada antiga: diario_herda a escreve, junto com a do diario quando o numero e o mesmo
    HIST_N="" HIST_RODADA="" HIST_QUAL="" HIST_F=""
    [ -s "$RUN/jogo.log" ] && [ -s "$RUN/scan.json" ] || return 0
    local base8
    base8=$(git -C "$SRC" rev-parse --short=8 HEAD 2>/dev/null)
    local assin velha
    # sem o deslocamento: no Mac o crash do game-A muda de lugar dentro da mesma funcao (2026-10-29)
    assin=$(python3 -I -c "import json,re,sys;print(re.sub(r'\+[0-9a-f]+\b','',json.load(open(sys.argv[1])).get('signature') or ''))" "$RUN/scan.json")
    # e do mesmo jogo: "no failure logged" e a assinatura de todo jogo que nao falha. Em 2026-10-29 o game-E
    # recebeu as tentativas do game-G
    # idnow fica global: o fim da rodada o usa (desistidos/<id>)
    idnow=$(grep -m1 -oE '0[14][0-9A-F]{11}000' "$RUN/jogo.log" | head -1)   # -o gives each match of the line: a line with the ID two times split the diary path (2026-11-03)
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
        [ "$(grep -m1 -oE '0[14][0-9A-F]{11}000' "$velha/jogo.log" 2>/dev/null | head -1)" = "$idnow" ] && mesma_plat "$velha" || continue
        if [ -n "$alvo_agora" ]; then
            case $(cat "$velha/alvo.txt" 2>/dev/null) in "$alvo_agora"*) ;; *) continue ;; esac
        fi
        if [ "$(python3 -I -c "import json,re,sys;print(re.sub(r'\+[0-9a-f]+\b','',json.load(open(sys.argv[1])).get('signature') or ''))" "$velha/scan.json")" = "$assin" ]; then
            cp "$velha/tentativas.txt" "$RUN/tentativas.txt"
            # e o que as medicoes de antes provaram: em 2026-10-30 o plano do game-A apontou a memoria da GPU, que 4
            # medicoes ja tinham descartado (0 GPU-owned range no endereco do crash)
            local v
            for v in $(ls -1dt "$RODADAS"/*/ | sed 1d); do
                [ -s "${v}valores.txt" ] && [ "$(grep -m1 -oE '0[14][0-9A-F]{11}000' "${v}jogo.log" 2>/dev/null | head -1)" = "$idnow" ] && mesma_plat "${v%/}" &&
                # Fernando, 2026-10-30: so os fatos medidos no mesmo commit. O LimitReached do 112db409 sumiu no 254d4cb8
                grep -q -m1 "^# .*, build ${base8} " "${v}valores.txt" &&
                    { grep -hE "probe: (the crash address|page [0-9a-f]+:|svc[A-game-A-z]+ .*-> [1-9a-f])" "${v}valores.txt" \
                        | sed -E 's/^\[[^]]*\] *//; s/[0-9a-f]{7,}/ADDR/g' | head -8
                      # o caminho da etapa 6d fica com os enderecos: o codigo do jogo esta no mesmo lugar em cada rodada
                      grep -hE "^- (the instruction at|these listed addresses never ran)" "${v}valores.txt" | head -6
                      grep -hE "^- [A-game-A-z]+Region(Address|Size) = " "${v}valores.txt" | head -8; }
            # ">>": depois dos fatos desta rodada (os "hang:" da etapa 2). O ">" os apagava (2026-10-30)
            done | sort | uniq -c | sort -rn | head -30 >> "$RUN/fatos.txt"   # 30: as 8 linhas de regioes, as 6 do caminho e as de probe (12 cortava a alias, 2026-10-30)
            # M833 (2026-11-11): os fatos dos patches de log (log_patch_facts.py, etapa 9) do mesmo jogo, da mesma
            # plataforma e do mesmo commit da base, das 20 rodadas mais novas
            for v in $(ls -1dt "$RODADAS"/*/ | sed 1d | head -20); do
                [ -s "${v}fatos-patch.txt" ] && [ "$(grep -m1 -oE '0[14][0-9A-F]{11}000' "${v}jogo.log" 2>/dev/null | head -1)" = "$idnow" ] &&
                    mesma_plat "${v%/}" && grep -hF "(build ${base8})" "${v}fatos-patch.txt"
            done | sort -u | head -12 >> "$RUN/fatos.txt"
            # os fatos que uma pessoa provou a mao (fatos/<id>.txt) vem primeiro: em 2026-10-30 o replano do game-A
            # voltou ao LimitReached, que um teste sem a checagem do orcamento tinha descartado
            [ -s "$HERE/fatos/$idnow.txt" ] && { cat "$HERE/fatos/$idnow.txt"; cat "$RUN/fatos.txt"; } > "$RUN/fatos.tmp" &&
                mv "$RUN/fatos.tmp" "$RUN/fatos.txt"
            [ -s "$RUN/fatos.txt" ] && rel "historico: $(wc -l < "$RUN/fatos.txt" | tr -d ' ') fatos medidos antes (fatos.txt)"
            HIST_F=$(conta_feature "$RUN/tentativas.txt")
            HIST_N=$(( $(grep -c '^## ' "$RUN/tentativas.txt") - HIST_F )) HIST_RODADA=$(basename "$velha")
            HIST_QUAL=$([ -n "$alvo_agora" ] && echo "o mesmo aviso" || echo "a mesma falha")
            break
        fi
    done
    # os fatos de uma pessoa (fatos/<id>.txt) entram tambem sem historico: em 2026-10-30 o game-C nao tinha rodada
    # antiga, e o fato do RED de 64 bits nao chegava ao gerador
    if [ -s "$HERE/fatos/$idnow.txt" ] && ! grep -qF "$(head -1 "$HERE/fatos/$idnow.txt")" "$RUN/fatos.txt" 2>/dev/null; then
        # o "|| :": sem fatos.txt o cat falha, e o grupo inteiro falhava, sem o mv (2026-10-30)
        { cat "$HERE/fatos/$idnow.txt"; cat "$RUN/fatos.txt" 2>/dev/null || :; } > "$RUN/fatos.tmp" && mv "$RUN/fatos.tmp" "$RUN/fatos.txt"
    fi
    # a regressao de um aviso: as runs antigas do mesmo jogo e da mesma plataforma, com qualquer alvo, cada uma com o
    # commit da base (o "build" do scan.json) e se o aviso esta no jogo.log. Da mais nova para a mais antiga: a ultima
    # base sem o aviso e a primeira base com ele vao para o scan.json ("regressao"), com o git log curto entre as duas,
    # e o plan.py as poe no prompt. O filtro do alvo.txt de cima nao serve aqui: toda run que ele deixa ja tinha o aviso
    if [ -n "$alvo_agora" ]; then
        local reg
        reg=$(python3 -I - "$RUN" "$alvo_agora" "$idnow" "$TARGET" "$SRC" $(ls -1dt "$RODADAS"/*/ | sed 1d) <<'PY'
import json, os, re, subprocess, sys
run, alvo, gid, plat, src = sys.argv[1:6]
parts = alvo.split()
def tem(log):  # the match of etapas/auto.sh on the whole warning (alvo.txt)
    for l in open(log, encoding="utf-8", errors="replace"):
        if (alvo in l) if len(parts) != 3 or len(parts[2]) >= 6 else \
                re.search(r"\b%s\b.*\b%s\b" % (re.escape(parts[1]), re.escape(parts[2])), l):
            return True
    return False
def base(d):  # "ScarletNX detached 88ba927, committed ...": the commit of the build
    try:
        m = re.search(r"ScarletNX \S+ ([0-9a-f]{7,40})\b", json.load(open(os.path.join(d, "scan.json"))).get("build") or "")
    except (OSError, ValueError):
        return None
    return m.group(1) if m else None
com, rcom, sem, rsem = base(run), os.path.basename(run), None, None
for d in [x.rstrip("/") for x in sys.argv[6:]] if com else []:
    log = os.path.join(d, "jogo.log")
    if not os.path.isfile(log):
        continue
    m = re.search(r"0[14][0-9A-F]{11}000", open(log, encoding="utf-8", errors="replace").read())
    pf = os.path.join(d, "plataforma.txt")
    if not m or m.group(0) != gid or (open(pf).read().strip() != plat if os.path.exists(pf) else plat == "sim"):
        continue
    b = base(d)
    if not b:
        continue
    if tem(log):
        com, rcom = b, os.path.basename(d)
    else:
        sem, rsem = b, os.path.basename(d)
        break
if sem and sem != com:
    r = subprocess.run(["git", "-C", src, "log", "--oneline", "-30", "%s..%s" % (sem, com)], capture_output=True, text=True)
    scan = json.load(open(os.path.join(run, "scan.json")))
    scan["regressao"] = {"ultima_sem": sem, "rodada_sem": rsem, "primeira_com": com, "rodada_com": rcom,
                         "commits": r.stdout.strip() if r.returncode == 0 else ""}
    json.dump(scan, open(os.path.join(run, "scan.json"), "w"), ensure_ascii=False)
    print("a ultima base sem o aviso e %s (%s), a primeira com ele e %s (%s), %d commit(s) entre as duas" % (
        sem, rsem, com, rcom, len(r.stdout.split("\n")) if r.returncode == 0 and r.stdout.strip() else 0))
PY
)
        [ -n "$reg" ] && rel "historico: $reg (regressao no scan.json)"
        # o aviso nas outras plataformas: as runs do mesmo jogo em todas as pastas de rodadas (rodadas, rodadas-ios,
        # rodadas-sim, rodadas-switch2, rodadas-ios-switch2), com o mesmo teste do aviso de cima. A plataforma e a do
        # plataforma.txt ($TARGET: ios, sim, macos), ou a da pasta numa run sem ele. A linha vai para os fatos do plan.py,
        # para o planejador saber se o aviso e do caminho de uma plataforma (o MoltenVK do Mac) ou do runtime comum
        local plats
        plats=$(python3 -I - "$RUN" "$alvo_agora" "$idnow" "$TARGET" "$HERE"/rodadas*/ <<'PY'
import os, re, sys
run, alvo, gid, plat = sys.argv[1:5]
parts = alvo.split()
def tem(log):  # the same match as the regression above (alvo.txt)
    for l in open(log, encoding="utf-8", errors="replace"):
        if (alvo in l) if len(parts) != 3 or len(parts[2]) >= 6 else \
                re.search(r"\b%s\b.*\b%s\b" % (re.escape(parts[1]), re.escape(parts[2])), l):
            return True
    return False
def jogo(log):  # the first title ID of the log, as the grep -m1 of historico
    for l in open(log, encoding="utf-8", errors="replace"):
        m = re.search(r"0[14][0-9A-F]{11}000", l)
        if m:
            return m.group(0)
    return None
nomes = {"macos": "mac", "ios": "iphone", "sim": "simulador"}
com = {p: 0 for p in nomes}
total = {p: 0 for p in nomes}
if plat in nomes:
    com[plat], total[plat] = 1, 1   # this run has the warning: it is its goal
eu = os.path.realpath(run)
for pasta in [x.rstrip("/") for x in sys.argv[5:]]:
    if pasta.endswith("-simbolos") or not os.path.isdir(pasta):
        continue
    nome_pasta = os.path.basename(pasta)
    for r in sorted(os.listdir(pasta), reverse=True):
        d = os.path.join(pasta, r)
        log = os.path.join(d, "jogo.log")
        if os.path.realpath(d) == eu or not os.path.isfile(log):
            continue
        pf = os.path.join(d, "plataforma.txt")
        if os.path.exists(pf):
            p = open(pf).read().strip()
        else:
            p = "ios" if "-ios" in nome_pasta else "sim" if "-sim" in nome_pasta else "macos"
        if p not in nomes or total[p] >= 10 or jogo(log) != gid:
            continue
        total[p] += 1
        if tem(log):
            com[p] += 1
sim_ = ["%s (%d de %d runs)" % (nomes[p], com[p], total[p]) for p in nomes if com[p]]
nao = ["%s (%d runs)" % (nomes[p], total[p]) for p in nomes if total[p] and not com[p]]
sem = [nomes[p] for p in nomes if not total[p]]
out = 'o aviso "%s" nas runs do mesmo jogo (as 10 mais novas de cada plataforma): aparece em %s' % (alvo, ", ".join(sim_) or "nenhuma")
if nao:
    out += ". Nao aparece em %s" % ", ".join(nao)
if sem:
    out += ". Sem runs do jogo em %s" % ", ".join(sem)
print(out)
PY
)
        [ -n "$plats" ] && printf '%s\n' "$plats" >> "$RUN/fatos.txt" &&
            rel "historico: ${plats#o aviso * nas runs do mesmo jogo (as 10 mais novas de cada plataforma): } (fatos.txt)"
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
    if ! git -C "$src" apply --check --recount -C1 "$diff" 2> "$diff.hunk-erro"; then
        # qual hunk falhou: o git diz "error: patch failed: <arquivo>:<linha>" (2026-11-16). Antes, so "nao aplica"
        sed -nE 's/^error: patch failed: (.*)/hunk falhou em \1/p' "$diff.hunk-erro"
        rm -f "$diff.hunk-erro"
        return 1
    fi
    tmp=$(mktemp -d)
    git -C "$tmp" init -q && git -C "$tmp" config user.email lab@localhost && git -C "$tmp" config user.name lab || { rm -rf "$tmp"; return 1; }
    while IFS= read -r f; do
        [ -f "$src/$f" ] || continue
        mkdir -p "$tmp/$(dirname "$f")" && cp "$src/$f" "$tmp/$f"
    done <<< "$(git -C "$src" apply --numstat --recount -C1 "$diff" 2> /dev/null | cut -f3)"
    # --index e diff --cached: um arquivo que o patch cria nao esta no indice, e o git diff sem --cached o deixava fora
    git -C "$tmp" add -A && git -C "$tmp" commit -q -m base &&
        git -C "$tmp" apply --recount -C1 --index "$diff" && git -C "$tmp" diff --cached > "$diff.ajustado" &&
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
# o diario de uma falha: progresso/<jogo>-<plataforma>/<assinatura>.md (e aviso-<hash> quando o objetivo e um aviso).
# Cada rodada com essa falha junta nele as suas tentativas (o que cada gerador tentou e o que o build, o ctest e o
# jogo disseram). Cada rodada entra com um cabecalho "# rodada" (a plataforma, a base e a marca "rodada de feature")
# e a linha "- plano desta rodada" com os lugares do plano.json. A objecao aberta do 4v ao plano tambem entra
# (diario_junta). Ele nunca e sobrescrito, nem quando a main muda, e a rodada seguinte o le inteiro como o
# tentativas.txt (o gen_patch.py manda as ultimas 8)
diario_de() {
    local slug alvo
    alvo=""
    [ "$(python3 -I -c "import json,sys;print(json.load(open(sys.argv[1])).get('outcome'))" "$RUN/scan.json" 2>/dev/null)" = "no failure logged" ] && alvo=$(alvo_aviso "$RUN/scan.json")
    if [ -n "$alvo" ]; then
        # o objetivo e um aviso: a chave leva um hash do texto do aviso, para as tentativas de outros avisos do mesmo
        # jogo nao entrarem na conta deste (2026-11-09). A assinatura fica so para as falhas com crash
        slug=$(printf '%s' "$alvo" | shasum | cut -c1-16)
        printf '%s/progresso/%s-%s/aviso-%s.md' "$HERE" "${idnow:-jogo}" "$TARGET" "${slug:-sem-aviso}"
    else
        slug=$(printf '%s' "$(assin_de "$RUN/scan.json")" | tr -c 'A-game-A-z0-9._-' '_' | cut -c1-80)
        printf '%s/progresso/%s-%s/%s.md' "$HERE" "${idnow:-jogo}" "$TARGET" "${slug:-sem-assinatura}"
    fi
}
diario_herda() {
    local d nd nf="" primeira
    d=$(diario_de)
    printf '%s\n' "$d" > "$RUN/.diario"
    # a rodada antiga e o diario com o mesmo numero de tentativas: uma linha so, com a data da primeira tentativa (o
    # primeiro "# rodada" do diario). Sem diario, ou com outro numero, a linha da rodada antiga fica como antes
    nd=""; [ -s "$d" ] && nf=$(conta_feature "$d") && nd=$(( $(grep -c '^## ' "$d") - nf ))
    if [ -n "${HIST_N:-}" ] && [ "$nd" = "$HIST_N" ]; then
        primeira=$(sed -n 's/^# rodada \([^ ]*\) .*/\1/p' "$d" | head -1)
        ultima=$(sed -n 's/^# rodada \([^ ]*\) .*/\1/p' "$d" | tail -1)
        cp "$d" "$RUN/tentativas.txt" &&
            rel "historico: $nd tentativas em $(grep -c '^# rodada ' "$d") run(s) distintas, a primeira em ${primeira:-$HIST_RODADA}, a ultima em ${ultima:-$HIST_RODADA}, com $HIST_QUAL, no diario da falha $(basename "$(dirname "$d")")"
    else
        [ -n "${HIST_N:-}" ] && rel "historico: $HIST_N tentativas (e ${HIST_F:-0} de feature) de $HIST_RODADA, com $HIST_QUAL"
        [ -s "$d" ] && cp "$d" "$RUN/tentativas.txt" && rel "historico: o diario da falha ($nd tentativas e $nf de feature, $(basename "$(dirname "$d")"))"
    fi
    # a objecao do 4v que o patch da rodada de antes nao resolveu (diario_junta) entra nos fatos do planejador como
    # hipotese aberta: em 2026-11-05 o patch do ring partiu de um plano com "Look for the other ~1200 MiB first"
    local obj
    [ -s "$d" ] && obj=$(awk '/^# rodada /{o=""} /^- objecao aberta do 4v/{o=$0} END{print o}' "$d")
    [ -n "${obj:-}" ] && printf 'hipotese aberta, nao medida: %s\n' "${obj#- }" >> "$RUN/fatos.txt" &&
        rel "historico: a objecao do 4v que o patch de antes nao resolveu entra nos fatos (hipotese aberta)"
    stat -f %z "$RUN/tentativas.txt" 2>/dev/null > "$RUN/.herdado" || echo 0 > "$RUN/.herdado"
}
diario_junta() {
    local d h nm_motivo nm_valores
    [ -s "$RUN/.diario" ] && [ -s "$RUN/tentativas.txt" ] || return 0
    d=$(cat "$RUN/.diario"); h=$(cat "$RUN/.herdado" 2>/dev/null || echo 0)
    mkdir -p "$(dirname "$d")"
    [ "$(stat -f %z "$RUN/tentativas.txt")" -gt "${h:-0}" ] || return 0
    # a rodada de feature (o "4f. feature #" no relatorio) fica marcada no cabecalho dela no diario
    { printf '\n# rodada %s (%s, base %s%s)\n' "$(basename "$RUN")" "$TARGET" "$(git -C "$SRC" rev-parse --short=8 HEAD 2>/dev/null)" \
        "$(grep -q '4f\. feature #' "$RUN/relatorio.md" 2>/dev/null && echo ', rodada de feature')"
      # o plano que os geradores desta rodada usaram (os lugares do plano.json): cada "## HH:MM, gerador: resultado"
      # abaixo ja tem a hora, o gerador e o resultado, e a rodada seguinte ve o plano ao lado deles (2026-11-07_030037: 15
      # tentativas no mesmo dia, sem o plano de cada uma)
      [ -s "$RUN/plano.json" ] && printf -- '- plano desta rodada: %s\n' \
          "$(python3 -I -c "import json,sys;d=json.load(open(sys.argv[1]));print(', '.join('%s:%d' % (x['file'].split('/')[-1], x['first']) for x in d.get('places',[])) or 'sem lugar')" "$RUN/plano.json" 2>/dev/null)"
      tail -c +$((h + 1)) "$RUN/tentativas.txt"
      # a rodada seguinte parte do patch desta: a objecao do 4v ao plano fica no diario, com o lugar do patch, para a
      # rodada seguinte nao voltar ao mesmo lugar (2026-11-05_070708: o ring explicava 190 de 1390 MiB)
      if grep -q 'A rodada seguinte parte deste patch' "$RUN/relatorio.md" 2>/dev/null && [ -s "$RUN/patch.diff" ] &&
          grep -q '^PROBLEMA' "$RUN/valida-plan.txt" 2>/dev/null; then
          printf -- '- objecao aberta do 4v ao plano da rodada %s, que o patch em %s nao resolveu: %s\n' "$(basename "$RUN")" \
              "$(awk '/^\+\+\+ b\//{f=substr($0,7)} /^@@/{split($3,a,",");printf "%s:%s ",f,substr(a[1],2)}' "$RUN/patch.diff")" \
              "$(tr '\n' ' ' < "$RUN/valida-plan.txt")"
      fi
      # as condicoes que a medicao desta rodada nao mediu (a etapa 6 ou a 6c sem valores): a rodada seguinte com a mesma
      # falha nao as pede de novo (etapas/auto.sh as leva ao investigador, em nao-medido.txt, fora do fatos.txt)
      if [ -s "$RUN/investigacao.json" ]; then
          nm_motivo=$(grep -m1 -E '^- [0-9:]+ (PAROU: a medicao nao gravou|6\. a medicao nao gravou)' "$RUN/relatorio.md" 2>/dev/null |
              sed -E 's/^- [0-9:]+ //' | cut -c1-120)
          if [ -z "$nm_motivo" ] && grep -q '6b\. probe nova' "$RUN/relatorio.md" 2>/dev/null &&
              ! grep -q '6c\. medicao com' "$RUN/relatorio.md" 2>/dev/null; then
              nm_motivo="6c sem valores"
          fi
          nm_valores=$(python3 -I -c "import json,sys;print(' | '.join(str(v) for v in json.load(open(sys.argv[1])).get('values_needed',[])))" "$RUN/investigacao.json" 2>/dev/null)
          if [ -n "$nm_motivo" ] && [ -n "$nm_valores" ]; then
              printf -- '- nao medido: %s (motivo: %s)\n' "$nm_valores" "$nm_motivo"
          fi
      fi
      # guardar resumo curto da resposta dos geradores que não produziram patch
      if [ ! -s "$RUN/patch.diff" ] && [ -s "$RUN/patch-reply.md" ]; then
          # extrai a primeira linha significativa como resumo (motivo e ponto no plano)
          resumo=$(sed -n '/^```/,/^```/!p' "$RUN/patch-reply.md" | head -n1 | tr -d '\n')
          [ -n "$resumo" ] && printf -- '- resumo gerador sem patch: %s\n' "$resumo"
      fi; } >> "$d"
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
    # o plano da rodada que gerou o candidato: o 7v da fila julga o candidato por ele, e nao pelo plano novo
    [ ! -s "$RUN/plano.json" ] || cp "$RUN/plano.json" "${f%.diff}.plano.json"
    printf '%s\n' "$f"
}
candidato_tira() { [ -n "${1:-}" ] && rm -f "$1" "${1%.diff}.assin" "${1%.diff}.plano.json"; return 0; }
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
# base_estado SRC: o estado dos arquivos do codigo da base (src/, tests/), vazio quando a base esta limpa (M274)
# The hash of the diff too: a file that was already dirty and changes again keeps the same status line
base_estado() {
    local st
    st=$(git -C "$1" status --porcelain -- src tests 2>/dev/null)
    [ -n "$st" ] && printf '%s\n%s\n' "$st" "$(git -C "$1" diff HEAD -- src tests 2>/dev/null | shasum | cut -c1-12)"
    return 0
}
# base_confere SRC ESTADO_ANTES QUEM: QUEM mudou a base? Grava o diff em RUN/base-mudou.diff e avisa. Uma base que
# estava limpa volta a ficar limpa (o codigo da base e so commits). Uma base que ja estava suja fica como esta
base_confere() {
    local src=$1 antes=$2 quem=$3 agora
    agora=$(base_estado "$src")
    [ "$agora" = "$antes" ] && return 0
    # the new files of QUEM go in the diff too: add -N puts them in the index with no content, so diff HEAD shows them.
    # The reset takes them out of the index again, and the clean below removes them from a base that was clean
    local novos
    novos=$(git -C "$src" status --porcelain -uall -- src tests 2>/dev/null | sed -n 's/^?? //p')
    [ -n "$novos" ] && printf '%s\n' "$novos" | while IFS= read -r f; do git -C "$src" add -N -- "$f"; done
    git -C "$src" diff HEAD -- src tests > "$RUN/base-mudou.diff" 2>/dev/null
    [ -n "$novos" ] && printf '%s\n' "$novos" | while IFS= read -r f; do git -C "$src" reset -q -- "$f"; done
    if [ -z "$antes" ]; then
        # file by file: a missing tests/ folder makes "checkout -- src tests" fail and restore nothing
        git -C "$src" diff --name-only -z HEAD -- src tests | xargs -0 git -C "$src" checkout -q HEAD -- 2>/dev/null
        git -C "$src" clean -fdq -- src tests
        rel "AVISO: $quem mudou arquivos na base ($src). O diff esta em base-mudou.diff, e a base voltou ao commit."
    else
        rel "AVISO: $quem mudou arquivos na base ($src), que ja estava suja. O diff esta em base-mudou.diff. Limpe a base a mao."
    fi
}
# base_suja_no_inicio SRC: no inicio da passada, a base com mudancas que nao sao commits (M274). Guarda o diff e avisa:
# as medidas da passada sairiam de um codigo que nenhum commit tem
base_suja_no_inicio() {
    local src=$1 f
    [ -n "$(base_estado "$src")" ] || return 0
    f=$RODADAS/base-suja-$(date +%Y-%m-%d_%H%M).diff
    git -C "$src" diff -- src tests > "$f" 2>/dev/null
    aviso "A base $src tem mudancas que nao sao commits ($(base_estado "$src" | wc -l | tr -d ' ') arquivos, diff em $f)."
    aviso "As medidas desta passada saem desse codigo. Limpe a base (git -C $src checkout -- src tests) se elas nao sao suas."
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
    # o iPhone e um so: o app novo tira o da outra passada do iPhone (Switch 1 em rodadas-ios, Switch 2 em
    # rodadas-ios-switch2). Ela le "desconhecido" e instala a base dela de novo (revisao EGM, 2026-11-06)
    local outra=$HERE/rodadas-ios-switch2
    [ "${SNX_SW2:-0}" = 1 ] && outra=$HERE/rodadas-ios
    [ "$outra" != "$RODADAS" ] && [ -d "$outra" ] && echo desconhecido > "$outra/.app-ios"
    if [ -z "${SNX_IOS_SEM_JIT:-}" ]; then
        SRC=$TESTE nice -n 10 "$HOME/snx-lab/iphone/install-scarletnx.sh" --no-pull || return
        guarda_simbolos "$TESTE/build/ios/scarletnx.app/scarletnx"
        return
    fi
    local g=${AUTO_JOGO:-$(grep -a -m1 -oE '0[14][0-9A-F]{11}000' "$RUN/jogo.log" 2>/dev/null)} rec=--no-recompile
    [ -n "$g" ] || g=$(game_id "${JOGO:-game-A}")
    { [ "$1" = base ] || { [ "$1" = medida ] && [ -n "${PROBE_PCS:-}" ]; }; } && rec=""
    # SNX_IOS_NO_RECOMPILE=1 (2026-11-06): the game code of the last base install stays. The tipo runtime of a theory
    # installs one app for each variant, and its patches never change the game code (the ABI check)
    [ -n "${SNX_IOS_NO_RECOMPILE:-}" ] && rec=--no-recompile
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
# codigo_ios_abi: o codigo do jogo no iPhone tem de ser do SNX_ABI do app da base, ou o app sai antes do log ("The
# recompiled code is from another ScarletNX version"). Em 2026-11-13 o pack era de 269ce0d21 (ABI 17), o app da
# branch iphone era do 18, e o pre-voo parou sem log. Com outro ABI: recompile-ios.sh com o build de macOS da $TESTE
# e push-game-ios.sh --code-only. O ABI do codigo no iPhone vem do commit gravado em pushed-from.txt (se faltar, ou
# se for de outro ABI, o codigo e enviado de novo; o built-from.txt do pack so diz se precisa recompilar). Um jogo de
# Switch 2 nao tem NSP em $GAMES: ele recompila a pasta extraida $DATA/cache/work/<ID>, como o recompila-mac.sh (M1060)
# container_ios_pronto: o afcclient le a pasta Documents do app. Em 2026-11-18, logo depois do install, o afcclient e o
# devicectl falharam por menos de 1 min, e o push-game-ios.sh saiu sem mensagem (o phone_put manda a saida do devicectl
# para /dev/null, e o iphone/ e so leitura). Espera ate 180 s pelo container
container_ios_pronto() {
    local i
    for i in $(seq 1 18); do
        limite 20 afcclient $(rede) -u "$UDID" --container "$BUNDLE" -- ls Documents >/dev/null 2>&1 && return 0
        sleep 10
    done
    return 1
}
# diagnostico_ios: o que o afcclient e o devicectl dizem agora, para o log nomear a causa de um envio que falhou
diagnostico_ios() {
    aviso "afcclient ls Documents: $(limite 20 afcclient $(rede) -u "$UDID" --container "$BUNDLE" -- ls Documents 2>&1 | tail -2 | tr '\n' ' ')"
    aviso "devicectl: $(limite 30 xcrun devicectl device info details --device "$UDID" 2>&1 | grep -E 'Transport Type|Device State|ERROR|rror' | head -3 | tr '\n' ' ')"
    aviso "app no iPhone: $(limite 30 xcrun devicectl device info apps --device "$UDID" --bundle-id "$BUNDLE" 2>&1 | grep -E "$BUNDLE|ERROR|rror" | head -2 | tr '\n' ' ')"
}
# envia_codigo_ios ID: o push-game-ios.sh --code-only, depois que o container do app responde. Se o envio falha, o log
# recebe o diagnostico, e o envio roda mais uma vez quando o container responde de novo
envia_codigo_ios() {
    container_ios_pronto || { erro "O container do app no iPhone não respondeu em 180 s."; diagnostico_ios; return 1; }
    "$HOME/snx-lab/iphone/push-game-ios.sh" "$1" --code-only < /dev/null && return 0
    aviso "O envio do código de $1 falhou."
    diagnostico_ios
    container_ios_pronto && "$HOME/snx-lab/iphone/push-game-ios.sh" "$1" --code-only < /dev/null
}
# codigo_ja_no_iphone LOCAL ID: o arquivo LOCAL esta em Documents/recompiled/ID/ do app, com o mesmo tamanho e uma
# data mais nova que a do LOCAL (a copia foi feita depois do build). O ls -l do afcclient da "14 Nov 2026 16:43:40"
codigo_ja_no_iphone() {
    local o
    o=$(limite 20 afcclient $(rede) -u "$UDID" --container "$BUNDLE" -- ls -l "Documents/recompiled/$2/${1##*/}" 2>/dev/null) ||
        return 1
    printf '%s\n' "$o" | awk -v n="$(wc -c < "$1" | tr -d ' ')" -v l="$(stat -f %m "$1")" '
        BEGIN { split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", m, " "); for (i in m) mi[m[i]] = i }
        $5 == n && ($7 in mi) {
            cmd = "date -j -f \"%Y %m %d %H:%M:%S\" \"" $8 " " mi[$7] " " $6 " " $9 "\" +%s 2>/dev/null"
            t = ""; cmd | getline t; close(cmd); if (t != "" && t + 0 >= l + 0) f = 1 }
        END { exit !f }'
}
codigo_ios_abi() {
    local g=${AUTO_JOGO:-$(game_id "${JOGO:-game-A}")} pack from abi_pack abi_app pushed abi_pushed= abi_velho=
    pack=${PACKS:-$HOME/snx-lab/packs-ios}/$g
    from=$(cat "$pack/built-from.txt" 2>/dev/null)
    # If the pack does not exist or the code object is missing, treat the ABI as unknown
    # (abi_pack empty) so the function will trigger a recompile.
    if [ -z "$from" ] || [ ! -f "$pack/${g}_code.snxobj" ]; then
        abi_pack=
    else
        abi_pack=$(git -C "$TESTE" show "$from:src/common/cpu/aarch64/cpu.h" 2>/dev/null |
            sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p')
    fi
    abi_app=$(sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p' "$TESTE/src/common/cpu/aarch64/cpu.h")
    # M1305: o mesmo SNX_ABI nao basta. Os arquivos do ABI que mudaram desde o pack tornam o pack velho (codigo_velho)
    if [ -n "$abi_pack" ] && [ "$abi_pack" = "$abi_app" ] && codigo_velho "$pack" "$TESTE"; then
        aviso "O pack de $g e do ABI $abi_app, mas os arquivos do ABI mudaram desde ${from:0:9}: recompilando e enviando (4 a 60 min)."
        abi_pack= abi_velho=1
    fi
    # pushed-from.txt: o commit do codigo que o push-game-ios.sh levou ao iPhone (gravado so depois de um push que deu
    # certo). Sem ele, ou com outro ABI, o codigo e enviado de novo
    pushed=$(cat "$pack/pushed-from.txt" 2>/dev/null)
    [ -z "$pushed" ] || abi_pushed=$(git -C "$TESTE" show "$pushed:src/common/cpu/aarch64/cpu.h" 2>/dev/null |
        sed -nE 's/^#define SNX_ABI ([0-9]+).*/\1/p')

    # Sempre registrar os ABIs no log, mesmo quando são iguais.
    if [ -n "${abi_velho:-}" ]; then
        :   # o aviso de cima ja disse por que
    elif [ -z "$abi_pack" ]; then
        aviso "O pack de $g não contém informação de ABI (ABI desconhecido). Recompilando para garantir compatibilidade."
    elif [ "$abi_pack" = "$abi_app" ]; then
        info "ABI do pack ($abi_pack) coincide com o ABI do app ($abi_app)."
    else
        aviso "O código de $g no iPhone é do ABI $abi_pack e o app é do ABI $abi_app: recompilando e enviando (4 a 60 min)."
    fi

    # Se o código que está no iPhone é do ABI do app, não é necessário recompilar nem enviar.
    [ -z "${abi_velho:-}" ] && [ -n "$abi_pushed" ] && [ "$abi_pushed" = "$abi_app" ] && [ "$pushed" = "$from" ] && return 0

    # o pack ja e do ABI do app, e o iPhone ja tem o codigo dele (o mesmo tamanho, e uma copia mais nova que o pack):
    # so grava o pushed-from.txt. Em 2026-11-18, logo depois do install, o afcclient e o devicectl falharam por um
    # minuto, e o envio de 430 MB que ja estavam no iPhone parou a passada duas vezes. O pack de 2026-11-14 foi enviado
    # sem gravar o pushed-from.txt, e cada passada enviava o codigo de novo
    if [ -n "$abi_pack" ] && [ "$abi_pack" = "$abi_app" ] && codigo_ja_no_iphone "$pack/${g}_code.snxobj" "$g"; then
        info "O código de $g no iPhone já é o do pack ($from): não envia de novo."
        cp "$pack/built-from.txt" "$pack/pushed-from.txt"
        return 0
    fi

    if [ -n "$abi_pack" ] && [ "$abi_pack" = "$abi_app" ]; then
        :   # o pack já é do ABI do app, mas não chegou ao iPhone: só envia
    elif is_sw2 "$g"; then
        # num subshell: o usa_home_do_jogo muda LAB_HOME e DATA so para esta recompilacao
        ( usa_home_do_jogo "$g"
          HOME=$LAB_HOME nice -n 10 "$TESTE/build/macos/scarletnx" -r --target ios --outdir "$PACKS" -- "$DATA/cache/work/$g" < /dev/null &&
              codigo_carimba "$pack" "$TESTE" )
    else
        SRC=$TESTE nice -n 10 "$HOME/snx-lab/iphone/recompile-ios.sh" "$g" < /dev/null && codigo_carimba "$pack" "$TESTE"
    fi &&
        { info "Enviando o código ($(( $(wc -c < "$pack/${g}_code.snxobj") / 1048576 )) MB) pelo Wi‑Fi: uns $(( $(wc -c < "$pack/${g}_code.snxobj") / 1048576 / 42 + 1 )) min a 0,7 MB/s"
          envia_codigo_ios "$g" &&
              cp "$pack/built-from.txt" "$pack/pushed-from.txt"; } ||
        { erro "O código de $g não foi recompilado ou enviado para o ABI $abi_app."; return 1; }
}
instala_base_ios() {
    local src=$1 diff=$2 extra rc=0 hash
    echo desconhecido > "$RODADAS/.app-ios"   # o app do iPhone: base, teste ou desconhecido (os experimentos de ini)
    hash=$(probes_hash)   # antes do build: uma probe que muda durante o build vale para a proxima base
    limpa_teste && git -C "$TESTE" checkout -q --detach "$(git -C "$src" rev-parse HEAD)" || return 1
    if [ -s "$diff" ]; then git -C "$TESTE" apply --recount "$diff" || { limpa_teste; return 1; }; fi
    local postas=""   # as probes aplicadas, menos o _autorun: as que podem sair se nao compilam
    for extra in "$HERE"/probes/_*.patch; do
        [ -f "$extra" ] || continue
        case $(basename "$extra") in
        _autorun*) git -C "$TESTE" apply "$(probe_patch "$extra")" || { erro "$(basename "$extra") nao aplica na base."; limpa_teste; return 1; } ;;
        *) if aplica_lab "$TESTE" "$(probe_patch "$extra")"; then postas="$postas $extra"
           else aviso "$(basename "$extra") nao aplica na base: ficou de fora"; fi ;;
        esac
    done
    for extra in $(probes_sempre); do
        if aplica_lab "$TESTE" "$(probe_patch "$extra")"; then postas="$postas $extra"
        else aviso "$extra (sempre ligada) nao aplica na base: ficou de fora"; fi
    done
    # o que vai no app, no comeco do log: em 2026-10-31 o app da base saiu "d22bbab" sem -dirty e sem o autorun, e o log
    # nao dizia o que a wt-test tinha na hora do build
    { printf 'base: %s, probes %s\n' "$(git -C "$TESTE" describe --always --dirty --abbrev=8)" "$hash"; git -C "$TESTE" diff --stat; } > "$RODADAS/base-instalada.txt"
    andamento "$RODADAS/base-instalada.txt"
    # uma probe que aplica mas nao compila nesta base sai sozinha, como na etapa 6 (medir.sh). Em 2026-11-13 a
    # vma-heaps chamava a VMA, que a branch iphone trocou pelo alocador proprio, e a base inteira nao instalou
    local cc f p ruins=""
    if ! cc=$(python3 -I "$HERE/check_compile.py" "$TESTE" 2>&1); then
        printf '%s\n' "$cc" >> "$RODADAS/base-instalada.txt"
        for f in $(printf '%s\n' "$cc" | sed -n 's/^\(src\/[^ ]*\) .*does not compile.*/\1/p' | sort -u); do
            for p in $postas; do
                grep -q "^+++ b/$f\$" "$(probe_patch "$p")" 2>/dev/null && case " $ruins " in *" $p "*) ;; *) ruins="$ruins $p" ;; esac
            done
        done
        for p in $ruins; do tira_lab "$TESTE" "$(probe_patch "$p")"; done
        if [ -n "$ruins" ] && python3 -I "$HERE/check_compile.py" "$TESTE" >> "$RODADAS/base-instalada.txt" 2>&1; then
            aviso "Nao compilam na base, ficaram de fora:$(for p in $ruins; do printf ' %s' "$(basename "$p")"; done)"
        else
            erro "A base nao compila ($RODADAS/base-instalada.txt)."; limpa_teste; return 1
        fi
    else
        printf '%s\n' "$cc" >> "$RODADAS/base-instalada.txt"
    fi
    { antes_de_pesar "o build" && stale_sdk_fix "$TESTE/build/ios"; stale_sdk_fix "$TESTE/build/macos"
      instala_app_ios base; } >> "$RODADAS/base-instalada.txt" 2>&1 || rc=1
    # uma probe que compila mas nao linka sai, e o build roda mais uma vez. Em 2026-11-13 a render-enable chamava
    # plat_ns() em nvn_draw.c, e o teste snx-test-nvn-draw-banks linka nvn_draw.c sem a plataforma: o check_compile.py
    # passou, e o build de macOS parou no link. O ld nomeia o objeto ("in nvn_draw.c.o"), e a probe que muda esse
    # arquivo e a culpada
    if [ $rc -ne 0 ]; then
        local o ruins_ld=""
        for o in $(grep -oE ' in [A-game-A-z0-9_]+\.c\.o' "$RODADAS/base-instalada.txt" | grep -oE '[A-game-A-z0-9_]+\.c' | sort -u); do
            for p in $postas; do
                case " $ruins $ruins_ld " in *" $p "*) continue ;; esac
                grep -qE "^\+\+\+ b/(.*/)?$o\$" "$(probe_patch "$p")" 2>/dev/null && ruins_ld="$ruins_ld $p"
            done
        done
        if [ -n "$ruins_ld" ]; then
            for p in $ruins_ld; do tira_lab "$TESTE" "$(probe_patch "$p")"; done
            aviso "Nao linkam na base, ficaram de fora:$(for p in $ruins_ld; do printf ' %s' "$(basename "$p")"; done). O build roda de novo"
            rc=0
            { instala_app_ios base; } >> "$RODADAS/base-instalada.txt" 2>&1 || rc=1
        fi
    fi
    [ $rc -eq 0 ] && [ -z "${SNX_IOS_SEM_JIT:-}" ] && { codigo_ios_abi >> "$RODADAS/base-instalada.txt" 2>&1 || rc=1; }
    andamento
    limpa_teste
    # o app instalado tem de ser o da arvore com os patches: o carimbo do commit leva -dirty
    # grep -c, nao -q: com pipefail, o -q fecha o pipe, o strings leva SIGPIPE, e um app certo dava "sem os patches"
    local app
    app=$(ls -1dt "$HOME"/snx-lab/ios-signed$([ -n "${SNX_IOS_SEM_JIT:-}" ] && echo -static)/*/scarletnx.app | head -1)
    if [ $rc -eq 0 ] && [ "$(strings "$app/scarletnx" | grep -c -- '-dirty (clang')" -eq 0 ]; then
        erro "O app da base saiu sem os patches (sem -dirty no carimbo): veja $RODADAS/base-instalada.txt."
        rc=1
    fi
    # .app-ios-pasta: o app da base que foi para o iPhone, que uma teoria tipo app devolve no fim (2026-11-06)
    [ $rc -eq 0 ] && { echo base > "$RODADAS/.app-ios"; printf '%s\n' "$hash" > "$RODADAS/.probes-base"; printf '%s\n' "$app" > "$RODADAS/.app-ios-pasta"; }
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
    local tb s=${SNX_IOS_SECS:-60}   # 240 no Switch 2 no iOS (lib/config.sh)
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
# ultima_run iphone|SUF: a pasta mais nova de iphone/runs/ (com a "/" no fim). iphone: uma run do iPhone (sem -mac nem
# -sim no fim do nome). SUF: uma run neste Mac (-mac ou -sim, o RUNSUF). Nada quando nao ha nenhuma
ultima_run() {
    if [ "$1" = iphone ]; then
        ls -1dt "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}"/*/ 2>/dev/null | grep -vE -- '-(mac|sim)/$' | head -1
    else
        ls -1dt "${RUNS_DIR:-$HOME/snx-lab/iphone/runs}"/*-"$1"/ 2>/dev/null | head -1
    fi
}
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
            dir=$(ultima_run iphone)
        else
            dir=$(ultima_run "$RUNSUF")
        fi
        s=""
        if [ -n "$dir" ] && [ -s "${dir%/}/game.log" ] && [ "$(stat -f %m "${dir%/}/game.log")" -ge "$antes" ]; then
            cp "${dir%/}/game.log" "$pre-$i.log"
            "$SCAN_BIN" --scan-log "$pre-$i.log" > "$pre-$i.scan.json" 2>/dev/null
            python3 -I "$HERE/travamento.py" "$pre-$i.scan.json" "$pre-$i.log" "${dir%/}" > /dev/null 2>&1 || :
            # M836 (2026-11-11): as checagens de imagem da etapa 2 nas capturas desta repeticao
            python3 -I "$HERE/imagem.py" "$pre-$i.scan.json" "${dir%/}" > /dev/null 2>&1 || :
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
