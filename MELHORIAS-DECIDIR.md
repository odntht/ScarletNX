# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 10 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.
- **M1373**, aberta: decidir (2 tentativas): Portar a probe vm-faults para a wt-apple (bdc12afa5), porque ela nao aplica mais e o merge de 3 vias deu conflito.
  - data: 2026-12-09
  - rodada: nenhuma (porta_probes.py)
  - arquivo: probes/ios/vm-faults.patch
  - evidencia: git apply -3 da probe em <lab> (bdc12afa5) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (eea6d8e0a) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (e08243f11) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (02e316ae5) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (8a2afa071) deixa conflito em: src/nx/memory/own.c | git apply -3 da probe em <lab> (eb954329c) deixa conflito em: src/nx/memory/own.c
  - mudanca: ler as funcoes desses arquivos em <lab> (a arvore do ScarletNX, so leitura), escrever o patch da probe para esse codigo, com o mesmo texto de log, e gravar em probes/ios/vm-faults.patch. git apply --check --recount na wt-apple deve passar.
  - origem: pipeline (porta_probes.py)
  - chave: porta:ios:vm-faults:bdc12afa5
  - prioridade: 5
  - categoria: iOS
  - tentativas antes da decisao: 2 (a ultima: probes/ios/vm-faults.patch: nao aplica na <lab> error: corrupt patch at <lab>
  - decisao antes (auto): Fazer manualmente em sessão Claude Code, reescrevendo o patch vm-faults para o código atual da wt-apple e validando com git apply --check.
  - tentativas antes da decisao: 2 (a ultima: probes/ios/vm-faults.patch: nao aplica na <lab> error: patch fragment without header at <lab> @@)
  - decisoes: 2
  - falha: probes/ios/vm-faults.patch: nao aplica na <lab> error: patch fragment without header at <lab> @@
  - decisao (auto): Executar um script que gera o patch via git diff na wt-apple após editar own.c, evitando texto manual com caracteres corrompidos; risco: conflito pode persistir.
  - tentativas: 2 (a ultima: probes/ios/vm-faults.patch: nao aplica na <lab> error: patch failed: src/nx/memory/own.c:56)
