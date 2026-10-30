#!/usr/bin/env python3
# check_compile.py WORKTREE: compiles each .c file that WORKTREE changes (git diff) with clang -fsyntax-only, with the
# flags of ~/snx-lab/wt-main/build/macos/compile_commands.json, on macOS and again with -DSNX_IOS.
# A check of seconds before a build of 15 minutes: on 2026-10-29 a lab patch applied with no conflict and then broke
# the iOS build with an #ifdef that had no #endif. Exit 1 and the first errors when a file does not compile.
import json, os, shlex, subprocess, sys

wt = os.path.abspath(sys.argv[1])
src = os.path.expanduser("~/snx-lab/wt-main")
commands = {e["file"]: e for e in json.load(open(os.path.join(src, "build/macos/compile_commands.json")))}
changed = subprocess.run(["git", "-C", wt, "diff", "--name-only"], capture_output=True, text=True).stdout.split()
bad = 0
for path in changed:
    if not path.endswith(".c"):
        continue
    e = commands.get(os.path.join(src, path))
    if not e:
        print("no compile command for %s: not checked" % path)
        continue
    a = shlex.split(e["command"]) if "command" in e else list(e["arguments"])
    a = [x for i, x in enumerate(a) if x not in ("-c", "-o") and not (i and a[i - 1] in ("-o", "-c"))]
    a = [x for x in a if not x.endswith(path)]
    a = [x.replace(src + "/src", wt + "/src") if x.startswith("-I" + src + "/src") else x for x in a]
    for extra in ([], ["-DSNX_IOS"]):
        r = subprocess.run(a + extra + ["-fsyntax-only", os.path.join(wt, path)], cwd=e["directory"],
                           capture_output=True, text=True)
        if r.returncode:
            bad += 1
            errs = [l for l in r.stderr.splitlines() if "error:" in l][:3]
            print("%s%s does not compile:\n  %s" % (path, " (with SNX_IOS)" if extra else "", "\n  ".join(errs)))
            break
    else:
        print("%s compiles (macOS and SNX_IOS)" % path)
sys.exit(1 if bad else 0)
