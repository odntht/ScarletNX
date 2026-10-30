# logcls

This folder holds a test of small local models that classify ScarletNX run logs. The models run in Ollama.

- `classify.py MODEL SCAN...`: sends one `scarletnx --scan-log` JSON to the model. The output is a category, evidence and a next step.
- `eval.py MODEL`: runs `classify.py` on the 24 labeled logs in `set.json`, and prints the score.
- `set.json`: the test set (id, label, path of the original log). Each label comes from the scan-log signature.
- `scan/<id>.json`: the scan-log output of each log. `index.tsv` lists all 432 logs found on 2026-10-29.

The result on 2026-10-29: hermes3:8b 24/24 (4.5 s), qwen3.5-abliterated:9b 24/24 (8.5 s), qwen3.5-abliterated:4B 18/24 (3.2 s).

Run: start `ollama serve`, then `cd ~/snx-lab/logcls && python3 -I eval.py hermes3:8b`.

## The step assistant

`snx-etapas.sh` (the app "ScarletNX Etapas" in ~/Applications opens it in Terminal) runs the steps one at a time.
Each run of the steps has a folder in `rodadas/<date>/`.

1. Get the log: from the iPhone (`logs-ios.sh`), from the last `play-ios.sh` run, or from a file.
2. Summary: `scarletnx --scan-log` writes `scan.json` and `scan.md`.
3. Analyst: a small model writes `analysis.json` (category, evidence, next step).
4. Planner: finds the source lines that print the log (no model), and a model writes `plano.json`. A check compares it with the log and the code.
5. Investigator: disassembles the functions of the frames (`tools/disasm.py`) and a model lists the conditions that reach the failure and the values that are missing (`investigacao.json`). Measured values go in `valores.txt`.
6. Measure: applies a diagnostic patch from `probes/` in `~/snx-lab/wt-test`, installs it on the iPhone, runs the game and writes the `probe:` lines of the log to `valores.txt`. The worktree is clean again at the end.
7. Patch generator: a larger model reads the files that you give and writes `patch.diff` (`gen_patch.py`). The models are qwen3-coder:30b, gpt-oss:20b, qwen3.8:27b, qwen3.6:35b-a3b-coding and devstral-small-2:24b.
8. Tester: applies the patch in `~/snx-lab/wt-test`, builds the macOS preset and runs ctest. It writes `teste.txt`.
9. Game: installs the build of `wt-test` on the iPhone and runs `play-ios.sh`.
10. Evaluate: runs `eval.py` for the three small models.

`LICOES.md` lists each failure of the process, its cause and the change. Read it before you change a step.

## The automatic mode (menu option 0)

Option 0 runs steps 1 to 9 with no questions. It uses the models that won the tests of 2026-10-29: Gemma4 plans, qwen3.6 investigates, qwen3.8 generates, and the `ctest` filter is `memory`. It stops at a lock and writes each step to `relatorio.md` in the run. It stops in these cases:

- the log has no failure
- no diagnostic in `probes/` names the category
- the measure did not write values (the game did not open)
- the investigation asks for values that are not in `valores.txt`
- the patch does not apply or does not compile, or the test fails

The iPhone must be unlocked, on Wi-Fi, with LocalDevVPN on and no iOS alert on the screen. An iOS alert (for example "Apple Account Sign In Requested") stops the JIT tap, and only the user can answer it.
