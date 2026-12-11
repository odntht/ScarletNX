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
