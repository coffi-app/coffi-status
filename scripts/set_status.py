#!/usr/bin/env python3
"""Change named fields of a status file and keep everything else.

status.json and dev-status.json are live remote config for both mobile apps:
besides maintenance and version fields they hold feature switches
(marketplaceEnabled, coffeeSubscriptionEnabled, paywallEnabled, ...).
This helper changes only the fields it is given, sets `updated`, keeps every
other key with its value, type and position, and writes the file in the same
layout as the hand-edited files (2-space indent, trailing newline).

It refuses to write if the result is not valid JSON, if any key that existed
before is missing afterwards, or if any key it was not asked to change has a
different value.

Used by update-status.sh (on a Mac, system python3) and by
.github/workflows/update-status.yml (on ubuntu-latest). Standard library
only; works on Python 3.6+.

Usage:
  set_status.py FILE [--maintenance true|false] [--message TEXT]
                     [--minimum-version X.Y.Z] [--update-message TEXT]

  An empty TEXT or the word null sets the field to null.
  A flag that is not given leaves its field as it is.
"""

import argparse
import collections
import datetime
import json
import os
import sys
import tempfile


def load_ordered(text):
    return json.loads(text, object_pairs_hook=collections.OrderedDict)


def dump(data):
    # Matches the hand-edited files byte for byte (verified on both files).
    return json.dumps(data, indent=2, ensure_ascii=False) + "\n"


def nullable(value):
    return None if value in ("", "null") else value


def fail(message):
    sys.stderr.write("set_status: refusing to write: %s\n" % message)
    sys.exit(1)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("file")
    parser.add_argument("--maintenance", choices=["true", "false"])
    parser.add_argument("--message")
    parser.add_argument("--minimum-version")
    parser.add_argument("--update-message")
    args = parser.parse_args(argv)

    with open(args.file, encoding="utf-8") as handle:
        original_text = handle.read()
    try:
        before = load_ordered(original_text)
    except ValueError as error:
        fail("%s is not valid JSON now (%s); fix it by hand first" % (args.file, error))
    if not isinstance(before, dict):
        fail("%s does not hold a JSON object" % args.file)

    changes = collections.OrderedDict()
    if args.maintenance is not None:
        changes["maintenance"] = args.maintenance == "true"
    if args.message is not None:
        changes["message"] = nullable(args.message)
    if args.minimum_version is not None:
        if args.minimum_version == "":
            fail("--minimum-version cannot be empty")
        changes["minimumVersion"] = args.minimum_version
    if args.update_message is not None:
        changes["updateMessage"] = nullable(args.update_message)
    changes["updated"] = datetime.datetime.now(datetime.timezone.utc).strftime(
        "%Y-%m-%dT%H:%M:%SZ"
    )

    after = load_ordered(original_text)
    for key, value in changes.items():
        # Existing keys keep their position; a missing key goes at the end.
        after[key] = value

    new_text = dump(after)

    # Checks on the exact text that will be written.
    try:
        written = load_ordered(new_text)
    except ValueError as error:
        fail("result is not valid JSON (%s)" % error)
    missing = [key for key in before if key not in written]
    if missing:
        fail("keys would be lost: %s" % ", ".join(missing))
    altered = [
        key for key in before
        if key not in changes and json.dumps(before[key]) != json.dumps(written[key])
    ]
    if altered:
        fail("keys not asked for would change: %s" % ", ".join(altered))
    if list(written.keys())[: len(before)] != list(before.keys()):
        fail("key order would change")

    # Write next to the target, then rename, so a failure never leaves half a file.
    directory = os.path.dirname(os.path.abspath(args.file))
    fd, temp_path = tempfile.mkstemp(prefix=".status-", suffix=".json", dir=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(new_text)
        os.chmod(temp_path, os.stat(args.file).st_mode & 0o777)
        os.replace(temp_path, args.file)
    except BaseException:
        if os.path.exists(temp_path):
            os.unlink(temp_path)
        raise

    sys.stdout.write(new_text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
