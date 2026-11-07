# Melhorias a decidir

As entradas abertas que comecam com "decidir". Elas esperam o Fernando: a opcao 9 do menu, "Decidir melhorias" (decidir.py), da as abordagens e volta a escolhida para o MELHORIAS.md.
- **M283**, aberta: decidir: renovar o perfil de assinatura do runner de UI (XCUITest) do iPhone, que expirou
  - data: 2026-11-06
  - rodada: nenhuma (sessao Claude Code, nukualofa)
  - arquivo: lib/jogar.sh
  - evidencia: singapore 2026-11-06: o perfil do runner do teste de UI expirou. Sem ele, os toques do jogo no iPhone nao rodam
  - mudanca: uma pessoa renova o perfil no Xcode. Depois disso, uma linha no inicio da passada do iPhone pode avisar quantos dias faltam para o perfil expirar
  - origem: sessao Claude Code
  - chave: sessao:perfil-ui-runner
  - categoria: iOS
- **M315**, aberta: decidir: O aviso 'unsupported texture format 0, header word 0 00000000' do game-B vem de um descritor de textura todo zerado, não de um formato que falta mapear. Investigar com o sdk-scout qual chamada NVN liga essa textura, em vez de pedir patch aos geradores.
  - data: 2026-11-06
  - rodada: 2026-11-06_202140 (macos)
  - arquivo: src/nx/gpu/vk/format.c, src/nx/gpu/nvn/
  - evidencia: game.log:222 da run 2026-11-06_202038 (header word 0 00000000, a 1,19 s)
  - mudanca: Tirar esse aviso dos objetivos automáticos (o M313 faz isso sozinho, mas este caso já está provado). Achar a chamada NVN e o endereço do descritor que dá o header zerado: o jogo pode ligar uma textura vazia de propósito, ou o runtime pode ler o descritor de um lugar errado ou cedo demais. Só depois decidir entre tratar o descritor zerado como 'sem textura' ou corrigir a leitura.
  - origem: sessao Claude Code (seattle), analise da passada exploratoria do game-B 20:19-21:21
  - chave: manual:decidir: o aviso 'unsupported texture format 0, header word 0 00000000
  - categoria: SW2
