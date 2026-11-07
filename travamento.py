#!/usr/bin/env python3
# travamento.py SCAN_JSON GAME_LOG
# travamento.py --self-test
# A hang is a failure. The log summary (logscan.c) knows crashes, svcBreak and fatal errors only: on 2026-11-02 the
# game drew no frame from 8.7 s ("perf: 0.0 frames a second" each 5 s), its host threads waited on mutexes (the dump
# "host thread N waits on a condition"), and the summary said "no failure logged", so the round ended with "nothing to
# fix". When the summary has no failure and the log shows a hang, this writes the hang into SCAN_JSON as the failure:
# outcome "hang", a failure text and a signature with no numbers. Prints the failure, or nothing.
#
# M422 (2026-11-07): only the no-frame reports and the thread waits after the last frames count. A load screen with no
# frame at 24 s and 10 fps from 150 s to the end was a "hang" before.
#
# M424 (2026-11-07): a load screen that never ends is a failure too, "loading stuck". The game shows frames (an animated
# icon), but it reads no file for the last LOAD_S seconds (45), an IPC command comes more than RATE times a second (the
# loader's poll), and, when the frame-time probe is in the log, each frame has at most DRAWS draws. Prints it in the
# same way. The signature has the interface and the command, not the numbers. "loading" in SCAN_JSON has the numbers.
import collections, json, re, sys

LOAD_S, RATE, DRAWS = 45.0, 10.0, 10   # 45 s: a Mac run of 60 s reads its last file at 6 s
TS = re.compile(r"^\[\s*([0-9.]+)\]")
PERF = re.compile(r"^\[\s*([0-9.]+)\] perf: ([0-9.]+) frames a second")
IPC = re.compile(r"^\[\s*([0-9.]+)\] IPC (\S+) cmd (\d+)")
DRAW = re.compile(r"^\[\s*([0-9.]+)\] probe: frame-time .*?, (\d+) draws")


def hang(lines):
    zero, first, waits = 0, None, 0
    for line in lines:
        m = PERF.match(line)
        if m:
            if float(m.group(2)) < 0.5:
                zero += 1
                first = first or m.group(1)
            else:
                zero, first, waits = 0, None, 0   # frames again: only a hang to the end counts (M422)
        elif re.search(r"host thread \d+ waits on a condition", line):
            waits += 1
    # two reports of no frame in a row (10 s), to the end of the log, or the dump of the waiting host threads
    if zero < 2 and not waits:
        return None
    failure = "hang: no frame from %s s" % (first or "?")
    if waits:
        failure += ", %d host threads wait on a condition" % waits
    return failure, "hang: no frame, host threads wait on a condition" if waits else "hang: no frame"


def loading(lines):
    end, last_read, fps, ipc, draws = 0.0, None, None, [], []
    for line in lines:
        m = TS.match(line)
        if not m:
            continue
        end = max(end, float(m.group(1)))
        if (p := PERF.match(line)):
            fps = float(p.group(2))
        elif (i := IPC.match(line)):
            if i.group(2).startswith("nn::fssrv::"):
                last_read = float(i.group(1))
            ipc.append((float(i.group(1)), i.group(2), i.group(3)))
        elif (d := DRAW.match(line)):
            draws.append((float(d.group(1)), int(d.group(2))))
    # no file read at all (a log level with no IPC lines) or a short quiet time: no judgment
    if last_read is None or end - last_read < LOAD_S or not fps or fps < 0.5:
        return None
    since = end - LOAD_S
    top = collections.Counter((n, c) for t, n, c in ipc if t >= since).most_common(1)
    if not top or top[0][1] / LOAD_S < RATE:
        return None
    late = [n for t, n in draws if t >= since]
    if late and max(late) > DRAWS:
        return None
    (name, cmd), count = top[0]
    rate = count / LOAD_S
    failure = ("loading stuck: frames at %.1f fps, no file read from %.1f s to the end (%.1f s), %s cmd %s %.0f times "
               "a second" % (fps, last_read, end, name, cmd, rate))
    if late:
        failure += ", at most %d draws a frame" % max(late)
    info = {"last_read_s": last_read, "end_s": end, "fps": fps, "poll": "%s cmd %s" % (name, cmd), "rate": round(rate, 1),
            "draws": max(late) if late else None}
    return failure, "loading stuck: %s cmd %s" % (name, cmd), info


def main(scan_path, log_path):
    d = json.load(open(scan_path))
    if d.get("outcome") != "no failure logged":
        return
    lines = open(log_path, encoding="utf-8", errors="replace").read().split("\n")
    if (h := hang(lines)):
        d["outcome"] = "hang"
        d["failure"] = {"kind": "hang", "fatal": h[0], "frames": []}  # a dict, as the scanner writes it
        d["signature"] = h[1]
    elif (l := loading(lines)):
        d["outcome"] = "loading stuck"
        d["failure"] = {"kind": "loading", "fatal": l[0], "frames": []}
        d["signature"] = l[1]
        d["loading"] = l[2]
    else:
        return
    json.dump(d, open(scan_path, "w"), ensure_ascii=False)
    print(d["failure"]["fatal"])


def self_test():
    early = ["[  24.31] perf: 0.0 frames a second over 15.6 s", "[  36.23] perf: 0.0 frames a second over 11.9 s",
             "[  24.40] host thread 5 waits on a condition"]
    fs = ["[  30.00] IPC nn::fssrv::sf::IStorage cmd 0"]
    poll = ["[ %6.2f] IPC nn::hid::IHidServer cmd 214" % (40 + k / 20) for k in range(20 * 80)]
    late = ["[ 115.00] perf: 10.0 frames a second over 5.0 s", "[ 119.00] probe: frame-time 98.5 ms (x), 5 draws, 2 submits",
            "[ 120.00] end"]
    assert hang(early) and hang(early)[1] == "hang: no frame, host threads wait on a condition"
    assert hang(early + late) is None, "M422: frames after the no-frame reports are no hang"
    l = loading(early + fs + poll + late)
    assert l and l[1] == "loading stuck: nn::hid::IHidServer cmd 214" and l[2]["draws"] == 5, l
    assert loading(early + fs + late) is None, "no poll: no judgment"
    assert loading(early + poll + late) is None, "no file read in the log: no judgment"
    assert loading(early + fs + poll + late[:1] + ["[ 119.00] probe: frame-time 9 ms (x), 400 draws, 2 submits",
                                                   "[ 120.00] end"]) is None, "a scene with many draws is no load screen"
    assert loading(["[ 100.00] IPC nn::fssrv::sf::IStorage cmd 0"] + poll + late) is None, "a read 20 s before the end"
    print("self-test OK")


if __name__ == "__main__":
    self_test() if sys.argv[1:] == ["--self-test"] else main(sys.argv[1], sys.argv[2])
