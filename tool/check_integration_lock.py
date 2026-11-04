#!/usr/bin/env python3
"""Fail when pubspec.lock disagrees with tool/integration-lock.json for hosted packages.

This reads only the version and sha256 lines of the hosted entries named in the
manifest. It does not resolve anything; pub get --enforce-lockfile stays the
authority on the lockfile, and tool/integration.py checks the resolved result.
"""
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]


def lock_entries(text):
    entries = {}
    for match in re.finditer(r"^  ([A-Za-z0-9_]+):\n((?:    .*\n|\n)+)", text, re.M):
        body = match.group(2)
        sha = re.search(r'^      sha256: "?([0-9a-f]+)"?\s*$', body, re.M)
        version = re.search(r'^    version: "?([^"\n]+)"?\s*$', body, re.M)
        source = re.search(r"^    source: (\S+)", body, re.M)
        entries[match.group(1)] = {
            "sha256": sha and sha.group(1),
            "version": version and version.group(1),
            "source": source and source.group(1),
        }
    return entries


def check(root=ROOT):
    manifest = json.loads((root / "tool/integration-lock.json").read_text())
    entries = lock_entries((root / "pubspec.lock").read_text())
    problems = []
    for name, expected in manifest["dependencies"].items():
        if expected.get("source") != "hosted":
            continue
        actual = entries.get(name)
        if actual is None or actual["source"] != "hosted":
            problems.append(f"{name}: not a hosted entry in pubspec.lock")
        elif "sha256" not in expected:
            problems.append(f"{name}: integration-lock.json has no sha256")
        elif actual["sha256"] != expected["sha256"]:
            problems.append(f"{name}: sha256 {actual['sha256']} in pubspec.lock, {expected['sha256']} in integration-lock.json")
        elif actual["version"] != expected["version"]:
            problems.append(f"{name}: version {actual['version']} in pubspec.lock, {expected['version']} in integration-lock.json")
    return problems


def main():
    problems = check()
    for line in problems:
        print(line, file=sys.stderr)
    if problems:
        return 1
    print("pubspec.lock hosted checksums match tool/integration-lock.json.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
