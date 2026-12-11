#!/bin/bash
# Runs the status tools on copies of status.json and dev-status.json in a
# temporary directory and checks that every key not asked for survives with
# its value, type and position. Never touches the real files and cannot push:
# the copies are outside any git repository and git is pointed nowhere.
#
# Usage: ./tests/test-update-status.sh

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp "$REPO_DIR/status.json" "$REPO_DIR/dev-status.json" "$REPO_DIR/update-status.sh" "$WORK/"
mkdir "$WORK/scripts"
cp "$REPO_DIR/scripts/set_status.py" "$WORK/scripts/"
mkdir "$WORK/orig"
cp "$REPO_DIR/status.json" "$REPO_DIR/dev-status.json" "$WORK/orig/"

# Make any git command fail if something tried to commit or push.
export GIT_DIR="$WORK/no-such-git-dir"
export GIT_CEILING_DIRECTORIES="$WORK"

FAILED=0

# check BEFORE AFTER 'json of expected changes'
check() {
    python3 - "$1" "$2" "$3" <<'PY' || FAILED=1
import json, sys, collections
before_path, after_path, expected = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
load = lambda p: json.load(open(p), object_pairs_hook=collections.OrderedDict)
before, after = load(before_path), load(after_path)
print("  before keys (%d): %s" % (len(before), ", ".join(before)))
print("  after  keys (%d): %s" % (len(after), ", ".join(after)))
errors = []
if list(after)[: len(before)] != list(before):
    errors.append("key order or set changed")
for key in before:
    if key not in after:
        errors.append("missing key %s" % key)
    elif key not in expected and key != "updated" and json.dumps(before[key]) != json.dumps(after[key]):
        errors.append("%s changed: %r -> %r" % (key, before[key], after[key]))
for key, value in expected.items():
    if json.dumps(after.get(key)) != json.dumps(value):
        errors.append("%s is %r, expected %r" % (key, after.get(key), value))
if after.get("updated") == before.get("updated"):
    errors.append("updated was not set")
expected_text = json.dumps(after, indent=2, ensure_ascii=False) + "\n"
if open(after_path).read() != expected_text:
    errors.append("layout differs from the 2-space hand-edited format")
for e in errors:
    print("  FAIL: " + e)
print("  " + ("ok" if not errors else "FAILED"))
sys.exit(1 if errors else 0)
PY
}

cd "$WORK"

echo "1. update-status.sh prod: switch maintenance on with a message"
./update-status.sh prod --maintenance true --message 'Back in "10" minutes \o/' --no-commit < /dev/null > run1.log
check orig/status.json status.json '{"maintenance": true, "message": "Back in \"10\" minutes \\o/"}'
diff -u orig/status.json status.json | sed "s/^/  /" || true

echo "2. update-status.sh prod: switch maintenance off, clear message, raise version"
cp status.json step1.json
./update-status.sh prod --maintenance false --message "" --version 2.3.0 --no-commit < /dev/null > run2.log
check step1.json status.json '{"maintenance": false, "message": null, "minimumVersion": "2.3.0"}'

echo "3. update-status.sh dev: no field flags (only updated changes)"
./update-status.sh dev --no-commit < /dev/null > run3.log
check orig/dev-status.json dev-status.json '{}'

echo "4. workflow step equivalent: set_status.py with maintenance only"
cp orig/status.json wf.json
python3 scripts/set_status.py wf.json --maintenance true > /dev/null
check orig/status.json wf.json '{"maintenance": true}'

echo "5. refuses to write when the current file is not valid JSON"
printf '{"maintenance": false,\n' > broken.json
cp broken.json broken.orig
if python3 scripts/set_status.py broken.json --maintenance true > /dev/null 2>refuse.log; then
    echo "  FAIL: wrote a broken file"; FAILED=1
elif ! cmp -s broken.json broken.orig; then
    echo "  FAIL: broken file was modified"; FAILED=1
else
    echo "  ok ($(cat refuse.log))"
fi

echo "6. the script never asked to commit (no git ran)"
if grep -q "pushed" run1.log run2.log run3.log; then
    echo "  FAIL: script reports a push"; FAILED=1
else
    echo "  ok"
fi

if [ "$FAILED" -ne 0 ]; then
    echo "FAILED"
    exit 1
fi
echo "All checks passed"
