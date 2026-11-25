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
