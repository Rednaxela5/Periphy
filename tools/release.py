#!/usr/bin/env python3
"""
Checks a release before it is built, and reads its notes. Uses only Python itself.

Run:    python3 tools/release.py check [v0.1.0]        version, build number, notes and tag fit together
        python3 tools/release.py version               the version in App/project.yml
        python3 tools/release.py notes                 the notes of that version from CHANGELOG.md
        python3 tools/release.py check-appcast FILE    the list offers this version, signed
"""
import re
import sys
import xml.etree.ElementTree as ElementTree
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
VERSION = re.compile(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)")


def version_and_build(root=ROOT):
    text = (root / "App/project.yml").read_text(encoding="utf-8")
    found = {}
    for name in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"):
        values = re.findall(rf"^\s*{name}:[ \t]*\"?([^\s\"#]+)", text, re.MULTILINE)
        if len(values) != 1:
            raise ValueError(f"App/project.yml must set {name} once")
        found[name] = values[0]
    version, build = found.values()
    if not VERSION.fullmatch(version):
        raise ValueError(f"The version must look like 1.2.3, not {version}")
    if not re.fullmatch(r"[1-9]\d*", build):
        raise ValueError(f"The build number must be a whole number above 0, not {build}")
    return version, int(build)


def notes(version, root=ROOT):
    """The text below the heading of one version."""
    text = (root / "CHANGELOG.md").read_text(encoding="utf-8")
    heading = re.search(rf"^## \[?{re.escape(version)}\]?(?=\s|$).*$", text, re.MULTILINE)
    if not heading:
        raise ValueError(f"CHANGELOG.md has no section for {version}")
    body = re.split(r"^## ", text[heading.end():], maxsplit=1, flags=re.MULTILINE)[0].strip()
    if not body:
        raise ValueError(f"The section for {version} in CHANGELOG.md is empty")
    if re.search("unreleased", heading.group(), re.IGNORECASE):
        raise ValueError(f"CHANGELOG.md still says that {version} is unreleased. Put in the date.")
    return body + "\n"


def offered(path):
    """Build number, version and download of every update in an appcast."""
    updates = []
    for item in ElementTree.parse(path).getroot().iter("item"):
        updates.append((int(item.findtext(f"{SPARKLE}version")), item.findtext(f"{SPARKLE}shortVersionString"),
                        item.find("enclosure")))
    return updates


def check(tag=None, root=ROOT):
    version, build = version_and_build(root)
    if tag is not None and tag != f"v{version}":
        raise ValueError(f"The tag is {tag}, but App/project.yml says {version}")
    notes(version, root)
    appcast = root / "appcast.xml"
    if appcast.is_file():
        for old_build, old_version, _ in offered(appcast):
            # A release that stopped halfway may run again.
            if (old_build, old_version) == (build, version):
                continue
            if old_version == version:
                raise ValueError(f"{version} was released already, with build {old_build}")
            if old_build >= build:
                raise ValueError(f"Build {build} must be higher than {old_build}, the build of {old_version}")
    return f"Periphy {version}, build {build}"


def check_appcast(path, root=ROOT):
    version, build = version_and_build(root)
    for old_build, old_version, download in offered(path):
        if (old_build, old_version) != (build, version):
            continue
        address = "" if download is None else download.get("url", "")
        if not address.endswith(f"/v{version}/Periphy-{version}.dmg"):
            raise ValueError(f"Unexpected download address: {address or 'none'}")
        if not download.get(f"{SPARKLE}edSignature"):
            raise ValueError("The download is not signed")
        if "sparkle-signatures:" not in Path(path).read_text(encoding="utf-8"):
            raise ValueError("The list itself is not signed")
        return f"The list offers {version}, signed"
    raise ValueError(f"The list does not offer {version}")


def main(arguments):
    try:
        command, *rest = arguments or ["help"]
        if command == "check" and len(rest) <= 1:
            print(check(*rest))
        elif command == "version" and not rest:
            print(version_and_build()[0])
        elif command == "notes" and not rest:
            print(notes(version_and_build()[0]), end="")
        elif command == "check-appcast" and len(rest) == 1:
            print(check_appcast(rest[0]))
        else:
            sys.exit(__doc__.strip())
    except (ValueError, OSError, ElementTree.ParseError) as error:
        sys.exit(f"Not ready: {error}")


if __name__ == "__main__":
    main(sys.argv[1:])
