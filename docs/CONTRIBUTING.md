# Contributing

The most useful contribution is a profile for a device Periphy does not know yet.
A profile is one JSON file that says how a device reports its battery. It holds
data only, never code.

## Add a device

### With the app (easiest)

1. Plug in the receiver and choose "Learn this device…" in the Periphy menu.
2. Follow the steps and save the profile. Check for a while that the level is right.
3. Press "Share…". Periphy shows exactly what will be shared.
4. Press "Share with GitHub". A filled in form opens in your browser. Submit it there.

You can also share later, from Settings > Devices > Your Profiles.

### By email

No GitHub account? Choose "Email it" in the same window and send the message. A
maintainer opens the issue for you. If you want credit for the profile, say which
name to mention.

### By hand

1. Write the profile. The format is described in
   [profile.schema.json](../schema/profile.schema.json), with an example in
   [PROJECT_FACTS.md](PROJECT_FACTS.md). The files in `profiles/` are good examples too.
2. Set `status` to `unverified` and `access` to `read-only`.
3. Include real messages from the device as samples, with the values they should give.
4. Check it:

   ```bash
   python3 -m pip install -r tools/requirements.txt
   python3 tools/check_profiles.py --submission my-device.json
   ```

5. Open an issue with the form "New device" and paste the profile.

A pull request that adds `profiles/<brand>/<id>.json` is fine as well. Leave
`profiles/index.json` alone, because GitHub writes it.

## What happens to your submission

GitHub checks the profile within a few minutes and comments on the issue. If
everything passes, it opens a pull request with you as the author, so the
contribution counts for you. A maintainer looks at it and merges it. The app then
downloads the profile by itself.

| Check | What it means |
|---|---|
| Format is valid | The profile follows the schema. The comment names the first mistake. |
| Safe | It only listens (`read-only`), has less than 20 KB and no keys the format does not know. |
| Not a duplicate | No profile has the same ID, or the same name and IDs. |
| Every sample gives its expected values | Reading each sample with the profile's rules gives what the sample says. |

| Label | What it means |
|---|---|
| `ready-for-review` | Everything passed and there is a pull request. |
| `needs-fixes` | Something is marked in the comment. Edit the issue, and the checks run again. |

"Needs careful review" means that a person has to decide. That happens when a
profile wants to send requests to a device, or when another profile is for the same
receiver. Many brands use the same receivers, and the app cannot tell them apart yet.

## Confirm a device

Is your device supported already? Tell us whether it works. In the app, share your
own profile for it and Periphy offers "Confirm It Works", or use the form "Confirm a
device". Reports that something does not work help just as much.

Maintainers read the confirmations and change the profile's status by hand:

| Status | What it means |
|---|---|
| `unverified` | Made with the tutorial. Nobody else has checked it. |
| `untested` | Written without the device. |
| `community-tested` | Others confirmed that it works. |
| `maintainer-tested` | A maintainer has tested it with the real device. |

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

- Everything in an issue is public, and stays in its history after an edit.
- Use the name of the product, not your own. Look at the Bluetooth name too: some
  devices carry a name you gave them.
- Record only a device's vendor interface. Never open its keyboard or mouse
  interfaces, because they carry keystrokes and movement. The app's tutorial makes
  sure of that.
- Remove serial numbers and other personal details before sharing a recording.
- Only listen. Do not send commands to a device.

## License

Contributions are released under the [MIT License](../LICENSE). Do not copy code
from GPL projects.
