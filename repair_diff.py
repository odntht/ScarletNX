#!/usr/bin/env python3
# repair_diff.py: rebuilds a model's unified diff from the file it changes, so that git apply takes it.
# On 2026-10-29, 4 of 10 diffs did not apply: "@@" with no line numbers, " a/file" with no "---", context lines
# that skipped lines of the file. The repair keeps only what the model meant to change (its "-" and "+" lines),
# finds the "-" lines in the file, and writes each hunk again with the file's own context and numbers.
# As a module: repair(diff_text, src) -> (new_text or None, notes). As a program: repair_diff.py SRC DIFF.
import os, re, sys

CTX = 3


def split_files(text):
    """[(path, [hunk lines...])] from a diff whose headers can be broken."""
    files, path, lines = [], None, []
    for l in text.split("\n"):
        m = re.match(r"^(?:\+\+\+ |\s)b/(\S+)\s*$", l) or re.match(r"^diff --git a/\S+ b/(\S+)", l)
        if m:
            if path and lines:
                files.append((path, lines))
            path, lines = m.group(1), []
            continue
        if re.match(r"^(?:--- |\s)a/\S+\s*$", l) or l.startswith("index "):
            continue
        if path is not None:
            lines.append(l)
    if path and lines:
        files.append((path, lines))
    return files


def hunks(lines):
    """The model's hunks as lists of (kind, text): kind is " ", "-" or "+"."""
    out, cur = [], []
    for l in lines:
        if l.startswith("@@"):
            if cur:
                out.append(cur)
            cur = []
        elif l[:1] in ("-", "+", " ") and not l.startswith(("---", "+++")):
            cur.append((l[0], l[1:]))
    if cur:
        out.append(cur)
    return out


def find(file_lines, block, near=0):
    """The index in file_lines where block starts (the nearest to near), or -1."""
    hits = [i for i in range(len(file_lines) - len(block) + 1) if file_lines[i:i + len(block)] == block]
    return min(hits, key=lambda i: abs(i - near)) if hits else -1


def repair(text, src):
    notes, out = [], []
    for path, lines in split_files(text):
        full = os.path.join(src, path)
        if not os.path.exists(full):
            return None, ["no file %s" % path]
        fl = open(full, encoding="utf-8", errors="replace").read().split("\n")
        out += ["--- a/" + path, "+++ b/" + path]
        shift = 0
        for h in hunks(lines):
            old = [t for k, t in h if k in " -"]
            at = find(fl, old)
            if at >= 0:  # the old side is exact: only the header was broken
                first, removed, added = at, old, [t for k, t in h if k in " +"]
                body = [(k, t) for k, t in h]
            else:  # the context skipped lines: keep the change, take the context from the file
                minus = [t for k, t in h if k == "-"]
                plus = [t for k, t in h if k == "+"]
                if not minus:
                    return None, ["a hunk of %s only adds lines, and its place is unknown" % path]
                at = find(fl, minus)
                if at < 0:
                    return None, ["the removed lines are not in %s" % path]
                notes.append("context of %s taken from the file at line %d" % (path, at + 1))
                a, b = max(0, at - CTX), min(len(fl), at + len(minus) + CTX)
                body = [(" ", t) for t in fl[a:at]] + [("-", t) for t in minus] + [("+", t) for t in plus] + \
                       [(" ", t) for t in fl[at + len(minus):b]]
                first = a
            n_old = sum(1 for k, _ in body if k in " -")
            n_new = sum(1 for k, _ in body if k in " +")
            out.append("@@ -%d,%d +%d,%d @@" % (first + 1, n_old, first + 1 + shift, n_new))
            out += [k + t for k, t in body]
            shift += n_new - n_old
    return ("\n".join(out) + "\n" if out else None), notes


if __name__ == "__main__":
    new, notes = repair(open(sys.argv[2]).read(), sys.argv[1])
    for n in notes:
        print("note:", n, file=sys.stderr)
    if new is None:
        sys.exit(1)
    sys.stdout.write(new)
