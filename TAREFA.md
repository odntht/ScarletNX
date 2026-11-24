# Rules for a task that implements an entry of MELHORIAS.md

A card of the Parallel Code board (`KANBAN.md`, made by `kanban.py`) names one entry. This folder is a worktree of
the repo `~/snx-lab/logcls`. Work only in this folder.

## Steps

1. Find the entry in `MELHORIAS.md` (search for `**M<number>**`). If the entry is not open in `MELHORIAS.md` (it is in `MELHORIAS-DECIDIR.md`, `MELHORIAS-FEITAS.md`, or not found), reply SKIP and stop. Read all its fields.
2. Read the "tentativas", "externa" and "reaberta" lines first, if the entry has them. They tell why the earlier attempts failed.
3. Read each file that the "arquivo" field names before you change it.
4. Find each caller of the code that you change (`grep -rn`). A script that runs with `set -u` and does not source `lib/config.sh` needs a default value for each variable of `lib/config.sh` (`${NAME:-default}`).
5. Change only what the "mudanca" field asks for.
6. If the entry has a "teste" field, add that case to `testes-pipeline/casos/` (copy the form of `M1275.sh`).
7. Run `./testa-pipeline.sh`. In a worktree, the cases `gpu-oom` and `morte-silenciosa` fail, because their `jogo.log` is ignored by git. All the other cases must pass.

## Rules

- A new file keeps at most 300 lines. A function keeps at most 60 lines. Put new code in a new file when the old file is longer than 300 lines.
- In each menu question of a script, the answer 99 goes back to the previous question.
- Do not edit `MELHORIAS.md`, `MELHORIAS-FEITAS.md`, `MELHORIAS-DESCARTADAS.md`, `MELHORIAS-DECIDIR.md` or `KANBAN.md`.
- Do not run a game, a build of ScarletNX or a pass of the pipeline. Do not touch the iPhone or the mini-server.
- Do not install a program, a package or a plugin. If the entry needs one, make no change and write the question.
- Do not call the real agy, opencode or Claude Code in a test. Use a fake one in `PATH`, as `testa-pipeline.sh` does for claude.
- Do not change files outside this folder. If a script outside it needs a change, list it in your last reply.
- Do not commit `.claude/settings.json`. Parallel Code made it.
- Make one commit. The subject is `[M<number>] <what changed>`. The body tells how you tested.
- Do not push.
- If the entry is not clear, or it needs a decision from Fernando, make no change. Write the question in your last reply.

## Last reply

Give the commit hash, the files that changed, and the result of `./testa-pipeline.sh` (passed and failed cases).
