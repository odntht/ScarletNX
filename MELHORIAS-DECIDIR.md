# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 10 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.

- **M547**, aberta: decidir (falta: o OK do Fernando para instalar o plugin no ~/.config/opencode): instalar o plugin opencode-skillful no opencode
  - data: 2026-11-07
  - rodada: nenhuma (pesquisa de repos opencode no GitHub, sessao Claude Code, raleigh)
  - arquivo: ~/.config/opencode/opencode.json, ~/.config/opencode/AGENTS.md
  - evidencia: github.com/zenobi-us/opencode-skillful (317, MIT). Carrega uma skill so quando o agente pede (skill_find, skill_use, skill_resource). E a ideia 'menos tools' e LeanREA de project_local_model_ideas_todo. Relatorio: <workspace>/.context/opencode-repos/opencode-repos-analysis.md
  - mudanca: Testar com uma skill que usa tools/disasm.py e tools/symbols.py. Medir os tokens do primeiro turno com e sem o plugin.
  - origem: sessao Claude Code (raleigh), pedido do Fernando
  - chave: sessao:repo-opencode-skillful
  - categoria: Script
  - decisao antes: Instalar opencode-skillful, executar skill de disasm, medir tokens; custo baixo, risco moderado de incompatibilidade.
  - prioridade: 7
  - decisoes: 2
  - falha: pede uma decisao: instalar o plugin no ~/.config/opencode?
  - decisao antes: Use tools disasm.py e symbols.py diretamente, sem plugin novo: custo zero, risco funcional limitado.
  - falta: o OK do Fernando para instalar o plugin no ~/.config/opencode (2026-11-24: a decisao "sem plugin novo" veio do decidir.py auto, nao dele)
- **M1251**, aberta: decidir (liberar a escrita em ~/snx-lab/iphone/push-game-ios.sh): no iPhone, o game-A (app ed4a179d1, ABI 19) fica na tela preta: mostra 1 quadro e para. Causa provavel (outra sessao, 2026-11-20): o StikDebug pos a arena de codigo em 0x7c00000000, onde o codigo nao roda (KERN_CODESIGN_ERROR em 0x7c000075ac, logs em ~/snx-lab/iphone/logs/2026-11-20_223748/). A captura Metal do .ini e so uma segunda hipotese, mais fraca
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
  - decisao (Gemini): liberar a escrita (Fernando faz o chmod)
