# Melhorias do pipeline

No fim de cada rodada automatica, o melhorias.py escreve entradas novas, e o aplica_melhoria.py implementa a entrada
aberta mais antiga: um patch do modelo, a sintaxe e o testa-pipeline.sh, e o commit so quando tudo passa. Uma entrada
que comeca com "decidir" espera o Fernando. Uma sessao do Claude Code tambem pode implementar uma entrada. Para agir numa entrada: leia a evidencia, mude o arquivo que ela da, rode
./testa-pipeline.sh, faca o commit e mude o estado para feita (com o hash) ou descartada (com o motivo).
Cada entrada tem uma categoria (campo "categoria:", desde 2026-11-06): iOS, MacOS, SW2, Simulador ou Mini quando a
mudanca e so de uma plataforma, e Script quando e do script em si. O categoria.py da a categoria pelas palavras da
ideia, dos arquivos e da mudanca. Uma pessoa pode trocar o campo. A opcao 8 do menu filtra por ela.
As entradas feitas ficam em MELHORIAS-FEITAS.md, e as descartadas em MELHORIAS-DESCARTADAS.md (desde 2026-11-06).
O aplica_melhoria.py move cada uma quando muda o estado (arquiva_melhorias.py). Uma entrada que uma sessao marca a mao
sai na proxima vez que ele marca uma.

- **M1372**, aberta: Portar a probe vk-allocs para a wt-apple (bdc12afa5), porque ela nao aplica mais e o merge de 3 vias deu conflito.
  - data: 2026-12-09
  - rodada: nenhuma (porta_probes.py)
  - arquivo: probes/ios/vk-allocs.patch
  - evidencia: git apply -3 da probe em <lab> (bdc12afa5) deixa conflito em: src/nx/gpu/vk/cmd.c, src/nx/gpu/vk/devmem.c | git apply -3 da probe em <lab> (eea6d8e0a) deixa conflito em: src/nx/gpu/vk/cmd.c, src/nx/gpu/vk/devmem.c | git apply -3 da probe em <lab> (e08243f11) deixa conflito em: src/nx/gpu/vk/cmd.c, src/nx/gpu/vk/devmem.c | git apply -3 da probe em <lab> (02e316ae5) deixa conflito em: src/nx/gpu/vk/cmd.c, src/nx/gpu/vk/devmem.c | git apply -3 da probe em <lab> (8a2afa071) deixa conflito em: src/nx/gpu/vk/cmd.c, src/nx/gpu/vk/devmem.c | git apply -3 da probe em <lab> (eb954329c) deixa conflito em: src/nx/gpu/vk/cmd.c, src/nx/gpu/vk/devmem.c
  - mudanca: ler as funcoes desses arquivos em <lab> (a arvore do ScarletNX, so leitura), escrever o patch da probe para esse codigo, com o mesmo texto de log, e gravar em probes/ios/vk-allocs.patch. git apply --check --recount na wt-apple deve passar.
  - origem: pipeline (porta_probes.py)
  - chave: porta:ios:vk-allocs:bdc12afa5
  - prioridade: 5
  - categoria: iOS
  - tentativas: 1 (a ultima: probes/ios/vk-allocs.patch: nao aplica na <lab> error: corrupt patch at <lab>
- **M1373**, aberta: Portar a probe vm-faults para a wt-apple (bdc12afa5), porque ela nao aplica mais e o merge de 3 vias deu conflito.
  - data: 2026-12-09
  - rodada: nenhuma (porta_probes.py)
  - arquivo: probes/ios/vm-faults.patch
  - evidencia: git apply -3 da probe em <lab> (bdc12afa5) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (eea6d8e0a) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (e08243f11) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (02e316ae5) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (8a2afa071) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (eb954329c) deixa conflito em: src/nx/memory/own.c
  - mudanca: ler as funcoes desses arquivos em <lab> (a arvore do ScarletNX, so leitura), escrever o patch da probe para esse codigo, com o mesmo texto de log, e gravar em probes/ios/vm-faults.patch. git apply --check --recount na wt-apple deve passar.
  - origem: pipeline (porta_probes.py)
  - chave: porta:ios:vm-faults:bdc12afa5
  - prioridade: 5
  - categoria: iOS

- **M1374**, aberta: No pre-voo do iPhone, tocar "Allow" no aviso de rede local do iOS ("Allow ScarletNX to find devices on local networks?"). Uma instalacao com um perfil novo mostra o aviso, e ele fica na frente do menu do ScarletNX.
  - data: 2026-12-10
  - rodada: testes/2026-12-10_2244-ios (pre-voo)
  - arquivo: lib/jogar-toques.sh
  - evidencia: <lab> mostra o aviso. O ui.log do JIT passou, o game.log ficou vazio, e o pre-voo parou com "o menu do ScarletNX nao apareceu depois do JIT".
  - mudanca: depois do JIT, se a captura do menu mostra o aviso de rede local, o driver de UI toca "Allow" (tapif, como o "Done" do StikDebug) e espera o menu de novo.
  - origem: sessao do Claude Code (2026-12-10)
  - prioridade: 2
  - categoria: iOS
- **M1375**, aberta: Portar a probe vm-faults para a wt-apple (eb954329c), porque ela nao aplica mais e o merge de 3 vias deu conflito.
  - data: 2026-12-10
  - rodada: nenhuma (porta_probes.py)
  - arquivo: probes/ios/vm-faults.patch
  - evidencia: git apply -3 da probe em <lab> (eb954329c) deixa conflito em: src/nx/memory/own.c
  - mudanca: ler as funcoes desses arquivos em <lab> (a arvore do ScarletNX, so leitura), escrever o patch da probe para esse codigo, com o mesmo texto de log, e gravar em probes/ios/vm-faults.patch. git apply --check --recount na wt-apple deve passar.
  - origem: pipeline (porta_probes.py)
  - chave: porta:ios:vm-faults:eb954329c
  - prioridade: 5
  - categoria: iOS

- **M1375**, aberta: Nao classificar como travamento uma run do iPhone em que o console mostra quadros ate o fim. O game.log do app para de crescer aos 51 s, e so o console continua.
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-11_002134
  - arquivo: travamento.py
  - evidencia: <lab> tem a ultima linha do jogo em 8.53 s, e o scan diz "no failure logged after 51.3 s". As linhas [console] perf vao ate "8.4 frames a second (742 shown in all)", com fps_limit=10. O resumo deu "hang: no frame", e o analista deu GPU_OOM. O revisor 4v recusou o plano porque os fatos nao mostram falta de memoria.
  - mudanca: o travamento.py le as linhas [console] perf do fim do log. Se o total "shown in all" cresce nos ultimos 30 s, a run nao e um travamento sem quadro. Investigar tambem por que o game.log da pasta do app para de crescer (o lib/jogar-toques-run.sh ja cita isso).
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 2
  - categoria: iOS

- **M1376**, aberta: A etapa 4 (plan.py) levou 1671 s com bazaarlink/qwen/qwen3.7-flash:free numa rodada do iPhone, e o limite da etapa e 180 s por modelo.
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-10_234251
  - arquivo: plan.py
  - evidencia: "4. etapa lenta, 1671 s: 4: 0 s antes do planejador, 1671 s no plan.py com bazaarlink/qwen/qwen3.7-flash:free (tempo-plano.txt)".
  - mudanca: ler tempo-plano.txt e oc-chamadas.tsv dessa rodada, achar qual chamada passou do orcamento, e cortar a cascata do planejador no tempo total da etapa.
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 3
  - categoria: Script
- **M1377**, aberta: nenhuma regra do classify.py classificou a falha: hang: no frame, host threads wait on a condition
  - data: 2026-12-11
  - rodada: 2026-12-11_004321 (ios)
  - arquivo: classify.py
  - evidencia: rodadas-ios/2026-12-11_004321/analysis.json:1 (category UNCLASSIFIED)
  - mudanca: escrever uma regra rule_* para esta falha, pelas linhas do scan.json e do jogo.log, e chamar a regra no main antes do rules-only
  - origem: regra analista
  - chave: regra-analista:hang: no frame, host threads wait on a condition
  - categoria: Script

- **M1378**, aberta: O planejador acha a hipotese certa, mas aponta o arquivo errado. Em 5 rodadas do iPhone o revisor recusou o plano por causa do lugar.
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-11_022234 a 2026-12-11_035101
  - arquivo: plan.py
  - evidencia: a hipotese do primitive restart apontou module_pipeline de src/common/gpu/vk/vk_common.c, que so cria pipelines de compute. O revisor 4v2 disse que as pipelines graficas sao montadas em outro lugar. A hipotese do heap apontou svc_mem.c:223, e a mudanca real (heap_budget) fica em svc_mem.c:204.
  - mudanca: quando o revisor diz que a funcao do plano nao faz a operacao da hipotese, o plan.py busca no codigo a funcao que faz (por exemplo VkGraphicsPipelineCreateInfo em src/nx/gpu/vk/) e manda essas linhas ao planejador na nova tentativa.
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 1
  - categoria: Script

- **M1379**, aberta: O resumo da etapa 7 diz "resposta sem diff" quando o diff existe e a regra OUTSIDE o tirou (mais de 10 linhas do lugar do plano).
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-11_035101
  - arquivo: etapas/patch-teste.sh
  - evidencia: o gpt-oss deu um bloco valido para heap_budget (svc_mem.c:206). gen_patch.py escreveu patch.diff.outside ("17 lines away"), e o resumo disse "sem patch (resposta sem diff)".
  - mudanca: com patch.diff.outside na rodada, o resumo diz "fora do plano (OUTSIDE, N linhas)". Pensar tambem se um hunk na mesma funcao do lugar do plano pode passar.
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 2
  - categoria: Script

- **M1380**, aberta: python3 oc.py --self-test falha numa assercao da ordem dos modelos, ja no HEAD de 2026-12-11.
  - data: 2026-12-11
  - rodada: nenhuma
  - arquivo: oc/parte-05b.py
  - evidencia: AssertionError: ['small:4b', 'huihui_ai/qwen3.5-abliterated:9b', 'tokenharbor/claude-fable-5.2-fast', 'claude-sonnet-5-5', 'claude-opus-5-5'].
  - mudanca: achar a assercao, ver se a lista nova (tokenharbor) e o esperado, e corrigir o teste ou a ordem.
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 3
  - categoria: Script
