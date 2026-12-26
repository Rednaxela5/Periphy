# Security

## Report a problem privately

Please do not open a public issue for a security problem.

1. Open the [Security tab](https://github.com/Rednaxela5/Periphy/security/advisories/new)
   and press "Report a vulnerability". Only the maintainer sees the report.
2. If you cannot use that, write to alexandersporlares@gmail.com with "Periphy security" in
   the subject.

Say what happens, how to repeat it, and which versions of Periphy and macOS you use. Leave
out serial numbers and recordings of your own devices unless they are needed.

Periphy is maintained by one person in their spare time. You can expect an answer within a
week. Please give me time to publish a fix before you write about the problem in public. If
you like, you are named in the changelog.

## Which versions get fixes

Only the latest release.

## What matters most

- Anything that makes Periphy open a keyboard, mouse or game controller interface, or send
  a command to a device
- Anything that installs an update or a profile without the right signature or hash
- A profile that does more than describe a device
- Personal data in logs, shared profiles or requests
- A submitted issue that makes the GitHub workflows run code or change other files

Problems in Sparkle itself belong to the
[Sparkle project](https://github.com/sparkle-project/Sparkle/security).
