# Rules for a task that reviews the work of another task

The prompt names the branch or the entry of the task to review. You did not write that change, and you know nothing of
it but the diff and the repo. Read the diff as a new reader. This folder is a worktree of the repo `~/snx-lab/logcls`. Work only
in this folder.

## Steps

1. Find the branch. The prompt names it, or it names only the entry (a review card of the board). For an entry, run
   `git for-each-ref --format='%(refname:short) %(subject)' refs/heads/task/ refs/heads/fila/ | grep -F '[M<number>]'`.
   With no branch or with 2 branches, stop, and write the question in your last reply.
   Then run `git log --oneline main..BRANCH` and `git diff main...BRANCH`. This is the change to review.
   To read a changed file whole, use `git show BRANCH:path`.
2. Find the entry in `MELHORIAS.md` (the `[M<number>]` of the commit subject). If the entry is not open in `MELHORIAS.md` (it is in `MELHORIAS-DECIDIR.md`, `MELHORIAS-FEITAS.md`, or not found), reply SKIP and stop. Read all its fields.
3. Read `TAREFA.md`. The change must follow it.
4. Review the change through the 3 lenses below. For each lens, read the files and the callers that the lens needs.
5. Run `git checkout --detach BRANCH`, then `./testa-pipeline.sh`. In a worktree, the cases `gpu-oom` and `morte-silenciosa` fail, because their `jogo.log` is ignored by git. All the other cases must pass.

## The 3 lenses

1. **Readiness.** Does the change do each part of the "mudanca" field? Does it do more than that? Does the new test fail without the change and pass with it?
2. **Codebase details.** Find each caller of the changed code (`grep -rn`). Does each caller still work? Look for these:
   - a variable of `lib/config.sh` in a file that runs with `set -u` and does not source `lib/config.sh`
   - a helper that already exists in another file
   - a test that calls a real model or a real device
   - a file that grows past 300 lines, or a function past 60 lines.
3. **Zoom out.** Is there a smaller change that does the same? Does the change break a rule of Fernando in `MELHORIAS.md`, `TAREFA.md` or the comments of the changed files?

## Rules

- Do not change a file. Do not commit. This task only reports.
- Do not run a game, a build of ScarletNX or a pass of the pipeline.
- Report a finding only when you can name the file, the line and a case that fails. Do not report style.

## Last reply

The first line is `OK` or `PROBLEM`. Then give each finding with its lens, its file and line, the case that fails and
the fix. Then give the result of `./testa-pipeline.sh`. With no finding, write only `OK` and the test result.
