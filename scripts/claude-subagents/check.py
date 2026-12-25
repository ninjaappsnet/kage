"""What Kage's list of subagents relies on in Claude Code. Run by ../check-claude-subagents.sh, which has the usage."""
import base64
import json
import os
import re
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ANSWERS = os.path.join(HERE, "../claude-answers")
REPORT = re.compile(rb"\x1b\]7501;([^\x07\x1b]*)(?:\x07|\x1b\\)")
ID = re.compile(r"[A-Za-z0-9_.+-]{1,32}(?:/[A-Za-z0-9_.+-]{1,32}){0,7}")
SETTLED = 1.0
QUIET = "idle", "done"
LONGEST = 192


def answers():
    """What check-claude-answers.sh runs Claude Code with."""
    path = os.path.join(ANSWERS, "check.py")
    with open(path) as file:
        source, main = file.read().rsplit("main(sys.argv[1:])", 1)
    assert not main.strip(), "check.py ends with its main"
    given = {"__file__": path, "__name__": "claude-answers"}
    exec(compile(source, path, "exec"), given)
    return given


bench = answers()
call, expect = bench["call"], bench["expect"]


def words(text):
    return [{"type": "text", "text": text}]


def task(who):
    return "made-up task " + (who if who != "wordy" else "ü" * LONGEST)


def describes(title, who):
    """Claude Code cuts a long description itself: Kage throws a report with a longer one away."""
    return title == task(who) or len(title) > 60 and task(who).startswith(title.rstrip("….")) \
        and len(title.encode()) <= LONGEST


def agent(who, background, **more):
    return call("Agent", {
        "description": task(who), "prompt": "goes-" + who, "subagent_type": "general-purpose",
        "run_in_background": background, **more})


class Model(bench["Model"]):
    """Answers the main conversation and each subagent with their own scripts, each answer after its seconds."""

    def __init__(self):
        super().__init__()
        self.server.handle_error = lambda *_: None
        self.scripts, self.lock = {}, threading.Lock()
        self.works, self.asked = {}, {}

    def next(self, body):
        first = re.search(r"goes-([a-z]+)", json.dumps(body["messages"][0]))
        who = first.group(1) if first else "main"
        with self.lock:
            script = self.scripts.get(who) or []
            step = script.pop(0) if script else (0, words("ok " + who))
            asked = time.monotonic()
            self.asked.setdefault(who, []).append(asked)
        seconds, blocks = step
        blocks = blocks(body) if callable(blocks) else blocks
        time.sleep(seconds)
        with self.lock:
            self.works.setdefault(who, []).append((asked, time.monotonic()))
        return blocks


class Session(bench["Session"]):
    """Keeps when each report arrived."""

    def __init__(self):
        self.reports, self.taken = [], 0
        super().__init__(None)
        self.model.server.shutdown()
        self.model.server.server_close()
        self.model = Model()
        self.environment["ANTHROPIC_BASE_URL"] = self.model.url
        self.ended = False
        threading.Thread(target=self.look, daemon=True).start()

    def look(self):
        while not self.ended:
            found = [body.group(1).decode() for body in REPORT.finditer(self.shown)]
            now = time.monotonic()
            self.reports.extend((now, body) for body in found[self.taken:] if body != "?")
            self.taken = len(found)
            time.sleep(0.02)

    def close(self):
        self.ended = True
        super().close()


def read(body):
    fields = dict(pair.split("=", 1) for pair in body.split(":") if "=" in pair)
    for key in ("title", "msg"):
        if key in fields:
            fields[key] = base64.b64decode(fields[key] + "==").decode()
    return fields


def foreground():
    return {"main": [(0, [agent("a", False)])], "a": [(4, words("a is done"))]}


def background():
    return {"main": [(0, [agent("a", True), agent("b", True)])],
            "a": [(3, words("a is done"))], "b": [(7, words("b is done"))]}


def nested():
    return {"main": [(0, [agent("a", False)])], "a": [(1, [agent("b", False)]), (2, words("a is done"))],
            "b": [(5, words("b is done"))]}


def stopped():
    def stop(body):
        named = re.search(r"agentId: ([A-Za-z0-9]+)", json.dumps(body["messages"]))
        expect(named, "Claude Code tells the model the id of a subagent")
        return [call("TaskStop", {"task_id": named.group(1)})]

    return {"main": [(0, [agent("a", True)]), (4, stop)], "a": [(60, words("a is done"))]}


def woken():
    def write(_):
        return [call("SendMessage", {"to": "helper", "summary": "go on please now", "message": "go on"})]

    return {"main": [(0, [agent("a", True, name="helper")]), (0, words("started")), (3, write)],
            "a": [(2, words("a is done")), (4, words("a is done again"))]}


def wordy():
    return {"main": [(0, [agent("wordy", False)])], "wordy": [(3, words("wordy is done"))]}


def escaped():
    return {"main": [(0, [agent("a", False)])], "a": [(14, words("a is done"))]}


def escaped_beside():
    return {"main": [(0, [agent("a", True)]), (40, words("cut off"))], "a": [(14, words("a is done"))]}


def escaped_waiting():
    return {"main": [(0, [agent("a", True)]), (0, words("started"))], "a": [(14, words("a is done"))]}


CASES = {case.__name__: case for case in (
    foreground, background, nested, stopped, woken, wordy, escaped, escaped_beside, escaped_waiting)}
MAIN_ASKED_BEFORE_ESC = {"escaped": 1, "escaped_beside": 2, "escaped_waiting": 2}


def press_esc(session, asked, cuts_off):
    model = session.model
    expect(bench["until"](lambda: model.asked.get("a") and len(model.asked["main"]) >= asked, 20), "a subagent starts")
    time.sleep(2)
    before = len(session.shown)
    session.key(b"\x1b")
    if cuts_off:
        expect(bench["until"](lambda: b"nterrupted" in session.text(before), 5), "Esc cuts the answer off")


def record(name, reports, works):
    """Fills in the reports of one case, and from when until when the model worked for each subagent."""
    session = Session()
    session.reports = reports
    try:
        session.start()
        session.model.scripts = CASES[name]()
        expect(session.state("status") == "idle", "Claude is idle before a message")
        session.key(b"\x1b[200~go\x1b[201~")
        time.sleep(0.3)
        session.key(b"\r")
        expect(bench["until"](lambda: session.model.works.get("main"), 20), "Claude asks the model")
        if name in MAIN_ASKED_BEFORE_ESC:
            press_esc(session, MAIN_ASKED_BEFORE_ESC[name], cuts_off=name == "escaped_beside")
        quiet = bench["until"](lambda: is_over(session), 60, 0.2)
        expect(quiet, "the main session settles after the last subagent")
        works.update({who: list(spans) for who, spans in session.model.works.items() if who != "main"})
        if name == "stopped":
            told = next(at for at, body in session.reports if read(body)["state"] == "clear" and "id" in read(body))
            asked = next(at for at, body in session.reports if "title" in read(body))
            works["a"] = [(asked, told - SETTLED)]
    finally:
        session.close()


def is_over(session):
    """Nobody has asked the model and Claude has reported nothing for four seconds, and all scripts are used up."""
    left = any(script for who, script in session.model.scripts.items())
    last = max([at for at, _ in session.reports] + [end for spans in session.model.works.values() for _, end in spans])
    return not left and time.monotonic() - last > 4 and session.state("status") == "idle"


def judge(reports, works):
    """Reads the reports the way Kage does and holds the list beside what the model saw."""
    main, listed, titles, history = None, {}, {}, []
    for at, body in reports:
        report = read(body)
        state, id = report["state"], report.get("id")
        if id is None:
            expect(main or state == "idle", "the first a session says about itself is idle, not " + state)
            expect(state != "clear", "the main session doesn't end")
            expect(report.get("app") == "claude-code", "the main session names itself")
            main = state
            if state in QUIET:
                left = [titles[one] for one in listed]
                history.append((at, main, dict(listed), left))
                listed = {}
        else:
            expect(ID.fullmatch(id), "an id is one Kage takes")
            expect(state in ("working", "clear"), "a subagent says working or clear, not " + state)
            if state == "working":
                expect(report.get("app") == "claude-code", "a subagent's report names its app")
                expect(report.get("title"), "a subagent comes with its description")
                expect(main not in QUIET, "the main session says working before a subagent does")
                titles[id] = listed[id] = report["title"]
            else:
                expect(id in titles, "only a subagent that worked is cleared")
                listed.pop(id, None)
                titles[id] = None
        history.append((at, main, dict(listed), []))
    given = set(filter(None, (read(body).get("title") for _, body in reports)))
    expect(len(given) == len(works) and all(any(describes(title, who) for title in given) for who in works),
           "each subagent has its own description")
    expect(all(title is None for title in titles.values()), "each subagent that worked is cleared")

    def moment(at):
        return [entry for entry in history if entry[0] <= at][-1]

    for who, spans in works.items():
        for start, end in spans:
            at = start + SETTLED
            while at < end - 0.1:
                _, state, now, _ = moment(at)
                expect(any(describes(title, who) for title in now.values()), "%s is listed while it works" % who)
                expect(state not in QUIET, "the main session says %s while %s works" % (state, who))
                at += 0.1
    _, state, now, _ = history[-1]
    expect(state in QUIET and not now, "at the end the main session is quiet and nothing is listed")


def without(what, reports, works):
    if what == "ends":
        return [(at, body) for at, body in reports if read(body)["state"] != "clear"]
    if what == "ids":
        return [(at, re.sub(r":id=[^:]*", "", body)) for at, body in reports]
    if what == "descriptions":
        return [(at, re.sub(r":title=[^:]*", "", body)) for at, body in reports]
    if what == "first":
        return reports[1:]
    start, end = next(iter(works.values()))[0]
    return sorted(reports + [((start + end) / 2, "state=done:app=claude-code")])


def outline(reports):
    """States, which reports are about the same subagent, and lengths; never a text of Claude Code's."""
    numbers = {}
    for at, body in reports:
        report = read(body)
        who = "main" if "id" not in report else "subagent %d" % numbers.setdefault(report["id"], len(numbers) + 1)
        lengths = ", ".join(
            "%s of %d bytes" % (key, len(report[key].encode())) for key in ("title", "msg") if key in report)
        yield "  %6.2f  %s %s %s" % (at - reports[0][0], who, report["state"], lengths)


ALTERED = {"ends": "an end", "ids": "the ids", "descriptions": "the descriptions", "first": "the idle at the start",
           "quiet": "a main session that works on"}


def notices(what, reports, works):
    try:
        judge(without(what, reports, works), works)
    except bench["Changed"] as problem:
        return str(problem)
    return None


def main(arguments):
    is_red = arguments[:1] == ["--red"]
    folder = arguments[1] if arguments[:1] == ["--record"] and len(arguments) == 2 else None
    names = [] if folder else arguments[is_red:]
    unknown = [name for name in names if name not in CASES]
    if unknown:
        sys.exit("check-claude-subagents: no such case: %s (there are %s)" % (", ".join(unknown), ", ".join(CASES)))
    failed = False
    try:
        version = subprocess.run(
            [bench["claude_program"](), "--version"], capture_output=True, text=True, timeout=30, check=True)
    except (bench["CannotRun"], OSError, subprocess.SubprocessError) as problem:
        sys.exit("check-claude-subagents: Claude Code can't be run: %s" % problem)
    print("Claude Code " + version.stdout.strip(), flush=True)
    for name in names or list(CASES):
        reports, works = [], {}
        try:
            record(name, reports, works)
            judge(reports, works)
            problem = None
        except (bench["Changed"], bench["CannotRun"]) as found:
            problem = str(found).split(":")[0]
        if problem:
            failed = True
            print("%s\tCHANGED: %s" % (name, problem), flush=True)
            print("\n".join(outline(reports)), flush=True)
            continue
        if is_red:
            for what, label in ALTERED.items():
                found = notices(what, reports, works)
                failed |= not found
                print("%s without %s\t%s" % (name, label, "noticed: " + found if found else "NOT NOTICED"), flush=True)
            continue
        print("%s\tok, %d reports" % (name, len(reports)), flush=True)
        if folder:
            with open(os.path.join(folder, name + ".json"), "w") as file:
                json.dump([body for _, body in reports], file, indent=2)
                file.write("\n")
    sys.exit(1 if failed else 0)


main(sys.argv[1:])
