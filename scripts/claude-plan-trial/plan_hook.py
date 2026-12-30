#!/usr/bin/env python3
"""Notes what Claude Code hands a hook, then refuses a plan or says nothing. It can't allow anything."""
import json
import os
import sys
import time

FOLDER = os.environ["KAGE_CHECK_FOLDER"]


def note(what, **more):
    with open(FOLDER + "/hooks.jsonl", "a") as file:
        file.write(json.dumps({"what": what, "pid": os.getpid(), "at": time.time(), **more}) + "\n")


asked = json.load(sys.stdin)
if asked["hook_event_name"] != "PermissionRequest":
    note("observed", input=asked)
    sys.exit(0)
note("asked", input=asked)
answer = FOLDER + "/answer-%d" % os.getpid()
while not os.path.exists(answer) and os.path.isdir(FOLDER):
    time.sleep(0.01)
try:
    with open(answer) as file:
        words = json.load(file)["refuse"]
except (OSError, ValueError, KeyError):
    note("ends")
    sys.exit(0)
decision = {"behavior": "deny", **({"message": words} if words else {})}
note("says", decision=decision)
sys.stdout.write(json.dumps({"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": decision}}))
sys.stdout.flush()
note("ends")
