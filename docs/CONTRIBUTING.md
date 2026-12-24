# Contributing

Stub. Full steps will follow once the profile schema and checker exist.

## Device profiles

- One JSON file per device in `profiles/`, named after its `id`.
- Profiles are data only, never code.
- Include real sample messages with the values they should produce.
- The draft format is in [PROJECT_FACTS.md](PROJECT_FACTS.md).

## Privacy and safety

- Record only a device's vendor interface. Never open its keyboard or mouse
  interfaces, because they carry keystrokes and movement.
- Only listen. Do not send commands to a device.
- Remove serial numbers and other personal details before sharing a recording.

## License

Contributions are released under the [MIT License](../LICENSE). Do not copy code
from GPL projects.
