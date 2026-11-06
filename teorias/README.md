# Teorias (opcao 7 do menu ScarletNX Etapas)

Uma teoria e uma ideia para testar: o jogo roda com cada variante, e o relatorio compara as variantes com a base.
So relatorio: nada vai ao `MELHORIAS.md`, ao `PATCHES.md` nem a uma branch.

## O arquivo

Um arquivo por teoria, `teorias/<nome>.txt`. Uma linha com `#` no comeco e comentario.

```
titulo: Nivel de otimizacao do LLVM no codigo do jogo
tipo: recompile
variantes: opt=2 | opt=3 | opt=s | opt=z
desempenho: 1
corridas: 5
```

- `titulo`: a linha do menu.
- `tipo`: `ini` (settings do runtime) ou `recompile` (settings do recompile, cada variante recompila o jogo uma vez).
- `variantes`: separadas por ` | `. Uma variante pode ter mais de um `chave=valor`, separados por espaco. A primeira e a
  base. Cada chave tem de estar no `settings.txt` da wt-main.
- `desempenho`: 1 = teste de velocidade (sem limite de fps, 90 s, o fps sem os primeiros 30 s). 0 (padrao) = os limites
  de sempre (15 no Mac, 10 no iPhone) e 60 s.
- `corridas`: corridas por variante, 5 por padrao, no minimo 3.

`python3 teorias.py lista` mostra as teorias validas e o erro de cada uma que nao e.

## A passada

`testar-teorias.sh TARGET JOGO TEORIA` (TARGET `ios` ou `macos`). A opcao 7 do menu chama esse script. As corridas
alternam entre as variantes. O relatorio fica em `teorias/resultados/<nome>/<data>-<TARGET>-<title ID>/RELATORIO.md`.

Uma celula ganha marca so com 3 corridas boas nos dois lados, faixas que nao se cruzam e 5% de diferenca no fps ou
100 MiB no footprint. O resto e "dentro do ruido".

O codigo e o ini da base sempre voltam: no fim, no Ctrl+C, e no comeco da proxima passada depois de um `kill -9`.
No tipo `app`, o app da base tambem volta. Se a instalacao dele falhar, a marca `rodadas-ios/.teoria-app` fica, e a
proxima passada do iPhone tenta de novo.

## O tipo app: os jeitos de rodar o jogo no iPhone

```
titulo: App no iOS: JIT com o pack, estatico e LiveContainer
tipo: app
variantes: modo=jit | modo=estatico | modo=livecontainer
desempenho: 1
corridas: 4
```

- Cada variante tem so `modo`: `jit` (o app de `~/snx-lab/ios-signed/` mais novo, com o pack e o StikDebug), `estatico`
  (o app de `~/snx-lab/ios-signed-static/` mais novo, o codigo do jogo dentro dele) ou `livecontainer` (o app estatico
  como hospede do LiveContainer). Nao tem `nce`: o runtime nao liga o NCE no iOS.
- So no iPhone. A opcao 7 nao pergunta a plataforma nem a senha: todas as variantes abrem sem o driver de UI.
- `corridas` par. As corridas vao e voltam (v0 v1 v2, v2 v1 v0). Na virada o mesmo modo roda duas vezes, e o app nao
  muda. Com 3 modos e 4 corridas sao 4 instalacoes.
- O relatorio ganha o build de cada corrida e a memoria livre no inicio, e avisa quando duas variantes tem builds ou
  inis diferentes.

Antes da passada, uma vez:
1. O app da base no iPhone, com `rodadas-ios/.app-ios` = `base` e `rodadas-ios/.app-ios-pasta` (uma passada do iPhone
   escreve os dois). Sem o `.app-ios-pasta`, a teoria diz o comando que escreve o arquivo.
2. O app estatico: `ios_sem_jit.sh game-A`. Ele tambem instala o app estatico no iPhone, entao ponha o da base de volta:
   `xcrun devicectl device install app --device $UDID "$(cat rodadas-ios/.app-ios-pasta)"`.
3. Para `livecontainer`: o IPA estatico instalado no LiveContainer (Apps, +), e o jogo copiado uma vez para a pasta do
   ScarletNX dentro dele (`Documents/Data/Application/<UUID>/Documents/recompiled/<title ID>/`).

A passada confere tudo isso antes da primeira corrida, e tambem a validade da assinatura de cada app. A assinatura do
LiveContainer nao entra na conferencia: com ela vencida, as corridas dele saem "sem log".

## Fora da versao 1

Os tipos `patch` e `branch`, o simulador, o mini-server, o Switch 2 e a memoria no Mac (o log do Mac nao tem footprint).
