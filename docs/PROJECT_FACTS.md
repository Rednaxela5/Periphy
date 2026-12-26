# Project facts and decisions

Everything below was confirmed on a MacBook Air M3 with the AJAZZ AJ179 V2 MAX, except where marked as a guess.

## What the app is

Periphy (pronounced puh-RIF-ee, rhymes with “spiffy”) is a free, open-source macOS menu bar app that shows the battery of wireless peripherals: mice first, then keyboards, headsets and game controllers. The name stays neutral so it fits every kind of device. Bluetooth works for most mice without setup. 2.4GHz dongles work through community device profiles. It only listens to devices and never sends them commands in version 1.

## AJ179 V2 MAX device IDs

| Connection | Name macOS shows | Vendor ID | Product ID | Notes |
|---|---|---|---|---|
| 2.4GHz dongle | Wireless-Receiver | 0x249A | 0x5C2F | Vendor interface: usage page 1, usage 0, 32-byte input and output reports, no report ID |
| Wired (USB-C to Mac) | AJAZZ AJ179 V2 MAX | 0x248A | 0x5D2E | Same vendor interface layout; plugging into a Mac switches the mouse to wired mode |
| Bluetooth (LE) | AJ179 V2 MAX | 0x17EF | 0x61DC | Standard battery service 0x180F, level characteristic 0x2A19, notifies about every 3 s |

The dongle also exposes a mouse interface (usage 1/2, 7-byte reports) and a keyboard interface (usage 1/6). The app must never open those, because they carry movement and keystrokes.

## 2.4GHz message format (vendor interface)

The dongle sends these on its own; the app never has to ask.

| Bytes | Meaning |
|---|---|
| `c0 <link> <pct> <flag>` | Battery status. link: 1 = mouse on the wireless link, 0 = asleep or switched to wired (last values repeated). pct: 0 to 100. flag: 1 = charging, 0 = not charging |
| `c2 <stage> <dpi/50> ...` | DPI change. DPI = byte 2 × 50. Stage = (byte 1 >> 4) + 1 |

Real samples from the logs:

| Message | Meaning |
|---|---|
| `c0 01 3d 00` | 61%, not charging |
| `c0 01 4f 00` | 79%, not charging |
| `c0 01 64 01` | Charging (the 100% is fake) |
| `c0 00 4a 00` | Mouse asleep, last value 74% repeated |
| `c0 01 64 00` right after unplugging | Leftover 100%, ignore once |
| `c2 26 18 ...` | DPI 1200, stage 3 |
| `c2 06 08 ...` | DPI 400, stage 1 |

Over the cable, the mouse sent only c2 messages, ending in 02 01 instead of 01 00. Guess: byte 6 = mode (1 = 2.4GHz, 2 = wired), byte 7 = charging. No battery message arrives over the cable.

## Quirks the app must handle

- While charging, the dongle reports a fixed 100%. Show a solid ring with a bolt and no number.
- The first report after unplugging can still say 100%. Ignore it once and wait for the next reading.
- The mouse never signals “full” over the dongle. Remind the user after a set charge time (default 2 hours, a guess).
- The 2.4GHz level only arrives on events such as wake, plug and unplug. Show its age in the menu.
- In wired mode the mouse leaves the wireless link. Detect wired mode by the wired device appearing on USB.

## Game controllers (GameSir Nova Lite and Nova 2 Lite)

Tested with three Nova Lite and one Nova 2 Lite. Bluetooth gives a real battery level through Apple’s GameController framework; the 2.4GHz dongles never pass the real level, so the app shows them as “battery not reported”.

| Controller and connection | How macOS sees it | IDs | Battery |
|---|---|---|---|
| Nova Lite on its dongle, Switch mode | “Pro Controller”, maker Zikway; interfaces: joystick (1/4), button page 0x09, vendor page 0xFF7A | 057E:2009 | Not available. Report 0x30 byte 2 is always 91 (“full, charging”). The standard voltage request (subcommand 0x50) answers a plain ACK 80 with voltage 0. Device info: firmware 3.72, “Pro Controller” |
| Nova 2 Lite on its dongle, PlayStation mode | “Wireless Controller”, maker Sony; gamepad (1/5) | 054C:09CC | Not available. Report 0x01 byte 30 is always 1b (“cable connected, full”) |
| Nova Lite over Bluetooth | A DualShock 4 in GameController, named after the controller (“Gamesir Nova Lite Pink”) | none over USB | Real: GameController battery level and state (75%, on battery) |

Rules the app must follow for controllers:

- Read battery only through the GameController framework (GCController.battery: level and state). Do not open controller HID interfaces to read input.
- macOS reports a dongle controller as “100%, charging” because the dongle is on USB. A GameController entry at 100% and charging or full, whose type matches a USB gamepad that is present, is a receiver: show “battery not reported over the receiver”.
- Name receiver entries by the USB product name (“Pro Controller”, “Wireless Controller”). macOS may borrow a paired Bluetooth controller’s name for them.
- GameController listed only one of three identical Pro Controller dongles. Count USB gamepad collections (usage 1/4 or 1/5) per vendor and product ID, without opening them, and add an entry for every dongle macOS missed.
- Plugging a controller’s cable into the Mac switches it to wired mode and the dongle drops it. Charge from a wall charger when testing.
- A Bluetooth controller is also listed as a HID gamepad, with transport Bluetooth, its own name and the IDs of the controller it presents as (Nova Lite Blue: 054C:09CC). Count only gamepads with transport USB. Seen on 25 December 2026 with a Nova Lite at 55% next to a 054C:09CC dongle.
- The 054C:09CC dongle gives “Sony Computer Entertainment” as its maker. Guess: a genuine DualShock 4 with these IDs names “Sony Interactive Entertainment”.
- A genuine controller on a cable at 100% cannot be told from a receiver by its battery, so it is shown as one.
- Possible later: GameSir’s own protocol on the 0xFF7A vendor interface, if GameSir’s Windows app shows battery over the dongle. It would need a USB capture and profile format version 2, because it means sending requests.

## Device profile format (version 1 draft)

Each supported device is one JSON file, `profiles/<brand>/<id>.json`. Profiles are data only, never code. Every connection is optional, so a profile lists only the modes a mouse has.

```json
{
  "schema": 1,
  "id": "ajazz-aj179-v2-max",
  "name": "AJAZZ AJ179 V2 MAX",
  "brand": "AJAZZ",
  "type": "mouse",
  "status": "maintainer-tested",
  "access": "read-only",
  "connections": {
    "receiver": {
      "match": { "vid": "0x249A", "pid": "0x5C2F", "product": "Wireless-Receiver", "usagePage": 1, "usage": 0 },
      "messages": [
        {
          "kind": "battery",
          "when": { "0": "0xC0" },
          "online": { "byte": 1, "equals": 1 },
          "battery": { "format": "percent", "byte": 2 },
          "charging": { "byte": 3, "equals": 1, "off": 0 }
        },
        {
          "kind": "dpi",
          "when": { "0": "0xC2" },
          "dpi": { "byte": 2, "multiply": 50 },
          "stage": { "byte": 1, "shiftRight": 4, "add": 1 }
        }
      ],
      "quirks": ["chargingReportsFull", "ignoreFirstFullAfterUnplug", "offlineRepeatsLastValues"]
    },
    "usb": {
      "match": { "vid": "0x248A", "pid": "0x5D2E", "product": "AJAZZ AJ179 V2 MAX" },
      "whenPresent": "charging"
    },
    "bluetooth": {
      "match": { "nameContains": "AJ179" },
      "battery": "standard"
    }
  },
  "chargeReminderHours": 2,
  "samples": [
    { "connection": "receiver", "bytes": "c0 01 4f 00", "expect": { "battery": 79, "charging": false, "online": true } },
    { "connection": "receiver", "bytes": "c0 01 64 01", "expect": { "charging": true } },
    { "connection": "receiver", "bytes": "c2 26 18 00", "expect": { "dpi": 1200, "stage": 3 } }
  ]
}
```

Battery formats cover most mice:

| Format | Fields | Example |
|---|---|---|
| percent | byte | Byte 2 holds 0 to 100 (AJ179) |
| voltage | bytes [low, high], endian, curve of [mV, %] points | 3300 mV = 0%, 3700 mV = 50%, 4150 mV = 100% |
| steps | byte, max | 3 of 4 bars = 75% |
| lookup | byte, map of code to % | Code 2 = 50% |

Additions for game controllers:

- A USB or receiver match may name a "manufacturer". The device must then report the same one. This tells a GameSir dongle (“Zikway”) from a genuine Nintendo controller with the same IDs.
- A receiver may have "battery": "not-reported" with a "reason" text for the menu. It then has no messages, quirks, usage or samples, and the app never opens it.
- "bluetooth.battery" may be "gamecontroller" (Apple’s GameController framework) as well as "standard".

A charging flag may name its "off" value. Any value other than "equals" and "off" is then an unknown status, which may mean fully charged. Without "off", every other value means not charging.

Matching rules:

1. Find profiles whose connection match fits the device’s vendor ID, product ID, usage and, if given, manufacturer.
2. Narrow by product name (USB) or Bluetooth name.
3. One profile left: use it. More than one: ask the user once (“Which mouse is this?”) and remember the answer for that device.

Values used by the app's tutorial:

- "status": "unverified" marks a profile made by the "Learn this device" tutorial that nobody has checked.
- "type": "other" is for devices that are no mouse, keyboard, headset or controller.

## Published profiles

The app downloads `profiles/index.json` from the `main` branch. GitHub generates it with `tools/build_index.py` after every change to `profiles/`:

```json
{
  "schema": 1,
  "profiles": [
    { "file": "ajazz/ajazz-aj179-v2-max.json", "id": "ajazz-aj179-v2-max", "schema": 1, "sha256": "64 lowercase hex digits" }
  ]
}
```

- "schema" at the top is the version of the index, in an entry it is the format version of that profile. The app skips profiles with a newer version than it knows and keeps the last one that worked.
- "file" is always one folder, named after the brand, and one file, named after the ID. IDs are unique across all brands.
- "sha256" is the hash of the file exactly as published.
- A profile that is no longer in the index is deleted from the downloads. A copy built into the app stays.
- Limits in the app: 1 MB for the index, 64 KB for a profile. The checks on GitHub allow 20 KB.
- This works only while the repository is public.

## Learning a device

How the AJ179 messages were found, as the tutorial does it now: read the true level over Bluetooth, listen to the dongle's vendor interface, do one thing at a time, and compare the messages.

- Messages are grouped by their first byte. If an interface numbers its reports, the second byte is tried as well.
- Percent: a byte within 2 of the true level in at least half of the messages. The dongle once sent 52% between two readings of 59%.
- Voltage: two bytes next to each other that make 3000 to 4300. The curve is a general one (3300 mV = 0%, 3700 mV = 50%, 4150 mV = 100%), a guess for every device.
- Steps: one small number that fits 4, 5, 3, 10 or 8 bars. It counts only if the same message also reports charging.
- Charging: a byte that turns 1 after plugging in and 0 again after unplugging.
- Online: a byte that is 0 while the device is off or not yet on 2.4GHz. The tutorial waits up to 90 seconds with the device off. In the log the AJ179 dongle mostly reported sleep about 70 seconds after the message before it. How fast it reports a mouse that is switched off is not known.
- First real run on 26 December 2026, with the mouse on a wall charger: byte 2 was 75, byte 3 turned 1 with a fixed 100%, and one leftover 100% followed. With the mouse off for only a few seconds, no message had byte 1 at 0.
- 100% in every charging message, with a real level below 95%, is taken as the fixed 100%.
- The AJ179 must be charged from a wall charger or power bank for this. On the Mac's cable it leaves the wireless link.
- DPI is not learned.

Devices seen on the test Mac on 26 December 2026:

- An RK keyboard (258A:0059) has vendor data on the same interface as keys, so it can never be opened.
- A device with ID 3537:2106 from “Zikway” has only a 0xFF7A vendor interface. Guess: a GameSir dongle in another mode. The app leaves it out.

## Decisions

- Native Swift app, macOS 13 or later, menu bar only (no Dock icon).
- Menu bar icon: a circular battery ring with an SF Symbol inside (mouse, or a bolt while charging), drawn as a template image. No emoji. The center symbol matches the device type: computermouse.fill, keyboard.fill, headphones or gamecontroller.fill.
- The menu has a “Devices” header and one row per device (mice, game controllers, other Bluetooth devices) with its ring, name and level, “charging” or “n/a”. A submenu shows its ID, battery, last update and connection, plus DPI and dongle where they apply.
- The menu bar icon shows the connected device with the lowest real battery. Without one it shows a charging device, then the last known level.
- In the settings the icon can be pinned to one device. While that device is not in the menu, the automatic choice applies.
- Names: over the cable and Bluetooth the device's own name, over a dongle the remembered wired name, then the Bluetooth name, then the dongle's name. A custom name replaces them all.
- Two mice of one model stay two devices once both have been on Bluetooth at the same time. Two on dongles share one entry.
- Settings are kept in settings.json on this Mac, keyed by profile ID or device key. Device keys can hold serial numbers and are never logged.
- Notifications: low battery (default 20%, per device), “probably fully charged” after the reminder time, and “may be fully charged” for an unknown charging flag. The last two share one limit per charge.
- Bluetooth devices without a profile are listed only while connected, and their level is not saved. The same goes for game controllers.
- A low battery is announced once per device (at its threshold or below), and again only after its level was above that.
- Bluetooth battery works without a profile; 2.4GHz needs a profile; wired shows charging. Game controllers use Apple’s GameController framework.
- Learned profiles are saved on this Mac and used right away. If a built-in profile is for the same device, the user chooses once.
- The tutorial ends for game controllers, because their receivers are never opened.
- Learn my mouse tutorial adapts to the modes a mouse has: wired for the name, Bluetooth for the true level, then 2.4GHz.
- Before sharing, the app looks for an official profile with the same IDs and name. If there is one, it offers to confirm it instead.
- Sharing: one-click GitHub issue with credit, plus an email fallback for people without GitHub. No anonymous web service in version 1.
- A GitHub Action checks submissions and opens pull requests that credit the submitter. The app downloads the merged profile list.
- Distribution: unsigned DMG on GitHub Releases with clear Open Anyway steps. No Apple Developer membership yet.
- Money: donations only for now. Supporter extras later.
- Privacy: record only the vendor interface, never keystrokes or mouse movement.

## Licenses

- This project: MIT for code and profiles.
- battery-hub/battery-hub (MIT, Windows, Electron): drivers may be ported with its copyright notice in THIRD_PARTY_NOTICES. Check each driver’s origin first, since some credit GPL projects.
- krisgfx9/Wireless-Device-Battery-Monitor (GPL-3.0): facts and ideas only, never copied code.
