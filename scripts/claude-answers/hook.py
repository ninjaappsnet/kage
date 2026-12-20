#!/usr/bin/env python3
"""Stands in for Kage's command in check.py's sessions: notes what Claude Code gives a hook, then does what it is told.

$KAGE_CHECK_FOLDER/how.json names what to do by tool: wait for an answer, or print a text, with an exit status.
It never allows anything but a question.
"""
import json
import os
import sys
import time

FOLDER = os.environ["KAGE_CHECK_FOLDER"]
TOLD = ("CLAUDE_PID", "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_PLUGIN_ROOT")


def note(what, **more):
    with open(os.path.join(FOLDER, "hooks.jsonl"), "a") as file:
        file.write(json.dumps({"what": what, "pid": os.getpid(), "at": time.time(), **more}) + "\n")


def is_allowed(text):
    try:
        decision = json.loads(text)["hookSpecificOutput"]["decision"]["behavior"]
    except (ValueError, KeyError, TypeError):
        return "allow" not in text
    return decision == "deny" or asked["tool_name"] == "AskUserQuestion"


def say(text):
    if not is_allowed(text):
        note("left out an allow")
        return
    note("says", text=text)
    sys.stdout.write(text)
    sys.stdout.flush()


asked = json.load(sys.stdin)
try:
    with open(os.path.join(FOLDER, "how.json")) as file:
        how = json.load(file).get(asked["tool_name"], {})
except OSError:
    how = {}
environment = {name: os.environ.get(name) for name in TOLD} | how.get("pretend", {})
note("asked", arguments=sys.argv[1:], input=asked, environment=environment)
if how.get("wait"):
    answer = os.path.join(FOLDER, "answer-%d" % os.getpid())
    while not os.path.exists(answer):
        time.sleep(0.01)
    with open(answer) as file:
        say(file.read())
elif how.get("print"):
    say(how["print"])
note("ends")
sys.exit(how.get("exit", 0))
