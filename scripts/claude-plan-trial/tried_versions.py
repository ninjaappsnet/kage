"""The versions of Claude Code with which approving a plan was tried on this Mac. Kage only reads the file."""
import json
import os
import re
import stat
import tempfile

NAME = "claude-plan-versions.json"
LONGEST = 16 << 10
WHOLE = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")


def is_whole(version):
    return isinstance(version, str) and len(version) <= 20 and WHOLE.fullmatch(version) is not None


def held(folder):
    """As Kage reads it: a file that is anything else than expected holds none."""
    try:
        descriptor = os.open(folder + "/" + NAME, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except OSError:
        return []
    try:
        info = os.fstat(descriptor)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            return []
        given = os.read(descriptor, LONGEST + 1)
        versions = json.loads(given) if len(given) <= LONGEST else []
    except (OSError, ValueError):
        return []
    finally:
        os.close(descriptor)
    return versions if isinstance(versions, list) and all(map(is_whole, versions)) else []


def add(version, folder):
    """Takes the place of what is there in one step, for its owner alone."""
    versions = held(folder)
    if version in versions:
        return
    os.makedirs(folder, mode=0o700, exist_ok=True)
    descriptor, path = tempfile.mkstemp(prefix=NAME + ".", dir=folder)
    try:
        with open(descriptor, "w") as file:
            file.write(json.dumps([*versions, version]) + "\n")
            file.flush()
            os.fsync(descriptor)
        os.replace(path, folder + "/" + NAME)
    except BaseException:
        os.unlink(path)
        raise
