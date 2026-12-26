<div align="center">

<img src="docs/images/icon.png" width="128" alt="Periphy's icon: a battery ring around a P that ends in an arrow, on green">

<h1>Periphy</h1>

**Periphy (puh-RIF-ee), rhymes with spiffy**

A free, open-source macOS menu bar app that shows the battery level<br>of your wireless mouse, keyboard, headset and game controller.

<a href="https://github.com/sponsors/Rednaxela5"><img src="docs/images/sponsor.svg" height="40" alt="Sponsor Periphy on GitHub Sponsors"></a>

[Install](#install) · [Supported devices](#supported-devices) · [Privacy](#privacy) · [Contribute a device](#contribute-a-device)

<!-- Screenshot: put docs/images/screenshot.png in place, then replace the next line with
<img src="docs/images/screenshot.png" width="600" alt="The Periphy menu with the battery of a mouse and a game controller"> -->
*Screenshot coming soon.*

</div>

## What it does

- A ring in the menu bar shows the level at a glance. The menu lists every device.
- Bluetooth devices with the standard battery service work without setup.
- 2.4GHz receivers work through small profiles that anyone can contribute.
- Receiver not known yet? "Learn this device…" finds its battery messages with you, step by step.
- It tells you when a battery is low, and when a device may be fully charged.

## Supported devices

Any Bluetooth device that offers the standard battery service works. These devices also
have a profile of their own:

<!-- devices:start (written by tools/build_index.py, do not edit) -->
| Device | Type | 2.4GHz receiver | Bluetooth | USB cable | Status |
|---|---|---|---|---|---|
| AJAZZ AJ179 V2 MAX | Mouse | Battery | Battery | Charging | Tested by the maintainer |
| GameSir Nova 2 Lite | Controller | Not reported | – | – | Tested by the maintainer |
| GameSir Nova Lite | Controller | Not reported | Battery | – | Tested by the maintainer |
<!-- devices:end -->

"Battery" means that the level is shown over that connection. "Charging" means that
Periphy notices the cable, but the device sends no level over it. "Not reported" means
that the receiver sends no real level. Game controllers show their level over Bluetooth
if macOS reports it.

New profiles reach the app within a day, without an update of the app.

## Install

Periphy needs macOS 13 or later, on Apple silicon or Intel. So far it has only been tested
on macOS 26 with Apple silicon. If it misbehaves on yours, please
[open an issue](https://github.com/Rednaxela5/Periphy/issues).

1. Download `Periphy-<version>.dmg` from the
   [latest release](https://github.com/Rednaxela5/Periphy/releases/latest).
2. Open it and drag Periphy into the Applications folder.
3. Open Periphy from the Applications folder. macOS blocks it the first time. Press "Done",
   not "Move to Trash".
4. Open System Settings → Privacy & Security, scroll down to the message about Periphy and
   press "Open Anyway". Confirm with your password.

macOS blocks it because Periphy is not signed with a paid Apple developer account, so Apple
has not checked it. Every release is built from this code
[by GitHub](.github/workflows/release.yml), and the release page has its SHA-256. To compare it:

```bash
shasum -a 256 ~/Downloads/Periphy-*.dmg
```

Periphy has no window and no Dock icon. Look for the ring in the menu bar.

### Updates

At the second launch, Periphy asks whether to look for updates once a day. You can also
choose "Check for Updates…" in the menu. Updates carry a signature that only this project
can make, and Periphy refuses anything else.

After an update macOS may ask for the Bluetooth permission again. That also comes from the
missing Apple signature.

## Permissions

| Permission | Why | When macOS asks |
|---|---|---|
| Bluetooth | To read the battery level of connected Bluetooth devices | At the first launch |
| Notifications | To tell you about a low battery or the end of charging | When the first one is due |
| Login item | To open Periphy at login | Only if you turn it on in the settings |

Periphy does not ask for Input Monitoring or Accessibility. If your version of macOS does
not let it open a receiver, the menu says so and takes you to the right setting. Without a
permission, everything else keeps working.

## Privacy

- **No keystrokes and no movement.** Periphy never opens the keyboard or mouse interfaces of
  a device. It reads a receiver only through the interface its maker uses for things like
  the battery.
- **It only listens.** It sends no commands to your devices. Over Bluetooth it reads the
  standard battery level, nothing else.
- **Nothing about you or your devices is sent.** There are no accounts and no analytics.
  Periphy downloads new profiles and, if you agree, looks for updates, both from GitHub. As
  with any download, GitHub sees your IP address, and the versions of Periphy and Sparkle.
- **You share a profile only by hand.** Periphy shows you everything in it first, and opens
  your browser or mail app. You send it yourself.
- Raw messages from known receivers are kept in a small log on your Mac, to help with
  problems. You can open it from the menu.

## Contribute a device

Plug in the receiver, choose "Learn this device…" in the menu and follow the steps. Then
press "Share…". GitHub checks the profile and opens a pull request in your name. No
programming is needed.

[CONTRIBUTING.md](docs/CONTRIBUTING.md) explains this, what gets checked, and how to write a
profile by hand.

## Build it yourself

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
scripts/run.sh
```

This builds the app, signs it for your Mac and opens it.

## Donate

Periphy is free and stays free. If it saves you from an empty mouse, you can support it on
GitHub Sponsors.

<a href="https://github.com/sponsors/Rednaxela5"><img src="docs/images/sponsor.svg" height="40" alt="Sponsor Periphy on GitHub Sponsors"></a>

## License

[MIT](LICENSE). Periphy is not affiliated with any device maker. Product names belong to
their owners.

## Acknowledgements

- [Sparkle](https://sparkle-project.org) updates the app.
- Everyone who has shared or confirmed a device profile.

The notices of the projects inside Periphy are in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
