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

## Fora da versao 1

Os tipos `patch` e `branch`, o simulador, o mini-server, o Switch 2 e a memoria no Mac (o log do Mac nao tem footprint).
