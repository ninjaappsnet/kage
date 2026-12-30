#!/usr/bin/env python3
"""The hook of ../trial-claude-plan.sh. It approves one made-up plan, once, in the trial's throwaway session.

Only trial_plan.py starts it, after the owner typed yes: that writes the file "yes" it looks for.
"""
import json
import os
import sys
import time

MODES = ("default", "acceptEdits", "auto")


def answer(asked, mode):
    return {"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": {
        "behavior": "allow", "updatedInput": asked["tool_input"],
        "updatedPermissions": [{"type": "setMode", "mode": mode, "destination": "session"}]}}}


def written(given):
    return json.dumps(given, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n"


def objection(asked, folder, mode="default"):
    if mode not in MODES:
        return "not a mode of the trial"
    if not os.path.realpath(folder).startswith("/private/tmp/kage-answers."):
        return "not a folder of the trial"
    if asked.get("tool_name") != "ExitPlanMode":
        return "not a plan"
    if not os.path.realpath(asked["cwd"]).startswith(os.path.realpath(folder) + "/"):
        return "not the trial's session"
    try:
        with open(folder + "/yes") as file:
            plan = file.read()
    except OSError:
        return "nobody typed yes, or it was used already"
    return None if asked["tool_input"].get("plan") == plan else "not the made-up plan"


def main():
    folder = os.environ["KAGE_CHECK_FOLDER"]
    asked = json.load(sys.stdin)
    mode = os.environ.get("KAGE_TRIAL_SETS")
    problem = objection(asked, folder, mode)
    given = None if problem else answer(asked, mode)
    notes = [
        {"what": "asked", "input": asked},
        {"what": "says", "decision": given or problem, "wrote": written(given) if given else ""}, {"what": "ends"}]
    with open(folder + "/hooks.jsonl", "a") as file:
        for note in notes:
            file.write(json.dumps({**note, "pid": os.getpid(), "at": time.time()}) + "\n")
    if given:
        os.remove(folder + "/yes")
        time.sleep(2)
        sys.stdout.write(written(given))


if __name__ == "__main__":
    main()
