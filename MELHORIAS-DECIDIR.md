# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 10 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.
- **M1378**, aberta: decidir (2 tentativas): O planejador acha a hipotese certa, mas aponta o arquivo errado. Em 5 rodadas do iPhone o revisor recusou o plano por causa do lugar.
  - data: 2026-12-11
  - rodada: rodadas-ios/2026-12-11_022234 a 2026-12-11_035101
  - arquivo: plan.py
  - evidencia: a hipotese do primitive restart apontou module_pipeline de src/common/gpu/vk/vk_common.c, que so cria pipelines de compute. O revisor 4v2 disse que as pipelines graficas sao montadas em outro lugar. A hipotese do heap apontou svc_mem.c:223, e a mudanca real (heap_budget) fica em svc_mem.c:204.
  - mudanca: quando o revisor diz que a funcao do plano nao faz a operacao da hipotese, o plan.py busca no codigo a funcao que faz (por exemplo VkGraphicsPipelineCreateInfo em src/nx/gpu/vk/) e manda essas linhas ao planejador na nova tentativa.
  - origem: sessao do Claude Code (2026-12-11)
  - prioridade: 1
  - categoria: Script
  - tentativas antes da decisao: 2 (a ultima: no usable answer, the last one was refused: the answer has no block)
  - decisao (auto): Implementar busca por símbolos no plan.py para localizar a função correta antes de enviar ao planejador, evitando erros de arquivo.
  - tentativas: 2 (a ultima: testa-pipeline: testa-pipeline: 1 de 144 caso(s) com diferenca (tamanho): FALHOU tamanho: | -tamanho: ok | +plan/parte-04.py: 305 linhas (limite 300))
