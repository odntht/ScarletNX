#!/usr/bin/env python3
# classify.py MODEL SCAN...: one scan-log JSON in, one classification JSON out, through Ollama.
import json, re, sys, time, urllib.request

CATS = ["ADDRESS_SPACE_RESERVE_FAILED", "GUEST_HEAP_INIT_FAILED", "HOST_THREAD_LIMIT", "JIT_NOT_ENABLED",
        "CODE_MISSED_BY_RECOMPILER", "GPU_OOM", "GPU_DRIVER_CRASH", "HOST_ABORT_OOM_OR_DRIVER", "GUEST_CRASH",
        "SERVICE_COMMAND_MISSING", "NO_FAILURE"]
SYSTEM = """You classify one ScarletNX run summary. ScarletNX runs recompiled Switch games.
The input is the JSON output of `scarletnx --scan-log`.
Pick one category from the list. Use only the facts in the input.
Categories:
- ADDRESS_SPACE_RESERVE_FAILED: the runtime cannot reserve the address space for the game's memory.
- GUEST_HEAP_INIT_FAILED: svcBreak or Abort in the game's startup, in nn::mem or nn::init.
- HOST_THREAD_LIMIT: the runtime cannot start a host thread for a guest thread.
- JIT_NOT_ENABLED: iOS does not let the app make memory executable, because JIT is not enabled.
- CODE_MISSED_BY_RECOMPILER: the game reached code that the recompiler missed.
- GPU_OOM: the GPU ran out of memory before the failure: VK_ERROR_OUT_OF_DEVICE_MEMORY, or a "probe: oom" line. Pick it before GPU_DRIVER_CRASH and HOST_ABORT_OOM_OR_DRIVER.
- GPU_DRIVER_CRASH: a crash inside the GPU driver or MoltenVK (AGX, MVK names), or the GPU device was lost.
- HOST_ABORT_OOM_OR_DRIVER: "host abort" with no driver frame: the OS killed the app, often for memory.
- GUEST_CRASH: a crash (signal or invalid access) in the game's code or the SDK.
- SERVICE_COMMAND_MISSING: the failure follows an IPC command that the runtime does not know.
- NO_FAILURE: the outcome says no failure.
IPC lines with "not served" are normal. They alone are not a failure.
Copy the evidence as exact strings from the input. Do not invent file names, line numbers or fixes."""
SCHEMA = {"type": "object", "properties": {
    "category": {"type": "string", "enum": CATS},
    "evidence": {"type": "array", "items": {"type": "string"}, "maxItems": 3},
    "next_step": {"type": "string"}}, "required": ["category", "evidence", "next_step"]}


def compact(d):
    f = d.get("failure") or {}
    return {"build": d.get("build"), "system": d.get("system"), "seconds": d.get("seconds"),
            "outcome": d.get("outcome"), "signature": d.get("signature"),
            "failure_kind": f.get("kind"), "fatal": f.get("fatal"), "signal": f.get("signal"),
            "frames": [(x.get("symbol") or {}).get("demangled") for x in (f.get("frames") or [])][:8],
            "warnings": d.get("warnings", [])[:5], "missed": d.get("missed", [])[:5], "ipc": d.get("ipc", [])[:5],
            "tail": d.get("tail", [])[-6:]}


# GPU_OOM with no model (2026-11-02): the game-A failed 5 rounds on a GPU out-of-memory, and the analysts said
# GUEST_CRASH, GPU_DRIVER_CRASH and ADDRESS_SPACE_RESERVE_FAILED. The out-of-memory line is in the log (the probe
# vma-heaps, the vulkan: line) or in the app console lines at its end, so a search finds it. Only for a failure: an
# out-of-memory that the runtime survives is a warning
# "vulkan: out of memory, heap" and "... with N descriptor pools": the runtime's own report since bb0ba146 (device.c)
OOM = re.compile(r"VK_ERROR_OUT_OF_DEVICE_MEMORY|probe: oom\b|vulkan: out of memory(?:,| with)")


def log_of(scan_path):
    """The game log next to a summary: RUN/scan.json -> RUN/jogo.log, X.scan.json -> X.log."""
    import os
    d, b = os.path.split(scan_path)
    for name in (["jogo.log"] if b == "scan.json" else []) + ([b[:-len(".scan.json")] + ".log"] if b.endswith(".scan.json") else []):
        if os.path.exists(os.path.join(d, name)):
            return os.path.join(d, name)
    return None


def rule_gpu_oom(scan, scan_path):
    if scan.get("outcome") == "no failure logged":
        return None
    def strings(x):
        if isinstance(x, str):
            yield x
        elif isinstance(x, dict):
            for v in x.values():
                yield from strings(v)
        elif isinstance(x, list):
            for v in x:
                yield from strings(v)
    hits = [x for x in strings(scan) if OOM.search(x)]
    lp = log_of(scan_path)
    if lp:
        with open(lp, encoding="utf-8", errors="replace") as f:
            for line in f:
                if OOM.search(line) and len(hits) < 6:
                    hits.append(line.rstrip("\n"))
    if not hits:
        return None
    seen, ev = set(), []
    for h in hits:
        k = re.sub(r"^\[\s*[0-9.]+\]\s*", "", h)
        if k not in seen:
            seen.add(k); ev.append(k[:300])
    return {"category": "GPU_OOM", "evidence": ev[:3],
            "next_step": "Read the memory timeline before the failure (memoria.py) and run the ini experiments of "
                         "experimentos/GPU_OOM.txt before a patch.",
            "rule": "an out-of-memory line of Vulkan or of the probe vma-heaps, with no model"}


def ask(model, scan, temperature=0):
    body = {"model": model, "stream": False, "format": SCHEMA, "think": False,
            "options": {"temperature": temperature, "num_ctx": 8192, "num_predict": 1024},
            "messages": [{"role": "system", "content": SYSTEM},
                         {"role": "user", "content": json.dumps(compact(scan), ensure_ascii=False)}]}
    t = time.time()
    if model.startswith(("claude/", "opencode/", "openrouter/", "apinex/", "moonmath-zro/", "kilo-free/", "ovh-free/", "google/")):
        # Claude Code (Fernando, 2026-10-30): no schema, so the keys of the schema go in the prompt
        import os
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import oc
        text = oc.chat(model, SYSTEM + "\nAnswer with one JSON object and nothing else, with these keys: " +
                       ", ".join(SCHEMA.get("properties", {})), body["messages"][1]["content"], timeout=600)
        m = re.search(r"\{.*\}", text, re.S)
        return (m.group(0) if m else text), time.time() - t
    req = urllib.request.Request("http://localhost:11434/api/chat", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=600) as r:
        out = json.load(r)
    return out["message"]["content"], time.time() - t


def main():
    model = sys.argv[1]
    for path in sys.argv[2:]:
        try:
            scan = json.load(open(path))
            if (answer := rule_gpu_oom(scan, path)):
                print(json.dumps({"model": model, "log": path.rsplit("/", 1)[-1], "s": 0.0, "answer": answer},
                                 ensure_ascii=False))
                continue
            try:
                text, s = ask(model, scan)
                answer = json.loads(text)
            except Exception:  # a small model sometimes breaks the JSON (or Ollama answers 500): ask one more time
                text, s = ask(model, scan, 0.4)
                answer = json.loads(text)
            # evidence must be text of the input: a model mixed a frame with a category's definition (2026-10-29),
            # and the planner then cited it. The rest is kept apart, in "evidence_dropped"
            known = json.dumps(compact(scan), ensure_ascii=False)
            ev = [e for e in answer.get("evidence", []) if e.strip().strip('"') in known]
            dropped = [e for e in answer.get("evidence", []) if e not in ev]
            answer["evidence"] = ev
            if dropped:
                answer["evidence_dropped"] = dropped
            print(json.dumps({"model": model, "log": path.rsplit("/", 1)[-1], "s": round(s, 1),
                              "answer": answer}, ensure_ascii=False))
        except Exception as e:
            print(json.dumps({"model": model, "log": path.rsplit("/", 1)[-1], "error": str(e)[:200]}))


if __name__ == "__main__":
    main()
