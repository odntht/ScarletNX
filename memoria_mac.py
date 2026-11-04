#!/usr/bin/env python3
# memoria_mac.py MODEL: wait until a local Ollama model fits in the memory of the Mac (Fernando, 2026-11-03: a large
# local model made the Mac almost stop while he worked). A model of more than 9B runs only when the peak of the memory
# that the Mac uses in a window of 5 min stays below 19 GB. Otherwise it watches another window of 5 min, and again.
# Fernando, 2026-11-03: the Mac uses 16.5 GB with only the Conductor open, so below 19 GB nothing else of his is open
# (the first rule, peak plus the model at 30 GB at most, let no critic run). A model that Ollama has loaded already
# runs at once: its memory is in the peak. A model of 9B or less runs at once.
# Env: SNX_MEM_PISO_GB (19), SNX_MEM_JANELA_S (300), SNX_MEM_AMOSTRA_S (15), SNX_MEM_GATE=0 turns it off, and so does
# the file .trava-memoria-desligada beside this one.
# The lines of each wait go to stderr and to memoria_mac.log beside this file.
import json, os, re, subprocess, sys, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
GB = 10 ** 9
PISO = float(os.environ.get("SNX_MEM_PISO_GB", "19")) * GB
JANELA = float(os.environ.get("SNX_MEM_JANELA_S", "300"))
AMOSTRA = float(os.environ.get("SNX_MEM_AMOSTRA_S", "15"))
MAX_B = 9.0   # billions of parameters: a model above this waits for memory


def usada():
    """The memory that the Mac uses, in bytes: active, wired and compressed pages (as Activity Monitor counts it)."""
    out = subprocess.run(["vm_stat"], capture_output=True, text=True).stdout
    page = int(re.search(r"page size of (\d+) bytes", out).group(1))
    n = {k: int(v) for k, v in re.findall(r"^Pages ([a-z ]+?):\s+(\d+)\.", out, re.M)}
    return (n.get("active", 0) + n.get("wired down", 0) + n.get("occupied by compressor", 0)) * page


def _get(path):
    with urllib.request.urlopen("http://localhost:11434" + path, timeout=10) as r:
        return json.load(r)


def modelo(name):
    """(billions of parameters, size in bytes, loaded) of an Ollama model, or None when Ollama does not know it."""
    tag = next((m for m in _get("/api/tags").get("models", []) if m["name"] == name), None)
    if not tag:
        return None
    ps = tag.get("details", {}).get("parameter_size") or ""
    # the size in the name first: "qwen3.5-abliterated:9b" is a 9B model, though its card says 9.7B
    m = re.search(r"[:\-](\d+(?:\.\d+)?)b\b", name, re.I) or re.match(r"([\d.]+)\s*B", ps)
    # shortcut: with no parameter size and no size in the name, the file size decides (a 9B model at Q4 is near 6 GB)
    b = float(m.group(1)) if m else tag["size"] / GB * 1.5
    loaded = any(x.get("name") == name or x.get("model") == name for x in _get("/api/ps").get("models", []))
    return b, tag["size"], loaded


def cabe(pico, loaded):
    """True when a large model can run: Ollama has it already, or the Mac used less than PISO in the window."""
    return loaded or pico < PISO


def log(text):
    line = "%s memoria_mac: %s" % (time.strftime("%H:%M:%S"), text)
    print(line, file=sys.stderr, flush=True)
    try:
        with open(os.path.join(HERE, "memoria_mac.log"), "a", encoding="utf-8") as f:
            f.write(line + "\n")
    except OSError:
        pass


# the gate off while this file exists (Fernando, 2026-11-04: "pode ignorar a trava de memoria"): a pass that runs
# already keeps its environment, so SNX_MEM_GATE=0 cannot reach it. The wait checks it again at each window
DESLIGA = os.path.join(HERE, ".trava-memoria-desligada")


def desligada():
    return os.environ.get("SNX_MEM_GATE") == "0" or os.path.exists(DESLIGA)


def espera(name):
    """Return when the model fits. Never raises: a fault of this check must not stop a round."""
    if desligada():
        return
    try:
        info = modelo(name)
    except Exception as ex:
        log("%s: sem resposta do Ollama (%s), roda sem a trava" % (name, str(ex)[:80]))
        return
    if not info or info[0] <= MAX_B:
        return
    b, size, loaded = info
    while True:
        if desligada():
            log("%s: a trava esta desligada (%s), roda" % (name, os.path.basename(DESLIGA)))
            return
        pico, fim = 0, time.time() + JANELA
        while True:
            pico = max(pico, usada())
            if time.time() >= fim:
                break
            time.sleep(AMOSTRA)
        _, _, loaded = modelo(name) or info   # loaded in the window by another call
        if cabe(pico, loaded):
            log("%s (%.0fB, %.1f GB%s): pico de %.1f GB em %.0f s, abaixo de %.0f GB, roda" % (
                name, b, size / GB, ", ja carregado" if loaded else "", pico / GB, JANELA, PISO / GB))
            return
        log("%s (%.0fB, %.1f GB): pico de %.1f GB em %.0f s, de %.0f GB ou mais, espera mais %.0f s" % (
            name, b, size / GB, pico / GB, JANELA, PISO / GB, JANELA))


if __name__ == "__main__":
    espera(sys.argv[1])
