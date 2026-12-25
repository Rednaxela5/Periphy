#!/usr/bin/env python3
"""
Checks Periphy device profiles: the JSON Schema, a few rules a schema cannot
express, and every sample message.

Setup:  python3 -m pip install -r tools/requirements.txt
Run:    python3 tools/check_profiles.py                      (checks profiles/)
        python3 tools/check_profiles.py FOLDER               (checks another folder)
        python3 tools/check_profiles.py --expect-invalid FOLDER
            Self-test: succeeds only if every file is rejected.

Exits with 1 if anything is wrong. The parser is a minimal copy of
Core/Sources/PeriphyCore/MessageParser.swift. Keep the two in step.
"""
import argparse
import json
import sys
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


# ---------------------------------------------------------------- checks

def check(path, validator):
    """Returns (list of problems, number of samples checked)."""
    try:
        profile = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        return [f"cannot read the file: {error}"], 0
    problem = best_match(validator.iter_errors(profile))
    if problem:
        reason = problem.message
        if problem.validator == "not":  # the only "not" in the schema is the input interface rule
            usage = f"{problem.instance['usagePage']}/{problem.instance['usage']}"
            reason = f"usage {usage} carries keystrokes or movement and must not be opened"
        elif problem.validator is None:  # a key the schema rules out with "false"
            reason = f"{json.dumps(problem.instance)} is not allowed for this kind of receiver"
        return [f"{problem.json_path}: {reason}"], 0

    problems = []
    if profile["id"] != path.stem:
        problems.append(f"$.id: must match the file name ({path.stem})")
    receiver = profile["connections"].get("receiver")
    for i, rule in enumerate(receiver.get("messages", []) if receiver else []):
        curve = rule.get("battery", {}).get("curve", [])
        if any(a[0] >= b[0] or a[1] > b[1] for a, b in zip(curve, curve[1:])):
            problems.append(f"$.connections.receiver.messages[{i}].battery.curve: "
                            "mV must rise and percent must not fall from point to point")
        power = rule.get("charging", {})
        if power.get("off") == power.get("equals", -1):
            problems.append(f"$.connections.receiver.messages[{i}].charging.off: must differ from equals")
    if problems:
        return problems, 0

    samples = profile.get("samples", [])
    for i, sample in enumerate(samples):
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
    return problems, len(samples)


def main():
    args = argparse.ArgumentParser(description="Check Periphy device profiles.")
    args.add_argument("folder", nargs="?", type=Path, default=ROOT / "profiles")
    args.add_argument("--expect-invalid", action="store_true", help="succeed only if every file is rejected")
    args = args.parse_args()

    schema = json.loads((ROOT / "schema" / "profile.schema.json").read_text(encoding="utf-8"))
    Draft202012Validator.check_schema(schema)
    validator = Draft202012Validator(schema)

    files = sorted(args.folder.glob("*.json"))
    if not files:
        sys.exit(f"No profiles found in {args.folder}")
    failed = 0
    for path in files:
        problems, samples = check(path, validator)
        if args.expect_invalid:
            ok = bool(problems)
            print(f"{'ok  ' if ok else 'FAIL'}  {path.name}  "
                  + (f"rejected: {problems[0]}" if ok else "was accepted but should be rejected"))
        else:
            ok = not problems
            print(f"{'ok  ' if ok else 'FAIL'}  {path.name}" + (f"  {samples} samples" if ok else ""))
            for problem in problems:
                print(f"      {problem}")
        failed += not ok
    print(f"\n{len(files)} files checked, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
