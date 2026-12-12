# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 10 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.
- **M1372**, aberta: decidir (2 tentativas): Portar a probe vk-allocs para a wt-apple (bdc12afa5), porque ela nao aplica mais e o merge de 3 vias deu conflito.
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
  - tentativas: 2 (a ultima: probes/ios/vk-allocs.patch: nao aplica na <lab> error: patch fragment without header at <lab> @@)
