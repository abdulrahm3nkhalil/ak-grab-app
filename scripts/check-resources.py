#!/usr/bin/env python3
"""Catch the one resource mistake that has cost two CI runs: a name defined twice.

There is no Android SDK on the machine this code is written on, so a duplicated colour name is not
found until the build runs - and when the build fails there is no APK, so every emulator job in the
run fails with it. That is how a one-word mistake took down seven jobs.

This checks what can be checked without the SDK: no resource name is defined twice in res/values.
It deliberately does not try to prove that every @reference exists - the app leans on names that come
from libraries (Material's Widget.* styles, app_name, the scrolling behaviours), and without the SDK
there is no way to tell a library name from a typo, so that check would be noise.

Usage: check-resources.py [repo-root]
"""
import os
import sys
import xml.etree.ElementTree as ET

VALUES = os.path.join("app", "src", "main", "res", "values")


def main(argv):
    root = argv[1] if len(argv) > 1 else "."
    values = os.path.join(root, VALUES)
    if not os.path.isdir(values):
        print("RESOURCES: no values directory under %s" % root)
        return 2

    seen = {}
    problems = 0
    for filename in sorted(os.listdir(values)):
        if not filename.endswith(".xml"):
            continue
        path = os.path.join(values, filename)
        try:
            tree = ET.parse(path)
        except ET.ParseError as error:
            print("PARSE FAIL: %s: %s" % (filename, error))
            problems += 1
            continue
        for node in tree.getroot():
            name = node.get("name")
            if not name:
                continue
            key = (node.tag, name)
            if key in seen:
                print("DUPLICATE: %s/%s in %s and %s" % (node.tag, name, seen[key], filename))
                problems += 1
            else:
                seen[key] = filename

    if problems:
        print("RESOURCES: %d duplicate(s) - the build will fail on this" % problems)
        return 1
    print("RESOURCES: clean (%d names)" % len(seen))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
