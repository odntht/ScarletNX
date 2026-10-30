#!/usr/bin/env python3
# jsonfix.py: loads(text) reads the JSON object of a model's answer, and repairs the usual faults first.
# Without a JSON schema (the MLX runner here answers 501 to one), a model wrote a comma before "}" and the investigator
# failed two times in a row (2026-10-29).
import json, re


def loads(text):
    m = re.search(r"\{.*\}", text, re.S)
    t = m.group(0) if m else text
    try:
        return json.loads(t)
    except ValueError:
        pass
    t = re.sub(r",\s*([}\]])", r"\1", t)          # a comma before } or ]
    t = re.sub(r"//[^\n\"]*\n", "\n", t)           # a // comment outside a string
    return json.loads(t)
