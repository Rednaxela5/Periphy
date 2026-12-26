#!/usr/bin/env python3
"""
Checks Periphy device profiles: the JSON Schema, a few rules a schema cannot
express, and every sample message.

Setup:  python3 -m pip install -r tools/requirements.txt
Run:    python3 tools/check_profiles.py
            Checks the published profiles in profiles/, also against each other.
        python3 tools/check_profiles.py FOLDER
            Checks the files in another folder.
        python3 tools/check_profiles.py --expect-invalid FOLDER
            Self-test: succeeds only if every file is rejected.
        python3 tools/check_profiles.py --submission FILE [--json]
            Checks one new profile and compares it with the published ones.
            FILE can be - for standard input. Prints a Markdown checklist, or
            with --json everything as JSON, the checklist included.

Exits with 1 if anything is wrong. The parser is a minimal copy of
Core/Sources/PeriphyCore/MessageParser.swift, and `same_device` is one of
Core/Sources/PeriphyCore/ProfileLibrary.swift. Keep them in step.
"""
import argparse
import json
import re
import sys
import unicodedata
from pathlib import Path

try:
    from jsonschema import Draft202012Validator
    from jsonschema.exceptions import best_match
except ImportError:
    sys.exit("Missing library. Run:  python3 -m pip install -r tools/requirements.txt")

ROOT = Path(__file__).resolve().parent.parent


# ---------------------------------------------------------------- parser

def battery_percent(fmt, data):
    """0 to 100, or None if out of range. Halves round up. IndexError if too short."""
    if fmt["format"] == "voltage":
        first, second = (data[i] for i in fmt["bytes"])
        mv = first | second << 8 if fmt["endian"] == "little" else first << 8 | second
        curve = fmt["curve"]
        if mv <= curve[0][0]:
            return curve[0][1]
        for (mv_a, pct_a), (mv_b, pct_b) in zip(curve, curve[1:]):
            if mv <= mv_b:
                span = mv_b - mv_a
                return pct_a + (2 * (mv - mv_a) * (pct_b - pct_a) + span) // (2 * span)
        return curve[-1][1]
    value = data[fmt["byte"]]
    if fmt["format"] == "percent":
        return value if value <= 100 else None
    if fmt["format"] == "steps":
        top = fmt["max"]
        return (value * 200 + top) // (2 * top) if value <= top else None
    return fmt["map"].get(f"0x{value:02X}")  # lookup


def number(field, data):
    return (data[field["byte"]] >> field.get("shiftRight", 0)) * field.get("multiply", 1) + field.get("add", 0)


def charging(field, data):
    """None if the value is neither on nor off."""
    if field is None:
        return False
    value = data[field["byte"]]
    return True if value == field["equals"] else None if value != field.get("off", value) else False


def flag(field, data, default):
    return default if field is None else data[field["byte"]] == field["equals"]


def parse(connection, data):
    """Returns the values in a message, or None if it is not recognized."""
    for rule in connection["messages"]:
        if all(int(i) < len(data) and data[int(i)] == int(v, 16) for i, v in rule["when"].items()):
            try:
                if rule["kind"] == "battery":
                    return {"battery": battery_percent(rule["battery"], data),
                            "charging": charging(rule.get("charging"), data),
                            "online": flag(rule.get("online"), data, True)}
                result = {"dpi": number(rule["dpi"], data)}
                if "stage" in rule:
                    result["stage"] = number(rule["stage"], data)
                return result
            except IndexError:
                return None
    return None


# ---------------------------------------------------------------- reading

INDEX = "index.json"
MAX_BYTES = 20_000


def read_json(data):
    """Raises ValueError for anything that is not plain JSON with unique keys."""
    def unique(pairs):
        keys = [key for key, _ in pairs]
        if len(set(keys)) != len(keys):
            raise ValueError("a key is used twice")
        return dict(pairs)

    def no_constant(name):
        raise ValueError(f"{name} is not allowed")

    try:
        text = data.decode("utf-8") if isinstance(data, bytes) else data
        found = json.loads(text, object_pairs_hook=unique, parse_constant=no_constant)
        json.dumps(found, ensure_ascii=False).encode("utf-8")  # half characters such as "\\ud800" fail here
        return found
    except RecursionError:
        raise ValueError("it is nested too deeply") from None


def load_validator():
    schema = json.loads((ROOT / "schema" / "profile.schema.json").read_text(encoding="utf-8"))
    Draft202012Validator.check_schema(schema)
    return Draft202012Validator(schema)


def make_slug(text):
    """Lowercase words joined by hyphens, like the IDs the app makes. Empty if there are no such letters."""
    plain = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode().lower()
    return "-".join(re.findall(r"[a-z0-9]+", plain.replace("'", "")))


def published_path(profile):
    """Where a profile belongs in profiles/. Needs a valid profile."""
    return f"{make_slug(profile['brand']) or 'other'}/{profile['id']}.json"


# ---------------------------------------------------------------- checks

def format_problem(profile, validator):
    """The most telling problem as (text, whether it is an unknown key), or None."""
    problem = best_match(validator.iter_errors(profile))
    if problem:
        reason = problem.message
        if problem.validator == "not":  # the only "not" in the schema is the input interface rule
            usage = f"{problem.instance['usagePage']}/{problem.instance['usage']}"
            reason = f"usage {usage} carries keystrokes or movement and must not be opened"
        elif problem.validator is None:  # a key the schema rules out with "false"
            reason = f"{json.dumps(problem.instance)} is not allowed for this kind of receiver"
        return f"{problem.json_path}: {reason}", problem.validator == "additionalProperties"

    # In Python "$" also matches before a line break at the end, in the app it does not.
    if "\n" in profile["id"]:
        return "$.id: must be lowercase words joined by hyphens", False
    receiver = profile["connections"].get("receiver") or {}
    for i, rule in enumerate(receiver.get("messages", [])):
        curve = rule.get("battery", {}).get("curve", [])
        if any(a[0] >= b[0] or a[1] > b[1] for a, b in zip(curve, curve[1:])):
            return (f"$.connections.receiver.messages[{i}].battery.curve: "
                    "mV must rise and percent must not fall from point to point"), False
        power = rule.get("charging", {})
        if power.get("off") == power.get("equals", -1):
            return f"$.connections.receiver.messages[{i}].charging.off: must differ from equals", False
    return None


def sample_problems(profile):
    """Needs a profile without format problems."""
    problems = []
    receiver = profile["connections"].get("receiver")
    for i, sample in enumerate(profile.get("samples", [])):
        if receiver is None or "messages" not in receiver:
            problems.append(f"$.samples[{i}]: the profile has no receiver that sends messages")
            continue
        got = parse(receiver, bytes.fromhex(sample["bytes"]))
        if got is None:
            problems.append(f"$.samples[{i}]: '{sample['bytes']}' was not recognized")
            continue
        for key, want in sample["expect"].items():
            if key not in got or got[key] != want:
                problems.append(f"$.samples[{i}]: '{sample['bytes']}' gives {key} "
                                f"{got.get(key, 'missing')}, expected {want}")
    return problems


def strings(value):
    """Every text in a profile."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, (list, dict)):
        for item in value.values() if isinstance(value, dict) else value:
            yield from strings(item)


def matches(profile, kind):
    return (profile["connections"].get(kind) or {}).get("match")


def same_device(a, b):
    """Whether both would claim the same receiver or the same device on a cable."""
    def fits(x, y, key):
        x, y = x.get(key), y.get(key)
        if isinstance(x, str) and isinstance(y, str):
            x, y = x.lower(), y.lower()
        return x is None or y is None or x == y

    def overlap(x, y):
        return bool(x and y) and x["vid"] == y["vid"] and x["pid"] == y["pid"] and all(
            fits(x, y, key) for key in ("product", "manufacturer", "usagePage", "usage"))

    return any(overlap(matches(a, kind), matches(b, kind)) for kind in ("receiver", "usb"))


def same_product(a, b):
    """Whether both have the same name and IDs, as in the app's share window."""
    if a["name"].strip().lower() != b["name"].strip().lower():
        return False
    pairs = [(matches(a, kind), matches(b, kind)) for kind in ("receiver", "usb")]
    pairs = [(x, y) for x, y in pairs if x and y]
    if not pairs:
        x, y = matches(a, "bluetooth"), matches(b, "bluetooth")
        return bool(x and y) and x["nameContains"].lower() == y["nameContains"].lower()
    return all(x["vid"] == y["vid"] and x["pid"] == y["pid"] for x, y in pairs)


def check(path, validator):
    """Checks one file. Returns (list of problems, the profile if its format is valid)."""
    try:
        profile = read_json(path.read_bytes())
    except (OSError, ValueError) as error:
        return [f"cannot read the file: {error}"], None
    problem = format_problem(profile, validator)
    if problem:
        return [problem[0]], None
    problems = []
    if profile["id"] != path.stem:
        problems.append(f"$.id: must match the file name ({path.stem})")
    return problems or sample_problems(profile), profile


def check_published(folder, validator):
    """Checks every published profile, also against the others.
    Returns a list of (path in the folder, problems, profile or None)."""
    results = []
    for path in sorted(folder.rglob("*.json")):
        name = path.relative_to(folder).as_posix()
        if name == INDEX:
            continue
        if path.is_symlink() or not path.is_file() or any(p.is_symlink() for p in path.parents if folder in p.parents):
            results.append((name, ["is not a plain file"], None))
            continue
        problems, profile = check(path, validator)
        if path.stat().st_size > MAX_BYTES:
            problems = problems + [f"is larger than {MAX_BYTES} bytes"]
        if profile:
            if name != published_path(profile):
                problems = problems + [f"belongs in {published_path(profile)}"]
            if profile["access"] != "read-only":
                problems = problems + ["$.access: version 1 of the app only listens"]
            for other_name, _, other in results:
                if other and other["id"] == profile["id"]:
                    problems = problems + [f"has the same ID as {other_name}"]
                elif other and same_device(profile, other):
                    problems = problems + [f"is for the same receiver or cable as {other_name}, so the app could use neither"]
        results.append((name, problems, profile))
    return results


# ---------------------------------------------------------------- submissions

PASS, FAIL, REVIEW, SKIPPED = "pass", "fail", "review", "skipped"
SYMBOLS = {PASS: "✅", FAIL: "❌", REVIEW: "⚠️", SKIPPED: "➖"}


def code(text, limit=300):
    """Untrusted text as Markdown code, so it cannot format, link or mention anything."""
    text = "".join(c if c.isprintable() else " " for c in str(text)).replace("`", "'").strip()
    return f"`{text[:limit] + ('…' if len(text) > limit else '') or ' '}`"


def check_submission(data, published, validator):
    """Checks one new profile, given as bytes. `published` is a list of profiles.
    The result can be written as JSON. "ok" means that everything passed."""
    checks = {key: {"key": key, "title": title, "status": SKIPPED, "details": []} for key, title in [
        ("format", "Format is valid"), ("safe", "Safe: read-only, small and without unknown keys"),
        ("new", "Not a duplicate"), ("samples", "Every sample gives its expected values")]}
    result = {"ok": False, "id": None, "name": None, "path": None, "duplicate": None, "checks": list(checks.values())}

    def note(key, status, text=None):
        order = [SKIPPED, PASS, REVIEW, FAIL]
        entry = checks[key]
        entry["status"] = max(entry["status"], status, key=order.index)
        if text:
            entry["details"].append(text)

    if len(data) > MAX_BYTES:
        note("safe", FAIL, f"The profile has {len(data)} bytes. The limit is {MAX_BYTES}.")
        profile = None
    else:
        try:
            profile = read_json(data)
            problem = format_problem(profile, validator)
        except ValueError as error:
            profile, problem = None, (f"This is not valid JSON: {error}", False)
        if problem:
            note("format", FAIL, problem[0])
            if problem[1]:
                note("safe", FAIL, "Remove the key that the format does not know.")
            profile = None

    if profile:
        result.update(id=profile["id"], name=profile["name"], path=published_path(profile))
        note("format", PASS)
        if profile["id"] == Path(INDEX).stem or len(result["path"]) > 150:
            note("format", FAIL, "Choose another ID.")
        if profile["status"] in ("maintainer-tested", "community-tested"):
            note("format", FAIL, "Set the status to unverified or untested. It changes once others have confirmed the profile.")
        if not all(text.isprintable() for text in strings(profile)):
            note("format", FAIL, "Remove line breaks and other invisible characters from the texts.")
        note("safe", PASS)
        if profile["access"] != "read-only":
            note("safe", REVIEW, "Needs careful review: this profile wants to send requests to the device. "
                                 "Version 1 of the app only listens.")
        note("new", PASS)
        for other in published:
            if other["id"] == profile["id"] or same_product(profile, other):
                result["duplicate"] = other["id"]
                note("new", FAIL, f"There is a profile for this device already: {other['id']}. "
                                  "Please use the form \"Confirm a device\" to say whether it works.")
            elif same_device(profile, other):
                note("new", REVIEW, f"Needs careful review: {other['id']} is for the same receiver or cable. "
                                    "The app cannot tell the two apart yet.")
        problems = sample_problems(profile)
        note("samples", FAIL if problems else PASS)
        for problem in problems[:10]:
            note("samples", FAIL, problem)
    result["ok"] = all(entry["status"] == PASS for entry in checks.values())
    result["markdown"] = markdown(result["checks"])
    return result


def markdown(checks):
    lines = []
    for entry in checks:
        suffix = " (not checked)" if entry["status"] == SKIPPED else ""
        lines.append(f"- {SYMBOLS[entry['status']]} {entry['title']}{suffix}")
        lines += [f"  - {code(text)}" for text in entry["details"]]
    return "\n".join(lines)


# ---------------------------------------------------------------- command line

def main():
    args = argparse.ArgumentParser(description="Check Periphy device profiles.")
    args.add_argument("folder", nargs="?", type=Path)
    args.add_argument("--expect-invalid", action="store_true", help="succeed only if every file is rejected")
    args.add_argument("--submission", metavar="FILE", help="check one new profile, - for standard input")
    args.add_argument("--json", action="store_true", help="with --submission: print the result as JSON")
    args = args.parse_args()
    validator = load_validator()

    if args.submission:
        if args.submission == "-":
            data = sys.stdin.buffer.read(MAX_BYTES + 1)
        else:
            with open(args.submission, "rb") as file:
                data = file.read(MAX_BYTES + 1)
        published = [profile for _, _, profile in check_published(ROOT / "profiles", validator) if profile]
        result = check_submission(data, published, validator)
        print(json.dumps(result, ensure_ascii=False, indent=2) if args.json else result["markdown"])
        return 0 if result["ok"] else 1

    if args.folder is None:
        results = check_published(ROOT / "profiles", validator)
    else:
        results = [(path.name, *check(path, validator)) for path in sorted(args.folder.glob("*.json"))]
    if not results:
        sys.exit(f"No profiles found in {args.folder or ROOT / 'profiles'}")
    failed = 0
    for name, problems, profile in results:
        if args.expect_invalid:
            ok = bool(problems)
            print(f"{'ok  ' if ok else 'FAIL'}  {name}  "
                  + (f"rejected: {problems[0]}" if ok else "was accepted but should be rejected"))
        else:
            ok = not problems
            print(f"{'ok  ' if ok else 'FAIL'}  {name}" + (f"  {len(profile.get('samples', []))} samples" if ok else ""))
            for problem in problems:
                print(f"      {problem}")
        failed += not ok
    print(f"\n{len(results)} files checked, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
