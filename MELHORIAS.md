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
- **M1378**, aberta: O planejador acha a hipotese certa, mas aponta o arquivo errado. Em 5 rodadas do iPhone o revisor recusou o plano por causa do lugar.
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-11_022234 a 2026-12-11_035101
  - arquivo: plan.py
  - evidencia: a hipotese do primitive restart apontou module_pipeline de src/common/gpu/vk/vk_common.c, que so cria pipelines de compute. O revisor 4v2 disse que as pipelines graficas sao montadas em outro lugar. A hipotese do heap apontou svc_mem.c:223, e a mudanca real (heap_budget) fica em svc_mem.c:204.
  - mudanca: quando o revisor diz que a funcao do plano nao faz a operacao da hipotese, o plan.py busca no codigo a funcao que faz (por exemplo VkGraphicsPipelineCreateInfo em src/nx/gpu/vk/) e manda essas linhas ao planejador na nova tentativa.
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 1
  - categoria: Script
  - tentativas antes da decisao: 2 (a ultima: no usable answer, the last one was refused: the answer has no block)
  - decisao antes (auto): Implementar busca por símbolos no plan.py para localizar a função correta antes de enviar ao planejador, evitando erros de arquivo.
  - tentativas antes da decisao: 2 (a ultima: testa-pipeline: testa-pipeline: 1 de 144 caso(s) com diferenca (tamanho): FALHOU tamanho: | -tamanho: ok | +plan/parte-04.py: 305 linhas (limite 300))
  - decisoes: 2
  - falha: testa-pipeline: testa-pipeline: 1 de 144 caso(s) com diferenca (tamanho): FALHOU tamanho: | -tamanho: ok | +plan/parte-04.py: 305 linhas (limite 300
  - decisao (auto): Dividir plan.py em módulos menores, mantendo cada parte <300 linhas, e atualizar o buscador de símbolos para usar os novos arquivos.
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
  - tentativas antes da decisao: 2 (a ultima: probes/ios/vk-allocs.patch: nao aplica na <lab> error: patch fragment without header at <lab> @@)
  - decisao antes (auto): Fazer a portagem manualmente numa sessao Claude Code: editar os dois ficheiros, gerar o patch com git diff e validar com git apply --check; risco: tempo humano.
  - tentativas antes da decisao: 2 (a ultima: probes/ios/vk-allocs.patch: nao aplica na <lab> error: corrupt patch at <lab>
  - decisoes: 2
  - falha: probes/ios/vk-allocs.patch: nao aplica na <lab> error: corrupt patch at <lab>
  - decisao (auto): Reexecutar a portagem em sessão Claude Code, mas regenerar o patch com `git diff` e validar com `git apply --recount --check`; risco: tempo humano.
  - tentativas: 1 (a ultima: probes/ios/vk-allocs.patch: nao aplica na <lab> error: corrupt patch at <lab>
