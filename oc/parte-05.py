def chat(model, system, user, timeout=900):
    """The answer of a model with a prefix (claude/ or a provider of FREE, remoto()) to a system and a user text, for the
    analyst, the planner and the investigator (Fernando, 2026-10-30: each step offers every model). Their prompts have
    game log lines and disassembly: Claude Code (the tool of this project's own sessions) gets them, and an opencode
    model gets the text of sem_jogo(). Raises when the model gives no answer."""
    global QUEM
    QUEM = None
    if model.startswith("claude/") and SEM_CLAUDE:
        # Claude off: the cascade answers, and QUEM names the model that did (2026-11-19: the plan said
        # "claude/claude-sonnet-5-5" all night, and no Claude call ran)
        text, QUEM = em_cascata("qwen3.8:27b", system, user, tem_texto, timeout=timeout)
    elif model.startswith("claude/"):
        # the named Claude model first, then the other one (plan part A, item 2), as gen_patch.py and write_test.py do
        _c = model[len("claude/"):]
        text, QUEM = ask_claude(system + "\n\n" + user, [_c] + [m for m in CLAUDE if m != _c], timeout=timeout)
    elif remoto(model):
        text, QUEM = ask(sem_jogo(system + "\n\n" + user) if os.environ.get("SNX_FILTRA_JOGO") == "1" else system + "\n\n" + user, [model], timeout=timeout)
    else:
        raise ValueError("oc.chat: no route for %s" % model)
    if not text:
        raise RuntimeError("no answer from %s" % model)
    return text


_ask_claude_real = ask_claude

if __name__ == "__main__" and sys.argv[1:] == ["--self-test"]:
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    assert orcamento_gerador() == ORCAMENTO_GERADOR
    os.environ["SNX_GERADOR_LIMITE"] = "450"
    assert orcamento_gerador() == 450
    del os.environ["SNX_GERADOR_LIMITE"]
    SEM_CLAUDE = False   # the self-test checks the Claude paths too (Claude is off by default, 2026-11-17)
    _p = "plan\n[   4.42] svc ok\n  e2b6164:  ldrb w9, [x0]\nend"
    assert texto_para("coarena/kimi-k3", _p) == "plan\nend" and texto_para("groq/x", _p) == _p
    # online_primeiro with skip and primeiro, with no network: ask() answers for each model, and the model is above 9B
    import types
    _tmp = tempfile.mkdtemp(prefix="oc-teste-")
    os.environ.pop("SNX_ETAPA", None)   # the step column below is the name of this script
    CHAMADAS, ESGOTADOS = os.path.join(_tmp, "ch.tsv"), os.path.join(_tmp, "esg.tsv")
    # ordena: 5 calls with 0 used go last, 4 calls with 0 used (under minimo) and old calls keep their place
    hoje, velho = time.strftime("%Y-%m-%d"), "2000-01-01"
    with open(CHAMADAS, "w") as f:
        f.write("".join("%s\t10:00:00\ta/1\t3\terro\n" % hoje for _ in range(5)))
        f.write("".join("%s\t10:00:00\tb/2\t3\ttimeout\n" % hoje for _ in range(4)))
        f.write("".join("%s\t10:00:00\tc/3\t3\terro\n" % velho for _ in range(9)))
        f.write("".join("%s\t10:00:00\td/4\t3\tok\n%s\t10:00:00\td/4\t3\tsem-uso\n" % (hoje, hoje) for _ in range(5)))
        f.write("".join("%s\t10:00:00\te/5\t3\tok\n" % hoje for _ in range(5)))
    # a/1 0.14, b/2 and c/3 under minimo (PRIOR), d/4 0.14 (each ok has a sem-uso), e/5 0.86, apinex/x PRIOR_APINEX
    with open(CHAMADAS, "a") as f:
        f.write("".join("%s\t10:00:00\te/5\t3\tcota\n" % hoje for _ in range(9)))   # cota is no call
    _o = ordena(["a/1", "b/2", "c/3", "d/4", "e/5", "apinex/x"])
    assert _o == ["apinex/x", "e/5", "b/2", "c/3", "a/1", "d/4"], _o
    # the same file with the sixth column (the step, 2026-11-15) gives the same order
    _l5 = open(CHAMADAS).read().splitlines()
    with open(CHAMADAS, "w") as f:
        f.write("".join(l + "\tplan\n" for l in _l5))
    assert ordena(["a/1", "b/2", "c/3", "d/4", "e/5", "apinex/x"]) == _o
    with open(CHAMADAS, "w") as f:
        f.write("".join(l + ("\tplan\n" if i % 2 else "\n") for i, l in enumerate(_l5)))
    assert ordena(["a/1", "b/2", "c/3", "d/4", "e/5", "apinex/x"]) == _o
    # a model for each step (2026-11-19): x/1 answers in the step "plan" and fails in "aplica". y/2 answers in both
    _l6 = open(CHAMADAS).read()
    with open(CHAMADAS, "w") as f:
        f.write("".join("%s\t10:00:00\tx/1\t3\tok\tplan\n" % hoje for _ in range(20)))
        f.write("".join("%s\t10:00:00\tx/1\t300\ttimeout\taplica\n" % hoje for _ in range(6)))
        f.write("".join("%s\t10:00:00\ty/2\t3\tok\t%s\n" % (hoje, p) for _ in range(6) for p in ("plan", "aplica")))
    assert ordena(["x/1", "y/2"], passo="aplica") == ["y/2", "x/1"]
    assert ordena(["e/5", "opencode-go/b", "apinex/x", "opencode-go/a"])[:2] == ["opencode-go/b", "opencode-go/a"]
    assert ordena(["x/1", "y/2"], passo="plan") == ["x/1", "y/2"]
    assert ordena(["x/1", "y/2"], passo="outro") == ["y/2", "x/1"]   # all steps: x/1 21/28, y/2 13/14
    os.environ["SNX_ORDEM_GLOBAL"] = "1"
    assert ordena(["x/1", "y/2"]) == ["y/2", "x/1"]
    del os.environ["SNX_ORDEM_GLOBAL"]
    with open(CHAMADAS, "w") as f:
        f.write(_l6)
    # the apinex mark lasts 1 h, the mark of another provider the whole day, and an old line of 2 fields still reads
    with open(ESGOTADOS, "w") as f:
        f.write("%s\tapinex\t%d\n%s\tgroq\t%d\n%s\tkilo-free\n" % (hoje, time.time() - 7200, hoje, time.time() - 7200, hoje))
    assert _esgotados() == {"groq", "kilo-free"}, _esgotados()
    # the circuit breaker (2026-11-21): the third timeout of today marks only that model, until tomorrow
    _ch0, _esg0 = open(CHAMADAS).read(), open(ESGOTADOS).read()
    with open(CHAMADAS, "a") as f:
        f.write("".join("%s\t10:00:00\tlento/m\t600\ttimeout\tplan\n" % hoje for _ in range(2)))
        f.write("%s\t10:00:00\tlento/m\t600\ttimeout\tplan\n" % velho)
    assert timeouts_hoje("lento/m") == 2 and not _pulado("lento/m")
    _run0 = _run

    def _run(cmd, timeout, input=None, cwd=None, env=None):
        raise subprocess.TimeoutExpired(cmd, timeout)
    assert ask("p", ["lento/m"], timeout=1) == (None, None)
    assert timeouts_hoje("lento/m") == 3 and _pulado("lento/m") and not _pulado("lento/outro")
    _run = _run0
    open(CHAMADAS, "w").write(_ch0)
    open(ESGOTADOS, "w").write(_esg0)
    assert cota_do_dia("Error: 预扣费额度失败, 用户剩余额度: ¥0.000042")
    with open(ESGOTADOS, "a") as f:
        f.write("%s\tapinex\t%d\n" % (hoje, time.time() - 60))
    assert "apinex" in _esgotados()
    # sharellm: a mark of 4 h ago, of yesterday, still counts. One of 6 h ago does not
    with open(ESGOTADOS, "w") as f:
        f.write("2000-01-01\tsharellm\t%d\n" % (time.time() - 4 * 3600))
    assert _esgotados() == {"sharellm"}, _esgotados()
    with open(ESGOTADOS, "w") as f:
        f.write("%s\tsharellm\t%d\n" % (hoje, time.time() - 6 * 3600))
    assert _esgotados() == set(), _esgotados()
    # apinex: a spent balance waits for the next 00:00 UTC, a check-in answer 1 h. A line with an end of the past is out
    _t = 1794312000   # 2026-11-10 12:00 UTC
    assert _fim_da_marca("apinex", "Error: Insufficient balance. Top up", _t) == 1794355200   # 2026-11-11 00:00 UTC
    assert _fim_da_marca("apinex", "Daily check-in required to use free models", _t) == _t + 3600
    assert _fim_da_marca("sharellm", "x", _t) == _t + 5 * 3600 and _fim_da_marca("groq", "x", _t) is None
    _esgota("apinex/free/kimi-k3", "Error: Insufficient balance.")
    assert "apinex" in _esgotados()
    with open(ESGOTADOS, "w") as f:
        f.write("2000-01-01\tapinex\t1\t%d\n%s\tbeatapi\t1\t%d\n" % (time.time() + 60, hoje, time.time() - 60))
    assert _esgotados() == {"apinex"}, _esgotados()
    os.remove(ESGOTADOS)
    os.remove(CHAMADAS)
    # ask: the agent sem-tools always, a gone model skips only itself, a missing agent stops at once
    _calls = []
    def _fake(out, err, rc=1):
        return lambda cmd, timeout, input=None, cwd=None, env=None: (_calls.append(cmd) or subprocess.CompletedProcess(cmd, rc, out, err))
    _run_real = _run
    _envs = []
    _run = lambda cmd, timeout, input=None, cwd=None, env=None: (_calls.append(cmd) or _envs.append(env) or
        subprocess.CompletedProcess(cmd, 1, "", "Error: Model unavailable: groq/x" if cmd[-2] == "groq/x" else
                                    "Provider returned error"))
    assert ask("p", ["groq/x", "groq/y"]) == (None, None) and _calls[0][2:5] == ["--standalone", "--agent", "sem-tools"]
    # the config of the run: the folder of links, with no AGENTS.md, and no ~/.claude/CLAUDE.md
    assert _envs[0]["XDG_CONFIG_HOME"] == OC_CONFIG and _envs[0]["OPENCODE_DISABLE_CLAUDE_CODE"] == "1"
    assert not os.path.exists(os.path.join(OC_CONFIG, "opencode", "AGENTS.md"))
    assert os.path.exists(os.path.join(OC_CONFIG, "opencode", "opencode.json"))
    assert _pulado("groq/x") and not _pulado("groq/y") and len(_calls) == 2
    _calls.clear()
    _run = _fake("", "Error: Agent not found: \"sem-tools\"")
    assert ask("p", ["m/1", "m/2"]) == (None, None) and len(_calls) == 1
    _run = _fake("resposta", "", 0)
    assert ask("p", ["m/3"]) == ("resposta", "m/3")
    assert [l.split("\t")[4].strip() for l in open(CHAMADAS)] == ["sumido", "erro", "erro", "ok"]
    assert {l.rstrip("\n").split("\t")[5] for l in open(CHAMADAS)} == {"oc"}   # the step: the script, with no SNX_ETAPA
    _calls.clear()
    _run = _fake("", "see kafox.dev/dashboard#credits Error: voce ja usou os 1000000 tokens gratis do deepseek-freemium (uso unico por conta)", 1)
    assert ask("p", ["kafox/a"]) == (None, None) and _pulado("kafox/a") and not _pulado("kafox/b")   # one model only
    _calls.clear()
    _run = _fake("", "x", 1)
    assert ask("a\0DIFF\0b", ["m/9"]) == (None, None) and "\0" not in _calls[0][-1] and "aDIFFb" in _calls[0][-1]   # M1263
    _run = _run_real
    sys.modules["memoria_mac"] = types.SimpleNamespace(modelo=lambda m: (27, 0), MAX_B=9)
    asked = []
    ask = lambda prompt, models, timeout=300, pasta=None: (asked.append(models[0]) or "ok", models[0])
    assert online_primeiro("big", "", "u") == ("ok", FREE[0])
    assert online_primeiro("big", "", "u", skip={FREE[0]}) == ("ok", FREE[1])
    assert online_primeiro("big", "", "u", skip={FREE[0]}, primeiro=FREE[0]) == ("ok", FREE[0])
    assert online_primeiro("big", "", "u", skip=set(FREE)) == (None, None) and _ONLINE_FALHOU
    # 2026-11-23: at most MAX_ONLINE_TENTATIVAS real calls, and a quota costs no try. GO_PER with no read tools,
    # LEITURA_PER with them
    def _ask_t(prompt, models, timeout=300, pasta=None):
        asked.append((models[0], timeout))
        registra(models[0], time.time(), "cota" if len(asked) <= 2 else "timeout")
        return None, None
    ask, asked[:], _ONLINE_FALHOU = _ask_t, [], False
    assert online_primeiro("big", "", "u") == (None, None) and len(asked) == 2 + MAX_ONLINE_TENTATIVAS, asked
    assert asked[0] == (FREE[0], GO_PER) and FREE[0].startswith("opencode-go/") and GO_PER == 180, asked[0]
    asked[:], _ONLINE_FALHOU = [], False
    assert online_primeiro("big", "", "u", pasta="/x") == (None, None) and asked[0][1] == LEITURA_PER, asked[0]
    # MAX_ONLINE_TENTATIVAS 0 (externa.sh, 2026-11-23): every online model is asked
    _max, MAX_ONLINE_TENTATIVAS, asked[:], _ONLINE_FALHOU = MAX_ONLINE_TENTATIVAS, 0, [], False
    assert online_primeiro("big", "", "u") == (None, None) and len(asked) == len(FREE), (len(asked), len(FREE))
    MAX_ONLINE_TENTATIVAS = _max
    # a model of 9B or less asks no online model (2026-11-21)
    _ONLINE_FALHOU, asked[:] = False, []
    sys.modules["memoria_mac"] = types.SimpleNamespace(modelo=lambda m: (4, 0), MAX_B=9)
    assert online_primeiro("small", "", "u") == (None, None) and asked == [] and not _ONLINE_FALHOU
    sys.modules["memoria_mac"] = types.SimpleNamespace(modelo=lambda m: (27, 0), MAX_B=9)
    # em_cascata: an online answer that fails check goes to the next one, and with no memory for the local model Opus
    # answers (with claude_user)
    def _no(t):
        if t != "good":
            raise ValueError(t)
    _ONLINE_FALHOU = False
    ask = lambda prompt, models, timeout=300, pasta=None: ("good" if models[0] == FREE[1] else "bad", models[0])
    assert em_cascata("big", "s", "u", _no) == ("good", FREE[1])
    _ONLINE_FALHOU = False
    ask = lambda prompt, models, timeout=300, pasta=None: (None, None)
    sys.modules["memoria_mac"] = types.SimpleNamespace(modelo=lambda m: (27, 0), MAX_B=9, MAX_JANELAS=2,
                                                       espera=lambda m, j: False)
    ask_claude = lambda prompt, models, timeout=900, tools="", cwd=None, settings=None, dirs=(): (prompt, models[0])
    assert em_cascata("big", "s", "u", lambda t: None, claude_user="cu") == ("s\n\ncu", "claude/" + CLAUDE[0])
    # the check runs on the answer of each Claude model too
    assert em_cascata("big", "s", "u", _no, claude_user="cu") == (None, None)
    # claude_check replaces check for the answer of Claude only
    assert em_cascata("big", "s", "u", _no, claude_user="cu", claude_check=lambda t: None) == ("s\n\ncu", "claude/" + CLAUDE[0])
    # plan part A (D1): online, then local, then Sonnet, then Opus. A failed check of Sonnet asks Opus
    order = []
    ask = lambda prompt, models, timeout=300, pasta=None: (order.append(models[0]) or "bad", models[0])
    sys.modules["memoria_mac"] = types.SimpleNamespace(modelo=lambda m: (4, 0), MAX_B=9, MAX_JANELAS=2,
                                                       espera=lambda m, j: True)
    ask_claude = lambda prompt, models, timeout=900, tools="", cwd=None, settings=None, dirs=(): (
        order.append(models[0]) or ("good" if models[0] == "claude-opus-5-5" else "bad"), models[0])
    import io, json, urllib.request
    _urlopen0 = urllib.request.urlopen
    urllib.request.urlopen = lambda req, timeout=None: (order.append(json.loads(req.data)["model"]) or
                                                        io.BytesIO(b'{"message": {"content": "bad"}}'))
    assert em_cascata("small:4b", "s", "u", _no) == ("good", "claude/claude-opus-5-5")
    urllib.request.urlopen = _urlopen0
    assert order == ["small:4b"] + FREE + ["claude-sonnet-5-5", "claude-opus-5-5"], order[:2] + order[-3:]
    assert ["small:4b", "ok"] in [l.split("\t")[2:5:2] for l in open(CHAMADAS)]   # the local call is recorded
    order.clear()
    assert ask_fora("p") == ("bad", "claude/claude-sonnet-5-5") and order[-1] == "claude-sonnet-5-5"   # no check
    _ONLINE_FALHOU = False
    order.clear()
    assert em_cascata("small:4b", "s", "u", _no, so_claude=True) == ("good", "claude/claude-opus-5-5")
    assert order == ["claude-sonnet-5-5", "claude-opus-5-5"], order
    # skip goes to online_primeiro, and each call starts with _ONLINE_FALHOU reset
    ask = lambda prompt, models, timeout=300, pasta=None: ("good", models[0])
    _ONLINE_FALHOU = True
    assert em_cascata("big", "s", "u", _no, skip={FREE[0], FREE[1]}) == ("good", FREE[2])
    # settings goes to ask_claude, and ask_claude puts --settings PATH on the command line
    ask = lambda prompt, models, timeout=300, pasta=None: (None, None)
    got = {}
    ask_claude = lambda prompt, models, timeout=900, tools="", cwd=None, settings=None, dirs=(): (got.update(s=settings) or "good", models[0])
    assert em_cascata("big", "s", "u", _no, settings="/x.json") == ("good", "claude/" + CLAUDE[0]) and got["s"] == "/x.json"
    # the local body takes think, format, num_predict, keep_alive and temperature, and a 501 asks again without the
    # format, with shape in the system text
    import io, json, urllib.error, urllib.request
    sys.modules["memoria_mac"] = types.SimpleNamespace(modelo=lambda m: (27, 0), MAX_B=9, MAX_JANELAS=2,
                                                       espera=lambda m, j: True)
    _bodies, _urlopen_real = [], urllib.request.urlopen

    def _open(req, timeout=None):
        _b = json.loads(req.data)
        _bodies.append(_b)
        if "format" in _b:
            raise urllib.error.HTTPError(req.full_url, 501, "no schema", {}, None)
        return io.BytesIO(json.dumps({"message": {"content": "good"}}).encode())
    urllib.request.urlopen = _open
    assert em_cascata("big", "s", "u", _no, think="low", format={"type": "object"}, num_predict=99, keep_alive=0,
                      temperature=0.4, shape=" SH") == ("good", "big")
    urllib.request.urlopen = _urlopen_real
    assert _bodies[0]["think"] == "low" and _bodies[0]["format"] == {"type": "object"} and _bodies[0]["keep_alive"] == 0
    assert _bodies[0]["options"]["num_predict"] == 99 and _bodies[0]["options"]["temperature"] == 0.4
    assert _bodies[0]["messages"][0]["content"] == "s", _bodies[0]
    assert "format" not in _bodies[1] and _bodies[1]["messages"][0]["content"] == "s SH", _bodies[1]
    seen = []
    _run = lambda cmd, timeout, input=None, cwd=None: (seen.append(cmd) or subprocess.CompletedProcess(cmd, 0, "ok", ""))
    ask_claude = globals()["_ask_claude_real"]
    assert ask_claude("p", ["m"], settings="/s.json") == ("ok", "m") and seen[-1][-4:-2] == ["--settings", "/s.json"]
    assert ask_claude("p", ["m"]) == ("ok", "m") and "--settings" not in seen[-1]
    # a write tool in a live tree raises before a call (plan part A, item 8). The read tools and a scratch tree are OK
    _n = len(seen)
    for _t, _cwd in (("Edit", LIVE[0]), ("Read,Write", os.path.join(LIVE[1], "testes"))):
        try:
            ask_claude("p", ["m"], tools=_t, cwd=_cwd)
            raise AssertionError("no refusal of %s in %s" % (_t, _cwd))
        except ValueError:
            pass
    assert len(seen) == _n
    assert ask_claude("p", ["m"], tools="Read,Grep,Glob", cwd=LIVE[0]) == ("ok", "m")
    assert ask_claude("p", ["m"], tools="Edit", cwd=_tmp) == ("ok", "m")
    assert open(CHAMADAS).read().split("\n")[-2].split("\t")[2:5:2] == ["claude/m", "ok"], open(CHAMADAS).read()
    # plan part C, item 10: at SNX_CLAUDE_MAX claude/ calls since SNX_NOITE_INICIO, no call and CLAUDE_SEM_COTA. An old
    # line and a line of another model do not count, and with no SNX_NOITE_INICIO there is no limit
    assert claude_na_noite() == 0
    os.environ["SNX_NOITE_INICIO"] = str(int(time.time()) - 3600)
    _k = claude_na_noite()
    with open(CHAMADAS, "a") as f:
        f.write("2000-01-01\t00:00:00\tclaude/m\t1\tok\tx\n" + "%s\tgroq/x\t1\tok\tx\n" % time.strftime("%Y-%m-%d\t%H:%M:%S"))
    os.environ["SNX_CLAUDE_MAX"] = str(_k)
    _n = len(seen)
    assert _k > 0 and claude_na_noite() == _k and ask_claude("p", ["m"]) == (None, None) and len(seen) == _n
    assert CLAUDE_SEM_COTA.startswith("SNX_CLAUDE_MAX: %d" % _k), CLAUDE_SEM_COTA
    os.environ["SNX_CLAUDE_MAX"] = str(_k + 1)
    CLAUDE_SEM_COTA = ""
    assert ask_claude("p", ["m"]) == ("ok", "m") and not CLAUDE_SEM_COTA
    del os.environ["SNX_NOITE_INICIO"], os.environ["SNX_CLAUDE_MAX"]
    # a quota message of Claude Code itself: no answer, and CLAUDE_SEM_COTA
    _run = lambda cmd, timeout, input=None, cwd=None: subprocess.CompletedProcess(cmd, 1, "", "Claude AI usage limit reached|1763200000")
    assert ask_claude("p", ["m"]) == (None, None) and CLAUDE_SEM_COTA.startswith("o limite do Claude Code"), CLAUDE_SEM_COTA
    CLAUDE_SEM_COTA = ""
    _run = lambda cmd, timeout, input=None, cwd=None: (seen.append(cmd) or subprocess.CompletedProcess(cmd, 0, "ok", ""))
    # the error texts of the providers in opencode.db, 2026-10-28 to 2026-11-06
    for err in ["Free usage limit reached. Connect a provider or subscribe to OpenCode Go",
                "Rate limit exceeded: free-models-per-day. Add 10 credits to unlock 1000 free model requests per day",
                "Daily check-in required to use free models. Please visit https://apinex.bond/overview to check in.",
                "You've used today's Free usage. It resets in 46m.",
                "Insufficient credits. Your balance is $0.00.",
                "Insufficient balance or no resource package. Please recharge.",
                "The API key used for this request only spends Quest Pollen, and there isn't enough left. Please "
                "[complete a quest](<https://enter.pollinations.ai/quests>), then try again."]:
        assert cota_do_dia(err), err
        assert cota_na_resposta(err), err
    # 2026-11-19: Kafox in Portuguese, from its docs (the daily free quota and the balance)
    for err in ["Cota gratuita do dia esgotada. Ela renova à meia-noite UTC.",
                "Saldo insuficiente. Recarregue em Créditos."]:
        assert cota_do_dia(err), err
    # real answers that name a quota (2026-11-10, the approaches of M546)
    for txt in ['{"opcoes": ["Instale o plugin opencode-quota e integre ao oc.py para ler a cota antes de chamar.", '
                '"Mantenha o cota-esgotada.tsv manual: custo zero, mas a quota daily de hoje fica sem alerta."]}',
                "Use the credit balance of the provider today."]:
        assert not cota_na_resposta(txt), txt
    for err in ["Request too large for model `openai/gpt-oss-120b` on tokens per minute (TPM): Limit 8000, Requested "
                "10794. Need more tokens? Upgrade at https://console.groq.com/settings/billing",
                "Provider returned error", "google/gemma-4-31b-it:free is temporarily rate-limited upstream",
                "Rate limit exceeded", "429 Too Many Requests",
                "Model @cf/zai-org/glm-5.3 is not available on the Workers Free plan. Upgrade",
                "maximum context length is 65536 tokens, the request has 90000 tokens (quota)",
                # 2026-11-19, real texts of that day
                "This provider ran out of credit on their side. That is on us, not you: retry and the request goes "
                "to another provider.",
                "Todos os modelos grátis estão no limite agora. Tente de novo em 45s ou use um modelo pago.",
                "O modelo grátis está temporariamente indisponível por limite do provedor. Tente novamente em 30 "
                "segundos.",
                "Limite de requisições por minuto da chave ou cota gratuita do dia esgotada.",
                "Free models are busy right now. Paid models are not affected."]:
        assert not cota_do_dia(err), err
    # remoto: claude and every provider of FREE, and no local Ollama model
    assert remoto("claude/claude-opus-5-5") and remoto("groq/openai/gpt-oss-120b") and remoto("vireonix/auto")
    assert not remoto("qwen3.8:27b") and not remoto("huihui_ai/qwen3.5-abliterated:4B") and not remoto("hf.co/x/y:Q4")
    # --ask-claude: the prompt on stdin, the answer on stdout, the read tools and --settings, Sonnet first. A write tool
    # stops before a call
    _bin = os.path.join(_tmp, "bin")
    os.makedirs(_bin)
    with open(os.path.join(_bin, "claude"), "w") as f:
        f.write('#!/bin/sh\ncat > /dev/null; echo "$@" >> %s/args; echo resposta\n' % _tmp)
    os.chmod(os.path.join(_bin, "claude"), 0o755)
    _env = dict(os.environ, PATH=_bin + os.pathsep + os.environ["PATH"], SNX_OC_CHAMADAS=os.path.join(_tmp, "ch2.tsv"),
                SNX_CLAUDE="1")
    _r = subprocess.run([sys.executable, "-I", __file__, "--ask-claude", "--tools", "Read,Grep,Glob", "--cwd", _tmp],
                        input="p", capture_output=True, text=True, env=_env)
    _args = open(os.path.join(_tmp, "args")).read()
    assert _r.returncode == 0 and _r.stdout == "resposta\n", _r
    assert "--tools Read,Grep,Glob" in _args and "--settings" in _args and _args.split()[-1] == CLAUDE[0], _args
    _r = subprocess.run([sys.executable, "-I", __file__, "--ask-claude", "--tools", "Read,Edit"], input="p",
                        capture_output=True, text=True, env=_env)
    assert _r.returncode == 1 and open(os.path.join(_tmp, "args")).read() == _args, _r
    print("self-test OK")

# oc.py --ask-claude [--tools T] [--cwd TREE] (plan part A, item 9): the prompt on stdin, the answer of Sonnet, then Opus
# (CLAUDE) on stdout, with the secret places closed (seguro.settings()). For the shell scripts that called claude -p
# (rebase_alvo of base_main.sh). Never a write tool: the script writes the file. Exit 1 with no answer
if __name__ == "__main__" and sys.argv[1:2] == ["--ask-claude"]:
    _a = dict(zip(sys.argv[2::2], sys.argv[3::2]))
    _tools = _a.get("--tools", "")
    if EDIT_TOOLS & set(_tools.split(",")):
        sys.exit("oc.py --ask-claude: no write tool (%s)" % _tools)
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import seguro
    _text, _ = ask_claude(sys.stdin.read(), CLAUDE, tools=_tools, cwd=_a.get("--cwd"), settings=seguro.settings())
    if not _text:
        sys.exit(1)
    print(_text)
