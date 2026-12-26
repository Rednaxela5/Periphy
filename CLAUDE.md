# Periphy

Periphy (puh-RIF-ee) is a free, open-source macOS menu bar app that shows the
battery level of wireless peripherals: mice first, then keyboards, headsets and
game controllers. Bluetooth devices that offer the standard battery service work
without setup. 2.4GHz dongles work through community device profiles (JSON).
Native Swift, macOS 13 or later, MIT license.

Read `docs/PROJECT_FACTS.md` before working on devices, profiles or battery
logic. It holds the confirmed IDs, message formats, quirks and decisions.

## Layout

| Path | What goes there |
|---|---|
| `Core/` | Swift package `PeriphyCore`: profile models, message parsing, device matching, battery state logic. Pure Swift, no AppKit, no device access. |
| `App/` | The menu bar app: UI, HID, Bluetooth and GameController access. Built with XcodeGen from `App/project.yml`. |
| `profiles/` | `<brand>/<id>.json` per supported device, and `index.json`, which GitHub writes. |
| `schema/` | JSON Schema for profiles. |
| `tools/` | Profile checker, index and device table builder, handling of submitted profiles, release checks. |
| `scripts/` | Build scripts: `run.sh` builds, signs and opens the app, `build-release.sh` makes the disk image, `make-icon.swift` draws the icon. |
| `docs/` | `PROJECT_FACTS.md`, `PROTOCOLS.md`, `CONTRIBUTING.md`, `RELEASING.md`. |
| `reference/python/` | Working Python prototype. Do not modify. |
| `.github/` | Issue forms and workflows. |

Logic that can be tested without a device belongs in `Core/`, not `App/`.

## Prototype

The prototype is the source of truth for behavior. If it disagrees with
`docs/PROJECT_FACTS.md`, stop and ask. Agreed differences in `BatteryState`:

- Every Bluetooth reading refreshes the update time, even if the level is the same.
- Removing the dongle sets the connection to none and keeps the last level.
- An unknown charging flag changes nothing but the update time and sends "may be
  fully charged" once, as in the prototype. Its text says "may be", not "fully".
- Messages sent over the USB cable are not read. The cable only means charging.
- A cable removed while the app was closed ends charging at the next launch.

Agreed differences for game controllers (`ControllerRules`):

- Only USB gamepads are counted. macOS lists Bluetooth controllers as gamepads too.
- A controller on Bluetooth is never taken for a receiver, even while charging at 100%.
- A controller charging over USB below 100% is one entry, without an extra receiver.
- 0% in an unknown state is GameController's default, not a reading.

- `ajazz_battery.py`: menu bar app for the mouse.
- `periphy_prototype.py`: newer version with game controllers and the device list.
- `ajazz_listen.py`: read-only listener for the dongle.
- `ajazz_bt_test.py`: reads the Bluetooth battery.
- `periphy_probe.py`: lists devices and records reports, read-only.
- `periphy_switch_battery_test.py`: SENDS requests to a controller dongle.
  Research only. Never port it into the app or `tools/`.

## Hard rules

1. Version 1 only listens. Never send commands to a device: no HID output
   reports and no feature reports. Standard Bluetooth battery reads and
   notification subscriptions are allowed.
2. Never open a device's keyboard or mouse HID interfaces. They carry keystrokes
   and movement. Open only the vendor interface (usage page 1, usage 0 for the
   AJ179 dongle). Check usage page and usage before opening, not after.
3. Never open game controller HID interfaces. Read controller battery only
   through Apple's GameController framework. Counting USB gamepads without
   opening them is allowed.
4. Profiles are data only, never executable code. No scripts or expressions.
5. Record or log only vendor interface reports.
6. macOS 13 or later. Do not use newer APIs without an availability check.
7. No emoji in the UI. Use SF Symbols.
8. The menu bar icon is a template image, so it follows light and dark mode.
9. Never copy code from GPL projects. Ported MIT code needs its copyright notice
   in `THIRD_PARTY_NOTICES.md`, which the About window shows.

## AJAZZ AJ179 V2 MAX

Short form. Details and real samples are in `docs/PROJECT_FACTS.md`.

| Connection | VID | PID | Name |
|---|---|---|---|
| 2.4GHz dongle | 0x249A | 0x5C2F | Wireless-Receiver |
| Wired (USB-C) | 0x248A | 0x5D2E | AJAZZ AJ179 V2 MAX |
| Bluetooth LE | 0x17EF | 0x61DC | AJ179 V2 MAX |

Dongle vendor interface: usage page 1, usage 0, 32-byte reports, no report ID.
Bluetooth: battery service 0x180F, level characteristic 0x2A19.

Messages (the dongle sends them on its own):

- `c0 <link> <pct> <flag>`: battery. link 1 = on the wireless link, 0 = asleep or
  wired. pct = 0 to 100. flag 1 = charging, 0 = not charging.
- `c2 <stage> <dpi/50>`: DPI change. DPI = byte 2 x 50. Stage = (byte 1 >> 4) + 1.

Quirks:

- While charging, the dongle reports a fake 100%. Show a solid ring with a bolt
  and no number.
- The first report after unplugging can still say 100%. Ignore it once.
- With link 0, the message repeats old values. Do not treat it as a new reading.
- The dongle never signals "full". Remind the user after a set charge time
  (default 2 hours, a guess).
- The 2.4GHz level arrives only on events such as wake, plug and unplug. Show its
  age in the menu.
- Wired mode is detected by the wired device appearing on USB. No battery message
  arrives over the cable.

## Game controllers

2.4GHz controller dongles report a fake "100%, charging". Show "battery not
reported over the receiver", never that value. Bluetooth gives the real level.
See `docs/PROJECT_FACTS.md` for the detection rules.

`ControllerService` reads batteries every 5 seconds and counts USB gamepads with
an `IOHIDManager` that is never opened. The rules are in `ControllerRules`.
Controllers are not tied to a profile's `DeviceSession`, because several can be the
same model. Their profiles only supply the reason text shown for a receiver.
`HIDService` skips every profile of type "controller".

## Build and test

Core (XCTest needs Xcode's tools, the Command Line Tools do not include it):

```bash
cd Core && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

Profiles (first time: `python3 -m venv .venv`, then
`.venv/bin/pip install -r tools/requirements.txt`):

```bash
.venv/bin/python tools/check_profiles.py
```

Tools (temporary folders and a local git repository, no network):

```bash
.venv/bin/python -m unittest discover -s tools/tests
```

The format rules live in three places that must stay in step: the schema, the
Swift models and `tools/check_profiles.py`. The shared files in
`Core/Tests/PeriphyCoreTests/Fixtures/` test all of them.

App (generates the project, builds Debug, signs, replaces the running copy):

```bash
scripts/run.sh
```

Debug builds have a Demo submenu that shows fake states without hardware.
The build copies `profiles/` into the app.

`HIDService` never opens the HID manager, only single interfaces that
`HIDPolicy.mayOpen` allows. Opening the AJ179 vendor interface needs no Input
Monitoring permission (macOS 26). Do not request it.

macOS never forgets a report callback of an `IOHIDDevice`, even after registering nil. So
`ReportListener` points it to an object that lives as long as the device. Never point it to
something that can be released earlier.

Use `Message.show` instead of `NSAlert`: it centers the logo and text, which macOS 26 puts on
the left. Open it from the run loop, not from the main queue, or Bluetooth has to wait.

`DeviceList` sends a low battery notice once per device, and again only after its
level has been above the threshold. `AppModel.notices` publishes the notices and
`NotificationService` shows them. macOS is asked for permission when the first
one is due, not at launch.

Names follow the prototype: the name of the connection in use, but over a dongle
the name learned over the cable or Bluetooth, else the dongle's own. A name from
the settings replaces them all.

`DeviceList.settings` holds names, `DeviceKey`s and choices per device. The key is
the profile ID, or the device's own `DeviceKey`. Keys can hold serial numbers, so
never log them or device IDs of devices without a profile.

`BluetoothService` reads every connected device with the battery service, except
game controllers (rule 3). A name that fits one profile joins that profile's
device; the rules are in `DeviceList`. macOS may ask for the Bluetooth permission
again after a rebuild, because the app is signed ad hoc.

Learn this device (`LearnWindow`, `LearnModel`, `LearnView`):

- `USBWatcher` lists USB interfaces without opening anything. `UnknownReceiver.find` picks
  receivers no profile fits. Apple devices and anything that looks like a game controller
  (gamepad usages, or the maker named in a controller profile) are left out.
- `LearnRecorder` opens an interface only if `HIDPolicy.mayLearn` allows it: every usage must
  be vendor-specific (page 0xFF00 and above, or 1/0). It only listens. Recordings stay in
  memory; a few battery messages become the samples of the profile.
- Saving replays the recording through the new profile, so the level shows at once.
- The analysis is `LearnAnalysis` in Core. A step can start with messages from before the user
  acted, so it looks for the change within a step. Weak candidates never become a profile.
- `LearnedProfile` builds the JSON, sends it through `ProfileLoader` and checks the samples.
- `ProfileLibrary` decides which profiles are in use. Where a user profile and a built-in one
  are for the same device, the app asks once and keeps the answer in `profileChoices`.
- `AppModel.reloadProfiles` replaces `DeviceList` and `HIDService` without a restart.
- Demo > Pretend the AJ179 Is Unknown hides its profiles until the app quits.

Sharing (`ShareView`, `ProfileShare` in Core):

- `ProfileShare.fields` is everything that is shared. It is made from the profile alone, never
  from the settings. The app opens a link or a `mailto:`; it sends nothing itself.
- The field IDs must match `.github/ISSUE_TEMPLATE/`. A test compares them. GitHub shows only
  the forms on `main`.
- Links stay under 7,000 characters: first without indentation, then on one line, then the
  profile goes to the clipboard.
- Repository and email address are in `Project` (`UpdateService.swift`).

Profile updates (`UpdateService`, `ProfileUpdates.swift` in Core):

- Precedence: the user's profile if they chose it, then downloaded, then bundled. "Official"
  means downloaded or bundled.
- Only plain file names, HTTPS without redirects, size limits, SHA-256, then `ProfileLoader`.
  If a profile fails, its last good version stays. Hashes are checked again when loading.
- Once a day, after an app update, and from the menu. Requests carry no user data.

GitHub automation (`.github/workflows/`):

- `check-submission.yml` runs `tools/submission.py` for issues with the label `new-device`: one
  comment, `ready-for-review` or `needs-fixes`, and a pull request from `submission/issue-N`
  if every check passes. The submitter is the commit author, the bot the committer.
- Issue text is untrusted. Workflows pass on only the issue number, never an expression with
  issue text in a `run` step. Paths and branches use only the number and the checked ID.
- Never use `pull_request_target`. Pin actions to a commit, and libraries in
  `tools/requirements.lock`.
- `publish-index.yml` commits `profiles/index.json` and the device table in `README.md` to
  `main` after profile changes, so pull before pushing. Do not edit either by hand.
- `same_device` in `tools/check_profiles.py` mirrors `Profile.isForSameDevice`.

Releases (steps and signing key in `docs/RELEASING.md`):

- App updates use Sparkle (`AppUpdater`), pinned to a commit in `App/project.yml`. It is off in
  Debug builds and without `SPARKLE_PUBLIC_KEY`. Device profiles do not use it.
- `appcast.xml` and the disk image are both signed. Never edit `appcast.xml` by hand, and
  never commit the private key.
- An update found in the background only changes the menu item. Updates are never installed
  without asking.
- `CURRENT_PROJECT_VERSION` must rise with every release. `tools/release.py` checks that, the
  tag and `CHANGELOG.md`.
- `sign-app.sh` signs Sparkle's helpers one by one. Never use `codesign --deep` to sign.
- In `release.yml` the job that builds has no key, and the job with the key builds nothing.

Files the app writes: `~/Library/Logs/Periphy/reports.log` (raw reports, 1 MB,
one old file), and in `~/Library/Application Support/Periphy/`
`state-<profile id>.json` and `settings.json` (a damaged one becomes
`settings-damaged.json`). Learned profiles are in `profiles/<id>.json` there,
downloaded ones in `downloaded-profiles/`.

`App/*.xcodeproj` and `App/Generated/` are generated and not committed. Edit `App/project.yml` instead.

## Workflow

- Show a plan and wait for an OK before large changes.
- Keep changes inside the current batch. Mention other ideas, do not build them.
- Run the tests before saying a task is done. Report failures as they are.
- Test parsing and quirks with the real samples in `docs/PROJECT_FACTS.md`.
- Mark guesses as guesses. Do not present unconfirmed device behavior as fact.
- Never commit secrets, personal device logs or serial numbers.
