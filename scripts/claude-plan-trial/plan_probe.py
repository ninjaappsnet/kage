"""A throwaway Claude Code that gets as far as a plan, and what can be seen of it. Used by trial_plan.py.

Once a plan is there no key but Esc is sent.
"""
import fcntl
import glob
import json
import os
import pty
import re
import struct
import sys
import termios
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
CHECK = os.path.join(os.path.dirname(HERE), "claude-answers/check.py")
ROWS, COLUMNS = 50, 160
PLAN = "# Say hello\n\n1. Write **hello** into a page\n2. Read it again\n"
TOOLS = "Read,EnterPlanMode,ExitPlanMode,AskUserQuestion"
WRITING = {"Edit", "Write", "Bash", "NotebookEdit", "Monitor"}
LEFT_OUT = {
    "message", "attachment", "shape", "uuid", "parentUuid", "version", "gitBranch", "cwd", "userType", "entrypoint",
    "session_id", "sessionId"}
started = []


def answers():
    """What check-claude-answers.sh runs Claude Code with, for a session whose first tool is Read."""
    with open(CHECK) as file:
        source, main = file.read().rsplit("main(sys.argv[1:])", 1)
    assert not main.strip(), "check.py ends with its main"
    first_tool = 'tool.get("name") == "Bash"'
    assert source.count(first_tool) == 1
    given = {"__file__": CHECK, "__name__": "claude-answers"}
    exec(compile(source.replace(first_tool, 'tool.get("name") == "Read"'), CHECK, "exec"), given)
    return given


bench = answers()
call, until = bench["call"], bench["until"]


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except (ProcessLookupError, TypeError):
        return False


class PlanIsThere(Exception):
    pass


class Script(list):
    """Turns of the model; one can be made when it is due."""

    def pop(self, at=-1):
        turn = super().pop(at)
        return turn() if callable(turn) else turn


class Session(bench["Session"]):
    def __init__(self, mode, hook):
        self.plan_there = False
        super().__init__(None, mode=mode)
        with open(bench["PLUGIN"] + "/hooks/hooks.json") as file:
            hooks = json.load(file)
        entry = hooks["hooks"]["PermissionRequest"][0]
        hooks["hooks"]["PermissionRequest"] = [{**entry, "matcher": "ExitPlanMode"}]
        self.write(self.kage + "/hooks/hooks.json", hooks)
        os.remove(self.kage + "/bin/supacode")
        os.symlink(HERE + "/" + hook, self.kage + "/bin/supacode")
        assert os.access(self.kage + "/bin/supacode", os.X_OK)
        self.environment["CLAUDE_CODE_PLUGIN_DIRS"] = self.kage + ":" + self.observer()
        self.environment["ZMX_DIR"] = self.folder + "/zmx"
        os.makedirs(self.environment["ZMX_DIR"])
        self.settings = self.home + "/settings-of-the-probe.json"
        self.write(self.settings, {"remoteControlAtStartup": False, "tui": "fullscreen"})

    def observer(self):
        folder = self.folder + "/observer"
        os.makedirs(folder + "/.claude-plugin")
        os.makedirs(folder + "/hooks")
        self.write(folder + "/.claude-plugin/plugin.json", {
            "name": "observer", "version": "1.0.0", "description": "notes"})
        hook = {"type": "command", "command": "python3 -I '%s/plan_hook.py'" % HERE}
        self.write(folder + "/hooks/hooks.json", {"description": "notes", "hooks": {
            "UserPromptSubmit": [{"hooks": [hook]}], "Stop": [{"hooks": [hook]}],
            "PreToolUse": [{"matcher": "Read", "hooks": [hook]}]}})
        return folder

    def arguments(self, *more):
        return [
            bench["claude_program"](), "--model", bench["MODEL"], "--permission-mode", self.mode,
            "--setting-sources", "", "--settings", self.settings, "--tools", TOOLS]

    def check(self):
        for name in ("HOME", "CLAUDE_CONFIG_DIR", "ZMX_DIR", "TMPDIR", "KAGE_CHECK_FOLDER"):
            place = os.path.realpath(self.environment[name])
            if not place.startswith("/private/tmp/kage-answers."):
                sys.exit("STOP: %s is %s" % (name, place))
        if not self.environment["ANTHROPIC_BASE_URL"].startswith("http://127.0.0.1:"):
            sys.exit("STOP: not the stand-in")
        words = self.arguments()
        if set(words[words.index("--tools") + 1].split(",")) & WRITING:
            sys.exit("STOP: a writing tool")

    def start(self):
        self.check()
        arguments = self.arguments()
        self.pid, self.terminal = pty.fork()
        if self.pid == 0:
            try:
                fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLUMNS, 0, 0))
                os.chdir(self.work)
                os.execve(arguments[0], arguments, self.environment)
            finally:
                os._exit(127)
        started.append(self.pid)
        threading.Thread(target=self.read, daemon=True).start()
        idle = until(lambda: self.state("status") == "idle", 40)
        time.sleep(2)
        look = self.look()
        if not idle or "trust" in look.lower():
            print(look)
            raise bench["CannotRun"]("no idle Claude, or a trust question")
        return self

    def key(self, data):
        if data != b"\x1b":
            if b"\x1b[Z" in data:
                raise PlanIsThere("never Shift+Tab")
            if self.plan_there or self.is_waiting() or glob.glob(self.config + "/plans/*"):
                raise PlanIsThere("a plan is there: only Esc")
        os.write(self.terminal, data)

    def clean(self, text):
        return text.replace("/private" + self.folder.removeprefix("/private"), "F").replace(self.folder, "F")

    def look(self):
        shown = self.clean(screen(self.shown, ROWS, COLUMNS)).split("\n")
        return "\n".join(line for line in shown if line.strip())

    def show(self, title):
        print("   %s:" % title)
        print("\n".join("   | " + line for line in self.look().split("\n")))

    def type(self, words):
        """Types words, looks at the screen, presses Return once. Only while no plan is there."""
        self.model.script = []
        for letter in words:
            self.key(letter.encode())
            time.sleep(0.03)
        time.sleep(1)
        self.show("typed %r" % words)
        self.key(b"\r")
        time.sleep(4)

    def state_file(self):
        try:
            with open(self.config + "/sessions/%d.json" % self.pid) as file:
                return json.load(file)
        except (OSError, ValueError):
            return None

    def reports(self):
        return [found.decode("utf8", "replace") for found in re.findall(rb"\x1b\](7501;[^\x07\x1b]*)", self.shown)]

    def rows(self):
        rows = []
        for path in sorted(glob.glob(self.config + "/projects/*/*.jsonl")):
            with open(path) as file:
                rows += [json.loads(line) for line in file if line.endswith("\n")]
        return rows

    def close(self):
        folder, pid = self.folder, self.pid
        super().close()
        print("-- ended: pid %s gone %s, folder gone %s" % (pid, not alive(pid), not os.path.exists(folder)))


def modes(session, title):
    print("   -- mode, %s" % title)
    state, rows = session.state_file() or {}, session.rows()
    print("     state file: status %r waitingFor %r; fields %s" % (
        state.get("status"), state.get("waitingFor"), sorted(state)))
    print("     reports so far:", session.clean(json.dumps(session.reports())))
    print("     rows that name a mode:", [
        (row.get("type"), row.get("permissionMode", row.get("mode")))
        for row in rows if "permissionMode" in row or "mode" in row])
    print("     footer:", [
        line.strip() for line in session.look().split("\n") if re.search(r"mode on|accept edits", line)])
    told = [note["input"] for note in session.notes("observed") + session.notes("asked")]
    print("     hooks were told:", [
        (given["hook_event_name"], given.get("tool_name"), given.get("permission_mode", "MISSING")) for given in told])


def plan_rows(session, title):
    print("   -- session file, %s" % title)
    for row in session.rows():
        content = (row.get("message") or {}).get("content")
        blocks = [
            part for part in (content if isinstance(content, list) else [])
            if isinstance(part, dict) and part.get("type") in ("tool_use", "tool_result")]
        kind = str((row.get("attachment") or {}).get("type"))
        if blocks:
            beside = {name: value for name, value in row.items() if name not in LEFT_OUT}
            shown = {"content": blocks, "stop_reason": row["message"].get("stop_reason"), "beside": beside}
            print("     ", session.clean(json.dumps(shown))[:2500])
        elif "plan" in json.dumps(list(row)) or "plan" in kind:
            shown = {"row": row.get("type"), "attachment": row.get("attachment")}
            print("     ", session.clean(json.dumps(shown))[:600])


def screen(raw, rows=50, columns=110):
    grid = [[' '] * columns for _ in range(rows)]
    r = c = 0
    top, bottom = 0, rows - 1
    text = raw.decode('utf8', 'replace')
    i = 0
    def up():
        grid.pop(top); grid.insert(bottom, [' '] * columns)
    while i < len(text):
        ch = text[i]
        if ch == '\x1b':
            m = re.compile(r'\x1b\[([0-9;?<>=]*)[ -/]*([@-~])').match(text, i)
            if m:
                i = m.end()
                numbers = [int(n) if n.isdigit() else 0 for n in m.group(1).lstrip('?<>=').split(';')]
                n, kind = numbers[0], m.group(2)
                if m.group(1)[:1] in '?<>=' and m.group(1): 
                    if kind == 'h' and 1049 in numbers: grid = [[' '] * columns for _ in range(rows)]; r = c = 0
                    continue
                if kind == 'A': r = max(r - (n or 1), 0)
                elif kind == 'B': r = min(r + (n or 1), rows - 1)
                elif kind == 'C': c = min(c + (n or 1), columns - 1)
                elif kind == 'D': c = max(c - (n or 1), 0)
                elif kind == 'G': c = max(n - 1, 0)
                elif kind == 'd': r = min(max(n - 1, 0), rows - 1)
                elif kind == 'H': r, c = min(max(n - 1, 0), rows - 1), min(max((numbers + [1])[1] - 1, 0), columns - 1)
                elif kind == 'r': top, bottom = max(n - 1, 0), ((numbers + [rows])[1] or rows) - 1
                elif kind == 'S': [up() for _ in range(n or 1)]
                elif kind == 'K':
                    a, b = (c, columns) if n == 0 else (0, c + 1) if n == 1 else (0, columns)
                    grid[r][a:b] = [' '] * (b - a)
                elif kind == 'J':
                    if n >= 2: grid = [[' '] * columns for _ in range(rows)]
                    else:
                        grid[r][c:] = [' '] * (columns - c)
                        for row in range(r + 1, rows): grid[row] = [' '] * columns
                elif kind == 'X': grid[r][c:c + (n or 1)] = [' '] * len(grid[r][c:c + (n or 1)])
                continue
            m = re.compile(r'\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[ -/]*[0-~]').match(text, i)
            i = m.end() if m else i + 1
            continue
        if ch == '\r': c = 0
        elif ch == '\n':
            if r == bottom: up()
            else: r = min(r + 1, rows - 1)
        elif ch == '\b': c = max(c - 1, 0)
        elif ch >= ' ':
            if c >= columns:
                c = 0
                if r == bottom: up()
                else: r += 1
            grid[r][c] = ch if ch.isprintable() else '<U+%04X>' % ord(ch)
            c += 1
        i += 1
    return '\n'.join(''.join(row).rstrip() for row in grid).strip('\n')
