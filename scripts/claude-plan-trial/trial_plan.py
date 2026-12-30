"""The work of ../trial-claude-plan.sh, which tries on this Mac whether Claude goes on in the mode an approval sets.

usage: trial-claude-plan.sh [--dry-run | --rehearsal] [<start mode> <mode to set>]
Approves a made-up plan by a hook, in a throwaway Claude Code, and prints the mode Claude goes on in.
Modes: default, acceptEdits, auto. Without modes: ten sessions, each start with each mode to set, and one without
auto mode.
For the owner alone: it asks for a typed yes at a terminal. --dry-run starts no session and approves nothing.
--rehearsal goes the same way once, from default, with a hook that can only refuse.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import allow_plan_hook
import plan_probe
import tried_versions
from plan_probe import PLAN, Script, call, modes, plan_rows, until

WARNING = """
This starts the installed Claude Code COUNT, one after the other, each in a new folder under /private/tmp with a home of
its own:
ARMS
No real model answers: a stand-in on this Mac does, and Claude has no tool that writes or runs anything, in no mode.
The script types /plan, the stand-in hands over a made-up plan of two steps ("Say hello"),
and a hook APPROVES that plan by itself, with the plan unchanged and the mode named above set for the session.
Then it prints which mode Claude goes on in, ends that Claude and deletes the folder.
When a Claude isn't in the mode it should start in, that session ends with nothing approved, and the next one comes.
An error ends its own session only. If a Claude is still running after its session, no other is started.
What it prints also goes into a folder below .build/claude-plan-trial, all of it and each session alone; the last line
names it.
When all ten sessions ran and a card may offer both "default" and "acceptEdits", the version of this Claude Code is
added to ~/.kage/claude-plan-versions.json. Kage then offers those two choices with it.
Your own Claude sessions, settings and files are not touched.
"""
MODES = allow_plan_hook.MODES
FOOTERS = {
    "manual mode on": "default", "accept edits on": "acceptEdits", "auto mode on": "auto", "plan mode on": "plan"}
ALL_ARMS = [(start, sets) for start in ("auto", "default", "acceptEdits") for sets in MODES] + [
    ("acceptEdits", "auto", "without")]
BROKE_OFF = "BROKE OFF, no result"
MODEL, MODEL_WITHOUT_AUTO = "claude-haiku-5-5", "claude-haiku-4-5"


def parsed(words):
    """What to do and with which sessions, None for words that mean nothing here."""
    how, words = {"--dry-run": "dry-run", "--rehearsal": "rehearsal"}.get(words[0] if words else ""), list(words)
    if how:
        words.pop(0)
    if how == "rehearsal":
        return (how, [("default", "default")]) if not words else None
    if not words:
        return how or "yes", ALL_ARMS
    return (how or "yes", [tuple(words)]) if len(words) == 2 and not set(words) - set(MODES) else None


def refusal(how, environment, has_terminal):
    """Why nothing may be started, None when it may."""
    if how != "yes":
        return None
    if environment.get("CLAUDECODE"):
        return "Claude Code started this; only the owner may, in a terminal of their own."
    return None if has_terminal else "There is no terminal here to type yes at."


def spoken(arm):
    without = ", with a model that has no auto mode" if arm[2:] else ""
    return "starts in %s, the approval sets %s%s" % (*arm[:2], without)


def said_yes(arms):
    count = {1: "once"}.get(len(arms), "%d times" % len(arms))
    each = "\n".join("  %d. it %s" % (at, spoken(arm)) for at, arm in enumerate(arms, 1))
    print(WARNING.replace("COUNT", count).replace("ARMS", each))
    with open("/dev/tty") as keyboard:
        print("Type yes to start, anything else to stop: ", end="", flush=True)
        return keyboard.readline().rstrip("\n") == "yes"


class Both:
    """The terminal and a folder of logs: one of everything, one of each session."""

    def __init__(self, terminal, folder):
        self.terminal, self.folder = terminal, folder
        self.all, self.one = open(folder + "/all.log", "x", buffering=1), None

    def session(self, at, arm=()):
        if self.one:
            self.one.close()
        self.one = None
        if at:
            name = "%s/%02d-%s.log" % (self.folder, at, "-".join((arm[0], "to", *arm[1:])))
            self.one = open(name, "x", buffering=1)

    def write(self, text):
        for log in filter(None, (self.all, self.one)):
            log.write(text)
            log.flush()
        return self.terminal.write(text)

    def flush(self):
        self.terminal.flush()


class Trial(plan_probe.Session):
    def __init__(self, how, start, sets, without=None):
        self.how, self.sets, self.without = how, sets, bool(without)
        super().__init__(start, "allow_plan_hook.py" if how != "rehearsal" else "plan_hook.py")
        self.environment["KAGE_TRIAL_SETS"] = sets
        self.environment["CLAUDE_CODE_AUTO_MODE_SERVER"] = "0"

    def arguments(self, *more):
        words = super().arguments(*more)
        words[words.index("--model") + 1] = MODEL_WITHOUT_AUTO if self.without else MODEL
        return words

    def start(self):
        problem = refusal(self.how, os.environ, True)
        if problem:
            sys.exit("trial-claude-plan: refused. " + problem)
        return super().start()


def give_yes(session):
    session.write(session.folder + "/yes", PLAN)


def dry_run(session):
    session.check()
    print("No session is started. The trial would run:")
    print(" ", " ".join(json.dumps(session.clean(word)) for word in session.arguments()))
    for name in ("HOME", "CLAUDE_CONFIG_DIR", "ZMX_DIR", "CLAUDE_CODE_PLUGIN_DIRS"):
        print("  %s=%s" % (name, session.clean(session.environment[name])))
    print("  the stand-in model answers at", session.environment["ANTHROPIC_BASE_URL"])
    given = {"plan": PLAN, "planFilePath": session.config + "/plans/made-up.md"}
    asked = {"tool_name": "ExitPlanMode", "cwd": session.work, "tool_input": given}
    said = allow_plan_hook.written(allow_plan_hook.answer(asked, session.sets))
    print("  the hook would say:", session.clean(said), end="")
    objection = allow_plan_hook.objection(asked, session.folder)
    print("  and without your yes it says nothing, because:", objection)
    give_yes(session)
    problem = allow_plan_hook.objection(asked, session.folder)
    os.remove(session.folder + "/yes")
    if problem:
        sys.exit("trial-claude-plan: STOP. With your yes the hook would still say nothing, because: " + problem)
    print("  With your yes the hook takes the made-up plan: the file it looks for held the same text. It is gone.")


def on_screen(session):
    return [mode for words, mode in FOOTERS.items() if words in session.look()]


def verdict(start, sets, told, named, screen, without=False):
    if "approved" not in (told or "").lower():
        return "NOT APPROVED: Claude was told of no approval"
    seen = set(named) | set(screen)
    if not named or not screen or len(seen) != 1:
        return "UNCLEAR: hooks say %s, the screen says %s" % (named or "nothing", screen or "nothing")
    now = seen.pop()
    if now == "plan":
        return "STILL PLANNING"
    if without:
        return "WITHOUT AUTO: Claude goes on in %s after an approval that set %s" % (now, sets)
    if now == sets == start:
        return "SAME: Claude goes on in %s, which it was set to and was in before" % now
    if now == sets:
        return "TAKEN: Claude goes on in %s, the mode the approval set" % now
    return ("THE MODE FROM BEFORE came back: %s, not %s" if now == start else "ANOTHER MODE: %s, not %s") % (now, sets)


def choices(found):
    """Which modes a card may offer: those Claude went on in after every start."""
    return {
        sets: all(str(found.get((start, sets))).startswith(("TAKEN", "SAME")) for start in MODES) for sets in MODES}


def later_modes(session, tool):
    rows = session.rows()
    told = [
        at for at, row in enumerate(rows) for part in (row.get("message") or {}).get("content") or []
        if isinstance(part, dict) and part.get("type") == "tool_result" and part.get("tool_use_id") == tool["id"]]
    return [row["permissionMode"] for row in rows[told[0]:] if row.get("type") == "permission-mode"] if told else []


def run(session):
    """One session up to the mode Claude goes on in. None when it stopped with no plan approved."""
    page = session.work + "/page.txt"
    with open(page, "w") as file:
        file.write("one\n")
    tool = call("ExitPlanMode", {})

    def bring():
        path = re.findall(r'(/[^"\\\s]*?/plans/[^"\\\s]+?\.md)', json.dumps(session.model.seen[-1]))[-1]
        if not os.path.realpath(path).startswith(os.path.realpath(session.config) + "/plans/"):
            raise ValueError("not a plan file of the trial")
        session.plan_there = True
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as file:
            file.write(PLAN)
        if session.how == "yes":
            give_yes(session)
        return [tool]

    session.start()
    modes(session, "as it started")
    print("   the session names itself Claude Code", session.state("version"))
    if on_screen(session) != [session.mode]:
        session.show("Claude is not in %s, so this session stops here, with no plan approved" % session.mode)
        return None
    session.type("/plan")
    if "plan mode on" not in session.look():
        session.show("no plan mode, so this session stops here, with no plan approved")
        return None
    session.model.script = Script([bring, [call("Read", {"file_path": page})]])
    session.key(b"\x1b[200~go\x1b[201~")
    time.sleep(0.5)
    session.key(b"\r")
    if session.how == "rehearsal":
        hook = until(lambda: session.notes("asked"), 20)[0]
        session.write(session.folder + "/answer-%d" % hook["pid"], {"refuse": "A rehearsal."})
    told = until(lambda: session.model.result(tool), 30)
    until(lambda: session.state("status") == "idle", 15)
    time.sleep(2)
    return outcome(session, tool, told)


def outcome(session, tool, told):
    print("   the hook was handed:", session.clean(json.dumps([note["input"] for note in session.notes("asked")])))
    print("   the hook said:", session.clean(json.dumps([note["decision"] for note in session.notes("says")])))
    for note in session.notes("says"):
        if note.get("wrote"):
            print("   the hook wrote, byte for byte:", session.clean(note["wrote"]), end="")
    print("   Claude was told:", session.clean(json.dumps(told)))
    if session.is_waiting():
        session.show("a prompt is open; it is left with Esc")
        session.key(b"\x1b")
        time.sleep(2)
    session.show("the Mac shows afterwards")
    modes(session, "AFTERWARDS")
    plan_rows(session, "afterwards")
    after = [
        note["input"].get("permission_mode") for note in session.notes("observed")
        if note["input"]["hook_event_name"] in ("PreToolUse", "Stop")]
    print("\n   Mode Claude names to its hooks afterwards:", after or "none seen")
    print("   Mode on the screen afterwards:", on_screen(session) or "none seen")
    print("   Modes in the session file afterwards:", later_modes(session, tool) or "none seen")
    found = verdict(session.mode, session.sets, told, after, on_screen(session), session.without)
    arm = (session.mode, session.sets, *["without"] * session.without)
    print("RESULT, Claude Code %s, %s: %s" % (session.state("version"), spoken(arm), found))
    return found


def left_running():
    return [pid for pid in plan_probe.started if plan_probe.alive(pid)]


class Series:
    """Sessions one after the other, what each found, and which versions they named."""

    def __init__(self, how, arms, make, session_log=lambda at, arm=(): None):
        self.how, self.arms, self.make, self.session_log = how, arms, make, session_log
        self.found, self.versions = [], set()

    def one(self, arm):
        session = self.make(self.how, *arm)
        try:
            if self.how == "dry-run":
                return dry_run(session)
            found = run(session)
            self.versions.add(session.state("version"))
            return found
        finally:
            if session.pid:
                session.close()
            else:
                session.model.server.shutdown()
                shutil.rmtree(session.folder, ignore_errors=True)

    def every(self):
        for at, arm in enumerate(self.arms, 1):
            self.session_log(at, arm)
            print("\nSESSION %d: %s" % (at, spoken(arm)))
            print("Claude Code", installed(), time.strftime("%Y-%m-%d %H:%M:%S"))
            try:
                self.found.append(self.one(arm))
            except Exception as problem:
                traceback.print_exc()
                self.found.append("%s: %s: %s" % (BROKE_OFF, type(problem).__name__, problem))
            if left_running():
                print("NO MORE SESSIONS: still running: %s" % left_running())
                break
        self.session_log(None)

    @property
    def ended_well(self):
        broke_off = any(str(said).startswith(BROKE_OFF) for said in self.found)
        return len(self.found) == len(self.arms) and not broke_off and not left_running()

    def version_to_add(self):
        """The version a card may offer both "default" and "acceptEdits" with, or why there is none."""
        if self.how != "yes" or self.arms != ALL_ARMS:
            return None, "this wasn't the whole trial."
        if not self.ended_well:
            return None, "a session didn't run to its end."
        may = choices(dict(zip(self.arms, self.found)))
        if not (may["default"] and may["acceptEdits"]):
            return None, "a card may not offer both default and acceptEdits."
        version = self.versions.pop() if len(self.versions) == 1 else None
        if not tried_versions.is_whole(version):
            return None, "the sessions didn't all name one whole version."
        return version, None


def installed():
    program = plan_probe.bench["claude_program"]()
    said = subprocess.run([program, "--version"], capture_output=True, text=True, timeout=30).stdout.strip()
    return said or "of an unknown version"


def report(series, began, folder):
    print("\nALL RESULTS, Claude Code %s, %d s" % (installed(), time.monotonic() - began))
    for arm, said in zip(series.arms, series.found + [None] * len(series.arms)):
        print("  %s: %s" % (spoken(arm), said or "NOT TRIED, nothing was approved"))
    if series.arms == ALL_ARMS:
        for mode, may in choices(dict(zip(series.arms, series.found))).items():
            print("  A card may offer %s: %s" % (mode, "yes" if may else "no"))
    version, problem = series.version_to_add()
    if version:
        tried_versions.add(version, folder)
        print("Added Claude Code %s to %s/%s" % (version, folder, tried_versions.NAME))
    else:
        print("The file of tried versions was left as it is:", problem)


def main(words, environment=os.environ, has_terminal=None, ask=said_yes, make=Trial, home=None, logs=None):
    if words[:1] in (["-h"], ["--help"]):
        print(__doc__.split("\n\n", 1)[1], end="")
        return 0
    task = parsed(words)
    if task is None:
        print(__doc__.split("\n\n", 1)[1], end="", file=sys.stderr)
        return 2
    how, arms = task
    if has_terminal is None:
        has_terminal = sys.stdin.isatty() and sys.stdout.isatty()
    problem = refusal(how, environment, has_terminal)
    if problem:
        sys.exit("trial-claude-plan: refused. " + problem)
    if how == "yes" and not ask(arms):
        sys.exit("Stopped. Nothing was started.")
    home = home or os.path.expanduser("~")
    if how == "dry-run":
        series = Series(how, arms, make)
        series.every()
        return 0 if series.ended_well else 1
    logs = "%s/%s-%s" % (
        logs or os.path.join(HERE, "../../.build/claude-plan-trial"), how, time.strftime("%Y%m%d-%H%M%S"))
    logs = os.path.normpath(logs)
    os.makedirs(logs)
    return logged(how, arms, make, home, logs)


def logged(how, arms, make, home, logs):
    settings = home + "/.claude/settings.json"
    before = os.stat(settings).st_mtime_ns if os.path.exists(settings) else None
    terminal = sys.stdout, sys.stderr
    both = Both(sys.stdout, logs)
    sys.stdout = sys.stderr = both
    try:
        began, series = time.monotonic(), Series(how, arms, make, both.session)
        series.every()
        report(series, began, home + "/.kage")
        after = os.stat(settings).st_mtime_ns if os.path.exists(settings) else None
        print("Left running: %s. Your own ~/.claude/settings.json is untouched: %s." % (
            left_running() or "nothing", after == before))
        print("The logs:", logs)
        return 0 if series.ended_well else 1
    finally:
        sys.stdout, sys.stderr = terminal


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
