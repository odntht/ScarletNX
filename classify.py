#!/usr/bin/env python3
# classify.py MODEL SCAN...: one scan-log JSON in, one classification JSON out, through Ollama.
import json, re, sys, time, urllib.request

CATS = ["ADDRESS_SPACE_RESERVE_FAILED", "GUEST_HEAP_INIT_FAILED", "HOST_THREAD_LIMIT", "JIT_NOT_ENABLED",
        "CODE_MISSED_BY_RECOMPILER", "GPU_DRIVER_CRASH", "HOST_ABORT_OOM_OR_DRIVER", "GUEST_CRASH",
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
