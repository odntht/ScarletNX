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
  - tentativas: 1 (a ultima: testa-pipeline: testa-pipeline: 1 de 142 caso(s) com diferenca (M1380): FALHOU M1380: | -self-test OK | +# provx/m0: rc 1, generic failure | +# provx/m1: rc 1, generic failure | +# provx/m2: rc 1, generic failure | +# provx/m3: rc 1, generic failure | +# provx/m4: rc 1, generic failure | +# provx: disjuntor-provedor, pulado ate amanha (5 erros seguidos hoje) | +# lento/m: no answer in 1 s | +# lento/m: disjuntor, pulado ate amanha (3 timeouts hoje) | +# apinex: sem cota, pulado ate 12/12 13:30 (Error: Insufficient balance.) | +# groq/x: rc 1, Error: Model unavailable: groq/x | +# groq/x: sumiu, pulado ate amanha (Error: Model unavailable: groq/x) | +# groq/y: rc 1, Provider returned error | +# m/1: rc 1, Error: Agent not found: "sem-tools" | +# oc.py: o opencode nao tem o agente 'sem-tools'. Crie em ~/.config/opencode/opencode.json (permission "*": deny) e r)
- **M1251**, aberta: no iPhone, o game-A (app ed4a179d1, ABI 19) fica na tela preta: mostra 1 quadro e para. Causa provavel (outra sessao, 2026-11-20): o StikDebug pos a arena de codigo em 0x7c00000000, onde o codigo nao roda (KERN_CODESIGN_ERROR em 0x7c000075ac, logs em ~/snx-lab/iphone/logs/2026-11-20_223748/). A captura Metal do .ini e so uma segunda hipotese, mais fraca
  - data: 2026-11-20
  - rodada: sessao Claude Code raleigh, teste do item 4 do perf gate (frame_log no iPhone), runs 2026-11-20_222628 e 2026-11-20_232007 em ~/snx-lab/iphone/runs/
  - arquivo: ~/snx-lab/packs-ios/title-id-A/title-id-A.ini (renderdoc=snx e renderdoc_frames=3), o mesmo .ini no iPhone (Library/scarletnx/config/recompiled/title-id-A/), ~/snx-lab/iphone/push-game-ios.sh (o --code-only copia o .ini do pack)
  - evidencia: em ~/snx-lab/iphone/runs/2026-11-20_232007-title-id-A/game.log, a linha 15 diz "renderdoc=snx, renderdoc_frames=3" e a linha 535 "renderdoc: Metal capture". Depois, "perf: 0.0 frames a second (1 shown in all)" aos 18 s, e o log para ai, numa run de 228 s. A run 222628 deixou o game.log com 0 bytes. Nao confirmado: nenhuma run sem a captura foi feita. O .ini do iPhone tambem ficou com frame_log=frames.txt (linha 1168), sobra de uma run com FRAME_LOG=1 que nao devolveu o .ini.
  - espera: a mudanca sem commit em src/common/cpu/recompiler/llvm/code_loader.c (ios_low_runs, IOS_EXEC_TOP) no raleigh, da sessao 05dfe6f2. Primeiro o build com ela e a leitura da maior faixa baixa livre. So depois testar sem renderdoc
  - mudanca: (1) tirar renderdoc e renderdoc_frames do .ini do pack e do iPhone, e rodar o game-A de novo com FRAME_LOG=1 play-ios.sh game-A 300. Se ele passar do quadro 1, a causa e a captura. (2) O recompile-ios.sh ou o push-game-ios.sh avisa quando o .ini do pack tem renderdoc ligado. (3) Com o game-A rodando, fechar o teste do item 4: o frames.txt aparece ao lado do log do jogo e o frame_gate.py julga ele.
  - origem: Fernando, 2026-11-20
  - categoria: iOS
  - prioridade: 2
  - falta: ~/snx-lab/iphone/push-game-ios.sh is read-only
  - decisao antes: Criar script próprio que remove renderdoc/renderdoc_frames e frame_log do .ini do pack antes de cada push; custo: mais um script pequeno para manter e lembrar de rodar.
  - decisao antes: Criar script separado que modifica cópia temporária do .ini antes de enviar para iPhone; custo: gerenciar arquivos temporários.
  - decisao antes (Gemini): liberar a escrita (Fernando faz o chmod)
  - decisao (Fernando): liberar a escrita (Fernando faz o chmod)
- **M1376**, aberta: A etapa 4 (plan.py) levou 1671 s com bazaarlink/qwen/qwen3.7-flash:free numa rodada do iPhone, e o limite da etapa e 180 s por modelo.
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-10_234251
  - arquivo: plan.py
  - evidencia: "4. etapa lenta, 1671 s: 4: 0 s antes do planejador, 1671 s no plan.py com bazaarlink/qwen/qwen3.7-flash:free (tempo-plano.txt)".
  - mudanca: ler tempo-plano.txt e oc-chamadas.tsv dessa rodada, achar qual chamada passou do orcamento, e cortar a cascata do planejador no tempo total da etapa.
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 3
  - categoria: Script
  - tentativas antes da decisao: 2 (a ultima: o modelo precisa de: acesso de leitura a `rodadas-ios/2026-12-10_234251/tempo-plano.txt` e ao `oc-chamadas.tsv` correspondente, para identifi, M1381 aberta)
  - decisao (auto): Analisar tempo-plano.txt e oc-chamadas.tsv, identificar a chamada lenta e impor prazo total à cascata; risco de interromper um plano incompleto.
- **M1382**, aberta: a coarena responde sem o bloco que o script espera (gpt-6-luna e gemini-3-8-flash), e a rodada caiu no local.
  - data: 2026-12-11
  - rodada: logcls-wt/w1, M1381 (testes/melhorias/2026-12-11_135605-M1381.log)
  - arquivo: oc/parte-04.py (_online_uma) e aplica/parte-03.py
  - evidencia: "# coarena/gpt-6-luna: resposta sem uso (the answer has no block), pergunta o proximo" e "# coarena/gemini-3-8-flash: resposta sem uso (the answer has no block)" no log da rodada.
  - mudanca: ler a forma das respostas da coarena nas linhas "#   |" do log e ajustar o analisador, ou pedir o formato na mensagem.
  - origem: sessao do Claude Code (2026-12-11)
  - categoria: Script
  - prioridade: 3
- **M1383**, aberta: dois modelos da lista estao mortos e so geram erro.
  - data: 2026-12-11
  - arquivo: oc/parte-01.py
  - evidencia: "nightrouter/glm-5.3-flash-free: Model glm-5.3-flash-free is not registered in any channel" e "nvidia-build/deepseek-ai/deepseek-v4.1-flash: has reached its end of life on 2026-11-16" no modelos-2026-12-11.log.
  - mudanca: tirar os dois da lista FREE (ou pelo atualizar_lista.py).
  - origem: sessao do Claude Code (2026-12-11)
  - categoria: Script
  - prioridade: 3
- **M1384**, aberta: vireonix/auto estoura o limite de 120 s em quase toda chamada.
  - data: 2026-12-11
  - arquivo: oc/parte-01b.py (ONLINE_PRIMEIRO_PER) e oc/parte-01.py (VIREONIX)
  - evidencia: "vireonix/auto codigo=TimeoutExpired segundos=120" nas 13:58 e no modelos-2026-12-11.log; 13:07 e 13:25 ele respondeu em 11 a 20 s.
  - mudanca: medir a latencia do vireonix em mais rodadas antes de mudar o limite; se continuar, tirar da primeira posicao.
  - origem: sessao do Claude Code (2026-12-11)
  - categoria: Script
  - prioridade: 3
