#!/usr/bin/env python3
# investigate.py MODEL RUN_DIR SRC WORK_DIR
# The investigator, between the planner and the patch generator. The plan of 2026-10-29 said in "missing" that it did
# not know what the game checks, and the 10 generators then guessed: none made a useful patch. This step reads the
# game's code before anyone writes a patch:
#   1. (no model) disassembles the named functions of the failure's frames with tools/disasm.py, and marks the call
#      that each frame's return address comes after.
#   - exits with status 2 if llvm-objdump is missing from PATH or if tools/disasm.py fails
#   2. (model) lists the conditions that reach the failing call, the value that each one tests and where the value
#      comes from, and says which values of this run it would need to know to choose among them.
#   3. (no model) checks that each address that the model cites is in the disassembly.
# Writes RUN_DIR/disasm.txt and RUN_DIR/investigacao.json. Needs llvm-objdump and llvm-objcopy on PATH.
import json, os, re, shutil, subprocess, sys, urllib.error, urllib.request

model, run, src, work = sys.argv[1:5]
# the input of this step: a missing scan.json stops the step with 2 and its name, before any work
if not os.path.isfile(os.path.join(run, "scan.json")):
    print("investigate.py: the input file is missing: %s" % os.path.join(run, "scan.json"), file=sys.stderr)
    sys.exit(2)
MAX_LINES = 260  # disassembly lines per function
scan = json.load(open(os.path.join(run, "scan.json")))
plan = json.load(open(os.path.join(run, "plano.json"))) if os.path.exists(os.path.join(run, "plano.json")) else {}
# skip the investigation when the planner lists no missing conditions
if not (plan.get("missing") or []):
    json.dump({"conditions": [], "values_needed": [], "functions": []},
              open(os.path.join(run, "investigacao.json"), "w"), ensure_ascii=False, indent=1)
    print("faltam: nada")
    sys.exit(0)
frames = ((scan.get("failure") or {}).get("frames") or [])
# the runtime's fatal for code that the recompiler missed (rtapi.c) has no backtrace, only "(lr X)" in its text. On
# 2026-11-05 the plan then guessed an NVN proc for a call through a game object's callback: the call before lr is the
# one that jumped. Frame 0 (the jump target, often 0) has no function, so only lr is read, as a return address
if not frames:
    _lr = re.search(r"\(lr ([0-9a-f]+)\)", (scan.get("failure") or {}).get("fatal") or "")
    if _lr:
        frames = [{"address": "0"}, {"address": _lr.group(1), "symbol": {"name": "lr", "offset": "0"}}]
SKIP = re.compile(r"^(sdk|rtld|main)$|nn::diag::|Abort", re.I)

env = dict(os.environ, SNX_SCARLETNX=os.path.join(src, "build/macos/scarletnx"))
env["PATH"] = "/opt/homebrew/opt/llvm/bin:" + env.get("PATH", "")
# without llvm-objdump every call of tools/disasm.py fails, and the failure looked like one of the runtime
if shutil.which("llvm-objdump", path=env["PATH"]) is None:
    print("llvm-objdump is not on PATH (%s): tools/disasm.py cannot run" % env["PATH"])
    sys.exit(2)
texts, names = [], []
callers = []  # the address of the call that each frame after frame 0 returns to (pcs_facts.py CALLER)
calls = []  # return code, stdout lines and the last 2 stderr lines of each call of tools/disasm.py
for k, f in enumerate(frames):
    sym = f.get("symbol") or {}
    name = sym.get("demangled") or ""
    if not name or SKIP.search(name) or name in names or len(names) >= 3:
        continue
    r = subprocess.run([sys.executable, "-I", os.path.join(src, "tools/disasm.py"), work, name], cwd=src, env=env,
                       capture_output=True, text=True)
    lines = [re.sub(r" \(.*is past MAX_DISTANCE\)", "", l) for l in r.stdout.splitlines()]
    calls.append({"name": name, "rc": r.returncode, "lines": len(lines),
                  "stderr": r.stderr.strip().splitlines()[-2:]})
    if len(lines) < 3:
        continue
    names.append(name)
    # the frame's offset is a return address inside this function: the call before it is the one that failed
    start = int(re.match(r"\s*([0-9a-f]+):", lines[1]).group(1), 16)
    ret = start + int(sym.get("offset") or "0", 16)
    if k > 0:
        callers.append("%x" % (ret - 4))
    marked = []
    for l in lines[:MAX_LINES]:
        m = re.match(r"\s*([0-9a-f]+):", l)
        if m and int(m.group(1), 16) == ret - 4:
            l += "   <== the call that the frame returns to (+%s)" % sym.get("offset")
        marked.append(l)
    texts.append("\n".join(marked))


def start_of(addr):
    """The first instruction of the function that holds addr: the nearest "stp x29, x30, [sp" before it, and a
    "sub sp, sp" or a PAC instruction just before that one."""
    r = subprocess.run([sys.executable, "-I", os.path.join(src, "tools/disasm.py"), work, "%x" % max(0, addr - 0x1000),
                        "%x" % (addr + 4)], cwd=src, env=env, capture_output=True, text=True)
    code = []
    for l in r.stdout.splitlines():
        m = re.match(r"\s*([0-9a-f]+):\s+(.*)$", l)
        if m and int(m.group(1), 16) <= addr:
            code.append((int(m.group(1), 16), m.group(2)))
    for i in range(len(code) - 1, -1, -1):
        if re.search(r"\bstp\s+x29, x30, \[sp", code[i][1]):
            j = i
            while j > 0 and i - j < 4 and re.search(r"\bsub\s+sp, sp|paciasp|pacibsp|\bbti\b", code[j - 1][1]):
                j -= 1
            return code[j][0]
    return None


# a game without symbols (on 2026-10-29 the Mac's game-A gave only "main+d3eb24"): the functions of the first frames by
# address, the crash site first
if not texts:
    for k, f in enumerate(frames[:3]):
        try:
            a = int(str(f.get("address") or "0"), 16)
        except ValueError:
            continue
        mark = a if k == 0 else a - 4
        st = start_of(mark)
        if not st:
            continue
        r = subprocess.run([sys.executable, "-I", os.path.join(src, "tools/disasm.py"), work, "%x" % st, "%x" % (a + 0x20)],
                           cwd=src, env=env, capture_output=True, text=True)
        out = []
        for l in [re.sub(r" \(.*is past MAX_DISTANCE\)", "", l) for l in r.stdout.splitlines()][:MAX_LINES]:
            m = re.match(r"\s*([0-9a-f]+):", l)
            if m and int(m.group(1), 16) == mark:
                l += "   <== the instruction that crashed" if k == 0 else "   <== the call that the frame returns to"
            out.append(l)
        sym = f.get("symbol") or {}
        name = "function at %x (%s+%s)" % (st, sym.get("name", "?"), sym.get("offset", "?"))
        names.append(name)
        if k > 0:
            callers.append("%x" % mark)
        texts.append(name + ":\n" + "\n".join(out))
disasm = "\n\n".join(texts)
# the names of the PLT stubs that the code calls (plt_names.py): tools/disasm.py shows them as "?"
try:
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from plt_names import names as plt_slots, stub_target, latest_dump
    dump = latest_dump()
    slots = plt_slots(dump) if dump else {}
    named = {}
    for t in sorted(set(re.findall(r"\bbl\s+0x([0-9a-f]+)", disasm))):
        r = subprocess.run([sys.executable, "-I", os.path.join(src, "tools/disasm.py"), work, t, "%x" % (int(t, 16) + 8)],
                           cwd=src, env=env, capture_output=True, text=True)
        g = stub_target(r.stdout.splitlines())
        if g in slots:
            named[t] = slots[g]
    def put(m):
        return m.group(0) + "   <- " + named[m.group(1)] if m.group(1) in named else m.group(0)
    disasm = re.sub(r"\bbl\s+0x([0-9a-f]+)[^\n]*", put, disasm)
    print("%d calls named from the PLT" % len(named), flush=True)
except Exception as e:  # the names help, but the investigation runs without them
    print("PLT names not available: %s" % str(e)[:80], flush=True)
open(os.path.join(run, "disasm.txt"), "w").write(disasm)
print("%d functions disassembled: %s" % (len(names), "; ".join(names)), flush=True)
if not texts:
    # tools/disasm.py itself failed (a return code, or only an error and no code): that is not a failure of the runtime
    if calls and (any(c["rc"] != 0 for c in calls) or all(c["lines"] < 3 and c["stderr"] for c in calls)):
        for c in calls:
            print("tools/disasm.py %s: rc %d, stderr: %s" % (c["name"], c["rc"], " | ".join(c["stderr"]) or "none"))
        print("tools/disasm.py failed: investigacao.json is not written")
        sys.exit(2)
    # a failure of the host (a thread that could not start, the address space) has no frames of the game. In
    # 2026-10-31 this exit stopped the iPhone round at step 5. Now the round goes on to the measure and the patch
    json.dump({"conditions": [], "values_needed": [], "functions": [],
               "note": "no frame of the game: the failure is in the runtime, not in the game code"},
              open(os.path.join(run, "investigacao.json"), "w"), ensure_ascii=False, indent=1)
    print("no function of the frames could be disassembled: the failure is in the runtime, investigacao.json is empty")
    sys.exit(0)

SYSTEM = """You read the AArch64 disassembly of a Switch game's functions, from a run of ScarletNX that failed.
The line marked "<==" is the call that the failure came from.
Answer only from the disassembly and the facts given. Calls shown with "?" are to functions with no known name.
- List every condition (a compare and branch, cbz, cbnz, tbz, b.cond) whose taken path reaches the marked call.
  For each, give the address of the branch, what it tests in plain words, and where the tested value comes from
  (a function argument such as x1 or x2, a field of x0, or the result of the call at an address).
- Say which values of this run you need to know to tell which condition was true (for example the arguments at
  the function's entry), and how to get them (a log line in the runtime, or a breakpoint at an address).
- Do not guess which condition was true. Do not write a fix."""
SCHEMA = {"type": "object", "properties": {
    "conditions": {"type": "array", "maxItems": 12, "items": {"type": "object", "properties": {
        "address": {"type": "string"}, "tests": {"type": "string"}, "value_from": {"type": "string"}},
        "required": ["address", "tests", "value_from"]}},
    "values_needed": {"type": "array", "items": {"type": "string"}, "maxItems": 6},
    "how_to_get_them": {"type": "string"}},
    "required": ["conditions", "values_needed", "how_to_get_them"]}
EXAMPLE = ('{"conditions": [{"address": "e2b6168", "tests": "text", "value_from": "x0 field"}], '
           '"values_needed": ["text"], "how_to_get_them": "text"}')
def a64_manual_doc(mnemonic):
    """M1298: read a64/<MNEMONICO>.html from manual copy and extract Operation/Decode section."""
    base_dir = os.environ.get("SNX_MANUAL_DIR", "~/Downloads/02-Pessoal/AI-Outputs/scarletnx-manual/manual")
    a64_dir = os.path.join(base_dir, "a64")
    if not os.path.isdir(a64_dir):
        return ""
    m = mnemonic.lower().split(".")[0]
    import glob
    target = os.path.join(a64_dir, "%s.html" % m)
    if not os.path.isfile(target):
        cand = glob.glob(os.path.join(a64_dir, "%s_*.html" % m))
        if cand:
            target = next((c for c in cand if "_gen" in c), cand[0])
        else:
            return ""
    try:
        html = open(target, encoding="utf-8", errors="replace").read()
    except OSError:
        return ""
    m_op = re.search(r"<h2[^>]*id=\"execute[^\"]*\"[^>]*>Operation.*?</h2>\s*<pre>(.*?)</pre>", html, re.S)
    if not m_op:
        m_op = re.search(r"<h3>(?:Decode|Operation).*?</h3>\s*<pre>(.*?)</pre>", html, re.S)
    if not m_op:
        return ""
    clean = re.sub(r"<[^>]+>", "", m_op.group(1)).strip()
    clean = clean.replace("&#x27;", "'").replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
    return clean[:400]


def abi(name):
    """The registers of the arguments, from a demangled C++ name and the AArch64 calling convention. On 2026-10-29
    the investigator called x1 the size of Initialize(void*, unsigned long, bool) two runs in a row: x0 is this."""
    m = re.match(r"(.*?)\((.*)\)\s*(const)?$", name)
    if not m:
        return ""
    scope, params = m.group(1), [p.strip() for p in m.group(2).split(",") if p.strip() and p.strip() != "void"]
    parts = scope.split("::")
    member = len(parts) >= 2 and parts[-2][:1].isupper()  # nn::mem::StandardAllocator::Initialize: a class method
    regs, n = [], 0
    if member:
        regs.append("x0 = this (%s*)" % "::".join(parts[:-1]))
        n = 1
    for p in params:
        if "float" in p or "double" in p or n > 7:
            regs.append("%s = on the stack or in a vector register" % p)
            continue
        w = "w" if p in ("bool", "int", "unsigned int", "char", "short") or p.startswith(("int32", "uint32")) else "x"
        regs.append("%s%d = %s" % (w, n, p))
        n += 1
    return "%s: %s" % (name, ", ".join(regs))


abi_lines = "\n".join(a for a in (abi(n) for n in names) if a)
# the values that the measure (etapa 6) gave: a second investigation must not ask for them again. On 2026-10-29 the
# second run still asked for [x0] and x2, which the measure had read from the stack
vpath = os.path.join(run, "valores.txt")
measured = open(vpath).read().strip() if os.path.exists(vpath) else ""
if measured:
    SYSTEM += ("\n- Values measured in this run are given. Use them to tell which conditions were true or false. "
               "List in values_needed only what is still unknown.")
# the registers that step 6d read just after a call (pcs_facts.py, "registers before"): the return value of that call.
# On 2026-11-05 the 6d measured c277e74, just after the call at c277e70, and the 5d still asked for w0 of that call
code_at = {int(a, 16): t for a, t in re.findall(r"^\s*([0-9a-f]+):\s+(.*)$", disasm, re.M)}
returns = []
for a, regs_text in re.findall(r"^- registers before ([0-9a-f]+): (.*)$", measured, re.M):
    call = int(a, 16) - 4
    x0 = re.search(r"\bx0=([0-9a-f]+)", regs_text)
    if x0 and re.search(r"\bblr?\s", code_at.get(call, "")):
        returns.append(("%x" % call, "- the return value of the call at %x: w0/x0 = %x/%s"
                        % (call, int(x0.group(1), 16) & 0xffffffff, x0.group(1))))
# M1298: anexar manual a64 (Sail da ARM) da instrucao que falhou e as 3 anteriores
a64_docs = []
disasm_lines = [l.strip() for l in disasm.splitlines() if re.match(r"^\s*[0-9a-f]+:\s+", l)]
if disasm_lines:
    tail_inst = disasm_lines[-4:]
    for dl in tail_inst:
        m_mnem = re.search(r"^\s*[0-9a-f]+:\s+[0-9a-f]+\s+([a-game-A-Z.]+)", dl)
        if m_mnem:
            mnem = m_mnem.group(1)
            doc = a64_manual_doc(mnem)
            if doc:
                a64_docs.append("- %s: %s" % (mnem.upper(), doc.replace("\n", " ")[:250]))
a64_section = ("\n\nA64 ISA Manual (Sail specification):\n" + "\n".join(a64_docs)) if a64_docs else ""

user = ("The failure: %s\nThe question that the plan could not answer: %s\n\n"
        "The arguments of each function at its entry, by the AArch64 calling convention (use these names):\n%s\n\n"
        "Values measured in this run:\n%s\n\n"
        "Disassembly:\n%s%s" % (scan.get("signature"), plan.get("missing") or "what the game checks", abi_lines,
                                ("\n".join(l for l in measured.split("\n") if "probe:" in l and "probe: frame " not in l)[:6000]
                                 + "".join("\n" + r for _, r in returns)).strip() or "none",
                                disasm, a64_section))


# the conditions that earlier tries with this failure could not measure (nao-medido.txt, etapas/auto.sh): not facts, so
# they stay out of fatos.txt and its filter below. The model must not ask for them again
npath = os.path.join(run, "nao-medido.txt")
unmeasured = open(npath, encoding="utf-8", errors="replace").read().strip() if os.path.exists(npath) else ""
if unmeasured:
    SYSTEM += ("\n- Earlier tries with this failure could not measure the values listed as \"nao medido\". "
               "Do not list them in values_needed again.")
    user += "\n\nNot measured in earlier tries (do not ask for these again):\n" + unmeasured


def ask(schema, temperature=0):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # python3 -I (etapas/investigar.sh): no script folder
    schema = schema and not __import__("oc").remoto(model)   # Claude Code takes no schema
    body = {"model": model, "stream": False, "think": "low" if model.startswith("gpt-oss") else False,
            "options": {"temperature": temperature, "num_ctx": 32768, "num_predict": 4096},
            "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": user}]}
    if schema:
        body["format"] = SCHEMA
    else:  # the MLX runner here has no xgrammar and answers 501 to a schema
        body["messages"][0]["content"] += "\nAnswer with one JSON object and nothing else, in this shape:\n" + EXAMPLE
    if __import__("oc").remoto(model):
        # Claude Code (oc.chat, Fernando 2026-10-30): no JSON schema, so the shape goes in the prompt
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import oc
        text = oc.chat(model, body["messages"][0]["content"], user)
    else:
        # the free online models before a large local model (oc.online_primeiro, Fernando 2026-11-05)
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        from jsonfix import loads as _loads
        text, _ = __import__("oc").online_primeiro(model, SYSTEM + "\nAnswer with one JSON object and nothing else, in this shape:\n" + EXAMPLE, user, check=_loads)
    if not text:
        # the large local model (it waits for memory), then Claude Code (Fernando, 2026-11-05)
        text = __import__("oc").local_ou_claude(body)
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from jsonfix import loads
    return loads(text)


def ask_any():
    """With the schema, then without it (HTTP 501), then once more with some randomness, then with Gemma4."""
    global model
    try:
        return ask(True)
    except urllib.error.HTTPError as e:
        if e.code != 501:
            raise
    except ValueError:
        pass
    for temperature in (0, 0.4):
        try:
            return ask(False, temperature)
        except ValueError:
            continue
    model = "hf.co/HauhauCS/Gemma4-26B-A4B-QAT-Uncensored-HauhauCS-Balanced-MTP:Q4_K_M"
    print("the investigator's model gave no valid JSON: asking %s" % model, flush=True)
    return ask(True)


out = ask_any()
# a return value that the 6d measured is not still unknown
out["values_needed"] = [v for v in out.get("values_needed", [])
                        if not any(c in str(v).lower() and "return" in str(v).lower() for c, _ in returns)]
# a condition that the 20 facts of the history already hold is not still unknown (fatos.txt). Only the measured lines
# count: "reject diff:" and "hipotese aberta, nao medida:" are not facts. An item goes only if every address and
# every function name that it cites is in one fact line
fpath = os.path.join(run, "fatos.txt")
fact_text = ""
if os.path.exists(fpath):
    fact_text = "\n".join(l for l in open(fpath, encoding="utf-8", errors="replace").read().lower().split("\n")
                          if not l.startswith(("reject diff:", "hipotese aberta, nao medida:")))
_cite = re.compile(r"\b(?:0x)?(?=[0-9a-f]*\d)[0-9a-f]{6,}\b|\b\w+(?:::\w+)+")
kept, dropped = [], 0
for v in out.get("values_needed", []):
    cited = [t.removeprefix("0x") for t in _cite.findall(str(v).lower())]
    if cited and all(t in fact_text for t in cited):
        dropped += 1
    else:
        kept.append(v)
out["values_needed"] = kept
known = set(re.findall(r"^\s*([0-9a-f]+):", disasm, re.M))
problems = []
for c in out.get("conditions", []):
    a = str(c.get("address", "")).lower().removeprefix("0x").strip()
    c["address"] = a
    if a not in known:
        problems.append("address not in the disassembly: %s" % a)
out.update(model=model, functions=names, check=problems, caller=callers[0] if callers else "")
json.dump(out, open(os.path.join(run, "investigacao.json"), "w"), ensure_ascii=False, indent=1)
print("investigacao.json written, %d conditions, %d problems, %d values_needed dropped (in fatos.txt)"
      % (len(out.get("conditions", [])), len(problems), dropped))
