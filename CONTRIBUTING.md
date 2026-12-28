# Contributing to Mkay

Thanks for helping. Mkay does two things: it keeps your videos and it plays them. Changes that make those better are the ones most likely to be merged. For anything large, please open an issue first so nobody's work is wasted.

## Reporting a bug

Use the bug report form. The most useful details are your macOS version, your Mac, and what kind of file it is (`ffprobe yourfile.mkv` or [MediaInfo](https://mediaarea.net/en/MediaInfo) shows this). Please don't attach films you don't have the right to share.

## Making a change

1. Fork the repository and make a branch.
2. Open `Mkay.xcodeproj` in Xcode 26 or later. New files in the `Mkay` folder are added to the project automatically.
3. Make the change, and match the style around it: small types, plain names, comments that say why.
4. Try it with a real video: play, pause, seek, resize, full screen.
5. Open a pull request that says what changed and how you checked it. Add a screenshot if it's visible.

Two things to know in the player code:

- Calls to mpv from the main thread must be asynchronous. A blocking call can deadlock with the video thread.
- Use the `MPVKit` product, never `MPVKit-GPL`. The GPL version would change the license of the whole app.

## Scripted checks

Debug builds can drive themselves, without screen recording permission:

```sh
MKAY_HOME=/tmp/mkay-test \
MKAY_SCRIPT="add /path/to/video.mkv; wait 2; play video; wait 3; perf; wait 5; perfend 24 my test; shot /tmp/shot.png; quit" \
build/Build/Products/Debug/Mkay.app/Contents/MacOS/Mkay
```

`MKAY_HOME` keeps your real library out of it. The commands are in `Mkay/SelfTest.swift`.

## Making a release (maintainers)

1. Update `MARKETING_VERSION` in the project and `CHANGELOG.md`.
2. Run `Tools/release.sh`.
3. `gh release create vX.Y.Z dist/Mkay.dmg dist/Mkay.dmg.sha256`. Keep the file name, because the download links depend on it.

By contributing you agree that your work is released under the [MIT License](LICENSE), and to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
