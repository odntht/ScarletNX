# Noite de 2026-10-29 para 10-30: ScarletNX no Mac, modo automático

Fim às 03:30. Foram 12 jogos rodados, com o botão A a cada 3 s (`SNX_TOQUES=1`).

## Resultado por jogo

| Jogo | Estado | O que falta |
|---|---|---|
| game-L game-M | limpo com o patch 1 (`ssl:s`) | revisar o patch 1 (aproximação) |
| game-F game-W | limpo, 56 a 58,6 fps | nada |
| game-E | limpo, 58,3 fps (só macro MME interpretada) | nada |
| game-G | limpo, 58,7 fps (só macro MME interpretada) | nada |
| game-K + game-K | limpo, 59,0 fps | nada |
| game-D| aviso: cabeçalho do pushbuffer, modo 0 pulado | decodificar o `tert_op` (`SetSubDevMask` é ignorado de propósito). Provavelmente inofensivo |
| game-D | aviso: `LDC` não traduzido | provável: `LDC` com modo indexado (bits 44-45). Pede código novo no tradutor |
| Pokémon Legends game-C | aviso: `RED` não traduzido | `RED.ADD` de 64 bits (U64). Pede atômico de 64 bits (`Int64Atomics`) |
| game-I | avisos: `olsc:u` não existe, métodos no subcanal 6 sem classe | serviço `olsc:u` novo. Descobrir como o jogo liga o subcanal 6 |
| game-O game-N | crash: ponteiro nulo + `0xa0` em `83298f0` | breakpoint. A memória foi descartada (`memory_gb=6` dá o mesmo crash) |
| Pokémon Legends game-A | crash em `8d44af8` | breakpoint para o `x1` de entrada |
| game-H | não extraiu | **dump incompleto**: o NSP tem 4,3 GB e o NCA diz 16 GB. O ticket do update não é lido |
| Scarlet, Violet, Luigi's Mansion 3, game-J 8 | pulados | disco (34 GiB livres, cada um pede uns 27 GiB) |

Os fatos de cada jogo estão em `~/snx-lab/logcls/fatos/<title ID>.txt`. O planejador lê esse arquivo.

## Patches

- **Aceito (1):** `aceitos/2026-10-30_0002-1.diff`, `ssl:s` na lista `is` do `ISslService` (qwen3.8).
  É uma aproximação. No [Switchbrew](https://switchbrew.org/wiki/SSL_services), `ssl:s` é outra interface, o `ISslServiceForSystem`.
- **Rejeitado (1):** `aceitos/rejeitados/2026-10-30_0212-2.diff`, o modo 0 do pushbuffer como modo com dados (game-D).
  O cabeçalho comia a palavra seguinte, e o log mostrava `method ff0 for class 0`. O juiz tinha dito MELHOROU.
- **Barrados pelas travas:** 9 patches.
  - 6 escondiam o aviso: apagavam o LOG ou o WARN, ou faziam uma exceção para o valor do aviso.
  - 2 só faziam `case O_LDC: return 1;`.
  - 1 fazia um `RED` de 64 bits virar um atômico de 32 bits (barrado por um fato).

## game-A e game-N: pista comum

Os dois crashes estão numa função com as constantes do FNV-1a 64 (`cbf29ce484222325`, `100000001b3`) nos registradores. No game-N, há texto UTF-16 do nome do jogo nos registradores. No game-A, o endereço do crash é um ponteiro do buffer mais exatamente `0x3F000000`, em 3 de 4 rodadas.

## O que mudou no processo (mais de 45 correções, em `LICOES.md`)

As principais, em ordem de efeito:
1. **O juiz não aceita mais o que só parece melhor.**
   - `silences.py` recusa um patch que esconde o aviso: LOG ou WARN apagado, exceção para o valor do aviso, "só `return 1`" ou stubs sem código.
   - Recusa também um diff rejeitado por uma pessoa, e uma mudança proibida por um fato (`reject diff:`).
   - Se o aviso some mas aparece um aviso novo, o resultado é PIOROU.
2. **Os fatos passam de uma rodada para outra.** Há o `fatos.txt` medido, o `fatos/<id>.txt` de uma pessoa, e os filtros que tiram do plano os lugares que um fato descarta.
3. **O planejador acha o lugar certo.** Ele resolve mensagem dentro de mensagem, opcodes não traduzidos (com os campos da instrução), a interface da mesma família de serviço, e ignora as linhas de partida e os outros frontends.
4. **Probes novas:** `regs-at-crash` (128 bytes por registrador), `fs-reads` e `entry_bytes.py`.
5. **No Mac, as rodadas seguem depois de um aviso corrigido.** A compilação é checada antes do build, um patch que não aplica não vai ao teste, e o disco é protegido (fator 4 e uma cópia única do runtime).

## Precisa de você

1. **Revisar o patch 1** (`ssl:s`) antes de um commit.
2. **game-H:** fazer um dump novo. O NSP base está incompleto.
3. **Disco:** com uns 110 GiB livres, os 4 jogos grandes cabem. O comando é:
   ```
   cd ~/snx-lab/logcls && SNX_TOQUES=1 ./noite-macos.sh title-id-6f9f16 title-id-2b6c2d title-id-10701f title-id-a1122b
   ```
4. **Breakpoint com o lldb** para o game-A e o game-N, uma tarde de trabalho. O módulo de macOS não tem símbolos `F_`, então é preciso usar as tabelas `_ENT_ADDR` e `_ENT_FN`.
5. O `wt-main` ainda tem o FFmpeg e o OpenSSL compilados com o SDK 27.0, e o próximo build completo dele vai falhar.
