# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 10 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.
- **M1375**, aberta: decidir (patch que o git nao le, 2 vezes seguidas): Portar a probe vm-faults para a wt-apple (eb954329c), porque ela nao aplica mais e o merge de 3 vias deu conflito.
  - data: 2026-12-10
  - rodada: nenhuma (porta_probes.py)
  - arquivo: probes/ios/vm-faults.patch
  - evidencia: git apply -3 da probe em <lab> (eb954329c) deixa conflito em: src/nx/memory/own.c
  - mudanca: ler as funcoes desses arquivos em <lab> (a arvore do ScarletNX, so leitura), escrever o patch da probe para esse codigo, com o mesmo texto de log, e gravar em probes/ios/vm-faults.patch. git apply --check --recount na wt-apple deve passar.
  - origem: pipeline (porta_probes.py)
  - chave: porta:ios:vm-faults:eb954329c
  - prioridade: 5
  - categoria: iOS
  - tentativas antes da decisao: 2 (a ultima: probes/ios/vm-faults.patch: nao aplica na <lab> error: corrupt patch at <lab>
  - decisao antes (auto): Rodar uma sessão Claude Code manual: ler as funções de own.c nas duas árvores e escrever o patch à mão; custo: horas de trabalho humano.
  - tentativas antes da decisao: 2 (a ultima: probes/ios/vm-faults.patch: nao aplica na <lab> error: patch fragment without header at <lab> @@)
  - decisoes: 2
  - falha: probes/ios/vm-faults.patch: nao aplica na <lab> error: patch fragment without header at <lab> @@
  - decisao (auto): Reescrever o patch usando git diff do código atual, evitando erros de formatação; baixo custo e baixo risco.
  - tentativas: 3 (a ultima: probes/ios/vm-faults.patch: nao aplica na <lab> error: patch fragment without header at <lab> @@)
