"""Holds the recorded changes beside the diff Claude Code draws. Run by ../check-claude-changes.sh, which has the usage."""
import copy
import fcntl
import json
import os
import re
import struct
import subprocess
import sys
import termios
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ANSWERS = os.path.join(HERE, "../claude-answers")
ROWS, COLUMNS = 200, 110
SEQUENCE = re.compile(r"\x1b\[([0-9;?<>=]*)[ -/]*([@-~])|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[ -/]*[0-~]")
LEAVE_THE_TEXT = "mchlnqtu"
RULE = re.compile(r"^\s*[╌─]{20,}\s*$")
ROW = re.compile(r"^ *(\d+)(?: ([-+ ])(.*))?$")
CREATED = re.compile(r"^ *(\d+)(?: (.*))?$")
PLACES = re.compile(r"what this edit changes: (\d+) places")


def answers():
    """What check-claude-answers.sh runs Claude Code with. Its hook leaves out every allow."""
    path = os.path.join(ANSWERS, "check.py")
    with open(path) as file:
        source, main = file.read().rsplit("main(sys.argv[1:])", 1)
    assert not main.strip(), "check.py ends with its main"
    given = {"__file__": path, "__name__": "claude-answers"}
    exec(compile(source, path, "exec"), given)
    return given


bench = answers()


class Session(bench["Session"]):
    def other_plugin(self, timeout):
        folder = super().other_plugin(timeout)
        path = folder + "/hooks/hooks.json"
        with open(path) as file:
            hooks = json.load(file)
        hooks["hooks"]["PermissionRequest"][0]["matcher"] = "Edit|Write"
        self.write(path, hooks)
        return folder

    def start(self):
        super().start()
        fcntl.ioctl(self.terminal, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLUMNS, 0, 0))
        time.sleep(1)
        return self


class Screen:
    """What a terminal shows after what a program wrote to it."""

    def __init__(self, written):
        self.lines = [[" "] * COLUMNS for _ in range(ROWS)]
        self.row = self.column = 0
        self.top, self.bottom = 0, ROWS - 1
        text, at = written.decode("utf8", "replace"), 0
        while at < len(text):
            sequence = SEQUENCE.match(text, at) if text[at] == "\x1b" else None
            if sequence:
                self.follow(sequence)
                at = sequence.end()
            else:
                self.put(text[at])
                at += 1

    def put(self, character):
        if character == "\r":
            self.column = 0
        elif character == "\n":
            self.down()
        elif character == "\b":
            self.column = max(self.column - 1, 0)
        elif character >= " ":
            if self.column >= COLUMNS:
                self.column = 0
                self.down()
            self.lines[self.row][self.column] = character
            self.column += 1

    def down(self):
        if self.row == self.bottom:
            self.scroll(1)
        elif self.row < ROWS - 1:
            self.row += 1

    def scroll(self, count):
        """Moves the scrolling part up, or down when count is negative."""
        part = self.lines[self.top:self.bottom + 1]
        count = max(-len(part), min(count, len(part)))
        empty = [[" "] * COLUMNS for _ in range(abs(count))]
        self.lines[self.top:self.bottom + 1] = part[count:] + empty if count >= 0 else empty + part[:count]

    def follow(self, sequence):
        given, kind = sequence.group(1) or "", sequence.group(2)
        if kind is None or given[:1] in tuple("?<>="):
            return
        numbers = [int(number or 0) for number in given.split(";")]
        count = numbers[0] or 1
        if kind == "A":
            self.row = max(self.row - count, 0)
        elif kind == "B":
            self.row = min(self.row + count, ROWS - 1)
        elif kind == "C":
            self.column = min(self.column + count, COLUMNS - 1)
        elif kind == "D":
            self.column = max(self.column - count, 0)
        elif kind == "G":
            self.column = min(count, COLUMNS) - 1
        elif kind == "d":
            self.row = min(count, ROWS) - 1
        elif kind == "H":
            self.row, self.column = min(count, ROWS) - 1, min((numbers + [1])[1] or 1, COLUMNS) - 1
        elif kind == "K":
            ends = {0: (self.column, COLUMNS), 1: (0, self.column + 1), 2: (0, COLUMNS)}
            start, end = ends[numbers[0]]
            self.lines[self.row][start:end] = [" "] * (min(end, COLUMNS) - start)
        elif kind == "J":
            start = 0 if numbers[0] >= 2 else self.row + 1
            if numbers[0] == 0:
                self.lines[self.row][self.column:] = [" "] * (COLUMNS - self.column)
            for row in range(start, ROWS) if numbers[0] != 1 else range(self.row):
                self.lines[row] = [" "] * COLUMNS
        elif kind == "S":
            self.scroll(count)
        elif kind == "T":
            self.scroll(-count)
        elif kind == "r":
            self.top, self.bottom = count - 1, min((numbers + [0])[1] or ROWS, ROWS) - 1
            self.row = self.column = 0
        elif kind not in LEAVE_THE_TEXT:
            raise bench["CannotRun"]("Claude Code draws with a sequence this script can't read: %r" % sequence.group())

    def rows(self):
        return ["".join(line).rstrip() for line in self.lines]


def reads_scrolling():
    """Claude Code moves what it has drawn by scrolling a part of the screen."""
    rows = "\x1b[2J" + "".join("\x1b[%dHrow %d" % (row, row) for row in range(1, 7))
    region = Screen((rows + "\x1b[2;5r\x1b[2S\x1b[r\x1b[4Hnew").encode()).rows()[:6]
    back = Screen((rows + "\x1b[2;5r\x1b[1T\x1b[r").encode()).rows()[:6]
    feed = Screen((rows + "\x1b[2;5r\x1b[5H\n\x1b[r").encode()).rows()[:6]
    return (region == ["row 1", "row 4", "row 5", "new", "", "row 6"]
            and back == ["row 1", "", "row 2", "row 3", "row 4", "row 6"]
            and feed == ["row 1", "row 3", "row 4", "row 5", "", "row 6"])


def expect(holds, what):
    if not holds:
        raise bench["Changed"](what)


def as_drawn(text):
    """How Claude Code draws a line: a tab as spaces, hidden characters by their code, nothing at its end."""
    text = "".join("<U+%04X>" % ord(c) if c in "\u202e\u200b\u2066" else c for c in text)
    return text.replace("\t", "  ").rstrip()


def drawn(session, file):
    """The last prompt on the screen: its diff, and the words below it."""
    rows = Screen(session.shown).rows()
    rules = [index for index, row in enumerate(rows) if RULE.match(row)]
    expect(len(rules) >= 3, "the prompt draws its diff between two rules")
    top, start, end = rules[-3:]
    head = " ".join(rows[top + 1:start])
    expect(file in head, "the prompt names the file")
    return head, rows[start + 1:end], " ".join(row.strip() for row in rows[end + 1:] if row.strip())


def compare(case, head, diff, words):
    """Returns what Kage's change has and the Mac left out."""
    kinds = {"edited": "Edit file", "created": "Create file", "overwritten": "Overwrite file"}
    expect(kinds[case["kind"]] in head, "the prompt says %r: %r" % (kinds[case["kind"]], head))
    known = {}
    for row in (row for hunk in case["hunks"] for row in hunk):
        sign = {"goes": "-", "comes": "+", "stays": " "}[row[0]]
        known[sign, row[-2]] = as_drawn(row[-1])
    seen, lacks = set(), False
    for line in filter(str.strip, diff):
        if "No newline at end of file" in line:
            lacks = True
            continue
        if line.strip() in ("...", "(No content)"):
            continue
        parts = (CREATED if case["kind"] == "created" else ROW).match(line)
        expect(parts, "a line of the diff can be read: %r" % line)
        number, text = int(parts.group(1)), (parts.groups()[-1] or "").rstrip()
        key = ("+" if case["kind"] == "created" else parts.group(2) or " ", number)
        expect(key in known, "the Mac draws a line Kage doesn't have: %r" % line)
        expect(known[key] == text, "line %s%d is %r on the Mac and %r for Kage" % (*key, text, known[key]))
        seen.add(key)
    places = PLACES.search(words)
    expect(not places or int(places.group(1)) == case["places"], "the Mac counts other places: %s" % words)
    left_out = sorted((number, sign) for sign, number in set(known) - seen)
    expect(seen or not known, "the Mac draws something")
    expect(not left_out or places or "more line" in words,
           "the Mac leaves out lines without a word: %s" % left_out)
    if case["kind"] != "created" and case["lacksLastLineEnd"][0] != case["lacksLastLineEnd"][1]:
        expect(lacks, "the Mac says that the last line end is missing")
    return ["%s%d" % (sign, number) for number, sign in left_out], places


def look(session, case):
    path = session.work + "/" + case["file"]
    if os.path.exists(path):
        os.remove(path)
    turns = []
    if case["before"] is not None:
        with open(path, "w", newline="") as file:
            file.write(case["before"])
        turns.append([bench["call"]("Read", {"file_path": path})])
    tool = bench["call"](case["tool"], {"file_path": path, **case["input"]})
    count = len(session.notes("asked"))
    session.say(*turns, [tool])
    hook = session.asked(count + 1)[-1]
    try:
        expect(hook["input"]["tool_input"] == tool["input"], "the hook is handed what the case holds")
        expect(hook["input"]["permission_mode"] == "default", "the session asks for every change")
        return compare(case, *drawn(session, case["file"]))
    finally:
        session.answer(hook, bench["decision"](behavior="deny", message="Not this one."))
        told = session.told(tool)
        idle = bench["until"](lambda: session.state("status") == "idle", 10)
        time.sleep(0.6)
        expect("Not this one." in told and idle, "a refusal ends the prompt")
        now = open(path, newline="").read() if os.path.exists(path) else None
        expect(now == case["before"], "the file stays as it was")


def altered(case):
    """The same change with its first line under another number."""
    case = copy.deepcopy(case)
    case["hunks"][0][0][-2] += 1000
    return case


def main(arguments):
    is_red = arguments == ["--red"]
    with open(HERE + "/cases.json") as file:
        cases = json.load(file)
    wanted = [] if is_red else arguments
    unknown = set(wanted) - {case["name"] for case in cases}
    if unknown:
        sys.exit("check-claude-changes: no such case: " + ", ".join(sorted(unknown)))
    cases = [case for case in cases if not wanted or case["name"] in wanted]
    if not reads_scrolling():
        sys.exit("check-claude-changes: the screen isn't read the way a terminal scrolls it")
    program = bench["claude_program"]()
    version = subprocess.run([program, "--version"], capture_output=True, text=True, timeout=30, check=True)
    print("Claude Code " + version.stdout.strip(), flush=True)
    session, failed = Session(None), False
    try:
        session.start().how(Edit={"wait": True}, Write={"wait": True})
        for case in cases:
            try:
                left_out, places = look(session, altered(case) if is_red else case)
                problem = None
            except bench["Changed"] as found:
                problem = str(found)
            if is_red:
                failed |= problem is None
                print("%s\t%s" % (case["name"], "noticed: " + problem if problem else "NOT NOTICED"), flush=True)
                continue
            failed |= problem is not None
            print("%s\t%s" % (case["name"], "DIFFERS: " + problem if problem else "ok"), flush=True)
            if not problem and places:
                print("  the Mac counts %s places, and so does Kage" % places.group(1), flush=True)
            if not problem and left_out:
                print("  not compared, the Mac cuts its diff: " + " ".join(left_out), flush=True)
    except bench["CannotRun"] as problem:
        sys.exit("check-claude-changes: %s" % problem)
    finally:
        session.close()
    sys.exit(1 if failed else 0)


main(sys.argv[1:])
