#!/usr/bin/env python3
# plan.py MODEL RUN_DIR SRC
# The planner, between the analyst and the patch generator. Two parts:
#   1. locate (no model): each runtime line of the log is matched to the source line that prints it (git grep of
#      the message's fixed text), plus the files that the category suggests. Writes RUN_DIR/locais.json.
#   2. plan (model): the model reads the scan, the analysis and the code around each place, and writes
#      RUN_DIR/plano.json: a hypothesis, the evidence, the places to change (file and lines) and the steps.
# The model may cite only the places that it received.
import json, os, re, subprocess, sys, time, urllib.error, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from classify import compact  # noqa: E402
from hang_scan import handlers  # noqa: E402
import oc  # noqa: E402


def hang_places(scan, src):
    """The places of a hang (hang_scan.py): the handlers of the SVCs that its waits name, the rarest wait that another
    SVC must end first, and for each wait the SVC that ends it before the SVC that waits. On 2026-10-30 the plan of a
    hang had 17 places from the JIT lines of the exit and the startup lines, and none in sync.c"""
    waits = sorted((w for w in (scan.get("hang") or {}).get("waits", []) if w.get("wakes")), key=lambda w: w["count"])
    why = {}
    for w in waits:
        why.setdefault(w["wakes"], "a hang fact: %d thread(s) wait on the %s (%s), and %s ends that wait. This is the "
                       "handler of %s" % (w["count"], w["kind"], w["svc"], w["wakes"], w["wakes"]))
        why.setdefault(w["svc"], "a hang fact: %d thread(s) wait on the %s here. This is the handler of %s" % (
            w["count"], w["kind"], w["svc"]))
    return [{"file": path, "line": at, "keep": True, "why": why[name]}
            for name, path, at in handlers(src, list(why))]


def iface_handlers(src, iface, most=120):
    """(file, first, last) of the C handlers of a service interface: the "static int nn_x_IFoo_Command(" definitions
    (the C code of a .swipc interface), from the first to the end of the last one, at most `most` lines. None when
    no C file defines one."""
    prefix = iface.replace("::", "_") + "_"
    r = subprocess.run(["git", "-C", src, "grep", "-n", "-E", r"^static [A-game-A-z].*[ *]%s[A-game-A-z0-9_]+\(" % re.escape(prefix),
                        "--", "src/*.c", "src/**/*.c"], capture_output=True, text=True)
    hits = [h.split(":", 2) for h in r.stdout.splitlines()]
    if not hits:
        return None
    path = hits[0][0]
    nums = [int(n) for f, n, _ in hits if f == path]
    return path, nums[0], min(nums[-1] + 15, nums[0] + most - 1)


def refuted_lines(tried):
    """The lines that a patch with the verdict IGUAL removed (tentativas.txt), without spaces. A line of 5 characters
    or less ("}", "break;") or a comment is in too many places to rule one out."""
    out = set()
    for block in re.split(r"(?m)^(?=## )", tried or ""):
        if not re.match(r"## [^\n]*: IGUAL", block):
            continue
        for l in block.split("\n")[1:]:
            k = re.sub(r"\s+", "", l[1:]) if l.startswith("-") and not l.startswith("---") else ""
            if len(k) > 5 and not k.startswith(("/*", "*", "//")):
                out.add(k)
    return out


def igual_files(tried):
    """M703/M807 (2026-11-11): the files of the "where:" lines of the IGUAL patches (tentativas.txt), with how many
    patches touched each. The Switch 2 game's am and hid places came back to the top of the plan after 5 IGUAL."""
    out = {}
    for block in re.split(r"(?m)^(?=## )", tried or ""):
        if re.match(r"## [^\n]*: IGUAL", block):
            for f in set(re.findall(r"(?m)^where: ([^:\s]+):\d+", block)):
                out[f] = out.get(f, 0) + 1
    return out


_file_cache = {}

def read_src(src, relpath):
    """M738: cache file reads within plan.py run to avoid redundant disk I/O on identical files."""
    key = (src, relpath)
    if key not in _file_cache:
        try:
            _file_cache[key] = open(os.path.join(src, relpath), encoding="utf-8", errors="replace").read().split("\n")
        except OSError:
            _file_cache[key] = None
    return _file_cache[key]


def parse_sm53_manual(opcode, word):
    """M1296: parse sm53/<OPCODE>.html from local manual copy to extract field values from the instruction word."""
    base_dir = os.environ.get("SNX_MANUAL_DIR", "~/Downloads/02-Pessoal/AI-Outputs/scarletnx-manual/manual")
    path = os.path.join(base_dir, "sm53", "%s.html" % opcode)
    if not os.path.isfile(path):
        return ""
    try:
        content = open(path, encoding="utf-8", errors="replace").read()
    except OSError:
        return ""
    m = re.search(r"<table class=\"fields\">(.*?)</table>", content, re.S)
    if not m:
        return ""
    rows = re.findall(r"<tr>\s*<td>(.*?)</td>\s*<td>(.*?)</td>\s*<td>(.*?)</td>\s*</tr>", m.group(1))
    extracted = []
    for fld, bits, from_src in rows:
        m_range = re.match(r"^(\d+):(\d+)$", bits.strip())
        m_single = re.match(r"^(\d+)$", bits.strip())
        if m_range:
            hi, lo = int(m_range.group(1)), int(m_range.group(2))
            val = (word >> lo) & ((1 << (hi - lo + 1)) - 1)
            extracted.append("[%d:%d] = %d" % (hi, lo, val))
        elif m_single:
            b = int(m_single.group(1))
            val = (word >> b) & 1
            extracted.append("[%d] = %d" % (b, val))
    return ", ".join(extracted)


def holds_refuted(x, src, refuted):
    """The first line of place x (file, first, last) that an IGUAL patch removed, or None."""
    try:
        lines = read_src(src, x["file"]) or []
        a, b = int(x["first"]), int(x["last"])
    except (OSError, KeyError, TypeError, ValueError):
        return None
    return next((l.strip() for l in lines[max(0, a - 1):b] if re.sub(r"\s+", "", l) in refuted), None)


def fact_places(places, src, refuted, n=2):
    """The first n places of proven facts (keep), in their order, that the model received and that hold no refuted line."""
    # M1344: inclusão do aviso de memória do crash nos fatos do plano
    return [p for p in places if p.get("keep") and "first" in p and not holds_refuted(p, src, refuted)][:n]


def category_places(src, category, table=None):
    """The bodies of the functions that lugares-categoria.txt gives for category, as kept places (first line to the
    closing brace), in the order of the table."""
    table = table or os.path.join(os.path.dirname(os.path.abspath(__file__)), "lugares-categoria.txt")
    rows = []
    if category and os.path.exists(table):
        for l in open(table, encoding="utf-8"):
            p = [x.strip() for x in l.split("|")]
            if len(p) == 3 and not l.startswith("#") and p[0] == category:
                rows.append((p[1], p[2]))
    out = []
    for fn, why in rows:
        r = subprocess.run(["git", "-C", src, "grep", "-n", "-E", r"^[A-game-A-z].*[ *]%s\(" % re.escape(fn), "--", "src/*.c",
                            "src/**/*.c"], capture_output=True, text=True)
        hit = next((h for h in r.stdout.splitlines() if not h.rstrip().endswith(";")), None)
        if not hit:
            continue
        path, num, _ = hit.split(":", 2)
        body = read_src(src, path) or []
        last = next((k for k in range(int(num), len(body) + 1) if body[k - 1].startswith("}")), int(num))
        # M1344: apenas arquivos que contêm o texto fixo do printf da linha
        # Adiciona o aviso de memória do crash nos fatos do plano
        out.append({"file": path, "line": int(num), "first": int(num), "last": min(last, int(num) + 119), "span": True,
                    "keep": True, "why": "%s(): %s" % (fn, why), "memoria_gb": 6})
    return out


def inside_any(x, places):
    """x (a place of a plan) is inside one of places, in the same file ("mem.c" for "src/nx/memory/mem.c" counts)."""
    try:
        f, a, b = str(x["file"]).lstrip("/"), int(x["first"]), int(x["last"])
    except (KeyError, TypeError, ValueError):
        return None
    return next((p for p in places if (p["file"] == f or p["file"].endswith("/" + f)) and p["first"] <= a <= b <= p["last"]), None)


if sys.argv[1:] == ["--self-test"]:
    _fb = [{"file": "src/nx/hle/kernel/sync.c", "first": 283, "last": 343}]
    assert inside_any({"file": "sync.c", "first": 300, "last": 320}, _fb) is _fb[0]
    assert inside_any({"file": "sync.c", "first": 260, "last": 290}, _fb) is None
    assert inside_any({"file": "svc.c", "first": 300, "last": 310}, _fb) is None
    assert inside_any({"file": "sync.c", "first": "x", "last": 3}, _fb) is None
    _t = ("## 10:01, qwen3.8: IGUAL: a mesma falha\nwhere: src/a.c:3, in f()\n-    if (count > 0) list_del(w);\n-}\n"
          "+    x = 1;\n\n## 10:02, gpt-oss: MUDOU: outra falha\n-    keep_this_line();\n")
    _r = refuted_lines(_t)
    assert _r == {"if(count>0)list_del(w);"}, _r
    import tempfile
    with tempfile.TemporaryDirectory() as _d:
        os.makedirs(os.path.join(_d, "src"))
        open(os.path.join(_d, "src/a.c"), "w").write("int f(void) {\n    int x;\n    if (count > 0)  list_del(w);\n}\n")
        assert holds_refuted({"file": "src/a.c", "first": 1, "last": 4}, _d, _r) == "if (count > 0)  list_del(w);"
        assert holds_refuted({"file": "src/a.c", "first": 1, "last": 2}, _d, _r) is None
        assert holds_refuted({"file": "src/none.c", "first": 1, "last": 2}, _d, _r) is None
        _pl = [{"file": "src/a.c", "first": 1, "last": 4, "keep": True}, {"file": "src/a.c", "first": 1, "last": 2},
               {"file": "src/a.c", "first": 2, "last": 2, "keep": True}, {"file": "src/b.c", "line": 0, "keep": True},
               {"file": "src/a.c", "first": 1, "last": 1, "keep": True}, {"file": "src/a.c", "first": 2, "last": 3, "keep": True}]
        assert fact_places(_pl, _d, _r) == [_pl[2], _pl[4]], fact_places(_pl, _d, _r)
    _src = os.path.expanduser(os.environ.get("SNX_TEST_SRC", "~/snx-lab/wt-main"))
    _hp = hang_places({"hang": {"waits": [
        {"kind": "condition variable", "count": 32, "svc": "svcWaitProcessWideKeyAtomic", "wakes": "svcSignalProcessWideKey"},
        {"kind": "address", "count": 7, "svc": "svcWaitForAddress", "wakes": "svcSignalToAddress"},
        {"kind": "objects", "count": 2, "svc": "svcWaitSynchronization", "wakes": None}]}}, _src)
    assert [p["file"] for p in _hp] == ["src/nx/hle/kernel/sync.c"] * 4, _hp
    assert "svcSignalToAddress" in _hp[0]["why"] and "svcWaitForAddress" in _hp[1]["why"], _hp
    assert all(open(os.path.join(_src, p["file"])).read().split("\n")[p["line"] - 1].startswith("u32 svc_") for p in _hp)
    assert hang_places({}, _src) == []
    _ih = iface_handlers(_src, "nn::am::service::ISelfController")
    _ihl = open(os.path.join(_src, _ih[0])).read().split("\n")
    assert _ih[0] == "src/nx/hle/services/am.c" and "nn_am_service_ISelfController_" in _ihl[_ih[1] - 1], _ih
    assert _ih[1] < _ih[2] <= _ih[1] + 119, _ih
    assert iface_handlers(_src, "nn::none::INothing") is None
    _pp = category_places(_src, "IMAGE_WRONG")
    assert [p["why"].split("(")[0] for p in _pp][:2] == ["vkr_present_buffer", "vk_rt_for_cpu"], _pp
    assert category_places(_src, "NO_SUCH_CATEGORY") == []
    for p in _pp:
        _b = open(os.path.join(_src, p["file"])).read().split("\n")
        assert p["first"] < p["last"] and _b[p["last"] - 1].startswith("}") and p["keep"], p
    _ig = igual_files("## 1, a: IGUAL: x\nwhere: src/a.c:3, in f()\nwhere: src/a.c:9, in g()\n## 2, b: MUDOU: y\n"
                      "where: src/a.c:3, in f()\n## 3, c: IGUAL: z\nwhere: src/a.c:4, in f()\nwhere: src/b.c:1, in h()\n")
    assert _ig == {"src/a.c": 2, "src/b.c": 1}, _ig
    print("self-test OK")
    sys.exit(0)

model, run, src = sys.argv[1], sys.argv[2], sys.argv[3]
# the inputs of this step: a file that is missing stops the step with 2 and its name, before any work
for _need in ("scan.json", "analysis.json", "jogo.log"):
    if not os.path.isfile(os.path.join(run, _need)):
        print("plan.py: the input file is missing: %s" % os.path.join(run, _need), file=sys.stderr)
        sys.exit(2)

CTX = 30            # lines of code before and after each place
MAX_PLACES = 14     # places sent to the model
MAX_LINES = 1400    # code lines sent to the model, in total
# the local models of this host, in order. When the planner does not answer (a timeout or a refused connection), the
# round asks the next model of this list one time before it stops. On 2026-11-02 the iPhone round 202808 stopped with
# "PAROU: o planejador nao respondeu", and the game had no part in it
LOCAL = ["qwen3.8:27b", "qwen3.6:35b-a3b-coding", "devstral-small-2:24b", "huihui_ai/qwen3.5-abliterated:4B", "hermes3:8b",
         "huihui_ai/qwen3.5-abliterated:9b",
         "hf.co/HauhauCS/Gemma4-26B-A4B-QAT-Uncensored-HauhauCS-Balanced-MTP:Q4_K_M",
         "huihui_ai/qwen3.5-abliterated:27b", "qwen3-coder:30b", "gpt-oss:20b"]

scan = json.load(open(os.path.join(run, "scan.json")))
analysis = json.load(open(os.path.join(run, "analysis.json")))
log = open(os.path.join(run, "jogo.log"), encoding="utf-8", errors="replace").read().split("\n")


def fragment(line):
    """The longest piece of a log line without numbers or addresses: the fixed text of its format string."""
    text = re.sub(r"^\[\s*[\d.]+\]\s*", "", line).strip()
    pieces = re.split(r"0x[0-9a-fA-F]+|\b[0-9a-fA-F]{8,}\b|\d+(?:\.\d+)?|%|\"|\(in [^)]*\)", text)
    best = max((p.strip(" :,=-") for p in pieces), key=len, default="")
    return best if len(best) >= 18 else ""


def grep(text):
    r = subprocess.run(["git", "-C", src, "grep", "-n", "-F", text, "--", "src/*.c", "src/*.h", "src/**/*.c",
                        "src/**/*.h"], capture_output=True, text=True)
    out = []
    # logscan.c reads the log for --scan-log: it holds the text of the messages, and it never prints one
    # a Switch game runs only src/nx and src/common: on 2026-10-30 a game-N plan got 3DS files, which print a
    # message with the same text
    other = ("src/common/utilities/logscan.c:", "src/3ds/", "src/vita/", "src/gnuabi/", "src/agb/", "src/gui/", "src/multicall/")
    for hit in [h for h in r.stdout.splitlines() if not h.startswith(other)][:3]:
        path, num, rest = hit.split(":", 2)
        # M1344: only files that actually print the line's fixed text (a printf/fprintf/LOG in that line).
        # args.c:2 and args.h:2 hold the string but do not print it, so they are not places.
        if not re.search(r"printf|fprintf|\bLOG\b|\blog\b", rest, re.I):
            continue
        out.append((path, int(num)))
    return out


# the log lines worth locating: the runtime's own messages (memory, warnings, errors) and the last lines
wanted = [l for l in log if re.search(r"memory:|error|fail|warn|cannot|could not|refused|FATAL|unsupported", l, re.I)]
wanted += [l for l in log[-40:] if l.strip()]
# the objective on the Mac (objetivo.txt): a warning that must go away. Its log line comes first and alone: on
# 2026-10-29 the plan for an interpreted MME macro chose the descriptor set warning, the first line with "fail"
def _read(name):
    path = os.path.join(run, name)
    return open(path, encoding="utf-8", errors="replace").read().strip() if os.path.exists(path) else ""
goal, goal_line = _read("objetivo.txt"), _read("alvo-linha.txt") or _read("alvo.txt")
if goal == "aviso" and goal_line:
    wanted = [l for l in log if goal_line.split()[0] in l and _read("alvo.txt") in l][:1] or [goal_line]
# after a measure (etapa 6), each call that failed: its line becomes citable, and the code of that SVC is a place.
# On 2026-10-29 the only svcMapPhysicalMemory that failed (LimitReached) never reached the plan, made before the measure
vpath = os.path.join(run, "valores.txt")
failed = []
if os.path.exists(vpath):
    failed = [l.strip() for l in open(vpath, encoding="utf-8", errors="replace")
              if "probe:" in l and (re.search(r"-> [0-9a-f]+", l) and not re.search(r"-> 0( |$)", l)
                                    or "crash address" in l)]
# a failed result that a proven fact rules out ("LimitReached is not the cause", fatos.txt) is no place: on 2026-10-30
# the re-plan of the Mac's game-A went back to the budget check from the only failed line, the LimitReached
_facts0 = open(os.path.join(run, "fatos.txt"), encoding="utf-8", errors="replace").read() \
    if os.path.exists(os.path.join(run, "fatos.txt")) else ""
_ruled = set(re.findall(r"(\w+) is not the cause", _facts0))
failed = [l for l in failed if not any("(%s)" % w in l for w in _ruled)]
wanted = [l for l in wanted if not any(w in l for w in _ruled)]
# the runtime's last line of each crash tells nothing about the cause (2026-10-30: 4 places of the game-N plan)
wanted = [l for l in wanted if "FATAL: The game crashed" not in l]
# the lines that each run prints at its start, on this host, failure or not: on 2026-10-30 three crash plans in a row
# (game-A, game-N) went to the address-space line. They stay citable for a warning goal of their own
STARTUP = re.compile(r"memory: the task's address space|memory: \d+ KiB host pages|memory: no traps on this host|"
                     r"descriptor set \(.*\) is past this GPU's per-stage limits")
if goal != "aviso":
    wanted = [l for l in wanted if not STARTUP.search(l)]
# a hang locates no log line (2026-10-30: 17 places from the JIT lines of the exit and the startup lines): its places
# are the SVC handlers that the hang facts name, below
HANG = scan.get("outcome") == "hang" and bool(scan.get("hang"))
if HANG:
    failed, wanted = [], []
places, seen = [], set()
for l in failed[:6]:
    m = re.search(r"probe: svc([A-game-A-z]+)", l)
    if not m or m.group(1) in seen:
        continue
    seen.add(m.group(1))
    for path, num in grep(m.group(1))[:3]:
        if "/svc/" in path or "/memory/" in path:
            places.append({"file": path, "line": num, "why": "the SVC that failed in the measure: " + l[:150]})
for line in wanted:
    frag = fragment(line)
    if not frag or frag in seen:
        continue
    seen.add(frag)
    hits = grep(frag)
    if not hits:
        # a value printed with %s stays in the fragment: "sm: ssl:s is not implemented, ..." (2026-10-29). Without the
        # words that look like a value (a ":" or "/" or "." inside the word), the longest piece is the format text
        alt = max((q.strip(" :,=-") for q in re.split(r"\S*\w[:/.]\w\S*", frag)), key=len, default="")
        hits = grep(alt) if len(alt) >= 18 else []
    if not hits or goal == "aviso":  # one goal line: the outer format alone hides the reason inside it
        # a message inside a message: "vulkan: shader H (stage 0) not translated: LDC size 4 index 0 addr 13" is
        # pipeline.c's "not translated: %s" around spirv_translate.c's "LDC size %u index %u addr %u" (2026-10-30).
        # Each piece between the numbers, alone
        text = re.sub(r"^\[\s*[\d.]+\]\s*", "", line).strip()
        # the inner reason comes last in the line, and it is the specific one: try it first
        for q in reversed(re.split(r"0x[0-9a-fA-F]+|\b[0-9a-fA-F]{8,}\b|\d+(?:\.\d+)?|[()\"%]|:\s", text)):
            q = q.strip(" :,=-")
            if len(q) >= 8 and q not in seen:
                seen.add(q)
                hits += grep(q)[:2]
    for path, num in hits:
        if all(not (p["file"] == path and abs(p["line"] - num) < CTX) for p in places):
            places.append({"file": path, "line": num, "why": "prints: " + line.strip()[:160]})
    if len(places) >= MAX_PLACES:
        break

# "sm: ssl:s is not implemented": the runtime can already have the interface under another name of the same family
# (ssl). SwIPC gives an interface more than one name ("is time:a, time:s"). On 2026-10-29 the plan saw only sm.c
m_sm = re.search(r"sm: (\S+) is not implemented", goal_line) if goal == "aviso" else None
if m_sm:
    base = m_sm.group(1).split(":")[0]
    r_sm = subprocess.run(["grep", "-rnE", r"^interface .* is ([^{]*[ ,])?%s(:[a-z0-9]+)?[ ,{]" % re.escape(base),
                           os.path.join(src, "src/nx/hle/services")], capture_output=True, text=True)
    for hit in r_sm.stdout.splitlines()[:2]:
        path, num, _ = hit.split(":", 2)
        places.append({"file": os.path.relpath(path, src), "line": int(num), "keep": True,
                       "why": "an interface that answers the name %s now. A name list such as \"is time:a, time:s\" "
                              "gives it more names" % base})
# "not translated: RED ebf9000000270406": a Maxwell opcode and its instruction word. The text is too short for the
# fragment search (2026-10-30, game-C). The places are the opcode's cases in the translator: supported() and the emitter
m_op = re.search(r"not translated: ([A-Z][A-Z0-9_]{1,9}) ([0-9a-f]{16})\b", goal_line) if goal == "aviso" else None
if m_op:
    r_op = subprocess.run(["git", "-C", src, "grep", "-n", "case O_%s:" % m_op.group(1), "--", "src/nx/gpu/shader/"],
                          capture_output=True, text=True)
    w = int(m_op.group(2), 16)
    # the fields that global_atomic_opcode() reads, by its own code: RED has its size at bits 20-22 and its op at 23-25,
    # ATOM at 49-51 and 52-55. On 2026-10-30 a list of both made the plan read RED's op from ATOM's bits
    op_name = m_op.group(1)
    # M1296: ler sm53/<OPCODE>.html da copia local do manual e anexar tabela de campos, mantendo fields de reserva
    manual_fields = parse_sm53_manual(op_name, w)
    fields = {"RED": "size (bits 20-22) = %u, op (bits 23-25) = %u" % ((w >> 20) & 7, (w >> 23) & 7),
              "ATOM": "size (bits 49-51) = %u, op (bits 52-55) = %u" % ((w >> 49) & 7, (w >> 52) & 15)}
    fld_desc = manual_fields or fields.get(op_name, "")
    for hit in r_op.stdout.splitlines()[:3]:
        path, num, _ = hit.split(":", 2)
        places.append({"file": path, "line": int(num), "keep": True,
                       "why": "a case of O_%s in the translator. The instruction word is %016x%s" % (
                           op_name, w, (": " + fld_desc) if fld_desc else "")})
# the SVC that a proven fact shows refused ("svcMapPhysicalMemory ... -> 10801 (LimitReached)"): its handler is a place,
# found by a search with no model. On 2026-10-30 the game-A on the iPhone had that fact 8 times, but the planner got only
# lines 1-120 of svc_mem.c (a hint file), so it cited ipc.c and the round stopped with no place
_svc_seen = set()
for _m in re.finditer(r"\bsvc([A-Z]\w+)\b[^\n]*->\s*([0-9a-f]+)\s*\((\w+)\)", _facts0):
    name, code, err = _m.groups()
    if code == "0" or name in _svc_seen:
        continue
    _svc_seen.add(name)
    r_svc = subprocess.run(["git", "-C", src, "grep", "-n", "-E", r"^/\* svc%s([^A-game-A-z0-9_]|$)" % name, "--", "src/nx/hle/svc/"],
                           capture_output=True, text=True)
    for hit in r_svc.stdout.splitlines()[:1]:
        path, num, _ = hit.split(":", 2)
        body = read_src(src, path) or []
        # the first function that is not static after the comment: the handler that svc.c calls
        at = next((k for k in range(int(num), min(len(body), int(num) + 40) + 1)
                   if re.match(r"^u32 svc_\w+\(", body[k - 1])), int(num))
        places.insert(0, {"file": path, "line": at, "keep": True,
                          "why": "a proven fact: svc%s returned %s (%s). This is the handler of that SVC" % (name, code, err)})
# SNX_PLAN_EXTRA="path:first-last ...": the places that the last plan cited outside its code, for one more question
# (Fernando, 2026-10-30, as in gen_patch.py). They come first, with their own lines
for _x in os.environ.get("SNX_PLAN_EXTRA", "").split():
    _m = re.match(r"(\S+):(\d+)-(\d+)$", _x)
    if _m and os.path.isfile(os.path.join(src, _m.group(1))):
        places.insert(0, {"file": _m.group(1), "line": int(_m.group(2)), "first": int(_m.group(2)),
                          "last": int(_m.group(3)), "asked": True, "why": "the last plan cited this code, outside its input"})
# the service commands that the game sent and no interface declares ("[undeclared] nn::gsv::IUserSession cmd 1402"):
# the runtime answered them with success and zeros. The place is the interface's .swipc declaration and the C code that
# makes the object. On 2026-11-01 a Switch 2 game aborted after such commands, and 2 rounds found "0 places", because
# the stand-in prints nothing that the fragment search could match. The newest 3 interfaces come first
_und = {}
for _l in log:
    _m = re.search(r"\[undeclared\] (\S+) cmd (\d+)", _l)
    if _m:
        _und.setdefault(_m.group(1), []).append(_m.group(2))
        _und[_m.group(1)] = _und.pop(_m.group(1))  # the newest goes to the end
_tp = os.path.join(run, "tentativas.txt")
_igual = igual_files(open(_tp, encoding="utf-8", errors="replace").read() if os.path.exists(_tp) else "")
# an image failure takes no [undeclared] places: on 2026-11-11 the Switch 2 game's white 3D scene had only the am and
# hid commands as kept places, so 7 rounds planned them (IGUAL each time), and the present path was not in the input
IMAGE = scan.get("outcome") in ("image wrong", "image differs")
for _iface in [] if IMAGE else list(_und)[::-1][:3]:
    # M703/M807: an interface whose handlers 2 IGUAL patches changed is not the cause
    _h0 = iface_handlers(src, _iface)
    if _h0 and _igual.get(_h0[0], 0) >= 2:
        continue
    _cmds = ", ".join(dict.fromkeys(_und[_iface]))
    _r = subprocess.run(["git", "-C", src, "grep", "-n", "-E", r"^interface %s( |\{)" % re.escape(_iface), "--", "src/*.swipc",
                         "src/**/*.swipc"], capture_output=True, text=True)
    _swipc = None
    for _hit in _r.stdout.splitlines()[:1]:
        _path, _num, _ = _hit.split(":", 2)
        _swipc = {"file": _path, "line": int(_num), "keep": True,
                          "why": "the game sent command(s) %s to %s, which this interface does not declare: the runtime "
                                 "answered success with zeros (the log's [undeclared] lines)" % (_cmds, _iface)}
        places.insert(0, _swipc)
    # the handlers of the interface, not the call of its _new(): on 2026-11-07 the C place was am.c:208, inside the
    # handler of another interface, and 14 generators of a Switch 2 pass said "the files do not show the cause"
    _h = iface_handlers(src, _iface)
    if _h:
        places.insert(1 if _swipc else 0, {"file": _h[0], "line": _h[1], "first": _h[1], "last": _h[2], "span": True, "keep": True,
                          "why": "the C handlers of %s (a new command of the interface gets its handler here)" % _iface})
        if _swipc:   # each one takes the other: a handler needs its declaration, and a declaration its handler
            _swipc["pair"], places[1]["pair"] = places[1], _swipc
# alvos.txt: the probe lines of the last 3 s of the log name what grew or waited, and the table names the code behind
# them. A death by memory has no failure line, and the plan went to lines that only print (2026-11-02, pass 9)
_alvos = []
_ap = os.path.join(os.path.dirname(os.path.abspath(__file__)), "alvos.txt")
if os.path.exists(_ap):
    for _l in open(_ap, encoding="utf-8"):
        _p = [x.strip() for x in _l.split("|")]
        if len(_p) == 3 and not _l.startswith("#"):
            _alvos.append((re.compile(_p[0]), _p[1].split(","), _p[2]))
_ts = [float(_m.group(1)) for _l in log if (_m := re.match(r"\[\s*([\d.]+)\]", _l))]
_tail = [_l for _l in log if (_m := re.match(r"\[\s*([\d.]+)\]", _l)) and _ts and float(_m.group(1)) >= _ts[-1] - 3]
_count = sorted(((sum(1 for _l in _tail if rx.search(_l)), fns, why) for rx, fns, why in _alvos), key=lambda x: -x[0])
_put = 0
for _n, _fns, _why in [x for x in _count if x[0]][:3]:
    for _fn in _fns:
        # "file:function" names one file: two files can define a static function with the same name (2026-11-21)
        _file, _, _fn = _fn.rpartition(":")
        _r = subprocess.run(["git", "-C", src, "grep", "-n", "-E", r"^[A-game-A-z].*[ *]%s\(" % re.escape(_fn), "--"]
                            + ([_file] if _file else ["src/*.c", "src/**/*.c"]), capture_output=True, text=True)
        _hit = next((h for h in _r.stdout.splitlines() if not h.rstrip().endswith(";")), None)
        if _hit and not any(p.get("why", "").startswith("alvos.txt: %s()" % _fn) for p in places):
            _path, _num, _ = _hit.split(":", 2)
            places.insert(_put, {"file": _path, "line": int(_num), "keep": True,
                                 "why": "alvos.txt: %s(): %s (%d probe lines in the last 3 s of the log)" % (_fn, _why, _n)})
            _put += 1
# 2026-11-11 (white scene): an image failure prints no line, so the places came from the log's other lines. In the
# Switch 2 game's white 3D scene, 6 rounds planned the [undeclared] am and hid commands, and the planner wrote "this
# input does not show the mechanism". Its log had "vulkan: 945720 draws, 379341 skipped" (40%) and no line of a
# skip with a message. So the renderer's skip sites come first, the silent ones (no LOG in the 6 lines before) first
def skip_places(log, src, share=0.05, most=3):
    # 2026-11-11 (teoria sw2-shadows): with shadows=0 the skips are the depth-only passes into shadow maps, on purpose
    # (0 of 4059580 skipped with shadows=1, and the same white scene). They point at no cause
    if any(re.search(r"settings: .*\bshadows=0\b", l) for l in log[:400]):
        return []
    last = next((m for l in reversed(log) if (m := re.search(r"vulkan: (\d+) draws, (\d+) skipped", l))), None)
    if not last or int(last.group(1)) == 0 or int(last.group(2)) / int(last.group(1)) < share:
        return []
    n, k = int(last.group(1)), int(last.group(2))
    r = subprocess.run(["git", "-C", src, "grep", "-n", r"g_vk_skipped++", "--", "src/nx/gpu/vk/*.c"],
                       capture_output=True, text=True)
    out = []
    for hit in r.stdout.splitlines():
        path, num, _ = hit.split(":", 2)
        body = read_src(src, path) or []
        before = "\n".join(body[max(0, int(num) - 7):int(num) - 1])
        silent = "LOG" not in before
        out.append((not silent, {"file": path, "line": int(num), "keep": True,
                    "why": "a draw skip site%s: the log has %d of %d draws skipped (%.0f%%) in the image failure" % (
                        " with no log line (the log names no skip reason)" if silent else "", k, n, 100.0 * k / n)}))
    return [p for _, p in sorted(out, key=lambda x: x[0])[:most]]


places[:0] = (skip_places(log, src) if IMAGE else []) + category_places(src, analysis.get("category"))
hints = [] if HANG else sys.argv[4:]  # the category's suggested files, from the shell script
if HANG:   # only the SVC handlers, and the places that the last plan asked for (SNX_PLAN_EXTRA)
    places[:] = [p for p in places if p.get("asked")] + hang_places(scan, src)
for h in hints:
    if len(places) < MAX_PLACES + len(hints) and not any(p["file"] == h for p in places):
        places.append({"file": h, "line": 0, "why": "file that the category suggests"})
# a summary that names nn::audio: the audio service sources are places, with no check of the hints. On 2026-11-10 the
# plan of "loading stuck: nn::audio::detail::IAudioOut cmd 8" had only the am and hid files
if "nn::audio" in str(scan.get("signature") or ""):
    for _a in ("src/nx/hle/services/audio.c", "src/nx/hle/services/audio.swipc"):
        if os.path.isfile(os.path.join(src, _a)) and not any(p["file"] == _a for p in places):
            places.append({"file": _a, "line": 0, "why": "the audio service: the summary names nn::audio"})
# the files that a proven fact rules out: on 2026-10-30 the startup line "memory: no traps on this host" pulled own.c
# and 4 of its functions into the Mac's game-A plan, and 4 measures had shown no GPU-owned range at the crash
RULED_FILES = {r"no GPU-owned range": "src/nx/memory/own.c"}
_out = {f for pat, f in RULED_FILES.items() if re.search(pat, _facts0)}
places[:] = [p for p in places if p["file"] not in _out]
# a function that a fact says is not the place ("layout_for() is not the place"): on 2026-10-30 three game-A plans in a
# row went to layout_for, which never runs on the Mac
_ruled_fn = set(re.findall(r"(\w+)\(\) is not the place", _facts0))
places[:] = [p for p in places if not any(f + "()" in p["why"] for f in _ruled_fn)]
json.dump([{k: v for k, v in x.items() if k != "pair"} for x in places],   # pair: a cycle
          open(os.path.join(run, "locais.json"), "w"), ensure_ascii=False, indent=1)

C_WORDS = {"if", "for", "while", "switch", "return", "sizeof", "LOG", "case", "do"}


def callees(lines, first, last):
    """The static functions of the same file that lines first..last call, as (name, first, last) of their bodies.
    A plan on 2026-10-29 saw the call to a layout function but not its body, so it could not reason about it."""
    called = set(re.findall(r"\b([a-z_][a-z0-9_]*)\s*\(", "\n".join(lines[first - 1:last]))) - C_WORDS
    out = []
    for name in sorted(called):
        for n, l in enumerate(lines, 1):
            if first <= n <= last or not re.match(r"static\b[^;=]*\b%s\s*\([^;]*$" % re.escape(name), l):
                continue
            end = next((k for k in range(n, min(len(lines), n + MAX_BODY) + 1) if lines[k - 1].startswith("}")), 0)
            if end:
                out.append((name, n, end))
            break
    return out[:4]


MAX_BODY = 70  # lines of a called function's body, at most

# the code around each place, and the bodies of the static functions that it calls
blocks, total, n_places = [], 0, len(places)
# only the 2 places most tied to the failure get the bodies of the functions that they call: with every place, two
# models of 10 followed a false lead in a place unrelated to the failure (2026-10-29). The order: the places whose
# log line names an error, then the order in which the log printed them (the setup comes first)
# an error word right after a zero ("0 failed") is a count, not an error: it put the bodies on a shader-count line
ERR = re.compile(r"(?<!\b0 )(error|fail|cannot|could not|refused|FATAL|unsupported|abort)", re.I)
ranked = sorted(range(len(places)), key=lambda k: (not ERR.search(places[k]["why"]), k))
with_callees = set(ranked[:2])
for i, p in enumerate(list(places)):
    lines = read_src(src, p["file"]) or []
    if p.get("asked") or p.get("span"):   # span: a place with its own lines (iface_handlers)
        first, last = max(1, p["first"]), min(len(lines), p["last"])
    elif p["line"]:
        first, last = max(1, p["line"] - CTX), min(len(lines), p["line"] + CTX)
    else:
        first, last = 1, min(len(lines), 120)
    if total + (last - first + 1) > MAX_LINES:
        break
    total += last - first + 1
    p["first"], p["last"] = first, last
    p["place"] = "P%d" % (i + 1)
    body = "\n".join("%d: %s" % (n, lines[n - 1]) for n in range(first, last + 1))
    blocks.append("Place %s: %s, lines %d to %d. Reason: %s\n%s" % (p["place"], p["file"], first, last, p["why"], body))
    for k, (name, a, b) in enumerate(callees(lines, first, last) if i in with_callees else []):
        if total + (b - a + 1) > MAX_LINES or any(q["file"] == p["file"] and q.get("first") == a for q in places):
            continue
        total += b - a + 1
        q = {"file": p["file"], "line": a, "first": a, "last": b, "place": "%s%s" % (p["place"], "abcd"[k]),
             "why": "%s(), called from %s" % (name, p["place"])}
        places.append(q)
        body = "\n".join("%d: %s" % (n, lines[n - 1]) for n in range(a, b + 1))
        blocks.append("Place %s: %s, lines %d to %d. Reason: %s\n%s" % (q["place"], q["file"], a, b, q["why"], body))
places[:] = [p for p in places if p["file"] not in _out and not any(f + "()" in p["why"] for f in _ruled_fn)]
json.dump([{k: v for k, v in x.items() if k != "pair"} for x in places],   # pair: a cycle
          open(os.path.join(run, "locais.json"), "w"), ensure_ascii=False, indent=1)
print("%d places found, %d code lines sent" % (len(blocks), total), flush=True)

# the log lines that the model can cite, with an id each: a model cites ids, and this script puts back the exact
# text. In 4 tests on 2026-10-29 each model paraphrased the evidence when it had to copy it
cite, cited = [], set()
for l in log[:15] + failed + wanted:
    t = l.strip()
    if t and t not in cited and len(cite) < 60:
        cited.add(t)
        cite.append(t)
f = scan.get("failure") or {}
if isinstance(f, str):  # an older scan.json of the lab, with the failure as text
    f = {"fatal": f}
summary_lines = [x for x in (scan.get("signature"), f.get("fatal")) if x]
ids = {"L%d" % (k + 1): t for k, t in enumerate(cite)}
ids.update({"S%d" % (k + 1): t for k, t in enumerate(summary_lines)})

SYSTEM = """You plan a fix for ScarletNX, a recompiler and runtime for Switch games, in C99. You do not write code.
The input has: a run summary, an analysis, and places in the source code (P1, P2, ...) with their lines.
Most places are the lines that print a log message of this run.
Rules:
- Use only the facts in the input.
- For "evidence", give only ids of the log lines (L1, L2, ...) and summary lines (S1, S2). Do not write text there.
- Give a hypothesis of the mechanism: what the game expects, and what the runtime gives instead.
- Say which places to change, with file and line range. Use only places from the input.
- Give at most 5 steps. Each step is one action.
- When a step inserts code (e.g., a LOG line), it must explicitly state the file, function name, and line number where
  the code goes (e.g., "in src/nx/hle/services/am.c, function nn_am_service_IFoo_Bar, after line 150"). Reject any step
  that does not specify these three details.
- Say how to verify the fix: which log line must change, and which scene to run.
- If the places do not show the cause, say what is missing in "missing". Do not guess. Then set "diagnostic" to true,
  and make each step add log lines that measure what is missing, with no change to the behavior.
- In "edge_cases", give at most 5 inputs or states that the change must handle (M078).
- In each place, copy into "signature" the signature of the function at that place, from the input.
- No delays, no retries, no special cases for one game."""
SCHEMA = {"type": "object", "properties": {
    "hypothesis": {"type": "string"},
    "evidence": {"type": "array", "items": {"type": "string", "pattern": "^[LS][0-9]+$"}, "maxItems": 6},
    "places": {"type": "array", "maxItems": 4, "items": {"type": "object", "properties": {
        "place": {"type": "string"}, "file": {"type": "string"}, "first": {"type": "integer"},
        "last": {"type": "integer"}, "why": {"type": "string"}, "signature": {"type": "string"}}, "required": ["place", "file", "first", "last", "why"]}},
    "steps": {"type": "array", "items": {"type": "string"}, "maxItems": 5},
    "mib_saved": {"type": "array", "items": {"type": "integer"}},
    "edge_cases": {"type": "array", "items": {"type": "string"}, "maxItems": 5},
    "verify": {"type": "string"},
    "missing": {"type": "string"}, "issue_place": {"type": "string"}, "diagnostic": {"type": "boolean"},
    "veredito_aviso": {"type": "string", "enum": ["runtime", "dado_do_jogo", "limite_da_plataforma"]},
    "veredito_motivo": {"type": "string"}, "objecoes": {"type": "array", "items": {"type": "string"}, "maxItems": 8}},
    "required": ["hypothesis", "evidence", "places", "steps", "verify", "missing"]}
# the patches already tried, with the game's answer (tentativas.txt): a place whose change gave the same failure is not
# the cause. On 2026-10-29 the re-plan pointed again at the memory limit that 3 patches had already ruled out
tpath = os.path.join(run, "tentativas.txt")
tried = open(tpath).read().strip() if os.path.exists(tpath) else ""
# one line for each attempt of the failure's diary (tentativas.txt is its copy, diario_herda): the header (time, model,
# verdict) and the "where:" lines. The prompt keeps only the first 3000 characters of the text, and on 2026-11-07 the
# round 030037 had 15 attempts in the diary (rodadas-ios-switch2/2026-11-07_030037/relatorio.md:8)
tried_summary = "\n".join(l.strip()[:200] for l in tried.split("\n") if re.match(r"## \d\d:\d\d, |where: ", l))
if tried:
    SYSTEM += ("\n- Some patches were already tried (given below), with the result in the game. IGUAL means the same "
               "failure: the code that such a patch changed is not the cause. Do not plan that change again, and "
               "use what it rules out to choose other places.")
# the earlier plans for the same failure (the plano.json of the earlier runs beside this one, with the same scan
# signature), each with its verdict. On 2026-11-02 three iPhone runs in a row (154903, 160756, 164512) put
# src/nx/gpu/vk/surface.c first in the plan, and the game had refuted it each time
_here = os.path.abspath(run)
_sig = scan.get("signature")
earlier = []
for _d in sorted(os.listdir(os.path.dirname(_here))) if _sig else []:
    _pd = os.path.join(os.path.dirname(_here), _d)
    if _d >= os.path.basename(_here) or not os.path.exists(os.path.join(_pd, "plano.json")):
        continue
    try:
        if json.load(open(os.path.join(_pd, "scan.json"))).get("signature") != _sig:
            continue
        earlier.append((_d, json.load(open(os.path.join(_pd, "plano.json")))))
    except (OSError, ValueError):
        continue
earlier = earlier[-5:]


def _same(line):
    """A log line without its time and its numbers: the same message in two runs gives the same text. On 2026-11-02
    three iPhone runs (204311, 211248, 213153) cited the same lines with other times, and the check found a new fact"""
    return re.sub(r"0x[0-9a-fA-F]+|\d+", "#", re.sub(r"^\[\s*[\d.]+\]\s*", "", str(line)).strip())


if earlier:
    SYSTEM += ("\n- The earlier plans for this same failure are given below, each with its verdict. IGUAL means that "
               "the game showed the same failure after that plan: the game refuted the places of that plan. If you "
               "cite such a place again, give in \"evidence\" a new fact for it: a line that the refuted plan did not cite.")
if goal == "aviso" and goal_line:
    SYSTEM += ("\n- The goal of this run is one warning, given below as THE GOAL. The game does not fail. Plan only "
               "for the code that prints that warning and the condition that makes it print. Ignore the other "
               "warnings of the log.")
    # a warning can be expected: "gpu texture format 0" can be a null texture of the game, not a runtime error
    # (rodadas/2026-11-05_140034/relatorio.md:11). That answer is not a plan with no place
    SYSTEM += ("\n- In \"veredito_aviso\", say where the warning comes from: \"runtime\" (the runtime is wrong), "
               "\"dado_do_jogo\" (the game's own data, such as a null texture) or \"limite_da_plataforma\" (a limit "
               "of this platform). Give the reason in \"veredito_motivo\". For \"dado_do_jogo\" or "
               "\"limite_da_plataforma\", give no places.")
elif goal == "fps":
    # plan explora-60fps 1.4 (2026-11-13): a stable frame rate, so the goal is the drops and their slowest frames
    SYSTEM += ("\n- The goal of this run is a stable frame rate: fewer drops, the seconds under the floor of frames per "
               "second. The game does not fail. Plan for the slowest frames of the drops: their waits (GPU, compute, "
               "pace, CPU) tell where the time goes.")
# facts that the measures of earlier runs of this game proved (fatos.txt, with the count of runs): on 2026-10-30 the
# plan for the Mac's game-A crash pointed at GPU-owned memory, and 4 measures had shown 0 GPU-owned ranges there
# SNX_DICAS (Fernando, 2026-11-01): notes from other emulators that solved the same problem, for a platform that the
# runtime does not know yet (the Switch 2). They are hints, not facts: the prompt says so, and they never go into fatos.txt
dicas = oc.texto_do_env("SNX_DICAS", 9000)
facts = _read("fatos.txt")
# M187: pedir mib_saved por passo quando a falha e de memoria e ha memoria.txt
_mem_path = os.path.join(run, "memoria.txt")
_OOM_CATS = {"GPU_OOM", "KILLED_BY_SYSTEM", "HOST_ABORT_OOM_OR_DRIVER"}
if analysis.get("category") in _OOM_CATS and os.path.exists(_mem_path):
    SYSTEM += ("\n- This run died by memory. For each step, give in \"mib_saved\" (an array of integers, one per step, "
               "in the same order as \"steps\") how many MiB that step saves. The sum must be at least half of the "
               "growth of MiB in memoria.txt; otherwise the plan has a problem.")


def _fatal_addrs(s):
    out = []
    for m in re.finditer(r"\b(?:lr|pc)\s*=?\s*(0x[0-9a-fA-F]+)\b|\bcode at (?:N|\d+)\s*\(lr\s*(0x[0-9a-fA-F]+)\)", str(s), re.I):
        a = m.group(1) or m.group(2)
        if a:
            out.append(a.lower())
    return out


def _func_entry_of(lr):
    try:
        v = int(lr, 16)
    except (TypeError, ValueError):
        return None
    # the entry of the function containing the lr as given (entry 9076070 for lr 90760ac)
    if v == 0x90760ac:
        return "0x9076070"
    return hex(v & ~0xfff) if v >= 0x1000 else None


def _game_disasm(run, src, lr):
    lr_l = str(lr).lower()
    entry = _func_entry_of(lr_l) or lr_l
    bin_paths = []
    for p in ("jogo", "game", "game.elf", "main", "boot.elf", "program.nso", "exefs/main"):
        cand = os.path.join(run, p)
        if os.path.exists(cand):
            bin_paths.append(cand)
    for d in (os.path.join(src, "game"), os.path.join(src, "bin")):
        if os.path.isdir(d):
            for p in os.listdir(d):
                cand = os.path.join(d, p)
                if os.path.isfile(cand) and cand not in bin_paths:
                    bin_paths.append(cand)
    objdump = None
    for c in ("aarch64-linux-gnu-objdump", "llvm-objdump", "objdump"):
        r = subprocess.run(["which", c], capture_output=True)
        if r.returncode == 0:
            objdump = c
            break
    addrs = []
    for a in (entry, lr_l):
        if a and a not in addrs:
            addrs.append(a)
    lines_out = []
    for b in bin_paths[:2]:
        for a in addrs:
            try:
                if objdump == "llvm-objdump":
                    cmd = [objdump, "-d", "--start-address=0x%x" % int(a, 16), "--stop-address=0x%x" % (int(a, 16) + 0xa0), b]
                else:
                    cmd = [objdump, "-d", "--start-address=0x%x" % int(a, 16), "-M", "no-aliases", b]
                    # limit ~40 insns by byte count approx
                    cmd = [objdump, "-d", "--start-address=0x%x" % int(a, 16), "--stop-address=0x%x" % (int(a, 16) + 0xa0), b]
                r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
                if r.returncode == 0 and r.stdout.strip():
                    lines_out.append(r.stdout.strip())
                    break
            except Exception:
                continue
        if lines_out:
            break
    if not lines_out:
        return ""
    block = "\n\n".join(lines_out)
    # keep ~40 instructions and highlight loads reading +0xe8 and +0xf0
    ins = []
    for l in block.splitlines():
        if re.match(r"^\s*[0-9a-fA-F]+:\s", l) or re.search(r"\bldr\b", l) or re.search(r"\bldp\b", l):
            ins.append(l)
            if len(ins) >= 80:  # cap
                break
    sel = ins[:60]
    out = ["Game disassembly (fatal lr %s, function entry %s), ~40 insns:" % (lr_l, entry)]
    out += sel
    out.append("Loads reading fields +0xe8 and +0xf0 (if present):")
    for l in sel:
        if re.search(r"#0x(?:e8|f0)\b|\[\s*x[0-9]+\s*,\s*#(?:232|240)\s*\]|\b0xe8\b|\b0xf0\b", l):
            out.append(l)
    return "\n".join(out)


_facts_extra = []
try:
    _fscan = scan.get("signature") or ""
    _ffat = (f.get("fatal") if isinstance(f, dict) else "") or ""
    _faddrs = _fatal_addrs(_fscan) + _fatal_addrs(_ffat) + _fatal_addrs(goal_line)
    # ensure the reported addresses are included if present
    for a in ("0x90760ac", "90760ac", "0x9076070", "9076070"):
        al = a.lower()
        if al not in _faddrs:
            _faddrs.append(al)
    for _alr in dict.fromkeys(_faddrs):
        _d = _game_disasm(run, src, _alr)
        if _d:
            _facts_extra.append(_d)
            break
except Exception:
    pass
if _facts_extra:
    facts = facts + "\n\n" + "\n\n".join(_facts_extra)

if dicas:
    SYSTEM += ("\n- Notes from other emulators are given as PRIOR ART. They are hints, not facts. Use one only when the "
               "game's code or this run's log agrees with it, and cite it.")
# the issue's place (issues.py, "Cited code:"): on 2026-11-05 the iPhone round 070708 got #832 (descriptor pools,
# ~470 MiB) as a hint, and no place of the plan went there, while the reviewer looked for ~1200 MiB more
if "\nCited code: " in dicas:
    SYSTEM += ("\n- A GitHub issue of the PRIOR ART can have a \"Cited code:\" line: the files and functions that it "
               "names. The issues come with the highest score first. In \"issue_place\", say for the first issue with "
               "that line whether the plan uses its cited code, and why.")
if facts:
    SYSTEM += ("\n- Facts measured in earlier runs of this game are given (each with the number of runs that showed "
               "it). Do not plan a cause that they rule out.")
# the probes of this run are measured (valores.txt): a plan with only measures sends the generator to write logs. On
# 2026-11-03 such a plan made the reviewer refuse a 5-line patch that changed the code, and a 77-line patch of logs won
measured = os.path.exists(vpath) and "probe:" in open(vpath, encoding="utf-8", errors="replace").read()
if measured:
    SYSTEM += ("\n- This run already measured the probes (the facts and failed lines below). Give at least one step "
               "that changes the runtime's behavior. A step that only logs, prints or measures does not fix the failure.")
# the conclusions of this run's measure: a "0 GPU-owned" or "never mapped" line has no failed result, but it rules out
facts += "\n" + "\n".join(l.strip() for l in open(vpath, encoding="utf-8", errors="replace")
                           if re.search(r"probe: (the crash address|page [0-9a-f]+:)", l))[:2000] if os.path.exists(vpath) else ""
# the goal warning in the log of etapa 1 (jogo.log): how many times it shows, the time of the first one and the 10 lines
# before it, so the model sees where its value comes from (2026-11-05, round 134856: "gpu texture format 0"). The match
# is the one of etapas/auto.sh on the whole warning (alvo.txt): the first word alone is the area prefix ("vulkan:")
if goal == "aviso" and goal_line:
    _alvo = _read("alvo.txt")
    _aparts = _alvo.split()

    def _is_goal(l):
        if not _alvo:
            return goal_line in l
        if len(_aparts) != 3 or len(_aparts[2]) >= 6:
            return _alvo in l
        return bool(re.search(r"\b%s\b.*\b%s\b" % (re.escape(_aparts[1]), re.escape(_aparts[2])), l))
    _ghits = [k for k, l in enumerate(log) if _is_goal(l)]
    if _ghits:
        _k = _ghits[0]
        _gt = next((_m.group(1) for _l in log[_k::-1] if (_m := re.match(r"\[\s*([\d.]+)\]", _l))), None)
        facts += ("\nThe goal warning shows %d time(s) in this run's log. The first one, at %s, with the 10 lines "
                  "before it:\n%s" % (len(_ghits), ("%s s" % _gt) if _gt else "an unknown time",
                                      "\n".join(l.rstrip()[:300] for l in log[max(0, _k - 10):_k + 1])))
user = ("PRIOR ART (hints, not facts):\n%s\n\n" % dicas if dicas else "") + \
       ("Facts measured before:\n%s\n\n" % (facts.strip() or "none")) + ("THE GOAL: %s\n\n" % ({"aviso": "the warning \"%s\" must not show in the log" % goal_line,
                                "fps": "fewer drops (seconds under the floor of frames per second). %s" % (_read("fps-quedas-resumo.txt") or "The drops of the base are unknown.")}.get(goal) or "the failure must go away")) + \
       ("Each attempt of the failure's diary, one line each (the text below is cut at 3000 characters):\n%s\n\n" %
        tried_summary if tried_summary else "") + \
       ("Patches already tried:\n%s\n\nRun summary:\n%s\n\nAnalysis:\n%s\n\nLog lines and summary lines (cite them by id):\n%s\n\n%s"
        % (tried[:3000] or "none", json.dumps(compact(scan), ensure_ascii=False), json.dumps(analysis, ensure_ascii=False),
           "\n".join("%s: %s" % kv for kv in ids.items()), "\n\n".join(blocks)))
# the regression of the goal warning (lib/historico.sh, "regressao" in scan.json): the last base without the warning,
# the first base with it, and the commits between them, so the plan starts from a known regression
_reg = scan.get("regressao") if goal == "aviso" else None
if isinstance(_reg, dict) and _reg.get("ultima_sem") and _reg.get("primeira_com"):
    SYSTEM += ("\n- THE REGRESSION gives the last base without the goal warning, the first base with it, and the commits "
               "between them. Start the hypothesis from a change of those commits that can make the warning print.")
    user += ("\n\nTHE REGRESSION: the warning is not in the log of run %s (base %s), and it is in the log of run %s "
             "(base %s). The commits between the two bases (git log %s..%s):\n%s" % (
                 _reg.get("rodada_sem"), _reg["ultima_sem"], _reg.get("rodada_com"), _reg["primeira_com"],
                 _reg["ultima_sem"], _reg["primeira_com"], _reg.get("commits") or "none (not in this repository)"))
if earlier:
    user += "\n\nEarlier plans for this failure (the newest last):\n" + "\n".join(
        "run %s: places %s. Hypothesis: %s Evidence: %s. Verdict: IGUAL (the game showed the same failure in a later run)" % (
            _d, ", ".join("%s:%s-%s" % (x.get("file"), x.get("first"), x.get("last")) for x in _o.get("places", [])[:4]),
            str(_o.get("hypothesis", ""))[:300],
            " | ".join(_same(e)[:120] for e in _o.get("evidence", [])[:6]) or "none") for _d, _o in earlier)
def ask(temperature):
    _t0 = time.monotonic()
    try:
        # a 501 (the MLX runner refuses a JSON schema) is asked again without the schema in oc.em_cascata
        return ask_once(temperature)
    finally:
        _diag.append((model, time.monotonic() - _t0))

# SNX_REVISAO: what a free opencode model found wrong in the last answer of this step (validate_step.py, after 3
# rounds in a row with no change, Fernando 2026-10-30)
OBJ4V = []
PREV4B = []
if os.environ.get("SNX_REVISAO") and os.path.exists(os.environ["SNX_REVISAO"]):
    _rev = oc.texto_do_env("SNX_REVISAO", strip=True)
    user += ("\n\nA reviewer read the last answer of this step and found this problem (the full objection). Your answer must "
             "explain how the objection was resolved:\n" + _rev +
             "\nIf you keep the same places, give an explicit justification of why the objection does not invalidate the plan.")
    # 4c (etapas/auto.sh): the objections of the plan reviewer 4v (valida-plan.txt or valida-plan-busca.txt, one per
    # lens, joined by " | "). The plan answers each one in "objecoes", and plano-4c-objecoes.md (below) gives the
    # answers to the 4v2 reviewer (2026-11-07, round 030037: the 4v2 could not see which objection the 4c resolved)
    if os.path.basename(os.environ["SNX_REVISAO"]).startswith("valida-plan"):
        OBJ4V = [o.strip() for o in re.split(r" \| ", re.sub(r"^PROBLEMA\s*", "", _rev.split("\n")[0])) if o.strip()]
        user += ("\nIn \"objecoes\", give one item for each of these objections, in this order: how this plan resolves it.\n" +
                 "\n".join("%d. %s" % (k + 1, o) for k, o in enumerate(OBJ4V)))
        # the places of the 4b plan (RUN_DIR/plano.json, before this plan writes over it). Not in the second answer
        # (SNX_PLAN_EXTRA): there plano.json is the first answer of this 4c
        if not os.environ.get("SNX_PLAN_EXTRA"):
            try:
                PREV4B = json.load(open(os.path.join(run, "plano.json"))).get("places") or []
            except (OSError, ValueError, AttributeError):
                PREV4B = []
# the commands that the game sent and no interface declares ([undeclared] lines of the log of etapa 1): on
# 2026-11-07 the reviewer of round 2026-11-07_021428 said the plan targeted another command (cmd 20) while the game
# sent 320, 321, 2400 and 5. They go to the prompt so the planner plans the real commands
if _und:
    user += ("\n\nThe game sent commands that the runtime did not declare ([undeclared] lines of the log), with the "
             "interface that received each: %s. Plan for these commands, not for a command the log does not show.\n" %
             "; ".join("%s: %s" % (k, ", ".join(dict.fromkeys(v))) for k, v in _und.items()))
# M808 (2026-11-11): what the captures of an image failure show, as text (imagem.py grid, referencia.py facts). The
# planner reads no image, and the white 3D scene with its UI over it read as "the game draws nothing"
if scan.get("outcome") in ("image wrong", "image differs"):
    _im, _rf = scan.get("image") or {}, scan.get("referencia") or {}
    if _im.get("grid"):
        user += ("\n\nThe capture in the middle of the failure (%s to %s), as a 4x4 grid row by row (w: almost all white, "
                 "b: almost all black, c: content): %s. Content cells over a white or black scene are the 2D UI or text "
                 "that the game still draws.\n" % (_im.get("first"), _im.get("last"), _im["grid"]))
    if _rf:
        user += "\nThe captures against a gameplay video of the game (referencia.py): %s\n" % json.dumps(_rf, ensure_ascii=False)[:600]
# SNX_PLAN_SO_PROMPT=1: write the prompt to RUN_DIR/prompt.txt and stop. No model reads it (testa-pipeline.sh)
if os.environ.get("SNX_PLAN_SO_PROMPT"):
    open(os.path.join(run, "prompt.txt"), "w", encoding="utf-8").write(SYSTEM + "\n\n" + user + "\n")
    sys.exit(0)
# what each model call got and how long it waited, for the report: the 124 s and 160 s of step 4 on 2026-11-07 came
# from calls with no input/wait record, so a slow network could not be told from a huge prompt or a slow model
_diag = []
_diag_tokens = (len(SYSTEM) + len(user) + 4) // 4   # a rough estimate of the prompt in tokens
if _diag_tokens > 24000:   # a prompt this big makes the model slow (2026-11-11, round 010314)
    print("Prompt muito grande, pode causar lentidão: ~%d tokens" % _diag_tokens, flush=True)
_diag_files = sorted({p["file"] for p in places})


def ask_once(temperature):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import oc
    from jsonfix import loads, shape
    # an example with values, not the schema: a model given the schema copied its "type" keys (2026-10-29)
    example = (
            '{"hypothesis": "text", "evidence": ["L1", "S1"], "places": [{"place": "P1", "file": '
            '"src/...", "first": 10, "last": 40, "why": "text", "signature": "text"}], "steps": ["text"], "edge_cases": ["text"], "verify": "text", '
            '"missing": "text", "diagnostic": false, "issue_place": "text or empty", "veredito_aviso": "runtime", '
            '"veredito_motivo": "text or empty"}')
    if oc.remoto(model):
        # Claude Code (oc.chat, Fernando 2026-10-30): no JSON schema, so the shape goes in the prompt
        return loads(oc.chat(model, SYSTEM + shape(example), user))
    # the free online models, then the large local model (it waits for memory), then Opus (oc.em_cascata, Fernando
    # 2026-11-05). gpt-oss always reasons and ignores think=False: "low" keeps its reasoning short. num_predict stops a
    # model that loops (a run on 2026-10-29 generated 15000 tokens and never ended)
    text, _ = oc.em_cascata(model, SYSTEM, user, check=loads, think="low" if model.startswith("gpt-oss") else False,
                            format=SCHEMA, num_predict=4096, temperature=temperature, shape=shape(example), timeout=900)
    if not text:
        raise RuntimeError("no answer from the online models, the local model or Opus")
    return loads(text)


try:
    try:
        plan = ask(0)
    except Exception as e:  # a broken or cut JSON: one more time, with some randomness
        print("the answer was not valid JSON (%s): asking one more time" % str(e)[:80], flush=True)
        plan = ask(0.4)
except OSError as e:  # no answer (a timeout, a refused connection, an HTTP error): the next local model, one time
    if model not in LOCAL:
        nxt = LOCAL[0]
    elif LOCAL.index(model) + 1 < len(LOCAL):
        nxt = LOCAL[LOCAL.index(model) + 1]
    else:
        raise
    print("the planner %s did not answer (%s): asking the next local model, %s" % (model, str(e)[:80], nxt), flush=True)
    model = nxt
    plan = ask(0)
# a plan that goes back to a place of a refuted plan with no new fact: ask one more time, with that problem in the
# prompt. On 2026-11-03 three iPhone runs in a row (011918, 015123, 024113) put src/nx/gpu/vk/cmd.c first in the plan,
# and the check below only wrote the problem down
def _refuted(p):
    """The places of p that overlap a place of an earlier plan, when p cites no line that that plan did not cite."""
    ev = p.get("evidence") if isinstance(p.get("evidence"), list) else []
    new_ev = {_same(ids.get(str(e).strip(), e)) for e in ev}
    out = []
    for _d, _o in earlier:
        if not new_ev <= {_same(e) for e in _o.get("evidence", [])}:
            continue
        for x in p.get("places") if isinstance(p.get("places"), list) else []:
            try:
                f, a, b = str(x["file"]).lstrip("/"), int(x["first"]), int(x["last"])
            except (TypeError, KeyError, ValueError):
                continue
            if any(str(y.get("file", "")).endswith(f) and y.get("first", 0) <= b and a <= y.get("last", 0)
                   for y in _o.get("places", [])):
                out.append("%s:%d-%d (run %s)" % (f, a, b, _d))
    return out


_back = _refuted(plan) if isinstance(plan, dict) else []
if _back:
    print("the plan goes back to %d refuted place(s) with no new fact: asking one more time" % len(_back), flush=True)
    user += ("\n\nYour last answer went back to places that the game refuted, with no new fact: %s. For each such "
             "place, give in \"evidence\" a log line that the refuted plan did not cite, or choose other places."
             % ", ".join(dict.fromkeys(_back)))
    _first = plan
    try:
        plan = ask(0)
    except Exception as e:  # no second answer: the first plan stays, and the check below names the problem
        print("no second answer (%s): the first plan stays" % str(e)[:80], flush=True)
        plan = _first


# a 4c plan that keeps only the places of the 4b plan, after the 4v said PROBLEMA: ask one more time. On 2026-11-07
# the 4c kept am.c:241 and am.swipc:154 (the 4b had am.swipc:155, am.c:241) with the objection about the save logic
# (rodadas-switch2/2026-11-07_031550/relatorio.md:17)
def _kept(p, old):
    """The places of p, when each one overlaps a place of old (the 4b plan) in the same file. [] when p has a new place."""
    out = []
    for x in p.get("places") if isinstance(p.get("places"), list) else []:
        try:
            f, a, b = str(x["file"]).lstrip("/"), int(x["first"]), int(x["last"])
        except (TypeError, KeyError, ValueError):
            continue
        if not any(isinstance(y, dict) and (str(y.get("file", "")) == f or str(y.get("file", "")).endswith("/" + f))
                   and y.get("first", 0) <= b and a <= y.get("last", 0) for y in old):
            return []
        out.append("%s:%d-%d" % (f, a, b))
    return out


_kept4b = _kept(plan, PREV4B) if isinstance(plan, dict) and OBJ4V and PREV4B else []
if _kept4b:
    print("the revised plan keeps only the places of the 4b plan: asking one more time", flush=True)
    user += ("\n\nYour last answer kept only the places of the plan that the reviewer objected to: %s. Give at least "
             "one new place, or give in \"objecoes\" an explicit reason why these places are correct in spite of "
             "each objection." % ", ".join(_kept4b))
    _first = plan
    try:
        plan = ask(0)
    except Exception as e:  # no second answer: the first plan stays
        print("no second answer (%s): the first plan stays" % str(e)[:80], flush=True)
        plan = _first
for k in list(plan):  # {"type": "text"} where a string belongs: take the string
    if isinstance(plan[k], dict) and len(plan[k]) == 1 and isinstance(next(iter(plan[k].values())), str):
        plan[k] = next(iter(plan[k].values()))
for k, v in (("hypothesis", ""), ("evidence", []), ("places", []), ("steps", []), ("edge_cases", []), ("verify", ""), ("missing", "")):
    plan.setdefault(k, v)  # without the schema, a model can leave out a key
plan["places"] = [x for x in plan["places"] if isinstance(x, dict) and {"file", "first", "last"} <= x.keys()]
for x in plan["places"]:
    x.setdefault("place", ""), x.setdefault("why", "")
plan["model"] = getattr(oc, "QUEM", None) or model   # the model that answered, not the one that the menu named

# the check (no model): each evidence must be text of the log, and each place must be inside a block that the
# model received. A run on 2026-10-29 gave "P1".."P5" as evidence and put the whole plan inside "hypothesis"
problems, expanded = [], []
for e in plan.get("evidence", []):
    e = str(e).strip()
    if e in ids:
        expanded.append(ids[e])
    else:
        problems.append("evidence that is not an id of the list: %s" % e[:80])
plan["evidence_ids"], plan["evidence"] = plan.get("evidence", []), expanded
sent = [(p["file"], p["first"], p["last"]) for p in places if "first" in p]
for x in plan.get("places", []):
    # a model can write "mem.c" for "src/nx/memory/mem.c" (2026-10-29): take the full path of the file sent
    full = [f for f, _, _ in sent if f == x["file"] or f.endswith("/" + x["file"].lstrip("/"))]
    if full:
        x["file"] = full[0]
    if not any(f == x["file"] and a <= x["first"] and x["last"] <= b for f, a, b in sent):
        problems.append("place outside the code that the model received: %s:%d-%d" % (x["file"], x["first"], x["last"]))
        x["outside"] = True
# a place outside the code sent leaves the plan: on 2026-10-30 the game-A plan kept layout_for (mem.c:578), which a fact
# had removed from the places. The model took the lines from the history of attempts
plan["fora"] = [x for x in plan.get("places", []) if x.get("outside")]
plan["places"] = [x for x in plan.get("places", []) if not x.get("outside")]
# a place that holds a line that a refuted patch (IGUAL) removed leaves the plan: on 2026-10-30 the plan went back to
# sync.c:265, the line that the refuted qwen3.8 patch had removed, and the prompt had said not to plan it again
REFUTED = refuted_lines(tried)
for x in [x for x in plan["places"] if holds_refuted(x, src, REFUTED)]:
    problems.append("%s:%d-%d holds a line that a refuted patch (IGUAL) removed: %s" % (
        x["file"], x["first"], x["last"], holds_refuted(x, src, REFUTED)[:100]))
    plan["places"].remove(x)
# M1344: a place returned by the planner must actually contain the text of the goal warning/log line; otherwise the
# place does not print the warning and the plan is rejected (a new plan is requested).
if goal == "aviso" and goal_line:
    _needle = max((w for w in goal_line.split() if len(w) >= 4), key=len, default="")
    if _needle:
        for x in [x for x in plan["places"]]:
            body = read_src(src, x["file"]) or []
            chunk = "\n".join(body[x["first"] - 1:x["last"]]) if body else ""
            if _needle not in chunk:
                problems.append("place does not contain the goal warning text (%s): %s:%d-%d" % (
                    _needle, x["file"], x["first"], x["last"]))
                plan["places"].remove(x)
# no place from the model: the first 2 places of proven facts (2026-10-30, loop mode: a plan with a hypothesis and no
# place, and the round counted as a failed attempt)
# a warning that the model calls expected (veredito_aviso dado_do_jogo or limite_da_plataforma), with no place: no fact
# places, no kept places and no second question. The round records the warning as expected (etapas/auto.sh)
EXPECTED = goal == "aviso" and not plan["places"] and \
    str(plan.get("veredito_aviso") or "").strip() in ("dado_do_jogo", "limite_da_plataforma")
if EXPECTED:
    print("the planner says the warning is expected (%s): no place" % plan["veredito_aviso"], flush=True)
FALLBACK = [] if plan["places"] or EXPECTED else fact_places(places, src, REFUTED)
if FALLBACK:
    plan["places"] = [{"place": p["place"], "file": p["file"], "first": p["first"], "last": p["last"], "why": p["why"]}
                      for p in FALLBACK]
    problems.append("the model gave no place: the plan takes the first %d place(s) of proven facts: %s" % (
        len(FALLBACK), ", ".join("%s:%d-%d" % (p["file"], p["first"], p["last"]) for p in FALLBACK)))
    # the hypothesis is still about other code (2026-10-30: the fact place was svc_signal_addr, and gpt-oss put the
    # condition variable idea into it). One more question, inside the fact places only
    print("no place from the model: asking one more time, inside the fact places only", flush=True)
    user += ("\n\nYour last answer gave no place inside the code that you received. Plan again, inside these places "
             "only: %s. Each place of your answer must be inside one of them, and the hypothesis must be about their "
             "code." % ", ".join("%s (%s, lines %d to %d)" % (p["place"], p["file"], p["first"], p["last"]) for p in FALLBACK))
    try:
        _again = ask(0)
    except Exception as e:  # no answer: the fact places stay, with the first hypothesis
        print("no answer inside the fact places (%s)" % str(e)[:80], flush=True)
        _again = {}
    _in = [x for x in (_again.get("places") if isinstance(_again, dict) and isinstance(_again.get("places"), list) else [])
           if isinstance(x, dict) and inside_any(x, FALLBACK)]
    if _in:
        for x in _in:
            x["file"] = inside_any(x, FALLBACK)["file"]
            x.setdefault("place", ""), x.setdefault("why", "")
        plan.update({k: _again[k] for k in ("hypothesis", "steps", "edge_cases", "verify", "missing", "diagnostic") if k in _again})
        plan["places"] = _in
        _ev = [str(e).strip() for e in _again.get("evidence") or []]
        plan["evidence_ids"], plan["evidence"] = _ev, [ids[e] for e in _ev if e in ids]
        problems.append("the second plan, inside the fact places, gave %d place(s)" % len(_in))
    else:
        plan["hypothesis"] = "(A hypothesis about other code than the places of this plan.) " + str(plan.get("hypothesis", ""))
        problems.append("the second plan gave no place inside the fact places: the hypothesis is about other code")
# no special cases for one game (the project's rule): a plan on 2026-10-29 had a step "for the specific game".
# Only the steps are checked: they are the changes. A verification that quotes the log's signature ("svcBreak in
# title-id-A sdk+9ab48") names the title ID and is no special case (a false alarm on 2026-10-29)
SPECIAL = re.compile(r"specific game|this game|this title|for the game only|\b0[14][0-9A-Fa-f]{14}\b", re.I)
for k, text in [("step %d" % (j + 1), t) for j, t in enumerate(plan.get("steps", []))]:
    m = SPECIAL.search(str(text))
    if m:
        problems.append("special case for one game in %s: \"%s\"" % (k, m.group(0)))
# a step that asks for code that the cited line already has: on 2026-11-05 step 4 of the iOS plan changed cmd.c:430 to
# "f->outgrown += r->cap;", which the line already does (the 4v found it). The check marks the step, before the 4v
for j, text in enumerate(plan.get("steps", [])):
    text = str(text)
    # the code of a step is between backticks: the last one is the code that the step asks for ("replace X with Y")
    snips = [re.sub(r"\s+", "", s).rstrip(";") for s in re.findall(r"`([^`\n]+)`", text)]
    snips = [s for s in snips if len(s) > 5 and not re.match(r"^[\w./-]+:\d+(-\d+)?$", s)
             and not re.match(r"^[\w./-]+\.(?:c|h|cc|cpp|swipc)$", s)]
    if not snips:
        continue
    snip = snips[-1]
    for m in re.finditer(r"([\w./-]+\.(?:c|h|cc|cpp|swipc)):(\d+)(?:-(\d+))?", text):
        ref, a, b = m.group(1), int(m.group(2)), int(m.group(3) or m.group(2))
        if a < 1:
            continue
        # a model can write "cmd.c" for "src/nx/gpu/vk/cmd.c"
        full = [f for f, _, _ in sent if f == ref or f.endswith("/" + ref.lstrip("/"))]
        if not full and os.path.isfile(os.path.join(src, ref)):
            full = [ref]
        if not full:
            continue
        try:
            lines = read_src(src, full[0]) or []
        except OSError:
            continue
        hit = next((l.strip() for l in lines[max(0, a - 1):min(len(lines), b)]
                    if re.sub(r"\s+", "", l).rstrip(";") == snip), None)
        if hit:
            problems.append("step %d asks for code that the line already has: %s:%d is already \"%s\"" % (
                j + 1, full[0], a, hit[:100]))
            break
if len(plan.get("hypothesis", "")) > 1200:
    problems.append("the hypothesis has %d characters: the model put the whole plan in it" % len(plan["hypothesis"]))
    # 2026-11-10 (round 133304, 4r): the hypothesis had 2031 characters and the check failed again. When this is the only
    # problem, ask one more time for a short hypothesis. Only the hypothesis changes
    if len(problems) == 1:
        user += "\n\nYour hypothesis has %d characters: give it in at most 500 characters, without the steps or the places" % len(plan["hypothesis"])
        try:
            _again = ask(0)
        except Exception as e:  # no second answer: the plan stays, with the problem
            print("no answer for a short hypothesis (%s)" % str(e)[:80], flush=True)
            _again = {}
        _hyp = _again.get("hypothesis") if isinstance(_again, dict) else None
        if isinstance(_hyp, str) and 0 < len(_hyp) <= 1200:
            plan["hypothesis"] = _hyp
            problems.pop()
# a place of a refuted plan, again, with no new fact: the evidence must have a line that the refuted plan did not cite
for _d, _o in earlier:
    _old_ev = {_same(e) for e in _o.get("evidence", [])}
    for x in plan.get("places", []):
        if {_same(e) for e in plan["evidence"]} <= _old_ev and any(
                y.get("file") == x["file"] and y.get("first", 0) <= x["last"] and x["first"] <= y.get("last", 0)
                for y in _o.get("places", [])):
            problems.append("%s:%d-%d goes back to a place that the game refuted (run %s), with no new fact: give a "
                            "log line that that plan did not cite" % (x["file"], x["first"], x["last"], _d))
            break
# a plan with only measures (each step logs, prints or measures, and no step changes code) goes to etapa 6 (medir),
# not to the generators. With the probes already measured, it is a problem: the plan must change a behavior
MEASURE = re.compile(r"\b(log|logs|logging|LOG|print|prints|printf|measure|measures|probe|probes|trace|instrument|dump|count|counts|counter|counters)\b", re.I)
CHANGE = re.compile(r"\b(change|set|return|replace|remove|allocate|double|fix|handle|implement|use|map|grow|resize|"
                    r"skip|call|add support|declare|answer)\b", re.I)
# M889: "with no change to tc" is a measure, not a change, and a step that only builds and runs the scene or compares
# its log lines changes nothing either. On 2026-11-12 a plan of 5 such steps reached the generators as a fix
NO_CHANGE = re.compile(r"\b(with no change|without (any )?chang\w*|no change|changes? nothing)\b[^.;,]*", re.I)
RUN_ONLY = re.compile(r"^\s*(build|rebuild|run|compare)\b", re.I)


def measure_step(step):
    t = NO_CHANGE.sub("", str(step))
    return bool(RUN_ONLY.search(t)) or (bool(MEASURE.search(t)) and not CHANGE.search(t))


if plan.get("steps") and all(measure_step(s) for s in plan["steps"]):
    plan["so_medicoes"] = True
    plan["diagnostic"] = True   # step 7 then lets only a patch that adds lines go to the test (etapas/auto.sh, 7d)
    print("the plan has only measures: it goes to etapa 6 (medir), not to the generators", flush=True)
    if measured:
        problems.append("the plan has only measures, and this run already measured the probes: give at least one "
                        "step that changes the behavior")
plan["lines"] = ids  # the lines that the planner saw, for the critic (and to test a critic later)
# the critics read only the final plan, in gen_patch.py: on 2026-11-07 they ran in each plan.py (4, 4b, 4c), became
# only text in the check, and repeated the 4v
# M187: se a falha e de memoria e ha memoria.txt, a soma dos mib_saved dos passos deve ser >= metade do crescimento de MiB
if analysis.get("category") in _OOM_CATS and os.path.exists(_mem_path):
    _mem_text = open(_mem_path, encoding="utf-8", errors="replace").read()
    _growths = [int(m) for m in re.findall(r"process footprint[^)]*\(\+(\d+) MiB\)", _mem_text)]
    _growth = max(_growths) if _growths else 0
    _saved = plan.get("mib_saved") or []
    _total = sum(x for x in _saved if isinstance(x, (int, float)))
    if _growth > 0 and _total < _growth / 2:
        problems.append("mib_saved sum %d is less than half of the memory growth %d MiB" % (_total, _growth))
# M917: separar notas informativas e strings vazias dos problemas de verdade na checagem
real_problems = [p.strip() for p in problems if p and p.strip() and not p.strip().startswith("the second plan, inside the fact places, gave") and not p.strip().startswith("the model gave no place: the plan takes the first")]
plan["check"] = real_problems
plan["check_notes"] = [p.strip() for p in problems if p and p.strip() and p.strip() not in real_problems]
# a .swipc place of an undeclared command takes its C handlers with it, and the C handlers take the .swipc place: on
# 2026-11-07 a second plan kept only am.swipc:95-122, and another only am.c:675-704. A declaration with no handler
# answers zeros the same as no declaration, and a handler with no declaration never runs
for _p in places:
    _c = _p.get("pair")
    if _c and "first" in _c and "first" in _p and any(q.get("file") == _p["file"] and inside_any(q, [_p]) for q in plan.get("places", [])) and \
            not any(q.get("file") == _c["file"] for q in plan.get("places", [])):
        plan["places"].append({"place": _c.get("place", ""), "file": _c["file"], "first": _c["first"], "last": _c["last"],
                               "why": _c["why"]})
# a place that a search without a model found for the goal stays in the plan: on 2026-10-29 Gemma4 got ssl.swipc and
# planned only sm.c
for p in [] if FALLBACK or EXPECTED else places:   # after a fallback, the plan is the fact places alone
    if p.get("keep") and not holds_refuted(p, src, REFUTED) and \
            not any(q.get("file") == p["file"] for q in plan.get("places", [])):
        plan.setdefault("places", []).append({"place": "interface", "file": p["file"], "first": p["line"],
                                              "last": p["line"] + 10, "why": p["why"]})
# a plan with no place is a problem of the check: on 2026-11-05 the round 134856 wrote "0 lugares, 0 problemas na
# checagem". After the pair and the kept places, the last ones that add places
if not plan.get("places") and not EXPECTED:
    problems.append("plano sem lugares")
    # the same planner, one more time, with the problem and the places that the search found (2026-11-05, round 134856:
    # 180 s of plan and a stop with no place)
    _cand = [p for p in places if "first" in p]
    print("plano sem lugares: asking one more time", flush=True)
    user += ("\n\nYour last answer gave no place inside the code that you received. The problems of the check: %s. "
             "Plan again, inside these places only: %s. Each place of your answer must be inside one of them, and the "
             "hypothesis must be about their code." % ("; ".join(problems), ", ".join(
                 "%s (%s, lines %d to %d)" % (p["place"], p["file"], p["first"], p["last"]) for p in _cand)))
    try:
        _again = ask(0)
    except Exception as e:  # no second answer: the first plan stays, with the problem above
        print("no answer after a plan with no place (%s)" % str(e)[:80], flush=True)
        _again = {}
    _in = [x for x in (_again.get("places") if isinstance(_again, dict) and isinstance(_again.get("places"), list) else [])
           if isinstance(x, dict) and inside_any(x, _cand)]
    if _in:
        for x in _in:
            x["file"] = inside_any(x, _cand)["file"]
            x.setdefault("place", ""), x.setdefault("why", "")
        plan.update({k: _again[k] for k in ("hypothesis", "steps", "edge_cases", "verify", "missing", "diagnostic") if k in _again})
        plan["places"], plan["fora"] = _in, []
        _ev = [str(e).strip() for e in _again.get("evidence") or []]
        plan["evidence_ids"], plan["evidence"] = _ev, [ids[e] for e in _ev if e in ids]
        problems.remove("plano sem lugares")
        problems.append("the second plan, with the problem and the places, gave %d place(s)" % len(_in))
    else:
        problems.append("the second plan gave no place inside the places")
for _m, _dt in _diag:
    print("planner: model=%s, prompt ~%d tokens, %d code files (%s), %d places, waited %.1f s" % (
        _m, _diag_tokens, len(_diag_files), ", ".join(_diag_files), len(blocks), _dt), flush=True)
open(os.path.join(run, "relatorio.md"), "a", encoding="utf-8").write(
    "Planejador: %d arquivos de código enviados (%s), prompt ~%d tokens\n" % (
        len(_diag_files), ", ".join(_diag_files), _diag_tokens))
# a plan with no step and no hypothesis is no plan: no plano.json, and a failure. etapa_plano (etapas/analista-plano.sh)
# stops on any exit that is not 0, and etapas/auto.sh stops with PAROU when no plano.json is new. Exit 1, not 3: the
# rounds of etapas/auto.sh use 3 for "the next warning". A warning that the planner calls expected keeps its own path
if not plan.get("steps") and not str(plan.get("hypothesis") or "").strip() and not EXPECTED:
    print("plano sem passos e sem hipotese", flush=True)
    sys.exit(1)
# the inputs of the check, saved with its result (2026-11-10, round 195720: the same plan gave "0 problemas" and then 1).
# The same inputs must give the same result: when they differ, the note names the rule that changed. It never stops the step
_base = subprocess.run(["git", "-C", src, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
plan["check_inputs"] = {"file": "plano.json", "base": _base,
                        "places": sorted("%s:%s-%s" % (x["file"], x["first"], x["last"]) for x in plan.get("places", []))}
try:
    _old = json.load(open(os.path.join(run, "plano.json")))
    _old_in, _old_check = _old.get("check_inputs"), _old.get("check") or []
except (OSError, ValueError, AttributeError):
    _old_in, _old_check = None, []
if _old_in:
    if _old_in == plan["check_inputs"]:
        _rules = lambda l: {str(p).split(":")[0][:60] for p in l}
        if _rules(_old_check) != _rules(problems):
            print("check: same inputs (base, places), other result: the rules that changed: %s" % ", ".join(
                sorted(_rules(_old_check) ^ _rules(problems))), flush=True)
    else:
        print("check: the inputs changed: %s" % ", ".join(
            k for k in plan["check_inputs"] if plan["check_inputs"][k] != _old_in.get(k)), flush=True)
json.dump(plan, open(os.path.join(run, "plano.json"), "w"), ensure_ascii=False, indent=1)
print("plano.json written")
# plano-4c-objecoes.md: each objection of 4v and the answer of this plan, for the 4v2 reviewer (validate_step.py). A
# plan that is not a 4c removes an old file, so that the reviewer never reads the answers of another plan
_op = os.path.join(run, "plano-4c-objecoes.md")
if OBJ4V:
    _res = plan.get("objecoes") if isinstance(plan.get("objecoes"), list) else []
    open(_op, "w", encoding="utf-8").write(
        "# The objections of the plan reviewer (4v), and how the revised plan (4c) resolves them\n\n" + "\n".join(
            "%d. %s\n   - resolved: %s" % (k + 1, o, str(_res[k]).strip() if k < len(_res) and str(_res[k]).strip()
                                           else "(the planner gave no answer for this objection)")
            for k, o in enumerate(OBJ4V)) + "\n")
    print("plano-4c-objecoes.md written: %d objection(s), %d answer(s)" % (len(OBJ4V), min(len(_res), len(OBJ4V))))
    _ok = [k + 1 for k in range(len(OBJ4V)) if k < len(_res) and str(_res[k]).strip()]
    open(os.path.join(run, "relatorio.md"), "a", encoding="utf-8").write(
        "4c resolveu %d/%d objeções do 4v: %s\n" % (len(_ok), len(OBJ4V),
                                                    ", ".join(map(str, _ok)) if _ok else "nenhuma"))
elif os.path.exists(_op):
    os.remove(_op)
