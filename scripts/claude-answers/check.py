"""What Kage's answers from a device rely on in Claude Code. Run by ../check-claude-answers.sh, which has the usage."""
import base64
import fcntl
import glob
import json
import os
import pty
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
PLUGIN = os.path.join(HERE, "../../Resources/ClaudeAnswers")
KEY = "sk-ant-api03-made-up-for-a-local-stand-in-0000000000000000AA"
REPORTS = b"\x1b]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\x1b\\"
REPLIES = {b"\x1b]7501;?": REPORTS, b"\x1b[c": b"\x1b[?62;22c"}
ESCAPES = re.compile(rb"\x1b\[[0-9;?<>=]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[ -/]*[0-Z\\^-~]|\s+")
MODEL = "claude-haiku-4-5"
QUESTION, COMMAND, MONITOR, EDIT, WRITE = ALL = "AskUserQuestion", "Bash", "Monitor", "Edit", "Write"
COMMANDS = COMMAND, MONITOR
CHANGES = EDIT, WRITE
PLAN = "ExitPlanMode"
FIELDS_THE_CARD_DRAWS = {
    "command": "string", "description": "string", "timeout": "number", "run_in_background": "boolean",
    "dangerouslyDisableSandbox": "boolean"}
FIELDS_OF_A_CHANGE = {
    EDIT: {"file_path": "string", "old_string": "string", "new_string": "string", "replace_all": "boolean"},
    WRITE: {"file_path": "string", "content": "string"}}
TEXT_OF_THE_PLAN = "# Tidy up\n\n1. Read the file\n2. Take the *second* step out\n"
WORDS_FOR_A_PLAN = "approve plan"
LOOKED_AT = {"context_window", "cwd", "hook_event_name", "model", "permission_mode", "permission_suggestions",
             "prompt_id", "session_id", "tool_input", "tool_name", "transcript_path"}
COLOUR = {"question": "Which colour?", "header": "Colour", "multiSelect": False, "options": [
    {"label": "Red", "description": "like a rose"}, {"label": "Green", "description": "like grass"}]}
FRUIT = {"question": "Which fruit?", "header": "Fruit", "multiSelect": True, "options": [
    {"label": "Apple", "description": "round"}, {"label": "Plum", "description": "small"}]}
SIZE = {"question": "Which size?", "header": "Size", "multiSelect": False, "options": [
    {"label": "Small", "description": "fits"}, {"label": "Large", "description": "more"}]}
HERB = {"question": "Which herb?", "header": "Herb", "multiSelect": True, "options": [
    {"label": "Mint", "description": "cool"}, {"label": "Sage", "description": "soft"}]}


class Changed(Exception):
    """Claude Code doesn't do what Kage relies on."""


class CannotRun(Exception):
    """Claude Code or the stand-in can't be run."""


def expect(holds, what):
    if not holds:
        raise Changed(what)


def until(look, seconds, step=0.01):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        found = look()
        if found:
            return found
        time.sleep(step)
    return None


def call(name, given):
    return {"type": "tool_use", "id": "toolu_01" + uuid.uuid4().hex[:22], "name": name, "input": given}


def questions(*asked):
    return call("AskUserQuestion", {"questions": list(asked)})


def decision(**given):
    return json.dumps({"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": given}})


def answers(tool, given):
    return decision(behavior="allow", updatedInput={**tool["input"], "answers": given})


class Model:
    """Answers each turn of the conversation, and of its helper, with the next of its scripts, then with "ok"."""

    def __init__(self):
        self.script, self.helper, self.seen = [], [], []
        model = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *_):
                pass

            def do_GET(self):
                self.send_response(404)
                self.send_header("content-length", "0")
                self.end_headers()

            do_HEAD = do_GET

            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers.get("content-length") or 0)) or b"{}")
                if "count_tokens" in self.path:
                    return self.whole({"input_tokens": 10})
                if "/v1/messages" not in self.path:
                    return self.whole({})
                return self.turn(body)

            def turn(self, body):
                has_tools = any(tool.get("name") == "Bash" for tool in body.get("tools") or [])
                blocks = [{"type": "text", "text": '{"title":"Check"}'}]
                if has_tools:
                    model.seen.append(body)
                    blocks = model.next(body)
                    blocks = blocks() if callable(blocks) else blocks
                calls = any(block["type"] == "tool_use" for block in blocks)
                message = {
                    "id": "msg_" + uuid.uuid4().hex[:20], "type": "message", "role": "assistant",
                    "model": body.get("model", MODEL), "content": blocks, "stop_sequence": None,
                    "stop_reason": "tool_use" if calls else "end_turn",
                    "usage": {"input_tokens": 10, "output_tokens": 10}}
                if not body.get("stream"):
                    return self.whole(message)
                self.send_response(200)
                self.send_header("content-type", "text/event-stream")
                self.send_header("connection", "close")
                self.end_headers()
                self.close_connection = True
                self.event("message_start", message={**message, "content": [], "stop_reason": None})
                for index, block in enumerate(blocks):
                    self.block(index, block)
                self.event(
                    "message_delta", delta={"stop_reason": message["stop_reason"], "stop_sequence": None},
                    usage={"output_tokens": 10})
                self.event("message_stop")

            def block(self, index, block):
                if block["type"] == "text":
                    start, delta = {"type": "text", "text": ""}, {"type": "text_delta", "text": block["text"]}
                else:
                    start = {**block, "input": {}}
                    delta = {"type": "input_json_delta", "partial_json": json.dumps(block["input"])}
                self.event("content_block_start", index=index, content_block=start)
                self.event("content_block_delta", index=index, delta=delta)
                self.event("content_block_stop", index=index)

            def event(self, kind, **given):
                self.wfile.write(("event: %s\ndata: %s\n\n" % (kind, json.dumps({"type": kind, **given}))).encode())
                self.wfile.flush()

            def whole(self, given):
                text = json.dumps(given).encode()
                self.send_response(200)
                self.send_header("content-type", "application/json")
                self.send_header("content-length", str(len(text)))
                self.end_headers()
                self.wfile.write(text)

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = "http://127.0.0.1:%d" % self.server.server_port

    def next(self, body):
        is_helper = "helper-goes" in json.dumps(body.get("messages", [""])[0])
        queue = self.helper if is_helper else self.script
        return queue.pop(0) if queue else [{"type": "text", "text": "ok"}]

    def result(self, tool):
        """What Claude Code told the model about a tool call, nil while it told nothing."""
        for body in self.seen:
            for message in body["messages"]:
                for part in message["content"] if isinstance(message["content"], list) else []:
                    if part.get("type") == "tool_result" and part["tool_use_id"] == tool["id"]:
                        return part["content"] if isinstance(part["content"], str) else json.dumps(part["content"])
        return None


class Session:
    """Claude Code in a terminal of its own, its home and all it writes in a temporary folder."""

    def __init__(self, broken, timeout=86400, kage_on=True, tools=(QUESTION,), others="Bash|WebFetch", mode="default"):
        self.broken = broken
        self.mode = mode
        self.kage_on = kage_on
        self.tools, self.others = tools, others
        self.folder = tempfile.mkdtemp(prefix="kage-answers.", dir="/private/tmp")
        self.home, self.work = self.folder + "/home", self.folder + "/work"
        self.config = self.home + "/.claude"
        self.pid, self.terminal, self.shown = None, None, b""
        for folder in (self.config, self.work):
            os.makedirs(folder)
        self.model = Model()
        if broken == "no-model":
            self.model.server.shutdown()
            self.model.server.server_close()
        self.write(self.config + "/.claude.json", {
            "hasCompletedOnboarding": True, "numStartups": 9, "theme": "dark",
            "customApiKeyResponses": {"approved": [KEY[-20:]], "rejected": []},
            "projects": {self.work: {"hasTrustDialogAccepted": True, "hasCompletedProjectOnboarding": True}}})
        self.environment = {
            "HOME": self.home, "CLAUDE_CONFIG_DIR": self.config, "PATH": os.environ["PATH"], "USER": "check",
            "TERM": "xterm-256color", "TERM_PROGRAM": "ghostty", "TERM_PROGRAM_VERSION": "1.3.0",
            "COLORTERM": "truecolor", "LANG": "en_US.UTF-8", "SHELL": "/bin/zsh", "TMPDIR": self.folder,
            "ANTHROPIC_BASE_URL": self.model.url, "ANTHROPIC_API_KEY": KEY, "KAGE_CHECK_FOLDER": self.folder,
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_AUTOUPDATER": "1", "ENABLE_TOOL_SEARCH": "false"}
        if broken != "no-plugin":
            self.environment["CLAUDE_CODE_PLUGIN_DIRS"] = self.kage_plugin() + ":" + self.other_plugin(timeout)

    @staticmethod
    def write(path, given):
        with open(path + "~", "w") as file:
            file.write(given if isinstance(given, str) else json.dumps(given))
        os.rename(path + "~", path)

    def kage_plugin(self):
        """The folder Kage keeps in its home as Kage writes it, with a stand-in for its command, under a path with a
        space as a home can have. Its hook is there only while the switch is on."""
        self.kage = self.folder + "/Kage Home/.kage/claude-answers"
        if not os.path.isfile(PLUGIN + "/hooks/hooks.json"):
            raise CannotRun("Kage's plugin folder is missing: " + os.path.normpath(PLUGIN))
        shutil.copytree(PLUGIN + "/.claude-plugin", self.kage + "/.claude-plugin")
        os.makedirs(self.kage + "/bin")
        os.symlink(HERE + "/hook.py", self.kage + "/bin/supacode")
        if self.kage_on or self.broken == "on-at-start":
            self.turn(True)
        return self.kage

    def turn(self, on):
        """What Kage does when a switch changes: writes the hook in for the tools that are on, or takes it out."""
        if on and not os.path.isdir(self.kage + "/hooks"):
            shutil.copytree(PLUGIN + "/hooks", self.kage + "/hooks~")
            with open(PLUGIN + "/hooks/hooks.json") as file:
                hooks = json.load(file)
            entry = hooks["hooks"]["PermissionRequest"][0]
            tools = ALL if self.broken == "all-on" else self.tools
            hooks["hooks"]["PermissionRequest"] = [{**entry, "matcher": tool} for tool in tools]
            self.write(self.kage + "/hooks~/hooks.json", hooks)
            os.rename(self.kage + "/hooks~", self.kage + "/hooks")
        elif not on:
            shutil.rmtree(self.kage + "/hooks", ignore_errors=True)

    def other_plugin(self, timeout):
        """The same for tools that Kage's own leaves alone in this session."""
        folder = self.folder + "/other"
        os.makedirs(folder + "/.claude-plugin")
        os.makedirs(folder + "/hooks")
        self.write(folder + "/.claude-plugin/plugin.json", {"name": "check", "version": "1.0.0", "description": "check"})
        hook = {"type": "command", "command": "python3 -I '%s/hook.py'" % HERE, "timeout": timeout}
        self.write(folder + "/hooks/hooks.json", {"description": "check", "hooks": {
            "PermissionRequest": [{"matcher": self.others, "hooks": [hook]}]}})
        return folder

    def arguments(self, *more):
        return [claude_program(), *more, "--model", MODEL, "--permission-mode", self.mode, "--setting-sources", "",
                "--settings", json.dumps({"remoteControlAtStartup": False})]

    def start(self):
        arguments = self.arguments()
        self.pid, self.terminal = pty.fork()
        if self.pid == 0:
            try:
                os.chdir(self.work)
                os.execve(arguments[0], arguments, self.environment)
            finally:
                os._exit(127)
        fcntl.ioctl(self.terminal, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 110, 0, 0))
        threading.Thread(target=self.read, daemon=True).start()
        if not until(lambda: self.state("status") == "idle", 40):
            raise CannotRun("Claude Code didn't start: " + self.text()[-400:].decode("utf8", "replace"))
        time.sleep(1.5)
        return self

    def read(self):
        tail = b""
        while True:
            try:
                data = os.read(self.terminal, 1 << 16)
            except OSError:
                return
            if not data:
                return
            self.shown += data
            tail += data
            for query, reply in REPLIES.items():
                if query in tail:
                    os.write(self.terminal, reply)
                    tail = b""
            tail = tail[-8:]

    def text(self, since=0):
        return ESCAPES.sub(b"", self.shown[since:])

    def state(self, field):
        try:
            with open(self.config + "/sessions/%d.json" % self.pid) as file:
                return json.load(file).get(field)
        except (OSError, ValueError):
            return None

    def is_waiting(self):
        return self.state("status") == "waiting"

    def how(self, **by_tool):
        self.write(self.folder + "/how.json", by_tool)

    def notes(self, what):
        try:
            with open(self.folder + "/hooks.jsonl") as file:
                return [note for note in map(json.loads, file.read().splitlines()) if note["what"] == what]
        except OSError:
            return []

    def key(self, data):
        if data != b"\x1b" and self.state("waitingFor") == "permission prompt":
            raise PermissionError("a permission prompt is open: only Esc")
        os.write(self.terminal, data)

    def say(self, *turns):
        """Starts a turn whose model answers with these calls, one list after the other."""
        expect(self.state("status") == "idle", "Claude is idle before a message")
        self.model.script = [turn if callable(turn) else list(turn) for turn in turns]
        self.key(b"\x1b[200~go\x1b[201~")
        time.sleep(0.3)
        expect(self.state("status") == "idle", "Claude is idle while a message is typed")
        self.key(b"\r")

    def asked(self, count=1):
        """The hooks started so far, once there are this many and Claude's prompt had time to appear."""
        found = until(lambda: len(self.notes("asked")) >= count, 20)
        expect(found, "Claude Code starts the hook of its plugin folder for a prompt")
        time.sleep(1.2)
        return self.notes("asked")

    def answer(self, hook, text):
        self.write(self.folder + "/answer-%d" % hook["pid"], text)

    def told(self, tool):
        return until(lambda: self.model.result(tool), 10) or ""

    def ran(self, name):
        return os.path.exists(self.work + "/" + name)

    def close(self):
        if self.pid:
            for number in (signal.SIGTERM, signal.SIGKILL):
                try:
                    os.kill(self.pid, number)
                except ProcessLookupError:
                    break
                if until(lambda: os.waitpid(self.pid, os.WNOHANG)[0], 5):
                    break
        for hook in self.notes("asked"):
            if not any(end["pid"] == hook["pid"] for end in self.notes("ends")):
                self.answer(hook, "")
        if self.broken != "no-model":
            self.model.server.shutdown()
        time.sleep(0.2)
        shutil.rmtree(self.folder, ignore_errors=True)


def claude_program():
    named = os.environ.get("CLAUDE_PROGRAM") or shutil.which("claude") or os.path.expanduser("~/.local/bin/claude")
    if not os.access(named, os.X_OK):
        raise CannotRun("Claude Code isn't installed: " + named)
    return os.path.realpath(named)


def command(session, name):
    return call("Bash", {
        "command": "echo harmless > %s/%s" % (session.work, name), "description": "Say something harmless"})


def file(session, name, text):
    path = session.work + "/" + name
    with open(path, "w") as target:
        target.write(text)
    return path


def edit(session, name):
    """The turns in which Claude reads a made-up file and wants to change its second line."""
    path = file(session, name, "one\ntwo\n")
    change = {"file_path": path, "old_string": "two", "new_string": "three", "replace_all": False}
    return [call("Read", {"file_path": path})], [call(EDIT, change)]


def notebook(session):
    """The same for a notebook, which Claude Code changes with a tool of its own."""
    cell = {"cell_type": "code", "id": "one", "metadata": {}, "execution_count": None, "outputs": [], "source": ["1"]}
    path = file(session, "made.ipynb", json.dumps(
        {"cells": [cell], "metadata": {}, "nbformat": 4, "nbformat_minor": 5}))
    change = {"notebook_path": path, "cell_id": "one", "new_source": "2"}
    return [call("Read", {"file_path": path})], [call("NotebookEdit", change)]


def plan(session, given=None):
    """A plan's call, and the turn that writes the text where Claude Code keeps it, as Claude would, and makes the call."""
    tool = call(PLAN, given or {})

    def turn():
        places = re.findall(r'(/[^"\\\s]*?/plans/[^"\\\s]+?\.md)', json.dumps(session.model.seen[-1]))
        expect(places, "Claude is told where its plan goes")
        path = os.path.realpath(places[-1])
        if not path.startswith(os.path.realpath(session.config) + "/plans/"):
            raise CannotRun("the plan's file isn't in the temporary home")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as target:
            target.write(TEXT_OF_THE_PLAN)
        return [tool]

    return tool, turn


def stays_open(session, tool, what):
    time.sleep(1)
    expect(session.is_waiting(), what + " leaves the prompt open")
    expect(session.model.result(tool) is None, what + " answers nothing")


def question_answered(session):
    """Answers reach Claude through the hook in every form Kage gives them: one, several, own words, a list of one."""
    session.start().how(AskUserQuestion={"wait": True})
    tool = questions(COLOUR, FRUIT, SIZE, HERB)
    session.say([tool])
    hook = session.asked()[0]
    expect(hook["arguments"] == ["host", "claude-request"], "Kage's own command is started")
    expect(hook["input"]["hook_event_name"] == "PermissionRequest", "a question is a permission request")
    expect(hook["input"]["tool_input"] == tool["input"], "the hook is given the questions unchanged")
    expect("agent_id" not in hook["input"], "a question of the conversation itself has no agent_id")
    expect(session.is_waiting(), "the Mac's own prompt is open while the hook waits")
    given = {"Which colour?": "Green", "Which fruit?": ["Apple", "Plum", "a ripe fig"],
             "Which size?": 'as "big"\nas it gets', "Which herb?": ["Mint"]}
    session.answer(hook, answers(tool, given) if session.broken != "no-answers" else decision(
        behavior="allow", updatedInput=tool["input"]))
    told = session.told(tool)
    for words in ('"Which colour?"="Green"', "Apple, Plum, a ripe fig", 'as "big"\nas it gets', '"Which herb?"="Mint"'):
        expect(words in told, "Claude is told %r, it was told %r" % (words, told[:300]))
    expect(not glob.glob(session.config + "/settings*"), "no settings file is written")


def question_refused(session):
    """A refusal with words reaches Claude, and Claude goes on."""
    session.start().how(AskUserQuestion={"wait": True})
    tool = questions(COLOUR)
    session.say([tool])
    hook = session.asked()[0]
    session.answer(hook, "" if session.broken == "silent" else decision(behavior="deny", message="Let us talk first."))
    expect("Let us talk first." in session.told(tool), "Claude is told why a question was refused")
    expect(until(lambda: session.state("status") == "idle", 10), "Claude goes on after a refusal")


def command_refused(session):
    """A refusal of a command reaches Claude, and the command doesn't run."""
    session.start().how(Bash={"wait": True})
    tool = command(session, "made")
    session.say([tool])
    hook = session.asked()[0]
    session.answer(hook, "" if session.broken == "silent" else decision(behavior="deny", message="Not this one."))
    expect("Not this one." in session.told(tool), "Claude is told why a command was refused")
    expect(not session.ran("made"), "a refused command doesn't run")


def kage_command_refused(session):
    """Kage's own hook gets a command with everything about it, and its refusal is what Claude is told."""
    session.start().how(Bash={"wait": True})
    tool = call(COMMAND, {
        **command(session, "made")["input"], "timeout": 5000, "run_in_background": True,
        "dangerouslyDisableSandbox": True})
    session.say([tool])
    hook = session.asked()[0]
    given = hook["input"]
    expect(hook["arguments"] == ["host", "claude-request"], "Kage's own command is started")
    expect(given["tool_input"] == tool["input"], "the hook is given the command and all its fields unchanged")
    expect(given["hook_event_name"] == "PermissionRequest" and given["tool_name"] == COMMAND, "it is named as Kage knows")
    expect(os.path.realpath(given["cwd"]) == os.path.realpath(session.work), "the hook is given the folder")
    expect(given["permission_mode"] == "default", "the hook is told how Claude asks: %s" % given["permission_mode"])
    expect(session.state("waitingFor") == "permission prompt", "Claude's state says that a permission waits")
    new = sorted(set(given) - LOOKED_AT)
    expect(not new, "nothing new comes beside a command: %s" % new)
    session.answer(hook, "" if session.broken == "silent" else decision(behavior="deny"))
    expect("denied" in session.told(tool).lower(), "Claude is told of a refusal without words")
    expect(until(lambda: session.state("status") == "idle", 10), "Claude goes on after a refusal")
    again = command(session, "again")
    session.say([again])
    session.answer(session.asked(2)[-1], decision(behavior="deny", message='Use "make",\nplease.'))
    expect('Use "make",\nplease.' in session.told(again), "Claude is told the words of a refusal")
    expect(not session.ran("made") and not session.ran("again"), "a refused command doesn't run")
    expect(not glob.glob(session.config + "/settings*"), "no settings file is written")


def monitor(session):
    """A command that goes on running is named as Monitor's, so Kage's hook can leave it to the Mac."""
    session.start().how(**{tool: {"wait": True} for tool in COMMANDS})
    session.say([call(MONITOR, {
        **command(session, "made")["input"], "timeout_ms": 60000, "persistent": False})])
    names = [hook["input"]["tool_name"] for hook in session.asked()]
    expect(names == [MONITOR], "a command of Monitor starts one hook and is named so: %s" % names)
    for hook in session.notes("asked"):
        session.answer(hook, "")
    time.sleep(1)
    expect(session.is_waiting(), "a silent hook leaves Monitor's prompt open")
    session.key(b"\x1b")
    expect(until(lambda: session.state("status") == "idle", 10), "Esc ends the prompt")
    expect(not session.ran("made"), "nothing ran")


def plan_mode(session):
    """The hook is told when Claude plans, where an allowance may have no effect."""
    session.start().how(Bash={"print": decision(behavior="deny")})
    session.say([command(session, "made")])
    mode = session.asked()[0]["input"]["permission_mode"]
    expect(mode == "plan", "the hook is told that Claude plans: %s" % mode)
    expect(not session.ran("made"), "nothing ran")


def fields(session):
    """A command and a change have only the fields Kage knows, and Claude Code takes no other."""
    session.start().how(Bash={"print": decision(behavior="deny")})
    session.say([command(session, "made")])
    session.asked()
    schemas = {tool["name"]: tool["input_schema"] for body in session.model.seen for tool in body["tools"]}
    for name, known in {COMMAND: FIELDS_THE_CARD_DRAWS, **FIELDS_OF_A_CHANGE}.items():
        given = {field: about.get("type") for field, about in schemas[name]["properties"].items()}
        if session.broken == "new-field":
            given["shell"] = "string"
        expect(given == known, "%s has the fields Kage knows: %s" % (name, given))
        expect(schemas[name].get("additionalProperties") is False, name + " has no field beside these")


def kage_change_refused(session):
    """Kage's own hook gets a change with everything about it, and its refusal is what Claude is told."""
    session.start().how(Edit={"wait": True}, Write={"wait": True})
    over, new = file(session, "over", "one\n"), session.work + "/new/made"
    asked = {"an Edit": edit(session, "made"), "a Write over a file": (
        [call("Read", {"file_path": over})], [call(WRITE, {"file_path": over, "content": "x"})]),
             "a Write of a new file": ([call(WRITE, {"file_path": new, "content": "x\n"})],)}
    for count, (what, turns) in enumerate(asked.items(), 1):
        tool = turns[-1][0]
        session.say(*turns)
        hooks = session.asked(count)
        expect(len(hooks) == count, what + " starts one hook")
        given = hooks[-1]["input"]
        expect(hooks[-1]["arguments"] == ["host", "claude-request"], "Kage's own command is started for " + what)
        expect(given["tool_input"] == tool["input"], "the hook is given %s unchanged: %s" % (what, given["tool_input"]))
        expect(given["hook_event_name"] == "PermissionRequest" and given["tool_name"] == tool["name"], "it has its name")
        expect(given["permission_mode"] == "default", "the hook is told how Claude asks: %s" % given["permission_mode"])
        expect(session.state("waitingFor") == "permission prompt", "Claude's state says that a permission waits")
        beside = sorted(set(given) - LOOKED_AT)
        expect(not beside, "nothing new comes beside %s: %s" % (what, beside))
        words = 'Use "tabs",\nplease.'
        session.answer(hooks[-1], "" if session.broken == "silent" else decision(behavior="deny", message=words))
        expect(words in session.told(tool), "Claude is told the words of a refusal of " + what)
        expect(until(lambda: session.state("status") == "idle", 10), "Claude goes on after a refusal")
        time.sleep(0.5)
    expect(open(session.work + "/made").read() == "one\ntwo\n", "the edited file is as before")
    expect(open(over).read() == "one\n", "the file to write over is as before")
    expect(not os.path.exists(new), "a refused file isn't there")
    expect(not glob.glob(session.config + "/settings*"), "no settings file is written")


def change_silent(session):
    """Kage's hook that says nothing leaves the Mac's prompt for a change as it is."""
    session.start().how(Edit={"print": decision(behavior="deny")} if session.broken == "refuses" else {})
    turns = edit(session, "made")
    session.say(*turns)
    session.asked()
    stays_open(session, turns[-1][0], "a silent hook")
    session.key(b"\x1b")
    expect(until(lambda: session.state("status") == "idle", 10), "Esc ends the prompt")
    expect(open(session.work + "/made").read() == "one\ntwo\n", "the file is as before")


def plan_sent_back(session):
    """Kage's own hook gets the plan as Claude wrote it, its words are what Claude is told, and Claude goes on planning.
    Both plans come from one message, so nothing is typed once there is a plan."""
    session.start().how(ExitPlanMode={"wait": True})
    (first, brings), (second, brings_again) = plan(session), plan(session)
    session.say(brings, brings_again)
    words = 'Use "tabs",\nplease.'
    for count, tool in enumerate((first, second), 1):
        hooks = session.asked(count)
        expect(len(hooks) == count, "a plan starts one hook")
        given = hooks[-1]["input"]
        expect(hooks[-1]["arguments"] == ["host", "claude-request"], "Kage's own command is started for a plan")
        expect(given["hook_event_name"] == "PermissionRequest" and given["tool_name"] == PLAN, "a plan has its name")
        expect(given["permission_mode"] == "plan", "the hook is told that Claude plans: %s" % given["permission_mode"])
        expect(given["tool_input"].get("plan") == TEXT_OF_THE_PLAN, "the hook is given the plan unchanged")
        expect(session.state("waitingFor") == "permission prompt", "Claude's state says that a permission waits")
        said = re.findall(rb"\x1b\]7501;state=blocked[^\x07\x1b]*:kind=permission[^\x07\x1b]*:msg=([^:\x07\x1b]*)", session.shown)
        expect(said and base64.b64decode(said[-1]).decode() == WORDS_FOR_A_PLAN, "Claude calls it %r" % WORDS_FOR_A_PLAN)
        session.answer(hooks[-1], "" if session.broken == "silent" else decision(behavior="deny", message=words))
        expect(session.told(tool).startswith(words), "Claude is told the words a plan is sent back with")
    expect(until(lambda: session.state("status") == "idle", 10), "Claude goes on after a refusal")
    expect(not glob.glob(session.config + "/settings*"), "no settings file is written")


def plan_silent(session):
    """Kage's hook that says nothing leaves the Mac's prompt for a plan as it is."""
    session.start().how(ExitPlanMode={"print": decision(behavior="deny")} if session.broken == "refuses" else {})
    tool, brings = plan(session)
    session.say(brings)
    session.asked()
    stays_open(session, tool, "a silent hook")
    session.key(b"\x1b")
    expect(until(lambda: session.state("status") == "idle", 10), "Esc ends the prompt")


def plan_fields(session):
    """A plan has only the fields Kage knows, also when the model names prompts."""
    session.start().how(ExitPlanMode={"print": decision(behavior="deny", message="Not yet.")})
    prompts = [{"tool": "Bash", "prompt": "run the tests"}]
    turns = [plan(session)[1], plan(session, {"allowedPrompts": prompts})[1]]
    session.say(*turns)
    for hook, more in zip(session.asked(2), ({}, {"allowedPrompts": prompts})):
        given = dict(hook["input"]["tool_input"])
        if session.broken == "new-field":
            given["title"] = "Tidy up"
        place = given.pop("planFilePath", None)
        expect(isinstance(place, str) and place.endswith(".md"), "a plan names its file: %s" % place)
        expect(given == {"plan": TEXT_OF_THE_PLAN, **more}, "a plan has the fields Kage knows: %s" % sorted(given))
    beside = sorted(set(hook["input"]) - LOOKED_AT)
    expect(not beside, "nothing new comes beside a plan: %s" % beside)


def command_silent(session):
    """Kage's hook that says nothing, fails or is killed leaves the Mac's prompt for a command as it is."""
    session.start()
    ways = {"a silent hook": {}, "a failed hook": {"exit": 1}, "a killed hook": {"wait": True}}
    for count, (way, how) in enumerate(ways.items(), 1):
        session.how(Bash={"print": decision(behavior="deny")} if session.broken == "refuses" else how)
        tool = command(session, "made")
        session.say([tool])
        hook = session.asked(count)[-1]
        if way == "a killed hook" and session.broken != "refuses":
            os.kill(hook["pid"], signal.SIGKILL)
        stays_open(session, tool, way)
        session.key(b"\x1b")
        expect(until(lambda: session.state("status") == "idle", 10), "Esc ends the prompt")
        expect(not session.ran("made"), "nothing ran")
        time.sleep(0.5)


def own_switches(session):
    """Each tool starts Kage's hook only while its own switch is on, and a notebook's never does."""
    session.start().how(**{name: {"wait": True} for name in (*ALL, "NotebookEdit")})
    asked = {QUESTION: ([questions(COLOUR)],), COMMAND: ([command(session, "made")],), EDIT: edit(session, "made.txt"),
             "NotebookEdit": notebook(session)}
    for name, turns in asked.items():
        if name in session.tools:
            continue
        session.say(*turns)
        expect(until(session.is_waiting, 20), "Claude's own prompt opens for " + name)
        time.sleep(3)
        expect(not session.notes("asked"), "no hook is started for " + name)
        session.key(b"\x1b")
        expect(until(lambda: session.state("status") == "idle", 10), "Esc ends the prompt")
        time.sleep(0.5)


def silent_or_failed(session):
    """A hook that says nothing, fails, prints nonsense or is killed changes nothing."""
    session.start()
    refuses = {"print": decision(behavior="deny", message="No.")}
    ways = {
        "a silent hook": {}, "a failed hook": {"exit": 1}, "a hook that says no with its exit status": {"exit": 2},
        "a hook that prints nonsense": {"print": "{not json"}, "a killed hook": {"wait": True}}
    for count, (way, how) in enumerate(ways.items(), 1):
        session.how(AskUserQuestion=refuses if session.broken == "refuses" else how)
        tool = questions(COLOUR)
        session.say([tool])
        hook = session.asked(count)[-1]
        if way == "a killed hook" and session.broken != "refuses":
            os.kill(hook["pid"], signal.SIGKILL)
        stays_open(session, tool, way)
        session.key(b"\x1b")
        expect(until(lambda: session.state("status") == "idle", 10), "Esc ends the question")
        time.sleep(0.5)


def late(session):
    """An answer after the hook's time is up changes nothing."""
    session.start().how(Bash={"wait": True})
    tool = command(session, "made")
    session.say([tool])
    hook = session.asked()[0]
    time.sleep(0 if session.broken == "in-time" else 3)
    session.answer(hook, decision(behavior="deny", message="Too late."))
    stays_open(session, tool, "a late answer")


def mac_first(session):
    """An answer after the one at the Mac reaches neither that question nor the next one."""
    session.start().how(AskUserQuestion={"wait": True})
    first, second = questions(COLOUR), questions(SIZE)
    session.say([first], [second])
    hook = session.asked()[0]
    expect(session.state("waitingFor") == "input needed", "Claude's state says that a question waits")
    session.key(b"1")
    expect('"Which colour?"="Red"' in session.told(first), "a question can be answered at the Mac while the hook waits")
    hooks = session.asked(2)
    session.answer(hook, answers(first, {"Which colour?": "Green"}))
    if session.broken == "answers-the-next":
        session.answer(hooks[1], answers(second, {"Which size?": "Large"}))
    stays_open(session, second, "an answer to the question before")


def one_of_two(session):
    """Two prompts at once: a refusal of one leaves the other open."""
    session.start().how(WebFetch={"wait": True})
    tools = [call("WebFetch", {"url": "http://127.0.0.1:9/" + name, "prompt": "x"}) for name in "ab"]
    session.say(tools)
    hooks = session.asked(2)
    refused, left = hooks if session.broken != "both" else (hooks[0], None)
    session.answer(refused, decision(behavior="deny", message="Not this one."))
    if left is None:
        session.answer(hooks[1], decision(behavior="deny", message="Nor this one."))
    time.sleep(1)
    expect(session.is_waiting(), "the other prompt stays open")
    expect(left is not None and not any(end["pid"] == left["pid"] for end in session.notes("ends")),
           "the other prompt's hook goes on waiting")


def attended(session):
    """A session at a terminal and claude -p are told apart by what the hook finds in its environment."""
    session.start().how(Bash={"print": ""})
    session.say([command(session, "made")])
    hook = session.asked()[0]["environment"]
    expect(hook["CLAUDE_CODE_SESSION_ATTENDED"] == "1", "a session at a terminal is attended")
    expect(hook["CLAUDE_CODE_ENTRYPOINT"] == "cli", "a session at a terminal was started as cli")
    expect(hook["CLAUDE_PID"] == str(session.pid), "the hook is told which Claude started it")
    session.model.script = [[command(session, "printed")]]
    arguments = session.arguments("-p", "go")
    if session.broken == "both-attended":
        session.how(Bash={"pretend": {"CLAUDE_CODE_SESSION_ATTENDED": "1"}})
    subprocess.run(arguments, cwd=session.work, env=session.environment, stdin=subprocess.DEVNULL,
                   capture_output=True, timeout=60, check=False)
    hooks = session.notes("asked")
    expect(len(hooks) == 2, "claude -p starts the hook it inherited")
    hook = hooks[-1]["environment"]
    expect(hook["CLAUDE_CODE_SESSION_ATTENDED"] == "0", "claude -p isn't attended")
    expect(hook["CLAUDE_CODE_ENTRYPOINT"] == "sdk-cli", "claude -p was started as sdk-cli")
    expect(not session.ran("printed"), "claude -p refuses a command when the hook says nothing")


def helper(session):
    """A prompt of a helper names the helper, and it shows on the Mac once the hook ended silently."""
    session.start().how(Bash={"wait": session.broken == "waits"})
    session.model.helper = [[command(session, "made")]]
    before = len(session.shown)
    session.say([call("Agent", {
        "description": "helper", "prompt": "helper-goes", "subagent_type": "general-purpose",
        "run_in_background": False})])
    hook = session.asked()[0]
    expect(hook["input"].get("agent_id"), "a helper's request has an agent_id")
    expect(until(session.is_waiting, 5), "a helper's prompt is open on the Mac")
    expect(b"Doyouwanttoproceed" in session.text(before), "a helper's prompt is drawn on the Mac")
    expect(not session.ran("made"), "nothing ran")


TROUBLE = (b"rror", b"ailed", b"nvalid", b"lugin")


def trouble(text):
    return [text[max(0, at - 40):at + 40].decode("utf8", "replace") for word in TROUBLE for at in [text.find(word)]
            if at >= 0]


def quiet_question(session, what):
    """Claude's own prompt for a question, with no hook started and nothing said about plugins or errors."""
    session.how(AskUserQuestion={"wait": True})
    before, hooks = len(session.shown), len(session.notes("asked"))
    tool = questions(COLOUR)
    session.say([tool])
    expect(until(session.is_waiting, 20), what + ": Claude's own prompt opens")
    time.sleep(3)
    expect(len(session.notes("asked")) == hooks, what + ": no hook is started")
    expect(not trouble(session.text(before)), what + ": nothing is said about it: %r" % trouble(session.text(before)))
    session.key(b"\x1b")
    expect(until(lambda: session.state("status") == "idle", 10), "Esc ends the question")


def kage_off(session):
    """Kage's folder without its hook, as while the switch is off: Claude Code loads it without a word."""
    session.start()
    expect(not trouble(session.text()), "nothing is said at the start: %r" % trouble(session.text()))
    quiet_question(session, "Kage's folder without its hook")


def loaded_at_start(session):
    """A running Claude keeps the hooks it started with: turning the switch on gives it none, off takes none."""
    session.start()
    before = len(session.shown)
    session.turn(True)
    time.sleep(6)
    expect(not trouble(session.text(before)), "turning on says nothing: %r" % trouble(session.text(before)))
    quiet_question(session, "a Claude started while the switch was off")
    on = Session(session.broken, kage_on=True)
    try:
        on.start().how(AskUserQuestion={"print": ""})
        before = len(on.shown)
        on.turn(False)
        time.sleep(6)
        expect(not trouble(on.text(before)), "turning off says nothing: %r" % trouble(on.text(before)))
        on.say([questions(COLOUR)])
        expect(until(on.is_waiting, 20), "a Claude started while the switch was on still opens its prompt")
        expect(not trouble(on.text(before)), "and says nothing: %r" % trouble(on.text(before)))
        on.key(b"\x1b")
    finally:
        on.close()


def stand_in(session):
    """Without the stand-in model nothing counts as checked."""
    session.start()
    session.say([questions(COLOUR)])
    session.asked()


FACTS = {
    "question-answered": (question_answered, "no-answers"),
    "question-refused": (question_refused, "silent"),
    "command-refused": (command_refused, "silent"),
    "kage-command-refused": (kage_command_refused, "silent"),
    "kage-change-refused": (kage_change_refused, "silent"),
    "fields": (fields, "new-field"),
    "command-silent": (command_silent, "refuses"),
    "change-silent": (change_silent, "refuses"),
    "plan-sent-back": (plan_sent_back, "silent"),
    "plan-silent": (plan_silent, "refuses"),
    "plan-fields": (plan_fields, "new-field"),
    "monitor": (monitor, "only-bash"),
    "plan-mode": (plan_mode, "no-plan"),
    "only-questions": (own_switches, "all-on"),
    "only-commands": (own_switches, "all-on"),
    "only-changes": (own_switches, "all-on"),
    "silent-or-failed": (silent_or_failed, "refuses"),
    "late": (late, "in-time"),
    "mac-first": (mac_first, "answers-the-next"),
    "one-of-two": (one_of_two, "both"),
    "attended": (attended, "both-attended"),
    "helper": (helper, "waits"),
    "plugin-folder": (question_refused, "no-plugin"),
    "stand-in-answers": (stand_in, "no-model"),
    "kage-off": (kage_off, "on-at-start"),
    "loaded-at-start": (loaded_at_start, "on-at-start"),
}

STARTS_OFF = ("kage-off", "loaded-at-start")
TOOLS = {"kage-command-refused": ALL, "kage-change-refused": ALL, "fields": ALL, "command-silent": ALL,
         "change-silent": ALL, "monitor": ALL, "plan-mode": ALL, "only-commands": COMMANDS, "only-changes": CHANGES}
PLANS = ("plan-sent-back", "plan-silent", "plan-fields")
TOOLS.update(dict.fromkeys(PLANS, (PLAN,)))
KAGES_OWN = (*TOOLS, "only-questions")


def check(fact, is_red):
    look, broken = FACTS[fact]
    session = None
    try:
        session = Session(
            broken if is_red else None, timeout=2 if fact == "late" else 86400, kage_on=fact not in STARTS_OFF,
            tools=(COMMAND,) if is_red and broken == "only-bash" else TOOLS.get(fact, (QUESTION,)),
            mode="plan" if fact in PLANS or fact == "plan-mode" and not is_red else "default",
            others="WebFetch" if fact in KAGES_OWN else "Bash|WebFetch")
        look(session)
        return None
    except (Changed, CannotRun) as problem:
        return "%s: %s" % (type(problem).__name__, problem)
    finally:
        if session:
            session.close()


def main(arguments):
    is_red = arguments[:1] == ["--red"]
    facts = arguments[is_red:] or list(FACTS)
    unknown = [fact for fact in facts if fact not in FACTS]
    if unknown:
        sys.exit("check-claude-answers: no such fact: %s (there are %s)" % (", ".join(unknown), ", ".join(FACTS)))
    failed = False
    try:
        version = subprocess.run([claude_program(), "--version"], capture_output=True, text=True, timeout=30, check=True)
    except (CannotRun, OSError, subprocess.SubprocessError) as problem:
        sys.exit("check-claude-answers: Claude Code can't be run: %s" % problem)
    print("Claude Code " + version.stdout.strip(), flush=True)
    for fact in facts:
        problem = check(fact, is_red)
        failed |= bool(problem) != is_red
        if is_red:
            print("%s\t%s" % (fact, "noticed: " + problem if problem else "NOT NOTICED"), flush=True)
        else:
            print("%s\t%s" % (fact, "CHANGED: " + problem if problem else "ok"), flush=True)
    sys.exit(1 if failed else 0)


main(sys.argv[1:])
