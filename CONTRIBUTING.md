# Contributing to Mkay

Thanks for helping. Mkay does two things: it plays your videos, and it opens websites without their ads. Changes that make those better are the ones most likely to be merged. For anything large, please open an issue first so nobody's work is wasted.

## Reporting a bug

Use the bug report form. The most useful details are your macOS version, your Mac, and what kind of file it is (`ffprobe yourfile.mkv` or [MediaInfo](https://mediaarea.net/en/MediaInfo) shows this). Please don't attach films you don't have the right to share.

## Making a change

1. Fork the repository and make a branch.
2. Open `Mkay.xcodeproj` in Xcode 26 or later. New files in the `Mkay` folder are added to the project automatically.
3. Make the change, and match the style around it: small types, plain names, comments that say why.
4. Try it with a real video: play, pause, seek, resize, full screen.
5. If people will notice the change, add a line to `CHANGELOG.md` under `## Unreleased` at the top (add that heading if it isn't there), in a group called Added, Changed, Fixed or Removed.
6. Open a pull request that says what changed and how you checked it. Add a screenshot if it's visible.

Two things to know in the player code:

- Calls to mpv from the main thread must be asynchronous. A blocking call can deadlock with the video thread.
- Use the `MPVKit` product, never `MPVKit-GPL`. The GPL version would change the license of the whole app.

## Scripted checks

`Tests/run.sh` checks the blocker against ad tricks and normal links. Run it after changing anything in `Blocker`.

Debug builds can drive themselves, without screen recording permission:

```sh
MKAY_HOME=/tmp/mkay-test \
MKAY_SCRIPT="add /path/to/video.mkv; wait 2; play video; wait 3; perf; wait 5; perfend 24 my test; shot /tmp/shot.png; quit" \
build/Build/Products/Debug/Mkay.app/Contents/MacOS/Mkay
```

`MKAY_HOME` keeps your real library out of it. The commands are in `Mkay/SelfTest.swift`.

## Making a release (maintainers)

1. Update `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the project. In `CHANGELOG.md`, turn `## Unreleased` into `## X.Y.Z (YYYY-MM-DD)`.
2. Run `Tools/changelog.py`. It makes the website's What's new page from `CHANGELOG.md`, so never edit `docs/changelog.html` by hand.
3. Run `Tools/release.sh`. It stops if the version has no changelog entry or the page is out of date. It also signs the update and writes `docs/appcast.xml`, which installed copies read. Never edit that file by hand, and don't build again after this step: the signature only fits this exact `dist/Mkay.dmg`.
4. Commit and push to `main`, then right away `gh release create vX.Y.Z dist/Mkay.dmg dist/Mkay.dmg.sha256`. `Tools/changelog.py X.Y.Z` prints the notes to use. Keep the file name, because the download links depend on it.

Updates are signed with a private key kept in the maintainer's Keychain (account `mkay`). Keep a backup somewhere safe and never commit it: without the key, installed copies can't be updated anymore. `build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account mkay -x FILE` exports it, and `-f FILE` brings it to another Mac.

By contributing you agree that your work is released under the [MIT License](LICENSE), and to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
