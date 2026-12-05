def ask(prompt, models=None, timeout=300, pasta=None, arquivos=()):
    """pasta: a copy of a tree (copia_leitura) that the model reads with the agent so-leitura (M1175). Without it, the
    agent sem-tools in an empty folder. arquivos: files that go with the message (opencode run -f), for example the PNG
    of the image judge (referencia.py, 2026-11-19). The model reads them with no tool."""
    models = models or (os.environ["SNX_OC_MODEL"].split(",") if os.environ.get("SNX_OC_MODEL") else ordena(FREE))
    regra = ("You can read and search the files of this folder with your tools (read, grep, glob, list). You cannot "
             "write. Read the callers and the helpers before you answer." if pasta else
             "Do not use any tool. Answer from the attached file and the text below only." if arquivos else
             "Do not use any tool. Answer from the text below only.")
    # M1263: a NUL in the prompt (a marker, or a file with a NUL in a diff) made the argv of opencode raise "embedded null
    # byte", and the patch was lost
    prompt = (regra + "\n\n" + prompt).replace("@", "＠").replace("\0", "")
    work = pasta or tempfile.mkdtemp(prefix="snx-oc-")
    agente = "so-leitura" if pasta else os.environ.get("SNX_OC_AGENT", "sem-tools")
    for pos, model in enumerate(models, 1):
        if _pulado(model):
            continue
        t0 = time.time()
        # For groq models, skip the request if the estimated token count exceeds the per‑minute limit.
        if model.startswith("groq/"):
            # Estimate token count: approximate characters per token.
            est = len(prompt) / 3.5
            # Model‑specific per‑minute token limits.
            if model.startswith("groq/qwen/") or model.endswith("qwen3.8-27b"):
                limit = 7000
            elif model.startswith("groq/openai/") and model.endswith("gpt-oss-120b"):
                limit = 8000
            else:
                limit = 8000  # fallback default
            if est > limit:
                print(f"# {model}: request exceeds token limit per minute ({est:.1f} > {limit}), skipping",
                      file=sys.stderr)
                registra(model, t0, "cota")
                continue
        oc_andamento.inicio(etapa(), model, pos, len(models), timeout)   # M1272: the screen shows the model that waits
        try:
            r = _run(["opencode", "run", "--standalone", "--agent", agente, "-m", model] +
                     [a for f in arquivos for a in ("-f", os.path.abspath(f))] + [texto_para(model, prompt)], cwd=work,
                     timeout=timeout, env=oc_env())
        except subprocess.TimeoutExpired:
            print("# %s: no answer in %d s" % (model, timeout), file=sys.stderr)
            # 2026-11-23: a call with the read tools (pasta) can take minutes. Its timeouts put 22 models that answer a
            # short question in 2 to 19 s out of every step until the next day. They do not count for the breaker
            registra(model, t0, "timeout-leitura" if pasta else "timeout")
            if not pasta:
                prov = model.split("/", 1)[0] if "/" in model else None
                if prov and len(timeouts_provedor_hoje(prov)) >= 2:
                    _esgota(prov, "2 modelos com timeout hoje", so_modelo=False, motivo="disjuntor-provedor")
                elif timeouts_hoje(model) >= TIMEOUTS_DIA:
                    _esgota(model, "%d timeouts hoje" % timeouts_hoje(model), so_modelo=True, motivo="disjuntor")
            continue
        text = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout).strip()
        if r.returncode or not text:
            err = re.sub(r"\x1b\[[0-9;]*m", "", r.stderr + r.stdout).strip()
            print("# %s: rc %d, %s" % (model, r.returncode, err[-200:].replace("\n", " ")), file=sys.stderr)
            if "Agent not found" in err:
                # never fall back to the default agent: it has the read tool. The caller asks the local model or Opus
                print("# oc.py: o opencode nao tem o agente %r. Crie em ~/.config/opencode/opencode.json "
                      "(permission \"*\": deny) e rode `opencode reload`" % agente, file=sys.stderr)
                registra(model, t0, "erro")
                return None, None
            res = "erro"
            if SUMIDO.search(err):
                _esgota(model, err.replace("\n", " "), so_modelo=True)
                res = "sumido"
            elif cota_do_dia(err):
                # a quota of one model only (kafox: "uso unico por conta", llmtr: "does not reset during this offer"):
                # on 2026-11-23 one model of kafox marked the provider, and its 5 other models answered
                _esgota(model, err.replace("\n", " "), so_modelo=bool(SO_DO_MODELO.search(err)))
                res = "cota"
            registra(model, t0, res)
            continue
        # a provider can give its quota message as the answer, with rc 0: on 2026-11-07 pollinations answered "The API key
        # ... only spends Quest Pollen, and there isn't enough left", and a generator counted it as "no patch"
        if cota_na_resposta(text):
            _esgota(model, text.replace("\n", " "))
            registra(model, t0, "cota")
            continue
        registra(model, t0, "ok")
        return text.replace("＠", "@"), model
    return None, None


# Level 3 of the generator ladder (Fernando, 2026-10-30): Claude Code itself, in print mode, after Wally had too many
# locks (the LiteLLM key in 1Password). It runs with no tools, no MCP and no slash commands, in an empty folder, and
# the prompt goes through stdin. The same prompt rules apply as for opencode: game log lines and disassembly can go,
# a game file never (Fernando, 2026-11-05).
# --bare is not usable: it skips the OAuth login ("Not logged in").
# Sonnet first, then Opus (the automatic-session plan, decision D1 of 2026-11-15: the cheaper model first)
CLAUDE = ["claude-sonnet-5-5", "claude-opus-5-5"]
# Claude off (Fernando, 2026-11-17): only the opencode models and the local models answer. ask_claude() answers
# nothing, and the steps that started with Claude (the feature design and its reviewers) go to em_cascata().
# SNX_CLAUDE=1 turns Claude on again. Since 2026-11-21 the entry scripts unset it: only a session sets it, when
# Fernando asks for it in the chat
SEM_CLAUDE = os.environ.get("SNX_CLAUDE") != "1"
assert not SEM_CLAUDE or (nenhum_com_cota(set(REMOTOS)) and not nenhum_com_cota(REMOTOS - {"groq"}) and not nenhum_com_cota(set()))   # M1265


def tem_texto(text):
    """The check of a step that only needs some text: raises on an empty answer."""
    if not str(text or "").strip():
        raise ValueError("resposta vazia")
# the trees that a pipeline pass runs from: a model must never edit them (plan part A, item 8). Edit is for a scratch
# worktree, and each target has its own night worktree (lib/noite-wt.sh)
LIVE = [os.path.expanduser("~/snx-lab/logcls")] + [os.path.expanduser("~/snx-lab/logcls-noite-" + a) for a in ("macos", "iphone", "simulador")]
EDIT_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit"}


def _vivo(path):
    """True when path is a live tree of LIVE or a folder in one."""
    p = os.path.realpath(path)
    return any(p == os.path.realpath(t) or p.startswith(os.path.realpath(t) + os.sep) for t in LIVE)


# plan part C, item 10: at most SNX_CLAUDE_MAX (default 300) calls of Claude in a night, the claude/ lines of
# oc-chamadas.tsv since SNX_NOITE_INICIO (a Unix time, noite.sh). At the limit, ask_claude answers nothing, and the night
# goes on with the online and local models. CLAUDE_SEM_COTA: the reason of the last refusal, or "" (aplica_melhoria.py:
# then the try of the entry does not count). A quota message of Claude Code itself sets it too
CLAUDE_SEM_COTA = ""
COTA_CLAUDE = re.compile(r"usage limit|limit reached|rate.?limit|quota|credit balance|out of (extra )?usage", re.I)


def claude_na_noite():
    """The claude/ calls of CHAMADAS since SNX_NOITE_INICIO, or 0 with no SNX_NOITE_INICIO."""
    ini = os.environ.get("SNX_NOITE_INICIO", "")
    if not ini.isdigit():
        return 0
    n = 0
    try:
        # shortcut: reads the whole file on each call of Claude, as ordena() does. Fine up to ~100k lines
        for line in open(CHAMADAS, encoding="utf-8"):
            c = line.split("\t")
            if len(c) >= 5 and c[2].startswith("claude/"):
                try:
                    if time.mktime(time.strptime(c[0] + " " + c[1], "%Y-%m-%d %H:%M:%S")) >= int(ini):
                        n += 1
                except ValueError:
                    continue
    except OSError:
        pass
    return n


def limite_claude():
    """The reason when this night already used SNX_CLAUDE_MAX calls of Claude, else ""."""
    teto = int(os.environ.get("SNX_CLAUDE_MAX", "300") or 300)
    n = claude_na_noite()
    return "SNX_CLAUDE_MAX: %d chamadas do Claude nesta noite" % n if os.environ.get("SNX_NOITE_INICIO") and n >= teto else ""


def ask_claude(prompt, models=None, timeout=900, tools="", cwd=None, settings=None, dirs=()):
    """tools: "" for none, or a list such as "Read,Grep,Glob" with cwd the tree that they read (the reviewers of a
    feature design: the defects of the first #731 design were in files that it did not name, 2026-11-03).
    settings: a --settings file (seguro.settings(): the secret places that the read tools must not read).
    dirs: more folders that the tools can read (--add-dir), as the ScarletNX trees for aplica_melhoria.py (2026-11-10).
    Raises ValueError for a write tool with cwd in a live tree (LIVE)."""
    if cwd and EDIT_TOOLS & set(t.strip() for t in tools.split(",")) and _vivo(cwd):
        raise ValueError("oc.ask_claude: no write tool (%s) in the live tree %s" % (tools, cwd))
    prompt = prompt.replace("@", "\uff20")   # no file mention
    work = cwd or tempfile.mkdtemp(prefix="snx-claude-")
    # --setting-sources project: no user settings, so no ~/.claude/CLAUDE.md and no user plugins or hooks. With them, the
    # model of the pipeline got the rules of Fernando's own sessions (Portuguese, the ADHD rules, Ponytail: "end your
    # reply with what you skipped"), and on 2026-11-05 Opus ended a feature step with "Ainda pendente neste passo (2
    # blocos)" in place of the blocks, 3 rounds in a row. The login and the read tools still work
    flags = ["-p", "--tools", tools, "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
             "--setting-sources", "project"] + (["--settings", settings] if settings else [])
    for d in dirs:
        flags += ["--add-dir", d]
    global CLAUDE_SEM_COTA
    if SEM_CLAUDE:
        CLAUDE_SEM_COTA = "Claude desligado (SNX_CLAUDE=1 liga)"
        print("# claude: sem resposta, %s" % CLAUDE_SEM_COTA, file=sys.stderr)
        return None, None
    for model in models or CLAUDE:
        lim = limite_claude()
        if lim:
            CLAUDE_SEM_COTA = lim
            print("# %s: sem resposta, %s" % (model, lim), file=sys.stderr)
            break
        # each call goes in oc-chamadas.tsv as claude/<model>, so a count of the night has the Opus too (2026-11-09)
        t0 = time.time()
        try:
            r = _run(["claude"] + flags + ["--model", model], input=prompt, cwd=work, timeout=timeout)
        except (OSError, subprocess.TimeoutExpired) as e:
            registra("claude/" + model, t0, "timeout" if isinstance(e, subprocess.TimeoutExpired) else "erro")
            print("# %s: %s" % (model, e), file=sys.stderr)
            continue
        text = r.stdout.strip()
        if r.returncode or not text:
            if COTA_CLAUDE.search(r.stderr + " " + text[:400]):
                CLAUDE_SEM_COTA = "o limite do Claude Code: " + " ".join((r.stderr or text).split())[:120]
            registra("claude/" + model, t0, "cota" if COTA_CLAUDE.search(r.stderr + " " + text[:400]) else "erro")
            print("# %s: rc %d, %s" % (model, r.returncode, r.stderr.strip()[-200:].replace("\n", " ")), file=sys.stderr)
            continue
        registra("claude/" + model, t0, "ok")
        return text.replace("\uff20", "@"), model
    return None, None


def claude_em_ordem(prompt, check=None, timeout=900, tools="", cwd=None, settings=None, dirs=(), models=None):
    """Each model of CLAUDE in turn (plan part A, item 2): an answer that fails check(text) goes to the next model, as
    an error or an empty answer. models: only these models of CLAUDE (aplica_melhoria.py: the reviewer of a judge
    change is never its author, plan part C, item 6). -> (text, "claude/<model>") or (None, None)."""
    for m in [x for x in CLAUDE if x in (models or CLAUDE)]:
        text, _ = ask_claude(prompt, [m], timeout=timeout, tools=tools, cwd=cwd, settings=settings, dirs=dirs)
        if not text:
            continue
        try:
            if check:
                check(text)
        except Exception as e:
            print("# %s: resposta sem uso (%s): %s" % (m, str(e)[:100], " ".join(text.split())[:300]), file=sys.stderr)
            continue
        return text, "claude/" + m
    return None, None


# the lines of a game log that tell a model what went wrong: the words of plan.py's "wanted" lines, the crash and probes
SINAL = re.compile(r"memory:|error|fail|warn|cannot|could not|refused|FATAL|unsupported|crash|probe:", re.I)


def linhas_do_log(path, n=40, fim=20):
    """The last n lines of a game log with an error sign (SINAL), then its last fim lines, each once and cut at 300
    characters. [] when the log is not there. For review_patch.py and write_probe.py (Fernando, 2026-11-05: the
    models get the log lines)."""
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().rstrip("\n").split("\n")
    except OSError:
        return []
    out = ([l for l in lines if SINAL.search(l)][-n:] if n else []) + (lines[-fim:] if fim else [])   # [-0:] is all
    return [l[:300] for l in dict.fromkeys(out) if l.strip()]


def texto_do_env(name, limit=None, strip=False):
    """The text of the file that the variable name gives (SNX_DICAS, SNX_REVISAO), at most limit characters, with the
    spaces at both ends removed first when strip. "" when the variable is empty or the file is not there. For plan.py
    and validate_step.py."""
    path = os.environ.get(name, "")
    if not path or not os.path.exists(path):
        return ""
    t = open(path, encoding="utf-8", errors="replace").read()
    t = t.strip() if strip else t
    return t[:limit] if limit else t


def sem_jogo(text):
    """The text with no game log line and no disassembly line, for an opencode model (the rule at the top): lines
    that start with a log time ("[   4.42] ..."), lines of disassembly ("  e2b6164:  ldrb w9, [x0]"), and the log
    text inside a JSON string. Symbol names and addresses stay, as in a commit message."""
    out = []
    for line in str(text).split("\n"):
        if re.match(r"\s*\[\s*\d+\.\d+\]", line) or re.match(r"\s*[0-9a-f]{6,16}:\s", line):
            continue
        out.append(re.sub(r"\[\s*\d+\.\d+\][^\"\n]*", "[log line removed]", line))
    return "\n".join(out)


# Providers that keep and license what they get (Coarena: the prompts of its Model API go into the datasets that it
# sells, and stay there). They get sem_jogo() always, also when SNX_FILTRA_JOGO is not 1
SEM_JOGO_SEMPRE = ("coarena/",)


def texto_para(model, prompt):
    """The prompt that ask() sends to model: sem_jogo(prompt) for a provider of SEM_JOGO_SEMPRE, else the prompt."""
    return sem_jogo(prompt) if model.startswith(SEM_JOGO_SEMPRE) else prompt


def filtra_jogo(text):
    """sem_jogo(text) when SNX_FILTRA_JOGO is 1, else the text as it is. For review_patch.py and write_probe.py."""
    return sem_jogo(text) if os.environ.get("SNX_FILTRA_JOGO") == "1" else text


def ask_fora(prompt, budget=STEP_BUDGET, per=ONLINE_BUDGET_PER):
    """The answer in place of a local model that had no memory for 2 windows (Fernando, 2026-11-04): first the free
    online models of opencode, one at a time, for at most budget seconds in all, then Sonnet and Opus (CLAUDE). Both get the whole text, as
    oc.chat gives it to an opencode model when SNX_FILTRA_JOGO is not 1 (Fernando, 2026-11-04: a critic with no log
    lines cannot compare the plan with the log). SNX_FILTRA_JOGO=1 sends sem_jogo() to opencode, as in oc.chat.
    -> (text, "provider/model") or (None, None)"""
    t0 = time.time()
    safe = sem_jogo(prompt) if os.environ.get("SNX_FILTRA_JOGO") == "1" else prompt
    # online_primeiro() already asked them all in this step (Fernando, 2026-11-05: online, then the large local
    # model, then Claude Code). Do not ask them again
    for m in ([] if _ONLINE_FALHOU else FREE):
        left = budget - (time.time() - t0)
        if left < 30:
            break
        text, _ = ask(safe, [m], timeout=int(min(per, left)))
        if text:
            return text, m
    return claude_em_ordem(prompt, timeout=1800)


# True after online_primeiro() asked every free online model and none answered: the step goes to the large local
# model, and if that fails, ask_fora() goes straight to Claude Code
_ONLINE_FALHOU = False


def copia_leitura(src):
    """A copy of the files that git tracks in src (their text of now), for the agent so-leitura. It is never the live
    tree (LIVE), and it has no .git and no file that git does not track (keys, game files, rounds). -> the folder."""
    d = tempfile.mkdtemp(prefix="snx-oc-ler-")
    nomes = subprocess.run(["git", "-C", src, "ls-files", "-z"], capture_output=True, text=True).stdout.split("\0")
    for n in filter(None, nomes):
        f = os.path.join(src, n)
        if os.path.isfile(f) and not os.path.islink(f):
            os.makedirs(os.path.dirname(os.path.join(d, n)), exist_ok=True)
            shutil.copy2(f, os.path.join(d, n))
    for n, f in LEITURA_EXTRA.items():   # files of other trees (a ScarletNX tree for a probe): the agent does not follow links
        if os.path.isfile(f):
            os.makedirs(os.path.dirname(os.path.join(d, n)), exist_ok=True)
            shutil.copy2(f, os.path.join(d, n))
    return d


# name in the copy -> the file to copy. aplica_melhoria.py fills it for a probe (Fernando, 2026-11-20: the online models
# take the place of Claude, also for the probes, so they read the files of the tree that the probe changes)
LEITURA_EXTRA = {}


def _agy():
    import agy
    return agy


def ask_agy(prompt, model=None, timeout=180, pasta=None):
    """M1282: one call of the agy (Antigravity CLI) in plan mode, in an empty folder. -> (text, "agy/model")."""
    a = _agy()
    return a.ask_agy(sys.modules[__name__], prompt, model or a.GEMINI, timeout, pasta)


