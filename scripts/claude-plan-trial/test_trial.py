"""Checks the plan trial without starting a Claude. usage: python3 -I test_trial.py

Every session here is a stand-in, every home a temporary folder, and ../trial-claude-plan.sh runs with --dry-run alone.
"""
import contextlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import types

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.dirname(HERE) + "/trial-claude-plan.sh"
HOME = tempfile.mkdtemp(prefix="kage-trial-test.", dir="/private/tmp")
os.environ["HOME"] = HOME
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import allow_plan_hook
import plan_probe
import trial_plan as trial
import tried_versions

VERSION = "2.1.358"
ADDED = ('["2.1.358"]\n', "0o100600")
PLANTED = '["2.1.300"]'
SCREENS = {
    "default": "⏸ manual mode on", "acceptEdits": "⏵⏵ accept edits on (shift+tab to cycle)",
    "auto": "⏵⏵ auto mode on (shift+tab to cycle)", "plan": "⏸ plan mode on (shift+tab to cycle)", "": ""}
failed = []
trial.until = lambda look, seconds: look()
trial.modes = trial.plan_rows = lambda *_: None
trial.installed = lambda: VERSION + " (Claude Code)"
time.sleep = lambda _: None


def never(*_):
    raise AssertionError("a Claude was about to be started")


plan_probe.pty.fork = never


def row(name, is_right, seen=""):
    print("ok  " if is_right else "FAIL", name, "" if is_right else "SEEN %r" % (seen,))
    if not is_right:
        failed.append(name)


class Fake:
    """Stands in for a session: a screen, what is typed, and a Claude that asks the trial's own hook and goes on in one
    mode."""
    goes_on = staticmethod(lambda start, sets: sets)
    version = VERSION
    made = []

    def __init__(self, how, start, sets, without=None, footer=None, hides=False, extra=()):
        self.how, self.mode, self.sets, self.without = how, start, sets, bool(without)
        self.footer = SCREENS[start] if footer is None else footer
        self.hides, self.extra, self.typed, self.told = hides, extra, [], None
        self.folder = tempfile.mkdtemp(prefix="kage-answers.", dir="/private/tmp")
        self.work, self.config = self.folder + "/work", self.folder + "/home/.claude"
        os.makedirs(self.work)
        os.makedirs(self.config + "/plans")
        self.path = self.config + "/plans/made-up.md"
        seen = [{"messages": "the plan goes to %s now" % self.path}]
        server = types.SimpleNamespace(shutdown=lambda: None)
        self.model = types.SimpleNamespace(seen=seen, script=[], result=self.result, server=server)
        self.observed, self.asked, self.says, self.later, self.waits = [], [], [], [], False
        self.pid, self.plan_there, self.said = None, False, ""
        names = ("HOME", "CLAUDE_CONFIG_DIR", "ZMX_DIR", "CLAUDE_CODE_PLUGIN_DIRS", "ANTHROPIC_BASE_URL")
        self.environment = {name: "" for name in names}
        Fake.made.append(self)

    @staticmethod
    def ask(asked, environment):
        """The hook in this process, where nothing waits."""
        said, stdin = io.StringIO(), sys.stdin
        os.environ.update(environment)
        sys.stdin = io.StringIO(asked)
        try:
            with contextlib.redirect_stdout(said):
                allow_plan_hook.main()
        finally:
            sys.stdin = stdin
        return said.getvalue()

    def result(self, tool):
        self.tool = tool
        return self.told

    def rows(self):
        told = {"type": "tool_result", "tool_use_id": self.tool["id"]}
        before = {"type": "permission-mode", "permissionMode": "plan"}
        return [before, {"type": "user", "message": {"content": [told]}}, *self.later]

    def check(self):
        pass

    def arguments(self):
        return []

    def start(self):
        pass

    def clean(self, text):
        return text

    def look(self):
        return self.footer

    def show(self, title):
        print(title)

    def state(self, field):
        return {"status": "idle", "version": self.version}.get(field)

    def is_waiting(self):
        return self.waits

    def notes(self, what):
        return {"observed": self.observed, "asked": self.asked, "says": self.says}[what]

    def write(self, path, given):
        with open(path, "w") as file:
            file.write(given)

    def type(self, text):
        self.typed.append(text)
        if text == "/plan":
            self.footer = SCREENS["plan"]

    def key(self, data):
        if data == b"\x1b":
            self.waits = False
        if data != b"\r":
            return
        self.model.script.pop(0)
        with open(self.path) as file:
            given = {"plan": file.read(), "planFilePath": self.path}
        asked = {"tool_name": "ExitPlanMode", "cwd": self.work, "permission_mode": "plan", "tool_input": given}
        self.said = self.ask(json.dumps(asked), {"KAGE_CHECK_FOLDER": self.folder, "KAGE_TRIAL_SETS": self.sets})
        decision = json.loads(self.said)["hookSpecificOutput"]["decision"] if self.said else {}
        self.asked.append({"input": asked, "pid": 1})
        self.says.append({"decision": decision, "wrote": self.said})
        self.waits = not decision
        now = self.goes_on(self.mode, self.sets) if decision else "plan"
        self.told = "User has approved your plan." if decision else None
        self.later = [{"type": "permission-mode", "permissionMode": now}]
        if not self.hides:
            self.footer = SCREENS[now]
        self.observed = [{"input": {"hook_event_name": name, "permission_mode": mode}} for name, mode in (
            ("UserPromptSubmit", "plan"), ("PreToolUse", now), ("Stop", now), *self.extra)]

    def end(self):
        shutil.rmtree(self.folder, ignore_errors=True)


def fake(start, sets, goes_on=None, **more):
    session = Fake("yes", start, sets, **more)
    if goes_on:
        session.goes_on = goes_on
    return session


def quiet(work):
    """What it gave back, or what it ended with, and all it printed."""
    said = io.StringIO()
    with contextlib.redirect_stdout(said), contextlib.redirect_stderr(said):
        try:
            result = work()
        except SystemExit as end:
            result = end
    return result, said.getvalue()


def ran(session):
    try:
        return quiet(lambda: trial.run(session))
    finally:
        session.end()


def starts():
    for start in trial.MODES:
        for name, footer in SCREENS.items():
            session = fake(start, "default", footer=footer)
            session.key = lambda _: None
            with contextlib.suppress(Exception):
                ran(session)
            row(
                "starts in %s, the screen says %r: typed %s" % (start, footer, session.typed),
                session.typed == (["/plan"] if name == start else []), session.typed)


def verdicts():
    def back(start, _): return start
    def default(*_): return "default"
    def plan(*_): return "plan"
    for start, sets, goes_on, more, wanted in [
            ("auto", "default", None, {}, "TAKEN"), ("default", "acceptEdits", None, {}, "TAKEN"),
            ("acceptEdits", "auto", None, {}, "TAKEN"), ("auto", "auto", None, {}, "SAME"),
            ("auto", "default", back, {}, "THE MODE FROM BEFORE"),
            ("acceptEdits", "auto", back, {}, "THE MODE FROM BEFORE"),
            ("acceptEdits", "auto", default, {}, "ANOTHER MODE"), ("auto", "auto", default, {}, "ANOTHER MODE"),
            ("auto", "default", plan, {}, "STILL PLANNING"), ("auto", "default", None, {"hides": True}, "UNCLEAR"),
            ("auto", "default", None, {"extra": (("Stop", "auto"),)}, "UNCLEAR"),
            ("acceptEdits", "auto", default, {"without": True}, "WITHOUT AUTO: Claude goes on in default"),
            ("acceptEdits", "auto", None, {"without": True}, "WITHOUT AUTO: Claude goes on in auto")]:
        found, said = ran(fake(start, sets, goes_on, **more))
        row("%s, sets %s, %s: %s" % (start, sets, more, wanted), str(found).startswith(wanted), found)
        row("   the result names Claude Code's version", "RESULT, Claude Code " + VERSION in said, said[-300:])
    session = fake("auto", "default")
    _, said = ran(session)
    row(
        "the log holds what the hook wrote, byte for byte",
        "wrote, byte for byte: " + session.said in said and session.said.endswith("\n"), said[-600:])
    row(
        "the log says which mode the session file names afterwards", "file afterwards: ['default']" in said,
        said[-600:])
    session = fake("auto", "default")
    session.ask = lambda asked, environment: subprocess.run(
        [HERE + "/allow_plan_hook.py"], input=asked, capture_output=True, text=True,
        env={**environment, "PATH": os.environ["PATH"]}).stdout
    found, _ = ran(session)
    row("the hook answers the same as a program of its own", str(found).startswith("TAKEN") and session.said, found)
    session = fake("auto", "bypassPermissions")
    found, _ = ran(session)
    row(
        "the hook sets no other mode", str(found).startswith("NOT APPROVED") and not session.says[0]["decision"],
        (found, session.says))


def hook():
    asked = {"tool_input": {"plan": "x", "planFilePath": "y", "more": [1]}}
    for mode in trial.MODES:
        said = allow_plan_hook.answer(asked, mode)["hookSpecificOutput"]["decision"]
        row("the hook sets %s, for the session, and hands the input back as it came" % mode, said == {
            "behavior": "allow", "updatedInput": asked["tool_input"],
            "updatedPermissions": [{"type": "setMode", "mode": mode, "destination": "session"}]}, said)
    given = {"tool_input": {"planFilePath": "/a/b", "plan": 'ä "x"\n'}}
    written = allow_plan_hook.written(allow_plan_hook.answer(given, "auto"))
    row("it writes its keys in order, no blanks, and escapes nothing that needn't be", written == (
        '{"hookSpecificOutput":{"decision":{"behavior":"allow","updatedInput":{"plan":"ä \\"x\\"\\n",'
        '"planFilePath":"/a/b"},"updatedPermissions":[{"destination":"session","mode":"auto","type":"setMode"}]},'
        '"hookEventName":"PermissionRequest"}}\n'), written)


def dry_runs():
    for name, change, passes in [
            ("as it is", str, True), ("as JSON", json.dumps, False), ("without its last line end", str.strip, False)]:
        session = fake("default", "auto")
        write = session.write
        session.write = lambda path, given: write(path, change(given))
        result, said = quiet(lambda: trial.dry_run(session))
        left = os.path.exists(session.folder + "/yes")
        session.end()
        row("dry run, the yes file written %s" % name, (result is None) == passes and not left, (result, left))
        row("   it shows the mode the hook would set", '"mode":"auto"' in said, said)


def sessions():
    for arm, model in [
            (("acceptEdits", "auto"), "claude-haiku-5-5"),
            (("acceptEdits", "auto", "without"), "claude-haiku-4-5")]:
        session = trial.Trial("yes", *arm)
        try:
            session.check()
            words = session.arguments()
            def after(name): return words[words.index(name) + 1]
            row(
                "a real session, made and not started, has the start mode, and its hook the other",
                after("--permission-mode") == "acceptEdits" and session.environment["KAGE_TRIAL_SETS"] == "auto", words)
            row("its model is " + model, after("--model") == model, words)
            tools = {"Read", "EnterPlanMode", "ExitPlanMode", "AskUserQuestion"}
            row("no tool that writes or runs", set(after("--tools").split(",")) == tools, words)
            row("its hook is the one that approves", os.path.basename(
                os.readlink(session.kage + "/bin/supacode")) == "allow_plan_hook.py")
            with open(session.kage + "/hooks/hooks.json") as file:
                named = [entry["matcher"] for entry in json.load(file)["hooks"]["PermissionRequest"]]
            row("the hook comes for a plan alone", named == ["ExitPlanMode"], named)
            os.environ["CLAUDECODE"] = "1"
            try:
                result, _ = quiet(session.start)
            except AssertionError as problem:
                result = problem
            is_refused = isinstance(result, SystemExit) and "only the owner" in str(result)
            row("from Claude Code a session that approves doesn't start", is_refused, result)
        finally:
            session.model.server.shutdown()
            shutil.rmtree(session.folder, ignore_errors=True)
    session = trial.Trial("rehearsal", "default", "default")
    row("a rehearsal has the hook that can only refuse", os.path.basename(
        os.readlink(session.kage + "/bin/supacode")) == "plan_hook.py")
    session.model.server.shutdown()
    shutil.rmtree(session.folder, ignore_errors=True)


def words():
    everything = trial.ALL_ARMS
    row("ten sessions", len(everything) == 10 and len(set(everything)) == 10, everything)
    for given, wanted in [
            ([], ("yes", everything)), (["--dry-run"], ("dry-run", everything)),
            (["auto", "default"], ("yes", [("auto", "default")])),
            (["--dry-run", "auto", "default"], ("dry-run", [("auto", "default")])),
            (["--rehearsal"], ("rehearsal", [("default", "default")])),
            (["auto"], None), (["auto", "bypassPermissions"], None), (["plan", "default"], None),
            (["--dry-run", "auto", "dontAsk"], None), (["auto", "default", "auto"], None), (["rehearsal"], None),
            (["--dryrun"], None), (["auto", "default", "--dry-run"], None), (["--rehearsal", "auto", "auto"], None)]:
        row("%s: %s" % (" ".join(given) or "no words", wanted and wanted[0]), trial.parsed(given) == wanted, given)


def reached(*_):
    row("a session was made", False)
    raise SystemExit("a session was made")


def refusals():
    owner = {"PATH": "/usr/bin"}
    for name, given, environment, has_terminal, wanted in [
            ("from Claude Code", [], {"CLAUDECODE": "1"}, True, "only the owner"),
            ("from Claude Code, one session", ["auto", "default"], {"CLAUDECODE": "1"}, True, "only the owner"),
            ("without a terminal", [], owner, False, "no terminal"),
            ("from Claude Code without a terminal", [], {"CLAUDECODE": "1"}, False, "only the owner")]:
        def asked(_): row("it asked for a yes", False)
        result, _ = quiet(lambda: trial.main(
            given, environment=environment, has_terminal=has_terminal, ask=asked, make=reached, home=HOME,
            logs=HOME + "/refused"))
        row("%s nothing starts" % name, isinstance(result, SystemExit) and wanted in str(result), result)
    result, _ = quiet(lambda: trial.main(
        [], environment=owner, has_terminal=True, ask=lambda _: False, make=reached, home=HOME, logs=HOME + "/refused"))
    row("without a typed yes nothing starts", isinstance(result, SystemExit) and "Stopped" in str(result), result)
    row("and nothing is written", not os.path.exists(HOME + "/refused") and not os.path.exists(HOME + "/.kage"))
    for how in ("dry-run", "rehearsal"):
        row("a %s needs no owner" % how, trial.refusal(how, {"CLAUDECODE": "1"}, False) is None)


def series():
    arms = [("auto", "default"), ("default", "acceptEdits"), ("acceptEdits", "auto", "without")]
    def after(results):
        done, results = trial.Series("yes", arms, None), list(results)
        def one(_):
            result = results.pop(0)
            if isinstance(result, BaseException):
                raise result
            return result
        done.one = one
        result, said = quiet(done.every)
        return done, said, result
    done, _, _ = after([None, "ANOTHER MODE: x", "TAKEN"])
    row(
        "a session that stops approves nothing and the next one comes",
        done.found == [None, "ANOTHER MODE: x", "TAKEN"], done.found)
    row("   and the series ended well", done.ended_well)
    done, said, _ = after([PermissionError("made up"), "TAKEN", "TAKEN"])
    broke = "BROKE OFF, no result: PermissionError: made up"
    row("an error ends its own session only", done.found == [broke, "TAKEN", "TAKEN"], done.found)
    row("   the log says where, and the series didn't end well", "in one" in said and not done.ended_well, said)
    alive = plan_probe.alive
    plan_probe.started[:], plan_probe.alive = [4711], lambda pid: pid == 4711
    for result in ("TAKEN", PermissionError("made up")):
        done, said, _ = after([result])
        row(
            "a Claude left running after %r: no other is started, its number is named" % result,
            len(done.found) == 1 and "NO MORE SESSIONS" in said and "4711" in said and not done.ended_well, said)
    plan_probe.started[:], plan_probe.alive = [], alive
    done, _, result = after([SystemExit("STOP: made up")])
    is_ended = done.found == [] and isinstance(result, SystemExit) and not done.ended_well
    row("a guard that says STOP ends the series", is_ended, done.found)


def choices():
    every = trial.ALL_ARMS[:9]
    good = {arm: "SAME: x" if arm[0] == arm[1] else "TAKEN: x" for arm in every}
    def may(change): return trial.choices({**good, **change})
    all_three = {"default": True, "acceptEdits": True, "auto": True}
    row("all shown: all three may be offered", may({}) == all_three)
    for bad in (None, "ANOTHER MODE: x", "UNCLEAR: x", "NOT APPROVED: x", "STILL PLANNING", "THE MODE FROM BEFORE"):
        row("one start of auto says %s: only auto may not be" % bad, may({("default", "auto"): bad}) == {
            **all_three, "auto": False})
    row("a start that wasn't tried offers nothing", not any(trial.choices({("auto", "default"): "TAKEN"}).values()))
    row("the session without auto doesn't count", may({("acceptEdits", "auto", "without"): "WITHOUT: x"}) == all_three)


def whole_run(words=(), home=None, how="yes", **changes):
    """The whole trial with stand-ins for its sessions, in a home of its own."""
    home = home or tempfile.mkdtemp(prefix="home.", dir=HOME)
    kind = type("Made", (Fake,), {name: staticmethod(it) if callable(it) else it for name, it in changes.items()})
    result, said = quiet(lambda: trial.main(
        list(words), environment={}, has_terminal=True, ask=lambda _: True, make=kind, home=home,
        logs=tempfile.mkdtemp(prefix="logs.", dir=home)))
    return home, result, said


def file_of(home):
    path = home + "/.kage/" + tried_versions.NAME
    if not os.path.lexists(path):
        return None
    with open(path) as file:
        return file.read(), oct(os.lstat(path).st_mode)


def the_file():
    home, result, said = whole_run()
    row("a whole run that says yes adds its version, for its owner alone", file_of(home) == ADDED, file_of(home))
    row("   it says so and ends well", result == 0 and "Added Claude Code 2.1.358" in said, (result, said[-500:]))
    row("   nothing else is left beside it", os.listdir(home + "/.kage") == [tried_versions.NAME])
    whole_run(home=home)
    row("the same version comes once", file_of(home)[0] == '["2.1.358"]\n', file_of(home))
    whole_run(home=home, version="2.1.360")
    row("another one comes beside it", file_of(home) == ('["2.1.358", "2.1.360"]\n', "0o100600"), file_of(home))

    def only(*allowed):
        return lambda start, sets: sets if sets in allowed or start == sets else start
    home, result, _ = whole_run(goes_on=only("default", "acceptEdits"))
    row("no for auto alone still adds it", file_of(home) is not None and result == 0, file_of(home))
    for name, given, changes in [
            ("no for acceptEdits", (), {"goes_on": only("default", "auto")}),
            ("no for default", (), {"goes_on": only("acceptEdits", "auto")}),
            ("one session alone", ("auto", "default"), {}), ("a rehearsal", ("--rehearsal",), {}),
            ("a dry run", ("--dry-run",), {}), ("a version that isn't whole", (), {"version": "2.1.358-beta"}),
            ("a session without a version", (), {"version": None})]:
        with contextlib.suppress(Exception):
            home, _, said = whole_run(given, **changes)
        row("%s adds nothing" % name, not os.path.exists(home + "/.kage"), file_of(home))
        home, _, _ = whole_run(given, home=planted(PLANTED), **changes)
        row("   and leaves what is there", file_of(home)[0] == PLANTED, file_of(home))

    versions = iter(["2.1.358"] * 5 + ["2.1.360"] * 5)
    class Updated(Fake):
        def __init__(self, *arm):
            super().__init__(*arm)
            self.version = next(versions)
    home = tempfile.mkdtemp(prefix="home.", dir=HOME)
    quiet(lambda: trial.main(
        [], environment={}, has_terminal=True, ask=lambda _: True, make=Updated, home=home, logs=home + "/logs"))
    row("a Claude Code that was updated on the way adds nothing", file_of(home) is None, file_of(home))

    class Broken(Fake):
        def start(self):
            if self.without:
                raise PermissionError("made up")
    home = tempfile.mkdtemp(prefix="home.", dir=HOME)
    quiet(lambda: trial.main(
        [], environment={}, has_terminal=True, ask=lambda _: True, make=Broken, home=home, logs=home + "/logs"))
    row("a run with a session that broke off adds nothing", file_of(home) is None, file_of(home))


def planted(text, mode=0o600):
    home = tempfile.mkdtemp(prefix="home.", dir=HOME)
    os.mkdir(home + "/.kage", 0o755)
    path = home + "/.kage/" + tried_versions.NAME
    with open(path, "w") as file:
        file.write(text)
    os.chmod(path, mode)
    return home


def broken_files():
    for name, text, mode in [
            ("broken", "[", 0o600), ("empty", "", 0o600), ("more than versions", '["2.1.300", "x"]', 0o600),
            ("no list", '{"2.1.300": 1}', 0o600), ("numbers", "[2]", 0o600), ("not text", "\udcff", 0o600),
            ("one others can write", PLANTED, 0o622), ("one others can read", PLANTED, 0o644),
            ("too long", json.dumps(["2.1.300"] * 2000), 0o600)]:
        home = planted("" if name == "not text" else text, mode)
        if name == "not text":
            with open(home + "/.kage/" + tried_versions.NAME, "wb") as file:
                file.write(b"\xff\xfe")
        row("a file that is %s holds nothing" % name, tried_versions.held(home + "/.kage") == [])
        tried_versions.add(VERSION, home + "/.kage")
        row("   and only the new version comes into its place", file_of(home) == ADDED, file_of(home))
    home, other = planted(PLANTED), tempfile.mkdtemp(prefix="other.", dir=HOME)
    path = home + "/.kage/" + tried_versions.NAME
    os.rename(path, other + "/linked")
    os.symlink(other + "/linked", path)
    row("a link holds nothing", tried_versions.held(home + "/.kage") == [])
    tried_versions.add(VERSION, home + "/.kage")
    with open(other + "/linked") as file:
        is_kept = file.read() == PLANTED
    row("   it is taken away, and what it led to stays as it was", is_kept and not os.path.islink(path))
    for version in ("2.1", "2.1.358.1", "2.1.x", "", "2.1.35８", "2.1." + "3" * 20, "2.1.358\n", None):
        row("%r is no whole version" % version, not tried_versions.is_whole(version))


def logs():
    place, shown = tempfile.mkdtemp(prefix="logs.", dir=HOME), io.StringIO()
    both = trial.Both(shown, place)
    both.write("head ")
    both.session(1, ("auto", "default"))
    both.write("one ")
    both.session(2, ("default", "acceptEdits"))
    both.write("two ")
    both.session(None)
    both.write("end")
    held = {}
    for name in sorted(os.listdir(place)):
        with open(place + "/" + name) as file:
            held[name] = file.read()
    row("a log for all and one for each session", shown.getvalue() == "head one two end" and held == {
        "all.log": "head one two end", "01-auto-to-default.log": "one ", "02-default-to-acceptEdits.log": "two "}, held)
    home, _, said = whole_run()
    folder = re.search(r"^The logs: (.*)", said, re.M).group(1)
    row(
        "a run's logs are in a folder of their own, one of each session",
        folder.startswith(home + "/logs.") and len(os.listdir(folder)) == 11, folder)


def script():
    def dry(*words):
        return subprocess.run(
            ["bash", SCRIPT, "--dry-run", *words], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    done = dry("auto", "bypassPermissions")
    row("the script passes on what is wrong: usage, exit 2", done.returncode == 2 and "usage" in done.stderr, done)
    done = dry()
    shown = re.findall(r"^SESSION \d+: (.*)", done.stdout, re.M)
    row(
        "its dry run shows the ten sessions in order", done.returncode == 0
        and shown == [trial.spoken(arm) for arm in trial.ALL_ARMS], (done.stdout[-600:], done.stderr[-600:]))
    row("   and writes nothing into the home", not os.path.exists(HOME + "/.kage"))


try:
    for check in (
            starts, verdicts, hook, dry_runs, sessions, words, refusals, series, choices, the_file, broken_files, logs,
            script):
        try:
            check()
        except (Exception, SystemExit) as problem:
            row(check.__name__, False, "%s: %s" % (type(problem).__name__, problem))
finally:
    for made in Fake.made:
        made.end()
    shutil.rmtree(HOME, ignore_errors=True)
print("%d failed" % len(failed))
sys.exit(1 if failed else 0)
