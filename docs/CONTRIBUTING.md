# Contributing

Stub. Full steps for sharing a profile will follow.

## Device profiles

- One JSON file per device in `profiles/`, named after its `id`.
- Profiles are data only, never code.
- Include real sample messages with the values they should produce.
- The draft format is in [PROJECT_FACTS.md](PROJECT_FACTS.md).

The easiest way is the app itself: plug in the receiver and choose "Learn this
device…" in the menu. Then press "Share…". Periphy shows what will be shared and
opens a filled in form on GitHub, or an email. You send it yourself.

Is your device supported already? Tell us whether it works with the form
"Confirm a device".

The profile is saved in
`~/Library/Application Support/Periphy/profiles/`. Check it with
`python3 tools/check_profiles.py FOLDER`.

## Receivers that cannot be learned yet

Some receivers send nothing on their own and only answer when asked. Version 1
of Periphy never sends anything to a device, so it cannot read them. Others send
messages in which the tutorial finds no level.

You can still help. Open an issue with:

- The name of the device and its receiver, with vendor and product ID
- Whether the maker's own app shows the battery level over the receiver
- What the tutorial said, including "What Periphy saw"

Please do not send commands to a device to find out more. A wrong one can change
its settings or damage it.

## Privacy and safety

- Record only a device's vendor interface. Never open its keyboard or mouse
  interfaces, because they carry keystrokes and movement.
- Only listen. Do not send commands to a device.
- Remove serial numbers and other personal details before sharing a recording.

## License

Contributions are released under the [MIT License](../LICENSE). Do not copy code
from GPL projects.
