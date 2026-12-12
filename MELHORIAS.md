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



- **M1375**, aberta: Nao classificar como travamento uma run do iPhone em que o console mostra quadros ate o fim. O game.log do app para de crescer aos 51 s, e so o console continua.
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-11_002134
  - arquivo: travamento.py
  - evidencia: <lab> tem a ultima linha do jogo em 8.53 s, e o scan diz "no failure logged after 51.3 s". As linhas [console] perf vao ate "8.4 frames a second (742 shown in all)", com fps_limit=10. O resumo deu "hang: no frame", e o analista deu GPU_OOM. O revisor 4v recusou o plano porque os fatos nao mostram falta de memoria.
  - mudanca: o travamento.py le as linhas [console] perf do fim do log. Se o total "shown in all" cresce nos ultimos 30 s, a run nao e um travamento sem quadro. Investigar tambem por que o game.log da pasta do app para de crescer (o lib/jogar-toques-run.sh ja cita isso).
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 2
  - categoria: iOS
  - tentativas: 1 (a ultima: testa-pipeline: testa-pipeline: 1 de 146 caso(s) com diferenca (M1375): FALHOU M1375: | +/Applications/Xcode.app/Contents/Developer/usr/bin/python3: can't open file '<lab>': [Errno 2] No such file or directory)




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
- **M1386**, aberta: a documentacao ficou desatualizada: o caso M1374 esta feito; mover o bloco de "aberta" para as feitas
  - data: 2026-12-11
  - rodada: nenhuma (aplica_melhoria.py, depois da M1374)
  - arquivo: MELHORIAS.md
  - evidencia: commit f7b989c, da M1374
  - mudanca: o caso M1374 esta feito; mover o bloco de "aberta" para as feitas
  - origem: pipeline (linha DOC do modelo)
  - chave: doc:M1374:MELHORIAS.md
  - categoria: Script
