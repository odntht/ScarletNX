#!/usr/bin/env python3
# travamento.py SCAN_JSON GAME_LOG
# A hang is a failure. The log summary (logscan.c) knows crashes, svcBreak and fatal errors only: on 2026-11-02 the
# game drew no frame from 8.7 s ("perf: 0.0 frames a second" each 5 s), its host threads waited on mutexes (the dump
# "host thread N waits on a condition"), and the summary said "no failure logged", so the round ended with "nothing to
# fix". When the summary has no failure and the log shows a hang, this writes the hang into SCAN_JSON as the failure:
# outcome "hang", a failure text and a signature with no numbers. Prints the failure, or nothing.
import json, re, sys

scan_path, log_path = sys.argv[1], sys.argv[2]
d = json.load(open(scan_path))
if d.get("outcome") != "no failure logged":
    sys.exit(0)
zero, first, waits = 0, None, 0
for line in open(log_path, encoding="utf-8", errors="replace"):
    m = re.match(r"\[\s*([0-9.]+)\] perf: ([0-9.]+) frames a second", line)
    if m:
        if float(m.group(2)) < 0.5:
            zero += 1
            first = first or m.group(1)
        else:
            zero, first = 0, None   # frames again: only a hang to the end counts
    elif re.search(r"host thread \d+ waits on a condition", line):
        waits += 1
# two reports of no frame in a row (10 s), to the end of the log, or the dump of the waiting host threads
if zero < 2 and not waits:
    sys.exit(0)
failure = "hang: no frame from %s s" % (first or "?")
if waits:
    failure += ", %d host threads wait on a condition" % waits
d["outcome"] = "hang"
d["failure"] = {"kind": "hang", "fatal": failure, "frames": []}  # a dict, as the scanner writes it
d["signature"] = "hang: no frame, host threads wait on a condition" if waits else "hang: no frame"
json.dump(d, open(scan_path, "w"), ensure_ascii=False)
print(failure)
