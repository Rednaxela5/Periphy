# Releasing Periphy

For the maintainer. A release starts with a version tag, and GitHub does the rest.

## The signing key (once)

Periphy installs an update only if it carries the project's signature. The key has two
halves: the public one is in the app, the private one stays with you.

1. Create the key. It goes into your login Keychain, under the account "periphy".

   ```bash
   "$(scripts/sparkle-tools.sh)/generate_keys" --account periphy
   ```

2. Put the public key it prints into `SPARKLE_PUBLIC_KEY` in `App/project.yml` and commit it.
   To see it again, run the same command with `-p` at the end.

3. Export the private key to a file outside the repository.

   ```bash
   "$(scripts/sparkle-tools.sh)/generate_keys" --account periphy -x ~/Desktop/periphy-private-key.txt
   ```

4. Store the contents of the file in your password manager.

5. Give it to GitHub as a secret, which the release workflow uses and nobody can read back.

   ```bash
   gh secret set SPARKLE_PRIVATE_KEY --repo Rednaxela5/Periphy < ~/Desktop/periphy-private-key.txt
   ```

6. Delete the file.

   ```bash
   rm ~/Desktop/periphy-private-key.txt
   ```

**Never commit the private key, and never lose it.** Without it, nobody who has Periphy can
update from inside the app, and everyone has to download it again. If someone else gets it,
they still need to change the appcast on `main` to reach users, so secure the GitHub account
too. Then make a new key and tell people to download the new version by hand.

On another Mac, import the file with `generate_keys --account periphy -f FILE`.

## Every release

1. Run `git pull`. The bots commit to `main`.
2. In `App/project.yml`, raise `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION` by 1.
   Sparkle compares the second one. A release with the same or a lower number is refused.
3. In `CHANGELOG.md`, write the section for the version and replace "unreleased" with the date:
   `## 0.2.0 (2027-01-31)`. This text becomes the release notes, also inside the app.
4. Check it, commit and push.

   ```bash
   python3 tools/release.py check
   ```

5. Tag it. This starts the release.

   ```bash
   git tag v0.2.0 && git push origin v0.2.0
   ```

The workflow [release.yml](../.github/workflows/release.yml) then:

1. checks that the tag, version, build number and notes fit together, and that the tag is on `main`,
2. runs the tests, builds the app and makes the disk image, without access to the key,
3. signs the update in a second job, which has the key but builds nothing,
4. creates the GitHub release with the disk image and its SHA-256,
5. commits `appcast.xml` to `main`. From then on, the app offers the update.

If a step fails, "Re-run failed jobs" is safe. The update is offered last, so users never
see half a release.

For a trial, open Actions > Release > Run workflow. It builds the disk image and publishes
nothing. While the repository is private, macOS runners use up the free minutes quickly.

## Without GitHub Actions

With the key in your Keychain, everything works on your Mac too:

```bash
scripts/build-release.sh
```

Create the release on GitHub with the two files from `dist/`, then:

```bash
scripts/update-appcast.sh
```

Commit and push `appcast.xml`. Never edit it by hand: it is signed, and the app refuses it
after any change.

## Before the first public release

- Delete old test issues. Closed issues stay public.
- Turn on Settings > Security > Private vulnerability reporting, which `SECURITY.md` uses.
- Protect `v*` tags with a rule under Settings > Rules, so that only you can start a release.
- Check that the donation link in `README.md` and in the About window opens.

## Why macOS blocks the first launch

Periphy is signed ad hoc, without a paid Apple developer account. Apple cannot check it, so
people have to allow it once under Privacy & Security. The signature also differs in every
version, so macOS may ask for the Bluetooth permission again after an update.
