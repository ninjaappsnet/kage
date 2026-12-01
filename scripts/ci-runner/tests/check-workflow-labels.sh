#!/bin/zsh
# R8: kage's release jobs request kage-release, every other self-hosted job in the org requests only labels every Mac carries.
set -u
here=${0:A:h}
root=${here:h}
repo_root=${root:h:h}
cd "$root" && /usr/bin/python3 -m unittest tests.test_workflow_labels >/dev/null 2>&1 || { /usr/bin/python3 -m unittest tests.test_workflow_labels; exit 1; }
/usr/bin/python3 - "$root" "$repo_root" <<'EOF'
import base64, glob, json, os, subprocess, sys
sys.path.insert(0, sys.argv[1])
from workflow_labels import problems
found = problems({os.path.basename(p): open(p).read() for p in glob.glob(os.path.join(sys.argv[2], ".github/workflows/*.yml"))}, "kage")
repos = json.loads(subprocess.run(["gh", "repo", "list", "ninjaappsnet", "--limit", "100", "--no-archived", "--json", "name"], capture_output=True, text=True).stdout)
for repo in [r["name"] for r in repos if r["name"] != "kage"]:
    listing = subprocess.run(["gh", "api", "repos/ninjaappsnet/%s/contents/.github/workflows" % repo, "--jq", ".[].path"], capture_output=True, text=True)
    texts = {}
    for path in listing.stdout.split():
        out = subprocess.run(["gh", "api", "repos/ninjaappsnet/%s/contents/%s" % (repo, path), "--jq", ".content"], capture_output=True, text=True).stdout
        texts[os.path.basename(path)] = base64.b64decode(out).decode("utf-8", "replace") if out.strip() else ""
    found += problems(texts, repo)
print("\n".join(found) if found else "ok: every self-hosted job requests labels the fleet serves")
sys.exit(1 if found else 0)
EOF
