#!/usr/bin/env python3
"""
Writes profiles/index.json, the list the app downloads: path, ID, format version
and SHA-256 of every published profile. Writes nothing if a profile has a problem.

Run:    python3 tools/build_index.py
        python3 tools/build_index.py --check     (only says whether it is up to date)

GitHub runs this after every change to profiles/ on the main branch.
"""
import hashlib
import json
import sys

from check_profiles import INDEX, ROOT, check_published, load_validator


def build(folder, validator):
    """The text of the index. Raises ValueError if a profile has a problem."""
    entries = []
    for name, problems, profile in check_published(folder, validator):
        if problems:
            raise ValueError(f"{name}: {problems[0]}")
        entries.append({"file": name, "id": profile["id"], "schema": profile["schema"],
                        "sha256": hashlib.sha256((folder / name).read_bytes()).hexdigest()})
    if not entries:
        raise ValueError("there are no profiles")
    return json.dumps({"schema": 1, "profiles": entries}, indent=2) + "\n"


def main():
    folder = ROOT / "profiles"
    index = folder / INDEX
    try:
        text = build(folder, load_validator())
    except ValueError as error:
        sys.exit(f"The index was not changed. {error}")
    is_current = index.is_file() and index.read_text(encoding="utf-8") == text
    if "--check" in sys.argv[1:]:
        print("The index is up to date." if is_current else "The index is out of date.")
        return 0 if is_current else 1
    index.write_text(text, encoding="utf-8")
    print(f"{len(json.loads(text)['profiles'])} profiles, {'nothing changed' if is_current else 'index written'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
