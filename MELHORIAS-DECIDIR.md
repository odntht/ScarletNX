# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 10 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.

- **M686**, aberta: decidir: os comentarios velhos que o pipeline nao edita: README.md, aplica_melhoria.py e ~/snx-lab/iphone/common.sh
  - data: 2026-11-10
  - rodada: nenhuma (a M393 dividida, sessao Claude Code, raleigh)
  - evidencia: <workspace>/.context/egm/pipeline/C-modelos-codebase.md#7, <workspace>/.context/egm/pipeline/A-orquestracao-codebase.md#10, B-jogo-codebase.md#10 (linhas do commit f46b1ee)
  - mudanca: O pipeline nao edita .md, o aplica_melhoria.py nem arquivo fora do logcls. README:44 (trava pesada), README:26-27 (jogo.sh, "both critics"), os comentarios do aplica_melhoria.py e common.sh:134. Fazer a mao numa sessao Claude Code.
  - origem: sessao Claude Code (revisao EGM de 12 revisores, M393)
  - chave: sessao:egm-393-686
  - categoria: Script
  - espera: a revisao EGM do pipeline (Fernando, 2026-11-07): refactor grande
  - decisao antiga: Fazer manualmente em sessao Claude Code, corrigindo cada inconsistencia no lugar; preciso, porem demanda horas de revisao.
  - prioridade: baixa
  - auditoria: 2026-11-10, README.md:26-27 ('both find') e :44, comentarios de aplica_melhoria.py e common.sh:134 sao .md ou arquivos que o pipeline nao edita (aplica_melhoria.py:88-89); titulo com 'decidir:' nao e pego (aplica_melhoria.py:97), so a mao numa sessao C
  - decisao: (Claude pelo Fernando, 2026-11-15) fazer a mao numa sessao Claude Code: corrigir README.md:26-27 e :44, os comentarios do aplica_melhoria.py e common.sh:134 contra o codigo de hoje. Uns 30 min
  - falta: so o common.sh:134 (os comentarios do phone_get acima do limite). O arquivo e somente leitura (r--r--r--), e o Fernando muda ou libera. README e aplica_melhoria.py feitos em 9478e46
