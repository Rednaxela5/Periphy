#!/usr/bin/env python3
"""
Switch-mode battery request test for GameSir Nova Lite dongles (057E:2009).

Unlike the other scripts, this one SENDS two standard, read-only Switch Pro
Controller requests and prints the answers:
  0x02  Request device info     (firmware version, controller type)
  0x50  Get regulated voltage   (battery voltage; about 3.3 V empty, 4.2 V full)
Neither request changes any setting on the controller or dongle.

Setup:  python3 -m pip install hidapi
Run:    python3 periphy_switch_battery_test.py          (first Pro Controller dongle)
        python3 periphy_switch_battery_test.py 1        (second dongle, and so on)
        python3 periphy_switch_battery_test.py 0 60     (repeat every 5 s for 60 s)

The controller may stop responding in games for a moment while this runs.
"""
import sys
import time

import hid

VID, PID = 0x057E, 0x2009
NEUTRAL_RUMBLE = [0x00, 0x01, 0x40, 0x40, 0x00, 0x01, 0x40, 0x40]
SUBCOMMANDS = {0x02: "device info", 0x50: "battery voltage"}  # read-only only


def find_dongles():
    return [d for d in hid.enumerate(VID, PID) if (d["usage_page"], d["usage"]) == (0x01, 0x04)]


class SwitchLink:
    def __init__(self, path):
        self.dev = hid.device()
        self.dev.open_path(path)
        self.counter = 0

    def close(self):
        self.dev.close()

    def request(self, sub, args=(), tries=3):
        assert sub in SUBCOMMANDS, "only read-only requests are allowed in this test"
        for attempt in range(tries):
            packet = [0x01, self.counter & 0x0F] + NEUTRAL_RUMBLE + [sub] + list(args)
            self.counter += 1
            sent = False
            for size in (49, 64):  # report length differs between devices
                try:
                    self.dev.write(packet + [0] * (size - len(packet)))
                    sent = True
                    break
                except (OSError, ValueError):
                    continue
            if not sent:
                print(f"  could not send request 0x{sub:02X} (the dongle refused it)")
                return None
            end = time.time() + 1.0
            while time.time() < end:
                data = self.dev.read(64, 100)
                if data and data[0] == 0x21 and len(data) > 15 and data[14] == sub:
                    return data
            print(f"  no answer to 0x{sub:02X} (try {attempt + 1}/{tries})")
        return None

    def battery_byte(self):
        """Byte 2 of the regular 0x30 report: the value we know is fixed (0x91)."""
        end = time.time() + 1.0
        while time.time() < end:
            data = self.dev.read(64, 100)
            if data and data[0] == 0x30 and len(data) > 2:
                return data[2]
        return None


def describe_voltage(raw):
    mv = raw * 2.5  # Switch protocol: raw value x 2.5 = millivolts
    pct = max(0, min(100, round((mv - 3300) / (4200 - 3300) * 100)))
    return mv, pct


def main():
    index = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    seconds = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    dongles = find_dongles()
    if not dongles:
        sys.exit("No Pro Controller dongle (057E:2009) found. Is a Nova Lite on its dongle in Switch mode?")
    if index >= len(dongles):
        sys.exit(f"Only {len(dongles)} dongle(s) found; use an index from 0 to {len(dongles) - 1}.")
    print(f"Found {len(dongles)} Pro Controller dongle(s); testing #{index}.")

    try:
        link = SwitchLink(dongles[index]["path"])
    except OSError as e:
        sys.exit(f"Could not open the dongle: {e}\n"
                 "Try: System Settings > Privacy & Security > Input Monitoring > Terminal on.")

    try:
        b = link.battery_byte()
        print(f"Regular report battery byte: {f'0x{b:02X}' if b is not None else 'none seen'}"
              f"  (0x91 = the fixed 'full, charging' value)")

        info = link.request(0x02)
        if info:
            fw = f"{info[15]}.{info[16]}"
            kind = {1: "Left Joy-Con", 2: "Right Joy-Con", 3: "Pro Controller"}.get(info[17], f"type {info[17]}")
            print(f"Device info: firmware {fw}, reports itself as {kind}")
            print(f"  raw: {' '.join(f'{x:02x}' for x in info[13:30])}")

        end = time.time() + seconds
        while True:
            ans = link.request(0x50)
            if ans:
                raw = ans[15] | (ans[16] << 8)
                mv, pct = describe_voltage(raw)
                print(f"[{time.strftime('%H:%M:%S')}] Battery voltage: raw {raw} = {mv:.0f} mV "
                      f"= about {pct}%   (raw reply: {' '.join(f'{x:02x}' for x in ans[13:20])})")
            if time.time() >= end:
                break
            time.sleep(5)
    finally:
        link.close()

    print("\nWhat it means:")
    print("- Voltage between about 3300 and 4200 mV that differs between controllers,")
    print("  or rises while charging: the dongle passes the REAL battery. ")
    print("- Always the same number (or no answer): the dongle fakes or ignores it.")


if __name__ == "__main__":
    main()
