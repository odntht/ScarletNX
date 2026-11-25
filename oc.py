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

FREE = ["opencode/glm-5.3-flash-free", "opencode/deepseek-v4.1-flash-free", "opencode/nemotron-3.5-lightning-free"]
# 2026-11-06: the other free models of opencode in "opencode models" that day. They share the free limit of opencode
FREE += ["opencode/big-pickle", "opencode/mimo-v2.6-flash-free", "opencode/nemotron-3.5-super-vl-free",
         "opencode/flint-40b-free", "opencode/beam-free", "opencode/crouton-alpha-free", "opencode/iceman-free"]
# the free models of OpenRouter (an account of Fernando, 2026-10-30): when the opencode free limit is reached
# ("Free usage limit reached"), and level 3 of the generator ladder. About 50 requests a day with no credits
# 2026-11-06: each ":free" model in "opencode models" that day, best first (the ClawLabs ranking). inkling:free is gone.
# The two Gemma 4 models are last: that day both gave "Provider returned error", and the other 10 answered
OPENROUTER = ["openrouter/nvidia/nemotron-3-ultra-550b-a55b:free", "openrouter/cohere/north-mini-code:free",
              "openrouter/xingchen-agi/xing4.0-29b-a4b:free", "openrouter/recursive/flint-v1.0:free",
              "openrouter/nvidia/nemotron-3.5-super-vl:free", "openrouter/nvidia/nemotron-3.5-lightning:free",
              "openrouter/nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free", "openrouter/liquid/lfm-2.5-2.6b:free",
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
MAIS = ["kilo-free/kilo-auto/free", "ovh-free/Qwen3.5-397B-A17B", "ovh-free/gpt-oss-120b", "google/gemini-3.5-flash",
        "kilo-free/nvidia/nemotron-3-ultra-550b-a55b:free"]
# 2026-11-05: the ones that answered a short probe that day (testar-provedores-opencode.py). The others had no key
# file, no free plan, no balance, or the model was gone
MAIS2 = ["groq/openai/gpt-oss-120b", "groq/qwen/qwen3.8-27b", "tokenharbor/deepseek-v4.1-flash:free",
         "tokenharbor/mimo-v2.6-flash:free", "beatapi/deepseek-v4.1-flash-free",
         "anyrouter/nvidia/nemotron-3-ultra-550b-a55b", "anyrouter/minimax/minimax-m3.1-flash",
         "requesty-free/nvidia/nemotron-3-ultra-550b-a55b", "requesty-free/google/gemma-4-31b-it",
         "routeway/minimax-m3.1-flash:free", "inception/mercury-3", "ovh-free/Qwen3.8-27B",
         "kilo-free/nvidia/nemotron-3.5-super-vl:free", "moonmath-zro/glm-5.3-flash"]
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
AGENTROUTER = ["agentrouter-resp/gpt-6.1-sol", "agentrouter/gpt-5.6-sol"]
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
             "nightrouter/glm-5.3-flash-free", "unorouter/deepseek-v4.1-flash-1017:free", "unorouter/qwen3.8-27b:free",
             "unorouter/gpt-oss-120b:free", "unorouter/gemini-3.6-flash:free",
             "bazaarlink/auto:free"]
# 2026-11-19: from the free-LLM catalogs (nejib1/Free-LLM, freellm.site and others). All answered the C probe and then
# "ok" through opencode. Regolo is a trial of 30 days from 2026-11-19 (1M tokens a day). IteraCompute gives Qwen3.8 27B
# free until 2026-11-24 00:00 PT. After those dates they refuse for balance, and the quota mark skips them.
# LLMTR has a daily allowance for each model; qwen3.8-27b-free and nemotron-3.5-super-vl-free said "Free models are
# busy" through opencode that day. MegaNova (wrong answers or "upgrade") and LLM.kiwi ("Pro or VIP key") are not here
CATALOGOS = ["regolo/deepseek-v4.1-flash", "regolo/glm5.2", "regolo/gpt-oss-120b", "regolo/qwen3.8-27b",
             "regolo/mistral-small-4-119b", "regolo/gemma4-31b", "iteracompute/qwen/qwen3.8-27b",
             "llmtr/creekside/qwen3.8-27b-creekside-free", "llmtr/creekside/qwen3.6-35b-a3b-creekside-free",
             "llmtr/qwen/qwen3.8-27b-free",
             "llmtr/nvidia/nemotron-3.5-super-vl-free"]
# 2026-11-19: Cohere models only. xkiro gives 30M tokens after a Telegram check and 500k a day. The Cohere trial key
# has 1000 calls a month, so it comes after xkiro. ZhangYu, Vyce and bike4mind are not here: ZhangYu had no quota,
# Vyce asks for a Discord or Google check, and bike4mind has no /chat/completions route
# 2026-11-21 (Fernando): no direct cohere/ models. The trial key gave "upgrade to a Production key" at each call
COHERE = ["xkiro/cohere/command-a-plus", "xkiro/cohere/command-a", "xkiro/cohere/north-mini-code"]
# 2026-11-19: Vyce (vyceai.com, marked "super unstable" by GambiarraAPI), after a Discord or Google check. "wave" answered
# the C probe and "ok" through opencode. glm-5.3-flash, gpt-oss-120b and nemotron-3.5-super-vl gave 503 that day
VYCE = ["vyce/wave"]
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
# apinex is out (Fernando, 2026-11-23): its free models now need a subscription or a top-up of US$ 5, and he will not
# pay. APINEX stays for the tests of its marks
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
FREE = GO + FREE + MAIS + MAIS2 + KAFOX + GAMBIARRA + CATALOGOS + OPENROUTER + POLLINATIONS + AIHUBMIX + ORCAROUTER + AGENTROUTER + SHARELLM + COARENA + VYCE + COHERE + AGNES_AION + VIREONIX + CLOUDFLARE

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


def _fim_da_marca(alvo, err, agora):
    """The epoch at which the mark of alvo ends, or None for the end of the local day. apinex (Fernando, 2026-11-10):
    its 20M tokens come back at 00:00 UTC, after a new check-in on its site. So a spent balance waits for the next
    00:00 UTC, and an answer that asks for the check-in waits 1 h (the check-in can come at any hour of the day)."""
    prov = alvo.split("/", 1)[0]
    if prov == "apinex":
        if re.search(r"check.?in", err, re.I):
            return agora + 3600
        return (int(agora) // 86400 + 1) * 86400   # the next 00:00 UTC
    return agora + RECARGA[prov] if prov in RECARGA else None


def _esgota(model, err, so_modelo=False, motivo=None):
    """Skip the provider of model until _fim_da_marca. so_modelo: skip only that model, until tomorrow (it is gone from
    the provider, or it gave TIMEOUTS_DIA timeouts today). motivo: the word of the message."""
    alvo = model if so_modelo else model.split("/", 1)[0]
    agora = time.time()
    fim = None if so_modelo else _fim_da_marca(alvo, err, agora)
    quando = "ate %s" % time.strftime("%d/%m %H:%M", time.localtime(fim)) if fim else "ate amanha"
    print("# %s: %s, pulado %s (%s)" % (alvo, motivo or ("sumiu" if so_modelo else "sem cota"), quando, err[-120:]),
          file=sys.stderr)
    with open(ESGOTADOS, "a", encoding="utf-8") as f:
        f.write("%s\t%s\t%d%s\n" % (time.strftime("%Y-%m-%d"), alvo, agora, "\t%d" % fim if fim else ""))


def _pulado(model):
    s = _esgotados()
    return model in s or model.split("/", 1)[0] in s


def nenhum_com_cota(esgotados=None):
    """M1265: the reason when the pass can stop, else "". Every online provider is marked as out of quota (the real
    message of its provider, see _esgota) and Claude is off, so each call of the rest of the pass ends in the local model
    or in nothing. 2026-11-21: a pass of 9 h with ~45 providers out kept trying, and the rule of 10 failures never fired."""
    s = _esgotados() if esgotados is None else esgotados
    if not SEM_CLAUDE:
        return ""
    falta = sorted(p for p in REMOTOS - {"claude", "agy"} if p not in s)
    if falta:
        return ""
    if "agy" in REMOTOS and "agy" not in s:   # agy is out too when it is off (SNX_AGY=0) or at its cap of the day
        import agy
        if not agy.disponivel(sys.modules[__name__]):
            return ""
    return "nenhum modelo com cota (os %d provedores online estao pulados), tentar amanha ou ligar SNX_CLAUDE=1" % (
        len(REMOTOS) - 1)


# a model that the provider no longer has (opencode 2.2.6: "Error: Model unavailable: groq/x"). It fails at once, but
# FREE is fixed in this file, so the mark stops the extra call for the rest of the day
SUMIDO = re.compile(r"Model unavailable: |model[^.]{0,40}not (found|exist)|no such model|unknown model", re.I)

# SNX_OC_CHAMADAS: another file (testa-pipeline.sh, so that its fake opencode calls stay out of the real one)
CHAMADAS = os.environ.get("SNX_OC_CHAMADAS") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "oc-chamadas.tsv")


# the step of a call, the sixth column (the automatic-session plan, part A, 2026-11-15: the record shows the order of
# the models for each step). SNX_ETAPA names it, else the script that runs. Not SNX_PASSO: gen_patch.py reads that one
# as the file of a feature step
def etapa():
    return os.environ.get("SNX_ETAPA") or os.path.basename(sys.argv[0] if sys.argv and sys.argv[0] else "").replace(".py", "") or "?"


# the circuit breaker (Fernando, 2026-11-21): a model with TIMEOUTS_DIA timeouts today is skipped until tomorrow. On
# 2026-11-21 the record had 2966 timeouts in 14281 calls, and each timeout costs the whole timeout of the step
TIMEOUTS_DIA = int(os.environ.get("SNX_OC_TIMEOUTS_DIA") or 3)
# 2026-11-23: online_primeiro asks at most this many online models, then the local model answers. On 11-23 one entry
# waited more than 1 h while the cascade went from model to model. Only a real call counts (TENTATIVA): a model that
# _pulado, the groq TPM check, a quota or a model that is gone skips at once costs no time
MAX_ONLINE_TENTATIVAS = int(os.environ.get("SNX_OC_MAX_TENTATIVAS") or 4)
TENTATIVA = ("ok", "timeout", "timeout-leitura", "erro")
_TENTATIVAS = [0]   # the real calls of this process (registra)


def timeouts_provedor_hoje(prov):
    """The set of models of provider prov that gave a timeout today in CHAMADAS."""
    hoje, modelos = time.strftime("%Y-%m-%d"), set()
    try:
        for line in open(CHAMADAS, encoding="utf-8"):
            c = line.split("\t")
            if len(c) >= 5 and c[0] == hoje and c[4].strip() == "timeout":
                m = c[2]
                if m.split("/", 1)[0] == prov:
                    modelos.add(m)
    except OSError:
        pass
    return modelos

def timeouts_hoje(model):
    """The timeout lines of model in CHAMADAS with the date of today."""
    hoje, n = time.strftime("%Y-%m-%d"), 0
    try:
        for line in open(CHAMADAS, encoding="utf-8"):
            c = line.split("\t")
            if len(c) >= 5 and c[0] == hoje and c[2] == model and c[4].strip() == "timeout":
                n += 1
    except OSError:
        pass
    return n


def registra(model, t0, res):
    """One line in oc-chamadas.tsv. res: ok, timeout, erro, cota, sumido, or sem-uso (online_primeiro: the check
    refused the text)."""
    if res in TENTATIVA:
        _TENTATIVAS[0] += 1
    oc_andamento.fim(t0, res)
    try:
        with open(CHAMADAS, "a", encoding="utf-8") as f:
            f.write("%s\t%s\t%d\t%s\t%s\n" % (time.strftime("%Y-%m-%d\t%H:%M:%S"), model, time.time() - t0, res,
                                              etapa()))
    except OSError:
        pass


def ordena(models, dias=7, minimo=5, passo=None):
    """models by the rate of used answers in the last dias days, the best first (Fernando, 2026-11-10: the models that
    answer, and answer right, go first). The rate is (used + 1) / (calls + 2). A used call is an ok with no sem-uso
    after it (sem-uso follows the ok of the same call). A cota line is no call, because a quota is not the quality of a
    model. A model with less than minimo calls has the rate PRIOR, and an apinex model PRIOR_APINEX: the 20M tokens a day
    of apinex go first until its own calls decide. Equal rates keep the order of models.
    passo: the step (the sixth column). Default: etapa(). A model with minimo calls or more in this step gets the rate
    of this step, else its rate of all steps (Fernando, 2026-11-19: a model for each step. In aplica_melhoria, with the
    read tools, Qwen3.5-397B gave a timeout in 166 of 264 calls, but its rate of all steps kept it near the top).
    SNX_ORDEM_GLOBAL=1: the rate of all steps only, as before."""
    desde = time.strftime("%Y-%m-%d", time.localtime(time.time() - dias * 86400))
    if passo is None:
        passo = "" if os.environ.get("SNX_ORDEM_GLOBAL") == "1" else etapa()
    n, bom, pn, pbom = {}, {}, {}, {}
    try:
        # shortcut: reads the whole file on each call, fine up to ~100k lines. Rotate the file when it grows past that
        for line in open(CHAMADAS, encoding="utf-8"):
            c = line.rstrip("\n").split("\t")
            if len(c) not in (5, 6) or c[0] < desde:   # 6: the step column, since 2026-11-15
                continue
            conta = c[4] not in ("sem-uso", "cota")
            soma = {"ok": 1, "sem-uso": -1}.get(c[4], 0)
            if conta:
                n[c[2]] = n.get(c[2], 0) + 1
            bom[c[2]] = bom.get(c[2], 0) + soma
            if passo and len(c) == 6 and c[5] == passo:
                if conta:
                    pn[c[2]] = pn.get(c[2], 0) + 1
                pbom[c[2]] = pbom.get(c[2], 0) + soma
    except OSError:
        return list(models)

    def taxa(m):
        if pn.get(m, 0) >= minimo:
            return (pbom.get(m, 0) + 1) / (pn[m] + 2)
        if n.get(m, 0) < minimo:
            return PRIOR_APINEX if m.startswith("apinex/") else PRIOR
        return (bom.get(m, 0) + 1) / (n[m] + 2)
    # the paid Go models first, by their rate, then the free ones (Fernando, 2026-11-21). sorted is stable
    return sorted(models, key=lambda m: (not m.startswith("opencode-go/"), -taxa(m)))


# the rate of a model with less than minimo calls (ordena). 2026-11-10: the 4 best models had 0.72 to 0.86, and most
# of the others had less than 0.5
PRIOR, PRIOR_APINEX = 0.5, 0.9


def _sai_143(signum, frame):
    raise SystemExit(143)


def _run(cmd, timeout, input=None, cwd=None, env=None):
    """subprocess.run(capture_output=True, text=True) in a new session. On the timeout, or on the generator limit of
    gen_patch.py (a BaseException), SIGTERM goes to the whole process group before the exception goes on: on
    2026-11-06 a sleep of a fake opencode stayed alive after the limit, because subprocess.run kills only its child."""
    # a SIGTERM to this Python (a step that is killed) is SystemExit(143) here, so that the except below kills the
    # group: on 2026-11-09 10 opencode runs of tokenharbor/deepseek-v4.1-flash:free lived up to 3 h with PPID 1
    principal = threading.current_thread() is threading.main_thread()
    antigo = signal.signal(signal.SIGTERM, _sai_143) if principal else None
    try:
        with subprocess.Popen(cmd, cwd=cwd, env=env, start_new_session=True, stdin=subprocess.PIPE if input is not None else None,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as p:
            try:
                out, err = p.communicate(input, timeout=timeout)
            except BaseException:
                try:
                    os.killpg(p.pid, signal.SIGTERM)
                except OSError:
                    pass
                p.kill()
                p.wait()
                raise
    finally:
        if principal:
            signal.signal(signal.SIGTERM, antigo if antigo is not None else signal.SIG_DFL)
    return subprocess.CompletedProcess(cmd, p.returncode, out, err)


# The config of opencode for the pipeline: ~/.config/opencode with no AGENTS.md (Fernando's own rules: Portuguese, the
# ADHD rules). On 2026-11-07 kimi-k3 answered a generator in Portuguese with "Proximo passo (menos de 2 minutos)" and
# no blocks. A run attaches to the background service (opencode serve --service), which reads ~/.config/opencode, so
# only --standalone with XDG_CONFIG_HOME reads this folder. OPENCODE_DISABLE_CLAUDE_CODE: no ~/.claude/CLAUDE.md
OC_CONFIG = os.path.expanduser("~/.cache/snx-oc-config")


# M1175 (2026-11-17): with Claude off, the online models read the code through this agent. It is written into the
# config folder of each run, not into ~/.config/opencode. Tested with opencode 2.2.6: a read in the work folder works, a
# read outside it gives "Permission denied: external_directory", and the agent has no write and no shell
AGENTE_LEITURA = """---
description: Read-only tools inside the working folder. For oc.py of logcls.
mode: primary
permission:
  "*": deny
  skill: deny
  read: allow
  grep: allow
  glob: allow
  list: allow
  external_directory: deny
---
You read the files of the working folder to answer. You never write.
"""


def oc_env():
    """The environment of an opencode run: a config folder with a link to each file of ~/.config/opencode except
    AGENTS.md, made again on each call (a new provider or key goes in at once), and the agent so-leitura."""
    real, d = os.path.expanduser("~/.config/opencode"), os.path.join(OC_CONFIG, "opencode")
    os.makedirs(os.path.join(d, "agent"), exist_ok=True)
    open(os.path.join(d, "agent", "so-leitura.md"), "w").write(AGENTE_LEITURA)
    names = set(os.listdir(real)) - {"AGENTS.md", "agent"} if os.path.isdir(real) else set()
    for n in set(os.listdir(d)) - names - {"agent"}:
        os.remove(os.path.join(d, n))
    for n in names:
        if not os.path.islink(os.path.join(d, n)):
            os.symlink(os.path.join(real, n), os.path.join(d, n))
    return dict(os.environ, XDG_CONFIG_HOME=OC_CONFIG, OPENCODE_DISABLE_CLAUDE_CODE="1")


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


def online_primeiro(model, system, user, check=None, budget=None, per=ONLINE_PRIMEIRO_PER, skip=(), primeiro=None,
                    pasta=None, depois_do_local=False):
    """The free online models of opencode before a local model (Fernando, 2026-11-05: online first, the local model
    last). Since 2026-11-15 also before a model of 9B or less (decision D1: online, local, Sonnet, Opus). check(text) raises
    on an answer that the caller cannot use, and the next model answers. SNX_LOCAL_PRIMEIRO=1 keeps the old order.
    skip: the online models that already answered in this round. They wait, so that each generator of level 1 gets
    another model (Fernando, 2026-11-05: 3 patches of one OVH model are no 3 attempts). primeiro: the model that wrote
    the last answer. It goes first when a reviewer sends that answer back (SNX_REVISAO).
    budget: the seconds for all the online models. None (Fernando, 2026-11-20): every online model, before the local one.
    With 600 s, 2 timeouts of 300 s ended the step, and the local model ran with 107 online models not asked.
    -> (text, "provider/model"), or (None, None) and the caller asks the local model."""
    global _ONLINE_FALHOU
    if os.environ.get("SNX_LOCAL_PRIMEIRO") == "1":
        return None, None
    # Fernando, 2026-11-21: a step of 9B or less goes straight to its local model again (it was online first since
    # 2026-11-15, D1). With the OpenCode Go quota spent, 118 online models of 600 s each held one entry for 1.5 h.
    # depois_do_local: the local model of 9B or less failed, and the online models answer before Claude
    try:
        import memoria_mac
        _info = memoria_mac.modelo(model) if model else None
    except Exception:
        _info = None   # Ollama does not answer: the online models, as before
    if _info and _info[0] <= memoria_mac.MAX_B and not depois_do_local:
        print("# %s: 9B ou menos, roda o local direto" % model, file=sys.stderr)
        return None, None
    if _ONLINE_FALHOU:   # this step asked them all already (a retry without the schema, or with randomness)
        return None, None
    prompt = (system + "\n\n" + user) if system else user
    if os.environ.get("SNX_FILTRA_JOGO") == "1":
        prompt = sem_jogo(prompt)
    t0 = time.time()
    # M1287: in aplica_melhoria, agy Sonnet comes before the free models
    if etapa() == "aplica_melhoria" and "agy/" + _agy().SONNET not in skip:
        text, who = _agy().em_ordem(sys.modules[__name__], prompt, _agy().SONNET, check,
                                   timeout=180 if not pasta else 300)
        if text:
            _ONLINE_FALHOU = False
            return text, who
    ordem = ([primeiro] if primeiro in FREE else []) + [m for m in ordena(FREE) if m != primeiro and m not in skip]
    inicio = _TENTATIVAS[0]
    for m in ordem:
        if MAX_ONLINE_TENTATIVAS and _TENTATIVAS[0] - inicio >= MAX_ONLINE_TENTATIVAS:   # 0: no limit (externa.sh)
            print("# %s: %d modelos online sem resposta util, roda o local" % (model, MAX_ONLINE_TENTATIVAS),
                  file=sys.stderr)
            break
        p = LEITURA_PER if pasta else GO_PER if m.startswith("opencode-go/") else per
        left = p if budget is None else budget - (time.time() - t0)
        if left < 30:
            break
        text, _ = ask(prompt, [m], timeout=int(min(p, left)), pasta=pasta)
        if not text:
            continue
        try:
            if check:
                check(text)
        except Exception as e:
            print("# %s: resposta sem uso (%s), pergunta o proximo" % (m, str(e)[:100]), file=sys.stderr)
            # M960 (2026-11-13): the first 40 lines of the answer, so that the parser can learn the form of each model
            print("\n".join("#   | " + l for l in text.split("\n")[:40]), file=sys.stderr)
            registra(m, time.time(), "sem-uso")
            continue
        print("# %s: respondeu %s (online gratis), e o local nao rodou" % (model, m), file=sys.stderr)
        _ONLINE_FALHOU = False
        return text, m
    # M1282: after the free models, agy Gemini (the quota of Google AI Pro), before the local model
    text, who = (None, None) if "agy/" + _agy().GEMINI in skip else _agy().em_ordem(
        sys.modules[__name__], prompt, _agy().GEMINI, check, timeout=180 if not pasta else 300)
    if text:
        _ONLINE_FALHOU = False
        return text, who
    print("# %s: nenhum modelo online respondeu, roda o local" % model, file=sys.stderr)
    _ONLINE_FALHOU = True
    return None, None


# One large local model at a time (plan melhorias-3workers 1.4, 2026-11-13). memoria_mac.espera() waits for free memory,
# but it is no mutual exclusion: two workers that see the memory free at the same time load two models.
# SNX_LLM_LOCAL_TRAVA: another lock file (testa-pipeline.sh, so that its fake calls do not wait for a real one)
TRAVA_LOCAL = os.environ.get("SNX_LLM_LOCAL_TRAVA") or os.path.expanduser("~/snx-lab/.llm-local.lock")


@contextlib.contextmanager
def um_local(model):
    """Holds TRAVA_LOCAL around the memory wait and the call of a local model above 9B. A model of 9B or less runs with
    no lock. A model that Ollama does not know, or an Ollama that does not answer, takes the lock."""
    import memoria_mac
    try:
        info = memoria_mac.modelo(model)
    except Exception:
        info = None
    if info and info[0] <= memoria_mac.MAX_B:
        yield
        return
    with open(TRAVA_LOCAL, "a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)   # the process that dies frees it
        yield


def pede_local(body, timeout=900, url="http://localhost:11434/api/chat"):
    """One call of a local Ollama model, with its line in oc-chamadas.tsv (plan part A, items 10 and 11: the local
    calls go into the record too, and the steps call Ollama only here). -> the JSON of the answer. Raises as urlopen
    and json.load do (an HTTPError 501 too: the caller asks again without the schema)."""
    import json, urllib.request
    t0 = time.time()
    try:
        req = urllib.request.Request(url, json.dumps(body).encode(), {"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            out = json.load(r)
    except Exception as e:
        registra(body.get("model", "?"), t0, "timeout" if isinstance(e, TimeoutError) else "erro")
        raise
    registra(body.get("model", "?"), t0, "ok" if str((out.get("message") or {}).get("content") or "").strip() else "erro")
    return out


def local_ou_claude(body, timeout=900, url="http://localhost:11434/api/chat"):
    """The large local model after online_primeiro() (it waits for memory), and Claude Code when the local model fails
    or gives an empty answer (Fernando, 2026-11-05). -> the text. Raises when Claude Code does not answer either."""
    import memoria_mac
    with um_local(body.get("model", "")):
        livre = memoria_mac.espera(body.get("model", ""), memoria_mac.MAX_JANELAS)
        if livre:
            try:
                text = pede_local(body, timeout, url)["message"]["content"]
                if str(text).strip():
                    return text
                err = "resposta vazia"
            except (OSError, ValueError, KeyError) as e:
                if getattr(e, "code", None) == 501:   # no schema on this runner: the caller asks again without it
                    raise
                err = str(e)[:100]
    if not livre:
        print("# %s: sem memoria em %d janelas, pergunta o Claude Code" % (body.get("model"), memoria_mac.MAX_JANELAS),
              file=sys.stderr)
        text, _ = ask_fora("\n\n".join(m["content"] for m in body["messages"]))
        if not text:
            raise RuntimeError("no answer from Claude Code")
        return text
    print("# %s: o modelo local falhou (%s), pergunta o Claude Code" % (body.get("model"), err), file=sys.stderr)
    prompt = "\n\n".join(m["content"] for m in body["messages"])
    text, _ = ask_fora(prompt)   # straight to Claude Code when online_primeiro() already asked the online models
    if not text:
        raise RuntimeError("no answer from the local model or Claude Code")
    return text


def em_cascata(local, system, user, check, claude_user=None, tools="", cwd=None, num_ctx=32768, timeout=1800,
               skip=(), settings=None, so_claude=False, claude_check=None, dirs=(), think=False, format=None,
               num_predict=4096, keep_alive=None, temperature=0, shape=""):
    """so_claude: go to Claude directly, Sonnet first (the second try of aplica_melhoria.py, 2026-11-07: the patch of a
    model with no tools failed the review 31 times of 31). The order of the other steps for one question (Fernando,
    2026-11-06, for melhorias.py and aplica_melhoria.py, and decision D1 of 2026-11-15): the free online models of
    opencode, then the local model (after the memory gate), then Sonnet, then Opus (CLAUDE). check(text) raises on an
    answer that the caller cannot use, and the next one answers. Claude gets claude_user in place of user (with tools,
    it can read the folder). The answer of each Claude model goes through check too, and a failed check asks the next
    Claude model.
    skip: the online models that already answered (the goldfish reviewers of an issue, each one another model).
    settings: the --settings file of Claude Code (seguro.settings()).
    claude_check: the check of the answer of Claude, when it is not check (aplica_melhoria.py: a SKIP or a MOVE counts
    only from Claude, which has the tools. With check alone, a SKIP of Opus was "no answer" 3 times on 2026-11-07, and
    no log had its text).
    think, num_predict, keep_alive and temperature: the fields of the body of the local model (keep_alive None: no
    field). format: the JSON schema of the local model. On a 501 (the MLX runner has no xgrammar, so it refuses a
    schema), the local model is asked again without it, with shape in its system text.
    shape: the text that asks for the JSON (jsonfix.shape()). It goes after system for the online models and Opus,
    and for the local model when it gets no format.
    -> (text, "provider/model"), or (None, None) when no answer passes check."""
    import urllib.error, memoria_mac
    global _ONLINE_FALHOU
    _ONLINE_FALHOU = False   # each question tries the online models again. The calls come one after the other
    so_claude = so_claude and not SEM_CLAUDE   # Claude off: the online and local models answer this question too
    if SEM_CLAUDE and tools and cwd:   # M1175: the read tools go to the online models, with the check of Claude
        pasta = copia_leitura(cwd)
        try:
            # 120 s for each model (Fernando, 2026-11-20, was 300 s): since every online model goes before the local one,
            # a slow model costs a whole timeout. Of the 1325 answers of aplica_melhoria from 11-12 to 11-20, 95% came in
            # 120 s or less (p90 84 s), and its 518 timeouts each cost 300 s
            text, who = online_primeiro(local, system + shape, claude_user or user, check=claude_check or check, skip=skip,
                                        pasta=pasta)
        finally:
            shutil.rmtree(pasta, ignore_errors=True)
    else:
        text, who = (None, None) if so_claude else online_primeiro(local, system + shape, user, check=check, skip=skip)
    if text:
        return text, who
    if so_claude:
        print("# a tentativa antes falhou: pergunta o Claude direto (Sonnet, depois Opus)", file=sys.stderr)
    else:
        # M1269: a prompt longer than the context of the local model is cut by Ollama, and the answer had no block
        _tokens = len(system + shape + user) // 3.5
        if _tokens > num_ctx - num_predict:
            print("# %s: o prompt tem uns %d tokens, mais que o num_ctx %d menos %d da resposta: pula o local" % (
                local, _tokens, num_ctx, num_predict), file=sys.stderr)
        else:
            with um_local(local):
                if memoria_mac.espera(local, memoria_mac.MAX_JANELAS):
                    body = {"model": local, "stream": False, "think": think,
                            "options": {"temperature": temperature, "num_ctx": num_ctx, "num_predict": num_predict},
                            "messages": [{"role": "system", "content": system + ("" if format else shape)},
                                         {"role": "user", "content": user}]}
                    if format:
                        body["format"] = format
                    if keep_alive is not None:
                        body["keep_alive"] = keep_alive

                    def _pede():
                        return pede_local(body, timeout)["message"]["content"]
                    try:
                        try:
                            text = _pede()
                        except urllib.error.HTTPError as e:
                            if e.code != 501 or "format" not in body:
                                raise
                            print("# %s: this model cannot take a JSON schema (HTTP 501): asking without it" % local,
                                  file=sys.stderr)
                            del body["format"]
                            body["messages"][0]["content"] += shape
                            text = _pede()
                        check(text)
                        print("# %s: respondeu o modelo local" % local, file=sys.stderr)
                        return text, local
                    except Exception as e:
                        print("# %s: o modelo local falhou (%s), pergunta o Claude" % (local, str(e)[:100]), file=sys.stderr)
                        if text:   # its first line: on 2026-11-23 the "no block" answers were a SKIP of the local model
                            print("#   | " + text.strip().split("\n")[0][:200], file=sys.stderr)
                else:
                    print("# %s: sem memoria em %d janelas, pergunta o Claude" % (local, memoria_mac.MAX_JANELAS), file=sys.stderr)
        if not tools:   # a local model of 9B or less went first: now the online models, then Claude (2026-11-21)
            text, who = online_primeiro(local, system + shape, user, check=check, skip=skip, depois_do_local=True)
            if text:
                return text, who
    if not so_claude:   # M1282: agy Sonnet after the local model, the place of Sonnet in the order of 2026-11-15
        text, who = _agy().em_ordem(sys.modules[__name__], system + shape + "\n\n" + (claude_user or user),
                                    _agy().SONNET, claude_check or check, timeout=min(timeout, 600))
        if text:
            return text, who
    return claude_em_ordem(system + shape + "\n\n" + (claude_user or user), claude_check or check, timeout=timeout,
                           tools=tools, cwd=cwd, settings=settings, dirs=dirs)


QUEM = None   # the model that gave the last answer of chat()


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
