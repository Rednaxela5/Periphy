#!/usr/bin/env python3
"""
Writes profiles/index.json, the list the app downloads: path, ID, format version
and SHA-256 of every published profile. Also writes the table of supported devices in
README.md, between its two markers. Writes nothing if a profile has a problem.

Run:    python3 tools/build_index.py
        python3 tools/build_index.py --check     (only says whether both are up to date)

GitHub runs this after every change to profiles/ on the main branch.
"""
import hashlib
import html
import json
import re
import sys

from check_profiles import INDEX, ROOT, check_published, load_validator


START = "<!-- devices:start (written by tools/build_index.py, do not edit) -->"
END = "<!-- devices:end -->"
STATUS = {"maintainer-tested": "Tested by the maintainer", "community-tested": "Tested by others",
          "untested": "Not tested yet", "unverified": "Made with the tutorial, not checked yet"}


def build(folder, validator):
    """The text of the index, and the profiles. Raises ValueError if a profile has a problem."""
    entries, profiles = [], []
    for name, problems, profile in check_published(folder, validator):
        if problems:
            raise ValueError(f"{name}: {problems[0]}")
        profiles.append(profile)
        entries.append({"file": name, "id": profile["id"], "schema": profile["schema"],
                        "sha256": hashlib.sha256((folder / name).read_bytes()).hexdigest()})
    if not entries:
        raise ValueError("there are no profiles")
    return json.dumps({"schema": 1, "profiles": entries}, indent=2) + "\n", profiles


def plain(text):
    """Text from a profile, unable to act as Markdown or HTML."""
    text = html.escape(" ".join(text.split()), quote=False)
    return re.sub(r"([\\`*_\[\]|~!@#:])", lambda match: f"&#{ord(match.group())};", text)


def support(profile, connection):
    """What Periphy shows over one connection."""
    details = profile["connections"].get(connection)
    if details is None:
        return "–"
    if connection == "usb":
        return "Charging"
    return "Not reported" if details.get("battery") == "not-reported" else "Battery"


def table(profiles):
    """The table of supported devices for README.md."""
    rows = ["| Device | Type | 2.4GHz receiver | Bluetooth | USB cable | Status |", "|---|---|---|---|---|---|"]
    for profile in sorted(profiles, key=lambda profile: (profile["name"].casefold(), profile["id"])):
        cells = [plain(profile["name"]), profile["type"].capitalize(),
                 *(support(profile, connection) for connection in ("receiver", "bluetooth", "usb")), STATUS[profile["status"]]]
        rows.append("| " + " | ".join(cells) + " |")
    return "\n".join(rows)


def with_table(readme, profiles):
    """README.md with a new table. Raises ValueError if a marker is missing."""
    if readme.count(START) != 1 or readme.count(END) != 1 or readme.index(START) > readme.index(END):
        raise ValueError("README.md needs both markers of the device table once")
    before, rest = readme.split(START)
    return before + START + "\n" + table(profiles) + "\n" + END + rest.split(END)[1]


def main():
    folder, readme = ROOT / "profiles", ROOT / "README.md"
    try:
        text, profiles = build(folder, load_validator())
        wanted = {folder / INDEX: text, readme: with_table(readme.read_text(encoding="utf-8"), profiles)}
    except ValueError as error:
        sys.exit(f"Nothing was changed. {error}")
    old = [path for path, new in wanted.items() if not path.is_file() or path.read_text(encoding="utf-8") != new]
    if "--check" in sys.argv[1:]:
        for path in old:
            print(f"{path.relative_to(ROOT)} is out of date.")
        if not old:
            print("The index and the device table are up to date.")
        return 1 if old else 0
    for path in old:
        path.write_text(wanted[path], encoding="utf-8")
    print(f"{len(profiles)} profiles, {'written: ' + ', '.join(path.name for path in old) if old else 'nothing changed'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
