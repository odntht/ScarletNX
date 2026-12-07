#!/usr/bin/env python3
# oc.py: one question to a free model of opencode, for review_patch.py and write_probe.py.
# ask(prompt, models) -> (text, model), or (None, None) when no model answered.
# - The agent "sem-tools" of ~/.config/opencode/opencode.json (permission "*": deny), in an empty folder. On
#   2026-11-07 the default agent read ~/.config/opencode from the empty folder (the read tool), so a rule in the
#   prompt is no sandbox. With opencode 2.2.6 and `opencode reload` the custom agent loads (on 2026-10-30 it did not).
#   With no tools, the request is ~8k tokens smaller (11k to 2.4k for a short prompt), so groq's 8000 TPM fits.
#   SNX_OC_AGENT picks another agent.
# - An empty folder is the working folder: the agent must not read the repository or the lab.
# - Each call goes to oc-chamadas.tsv (date, time, model, seconds, result, step). ordena() puts last the models that
#   failed most of their recent calls.
# - "@name" in a prompt makes opencode look for a file of that name. On 2026-10-30 "@stub" of a .swipc file made it
#   search the disk, and the run hung. The full-width sign reads the same to the model.
# What a caller sends leaves the machine. Never put a game file in a prompt (keys, dumps, extracted files). Game log lines and disassembly go to the
# opencode models as they are (Fernando, 2026-11-04: the steps and the fallback need them). SNX_FILTRA_JOGO=1 removes
# them with sem_jogo().
import contextlib, fcntl, os, re, shutil, signal, subprocess, sys, tempfile, threading, time
try:
    import oc_andamento
except ImportError:   # a copy of oc.py alone (a test, a worktree): no progress log
    class oc_andamento:
        inicio = staticmethod(lambda *a: None)
        fim = staticmethod(lambda *a: None)

FREE = ["opencode/deepseek-v4.1-flash-free", "opencode/nemotron-3.5-lightning-free"]
# 2026-11-06: the other free models of opencode in "opencode models" that day. They share the free limit of opencode
FREE += ["opencode/big-pickle", "opencode/mimo-v2.6-flash-free", "opencode/nemotron-3.5-super-vl-free",
         "opencode/flint-40b-free", "opencode/iceman-free"]
# the free models of OpenRouter (an account of Fernando, 2026-10-30): when the opencode free limit is reached
# ("Free usage limit reached"), and level 3 of the generator ladder. About 50 requests a day with no credits
# 2026-11-06: each ":free" model in "opencode models" that day, best first (the ClawLabs ranking). inkling:free is gone.
# The two Gemma 4 models are last: that day both gave "Provider returned error", and the other 10 answered
OPENROUTER = ["openrouter/nvidia/nemotron-3-ultra-550b-a55b:free", "openrouter/nvidia/nemotron-3.5-super-vl:free",
              "openrouter/nvidia/nemotron-3.5-lightning:free", "openrouter/nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
              "openrouter/openrouter/free", "openrouter/google/gemma-4-26b-a4b-it:free",
              "openrouter/google/gemma-4-31b-it:free"]
# more free providers that Fernando added to opencode (2026-10-30). The test of that night ("(int32_t)(uint32_t)0xFFFFFFFF"):
# apinex and moonmath-zro answered. anyrouter, nvidia-build, tokenharbor, beatapi and the DeepSeek key gave no answer
APINEX = ["apinex/free/kimi-k3", "apinex/free/qwen-3.8-max", "apinex/free/gpt-6-luna", "apinex/free/glm-5.3",
          "apinex/free/deepseek-v4.1-flash", "apinex/free/minimax-m3.1-flash", "apinex/free/glm-5.3-flash",
          # 2026-11-05: 4 more free models of apinex, which answered after the daily check-in
          "apinex/free/gemini-3.8-flash", "apinex/free/hy4", "apinex/free/muse-spark-1.3", "apinex/free/mimo-v2.6-flash",
          "moonmath-zro/deepseek-v4.1-flash"]
# 2026-10-31: the ones of the next providers that answered (kilo-free, ovh-free, google). The others lacked a key or a
# free quota
MAIS = ["kilo-free/kilo-auto/free", "ovh-free/Qwen3.5-397B-A17B", "ovh-free/gpt-oss-120b",
        "kilo-free/nvidia/nemotron-3-ultra-550b-a55b:free"]
# 2026-11-05: the ones that answered a short probe that day (testar-provedores-opencode.py). The others had no key
# file, no free plan, no balance, or the model was gone
MAIS2 = ["groq/openai/gpt-oss-120b", "groq/qwen/qwen3.8-27b", "tokenharbor/deepseek-v4.1-flash:free",
         "tokenharbor/mimo-v2.6-flash:free", "beatapi/deepseek-v4.1-flash-free",
         "requesty-free/nvidia/nemotron-3-ultra-550b-a55b", "requesty-free/google/gemma-4-31b-it",
         "inception/mercury-3", "ovh-free/Qwen3.8-27B",
         "kilo-free/nvidia/nemotron-3.5-super-vl:free"]
# 2026-11-06: Pollinations with a key (enter.pollinations.ai, "Quest pollen only"). These 5 answered a short probe
POLLINATIONS = ["pollinations/moonshotai/kimi-k3", "pollinations/z-ai/glm-5.3", "pollinations/deepseek/deepseek-v4.1-flash",
                "pollinations/community/YoannDev90/nvidia-mistral-large-4-1t-a52b:free", "pollinations/openai/gpt-oss-20b"]
# 2026-11-07: AIHubMix (aihubmix.com), free models with no top-up. 5 RPM, 100 to 500 requests a day for each model.
# These 5 answered a short probe. kimi-for-coding-free refuses an account with no top-up
AIHUBMIX = ["aihubmix/coding-glm-5.3-free", "aihubmix/coding-kimi-k3-free", "aihubmix/coding-minimax-m3-free",
            "aihubmix/coding-glm-5.3-flash-free", "aihubmix/nemotron-3-ultra-550b-a55b-free"]
# 2026-11-07: ShareLLM (an unofficial relay), on its "Free" route. These 4 answered a short probe. Its free bonus is
# only $0.015 each 5 hours (about 300 short calls), so it comes last
SHARELLM = ["sharellm/kimi-k3", "sharellm/deepseek-v4.1-flash-1017", "sharellm/step-5", "sharellm/Ling-3.1-flash"]
# 2026-11-16: OrcaRouter (orcarouter.ai), a gateway with a few $0 models. The free models need a GitHub account linked
# in its profile. That day hy4-preview answered the C probe in about 20 s (about 900 reasoning tokens). The other free
# models (orcarouter/free, deepseek v4 and v4.1 flash, glm-5.3-flash, hy3) gave "Free model capacity is limited" 3 times
ORCAROUTER = ["orcarouter/tencent/hy4-preview-free"]
# 2026-11-17: AgentRouter (agentrouter.org, a community relay), through opencode only: the API refuses an unknown
# client. Claude and GPT come in daily batches (02:00 and 11:00 UTC), then "402 Budget pool quota has been exhausted".
# gpt-5.6-sol and gpt-6.1-sol answered the C probe. gpt-6.1-sol takes only the Responses API (the provider
# agentrouter-resp, @ai-sdk/openai). /api/pricing is the true list of names and groups: gpt-6-astra is only in the
# svip and test groups, and deepseek-v4-flash and glm-5.3 of its guide were not there that day
AGENTROUTER = []
# 2026-11-17: Coarena (coarena.ai), $1 a day and 10 requests a minute on the free plan, with only these 3 models. They
# answered the C probe. It keeps and licenses the prompts, so it gets only sem_jogo() (SEM_JOGO_SEMPRE), and comes late
COARENA = ["coarena/gpt-6-luna", "coarena/gemini-3-8-flash", "coarena/deepseek-v4-1-flash-1017"]
# 2026-11-19: Kafox (kafox.dev, a gateway in BRL), 5M free tokens a day for each account, 60 requests a minute. Its
# free models resell free tiers of OpenRouter, Groq and Cohere, with a quota of their own. Cloudflare refuses the
# Python-urllib User-Agent (error 1010). 15 of 23 answered the C probe over HTTP. Through opencode (agent sem-tools)
# these 6 answered "ok". gpt-oss-120b and qwen3.8-27b (Groq upstream) gave "temporariamente indisponivel" 5 times
# with the long prompt of opencode. kafox-free picks a free model and changes route by itself, so it comes last
KAFOX = ["kafox/nvidia/nemotron-3.5-super-vl-120b-a12b (free)", "kafox/deepseek-freemium (free)",
         "kafox/glm-4.5-flash (free)", "kafox/nvidia/nemotron-3.5-lightning-30b-a3b (free)",
         "kafox/openai/gpt-oss-20b (free)", "kafox/kafox-free"]
# 2026-11-19: the free providers of the GambiarraAPI list (gambiarraapi.cloud/apis) that answered the C probe that
# day, and then "ok" through opencode (agent sem-tools). BazaarLink: 5 ":free" models. NightRouter: only
# glm-5.3-flash-free (the others ask for a plan). UnoRouter: 154 ":free" models, but most give "consent_required"
# until Fernando agrees on unorouter.com/consents (he did, 2026-11-19), and qwen3.5-plus has 50 calls a day. Its free
# tier allows 1 to 5 calls a minute for each model (429 with Retry-After 60). These 4 answered
GAMBIARRA = ["bazaarlink/qwen/qwen3.7-flash:free", "bazaarlink/deepseek-v4-flash-0731free",
             "bazaarlink/stealth/glyph-cluster:free", "bazaarlink/nemotron-3.5-lightning-free",
             "bazaarlink/auto:free"]
# 2026-11-19: from the free-LLM catalogs (nejib1/Free-LLM, freellm.site and others). All answered the C probe and then
# "ok" through opencode. Regolo is a trial of 30 days from 2026-11-19 (1M tokens a day). IteraCompute gives Qwen3.8 27B
# free until 2026-11-24 00:00 PT. After those dates they refuse for balance, and the quota mark skips them.
# LLMTR has a daily allowance for each model; qwen3.8-27b-free and nemotron-3.5-super-vl-free said "Free models are
# busy" through opencode that day. MegaNova (wrong answers or "upgrade") and LLM.kiwi ("Pro or VIP key") are not here
CATALOGOS = ["llmtr/qwen/qwen3.8-27b-free",
             "llmtr/nvidia/nemotron-3.5-super-vl-free"]
# 2026-11-19: Cohere models only. xkiro gives 30M tokens after a Telegram check and 500k a day. The Cohere trial key
# has 1000 calls a month, so it comes after xkiro. ZhangYu, Vyce and bike4mind are not here: ZhangYu had no quota,
# Vyce asks for a Discord or Google check, and bike4mind has no /chat/completions route
# 2026-11-21 (Fernando): no direct cohere/ models. The trial key gave "upgrade to a Production key" at each call
COHERE = ["xkiro/cohere/command-a-plus", "xkiro/cohere/command-a", "xkiro/cohere/north-mini-code"]
# 2026-11-19: Vyce (vyceai.com, marked "super unstable" by GambiarraAPI), after a Discord or Google check. "wave" answered
# the C probe and "ok" through opencode. glm-5.3-flash, gpt-oss-120b and nemotron-3.5-super-vl gave 503 that day
VYCE = []
# 2026-11-21: from the awesome-freellm-apis list. Both answered a tool call over HTTP and "ok" through opencode (agent
# sem-tools). Agnes: only the flash models (the pro ones say "Insufficient user quota"), about 1 s each. Aion Labs has a
# daily token limit ("Daily token limit exceeded" on aion-3.5 once that day), and Cloudflare refuses the Python-urllib
# User-Agent (error 1010). AIMLAPI is not here: its 4 free models said "run out of funds"
AGNES_AION = ["agnes/agnes-3.0-flash", "agnes/agnes-2.5-flash", "aionlabs/aion-labs/aion-3.5",
              "aionlabs/aion-labs/aion-3.5-mini", "aionlabs/aion-labs/aion-3.0"]
# 2026-11-07: Vireonix, with no key (20M input and 200k output tokens each hour for each IP). It answered "Say hi",
# but gave a fast 502 ("temporarily unavailable") to the C probe 6 times that day. A 502 costs less than 1 s, so it is last
VIREONIX = ["vireonix/auto"]
# 2026-11-21: OpenCode Go (US$ 10 a month, Fernando subscribed that day). Monthly allowance for each model, with 20% in
# 5 h and 50% in a week: GLM-5.3 $500, DeepSeek V4.1 Flash $100, Kimi K3.1 Pro $15 (about 147 requests in 5 h). All 9
# answered "ok" through opencode (agent sem-tools), and 8 stay here. The DeepSeek models need the region Global in the console. Retention
# is 0 days for GLM, Kimi and DeepSeek. ordena() keeps these before all the free models (Fernando: Go first, then free)
GO = ["opencode-go/glm-5.3", "opencode-go/deepseek-v4.1-flash", "opencode-go/deepseek-v4-pro", "opencode-go/qwen4-max",
      "opencode-go/kimi-k3.1-pro", "opencode-go/minimax-m3", "opencode-go/gemini-4-argon",
      "opencode-go/glm-5.3-flash"]   # no claude-haiku-5-5: no Claude model at all (Fernando, 2026-11-21)
# apinex back in FREE (Fernando, 2026-12-05): he adds tokens when they run out. A spent balance pauses it for 24 h
# (_fim_da_marca), so the cascade skips it until then
# M1268 (2026-11-23): the 6 providers of opencode.json that oc.py never used, each model with the short test (only the
# word "ok"). cloudflare-workers-ai: 10 of 17 answered in 8 to 19 s (the Workers Free plan: 10000 neurons a day). The
# other 7 need a paid plan, a model agreement or another body. huggingface (91 models) gave HTTP 401, ollama-cloud-free
# "Unauthorized", gonka "Missing API key", cerebras "Wrong API Key" and nous "Payment required": their keys in
# opencode.json do not work today. Fernando changes the keys, then a new test can add them
CLOUDFLARE = ["cloudflare-workers-ai/@cf/ibm-granite/granite-4.0-h-micro",
              "cloudflare-workers-ai/@cf/google/gemma-4-26b-a4b-it",
              "cloudflare-workers-ai/@cf/meta/llama-3.3-70b-instruct-fp8-fast",
              "cloudflare-workers-ai/@cf/zai-org/glm-4.7-flash",
              "cloudflare-workers-ai/@cf/mistralai/mistral-small-3.1-24b-instruct",
              "cloudflare-workers-ai/@cf/meta/llama-4-scout-17b-16e-instruct",
              "cloudflare-workers-ai/@cf/openai/gpt-oss-120b",
              "cloudflare-workers-ai/@cf/qwen/qwen2.5-coder-32b-instruct",
              "cloudflare-workers-ai/@cf/openai/gpt-oss-20b",
              "cloudflare-workers-ai/@cf/qwen/qwen3.8-27b"]
# 2026-12-04: removed 29 models that a live test (the word "ok") showed dead: Regolo (HTTP 403), IteraCompute
# (access denied), the LLMTR creekside models (retired 2026-11-24), UnoRouter, AnyRouter, AgentRouter, Vyce, and the
# models that opencode, OpenRouter, Google, Routeway, MoonMath and NightRouter no longer have. A quota or a timeout stays.
FREE = GO + FREE + MAIS + MAIS2 + KAFOX + GAMBIARRA + CATALOGOS + OPENROUTER + POLLINATIONS + AIHUBMIX + ORCAROUTER + AGENTROUTER + SHARELLM + COARENA + VYCE + COHERE + AGNES_AION + VIREONIX + APINEX + CLOUDFLARE

# Discovered models from opencode-models-discovery plugin (M548). Fernando installs the plugin manually in
# ~/.config/opencode, runs its discovery test, and places the resulting file here. The file has one model per line.
# SNX_OC_DESCOBERTA: path to the discovered models file (default: descoberta-modelos.txt in this folder).
# Models from this file go to the front of FREE so they are tried first.
DESCOBERTA = os.environ.get("SNX_OC_DESCOBERTA") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "descoberta-modelos.txt")
_DESCOBERTA_MODELS = []
try:
    for _line in open(DESCOBERTA, encoding="utf-8"):
        _m = _line.strip()
        if _m and not _m.startswith("#"):
            _DESCOBERTA_MODELS.append(_m)
except OSError:
    pass
if _DESCOBERTA_MODELS:
    FREE = _DESCOBERTA_MODELS + FREE
# the prefixes (the text before the first "/") of the online models: Claude Code and each provider of FREE. A local
# Ollama model ("qwen3.8:27b", "huihui_ai/...", "hf.co/...") has none of them
REMOTOS = {"claude", "agy"} | {m.split("/", 1)[0] for m in FREE}
# Also include providers from discovered models (they may have new prefixes)
for _m in _DESCOBERTA_MODELS:
    if "/" in _m:
        REMOTOS.add(_m.split("/", 1)[0])
# Step budget (in seconds) for each pipeline stage
STEP_BUDGET = 600
# Per-request timeout for online calls (Fernando, 2026-11-13: M664 budget constants)
ONLINE_BUDGET_PER = 180
ONLINE_PRIMEIRO_PER = 120
# the OpenCode Go models with no read tools (Fernando, 2026-11-21: 600 s, after 8 of 9 gave a timeout at 120 s in
# aplica_melhoria with the read tools). 2026-11-23: 180 s, and LEITURA_PER with the read tools, as the free models
GO_PER = 180
# the free models with the read tools (pasta: the patch and the review), 2026-11-23: they read files for minutes
LEITURA_PER = 300
# Per-request timeout (in seconds) of a local Ollama call (critic.py:123,241 use 600 today)
OLLAMA_TIMEOUT = 600
# The memory wait window (in seconds) and the windows that a caller with a fallback waits (memoria_mac.py:18,21 use
# 300 and 2 today)
MEMORIA_JANELA = 300
MEMORIA_MAX_JANELAS = 2
# A step that takes more seconds than this gets a slow-step warning (etapas/analista-plano.sh:152 uses 120 today)
PASSO_LENTO_AVISO = 120
# Per-request timeout (in seconds) of the online call of the tester (write_test.py used 900 before)
TESTADOR_ONLINE_TIMEOUT = 900
# Per-request timeout (in seconds) of the local Ollama reviewer (validate_step.py ask_local used 900 before)
REVISOR_LOCAL_TIMEOUT = 900
# Per-request timeout (in seconds) of the last Opus reviewer of an issue patch (review_patch.py used 1800 before)
REVISAO_OPUS_TIMEOUT = 1800
# The budget constants of the generator (in seconds), with one accessor for each (M663 to M666): the time limit of a
# generator in gen_patch.py, and the per-request timeout of its Opus and local calls
ORCAMENTO_GERADOR = 900
ORCAMENTO_OPUS = 1800


def orcamento_gerador():
    v = os.environ.get("SNX_GERADOR_LIMITE")
    if v:
        try:
            return int(v)
        except ValueError:
            pass
    return ORCAMENTO_GERADOR


def orcamento_opus():
    return ORCAMENTO_OPUS


def remoto(model):
    """True when model goes to Claude Code or to opencode (oc.chat), not to Ollama."""
    return str(model).split("/", 1)[0] in REMOTOS


# A provider that refused for its quota today (Fernando, 2026-11-05): the free limit of the day, a check-in on its site,
# no credits. ask() skips it until the next day, so that the next provider answers at once. The file has one line for
# each provider: the date and the provider. Delete the file to try them all again.
# SNX_OC_ESGOTADOS: another file (melhorias-paralelo.sh: the workers in their worktrees share the file of the main tree)
ESGOTADOS = os.environ.get("SNX_OC_ESGOTADOS") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "cota-esgotada.tsv")
# Only a limit of the day marks the provider. On 2026-11-05 and 11-06 the old pattern ("limit", "429") marked groq for
# a 413 of its tokens per minute, kilo-free for one 429 in 116 calls, and requesty-free for a 429 of one upstream model
COTA = re.compile(r"free usage|per.?day|daily|today|quota|credit|balance|insufficient|recharge|top.?up|check.?in|"
                  r"sign.?in|payment|billing|isn.?t enough left|complete a quest|quest pollen|"
                  # 2026-11-10: sharellm says "no balance" in Chinese (the pre-charge of the quota failed)
                  r"额度|"
                  # 2026-11-19: Kafox answers in Portuguese (its docs: "cota gratuita do dia esgotada", 429 until
                  # midnight UTC, and "Saldo insuficiente. Recarregue")
                  r"cota (gratuita )?(do dia|di[aá]ria)|saldo insuficiente|recarregue|meia-noite|"
                  # 2026-11-23: "OpenCode Go weekly usage limit reached". Not a quota, so each review tried the 4 Go
                  # models first, used its 4 tries on them, and no reviewer of another provider ran
                  r"weekly usage limit", re.I)
# a limit for a minute, for one request or for one model: the next model answers, and the provider stays in the list
PASSAGEIRO = re.compile(r"per minute|\(I?TPM\)|request too large|upstream|temporarily|retry shortly|"
                        r"not available on the .*plan|"
                        # 2026-11-19: UnoRouter "This provider ran out of credit on their side. That is on us" (one
                        # upstream of one model). Kafox in Portuguese: "temporariamente indisponível", "no limite agora.
                        # Tente de novo em 45s", and its limits of requests "por minuto" and "por hora"
                        r"on their side|that is on us|temporariamente|no limite agora|tente (de )?novo em \d|"
                        r"por minuto|por hora", re.I)


SO_DO_MODELO = re.compile(r"uso unico|uso único|one.?time|does not reset|this account's free allowance for", re.I)


def cota_do_dia(err):
    return bool(COTA.search(err)) and not PASSAGEIRO.search(err) and not LONGO.search(err)
# an answer with rc 0 is the quota message of its provider only with a phrase of such a message. The single words of
# COTA ("quota", "today", "credit") also come in a real answer: on 2026-11-10 the approaches of M546 (the plugin
# opencode-quota) marked inception, groq and vireonix as with no quota for the day
COTA_RESPOSTA = re.compile(r"free usage|free-models-per-day|check.?in required|insufficient (credits|balance)|"
                           r"no resource package|quest pollen|isn.?t enough left|额度|"
                           r"prevent abuse of free resources|not been recharged", re.I)


def cota_na_resposta(text):
    return len(text) < 800 and bool(COTA_RESPOSTA.search(text)) and cota_do_dia(text)
# a prompt too long for one model is not the quota of its provider: the next model of the same provider can take it
LONGO = re.compile(r"context|too long|max(imum)?[ _]?tokens|token limit", re.I)
assert cota_do_dia("Error: OpenCode Go weekly usage limit reached. Switch to a free model, or turn on Extra Usage")


# a provider whose quota comes back in a window shorter than the day: its mark lasts RECARGA[provider] seconds, also
# across midnight. apinex refuses with "Insufficient balance" until the daily check-in on its site, and the first call
# of the day comes at 00:00, before it (2026-11-10: 1 call a day, at 00:00, on 6 days in a row). sharellm has a window
# of 5 h and one of a week (its dashboard, 2026-11-10). A mark of 5 h covers the window of 5 h. When the weekly window
# is the one that is out, each new try after 5 h is 4 short calls, and the provider gets the mark again
RECARGA = {"apinex": 3600, "sharellm": 5 * 3600}


def _esgotados():
    """The providers and models to skip now: a line "date<TAB>name[<TAB>epoch]" of today, and for a RECARGA provider a
    line of the last RECARGA[provider] seconds, of any date."""
    hoje, agora, out = time.strftime("%Y-%m-%d"), time.time(), set()
    try:
        for line in open(ESGOTADOS, encoding="utf-8"):
            c = line.rstrip("\n").split("\t")
            if len(c) < 2:
                continue
            if len(c) > 3:   # a line with its own end: skip until that epoch
                if agora < float(c[3]):
                    out.add(c[1])
                continue
            janela = RECARGA.get(c[1].split("/", 1)[0])
            if janela is None:
                if c[0] == hoje:
                    out.add(c[1])
            elif agora - float(c[2] if len(c) > 2 else 0) <= janela:
                out.add(c[1])
    except (OSError, ValueError):
        return out
    return out


