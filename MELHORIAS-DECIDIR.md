# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 10 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.

- **M1016**, aberta: decidir (falta: ~/snx-lab/iphone/play-ios.sh is read-only): o play-ios.sh nao toca no StikDebug porque o xcodebuild do driver de UI sai com 70 ("Missing test product")
  - data: 2026-11-13
  - rodada: nenhuma (sessao singapore)
  - arquivo: ~/snx-lab/iphone/play-ios.sh (o passo do driver de UI, esquema Driver)
  - evidencia: play-ios.sh game-A 90 deu no-frames: "Cannot test target Driver ... Missing test product", exit 70. O StikDebug ficou na tela Enable JIT sem toque, e o Fernando teve que tocar na mao
  - mudanca: fazer o build-for-testing do Driver antes do test-without-building quando o produto de teste falta, e parar com uma mensagem clara (em vez de no-frames) quando o xcodebuild sai com 70
  - origem: sessao Claude Code (pedido do Fernando)
  - chave: sessao:play-ios-driver-missing-test-product
  - categoria: Script
  - falta: ~/snx-lab/iphone/play-ios.sh is read-only
- **M1017**, aberta: decidir (falta: ~/snx-lab/iphone/logs-ios.sh is read-only): o logs-ios.sh e o play-ios.sh devem copiar os bundles .gputrace de Documents/ para o Mac
  - data: 2026-11-13
  - rodada: nenhuma (sessao singapore)
  - arquivo: ~/snx-lab/iphone/logs-ios.sh, play-ios.sh
  - evidencia: com renderdoc= preenchido, o runtime do iOS grava Documents/<stem>_capture[_N].gputrace (uma pasta). Hoje copiar e feito a mao com xcrun devicectl device copy from
  - mudanca: para cada Documents/*.gputrace da listagem do devicectl, copiar a pasta com xcrun devicectl device copy from --domain-type appDataContainer --source Documents/<nome> para a pasta do run, e mostrar o caminho e o tamanho no resumo. Nunca mandar o bundle para fora da maquina (dados do jogo). Apagar no iPhone so depois da copia
  - origem: sessao Claude Code (pedido do Fernando)
  - chave: sessao:ios-pull-gputrace
  - categoria: Script
  - falta: ~/snx-lab/iphone/logs-ios.sh is read-only
