<p align="center"><img src="docs/images/icon.png" width="112" alt=""></p>
<h1 align="center">Mkay</h1>
<p align="center">A native Mac player for MKV and other videos, and for websites without the ads.</p>
<p align="center">
  <a href="https://github.com/rijan-rayamajhi/mkay/releases/latest/download/Mkay.dmg"><b>Download for Mac</b></a> ·
  <a href="https://rijan-rayamajhi.github.io/mkay/">Website</a> ·
  <a href="https://github.com/rijan-rayamajhi/mkay/releases">All releases</a>
</p>

![Mkay playing a film, with its glass controls showing](docs/images/player.jpg)

QuickTime doesn't open MKV files. Mkay does, in an app that looks and feels like it belongs on a Mac.

![A website open in Mkay, with its glass bar at the bottom](docs/images/internet.jpg)

## What it does

- **Plays MKV, MP4, MOV, WebM and more**, with H.264, HEVC, AV1 and HDR video. Decoding uses the Mac's video hardware where it can.
- **Keeps a library** with posters taken from the videos themselves, and remembers where you stopped.
- **Scrubs with a glass bubble** that the picture follows as you drag.
- **Has gestures** for seeking, volume and screen brightness.
- **Switches subtitles and audio tracks** inside the file.
- **Fits or fills** the screen.
- **Floats over other apps** with Picture in Picture, while you browse or work.
- **Opens websites without the ads.** Paste a link in the Internet tab. Ads are blocked, and Mkay asks before a site sends you somewhere else.
- **Updates itself.** Mkay looks for a new version once a day and asks before installing it. It never interrupts a film.
- **Stays private.** No account, no tracking. Your video files are never changed. The daily check only asks GitHub for the newest version, and you can turn it off in the Mkay menu.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 26 or later.

1. Download [Mkay.dmg](https://github.com/rijan-rayamajhi/mkay/releases/latest/download/Mkay.dmg), open it, and drag Mkay to Applications.
2. Open Mkay. macOS says it "could not verify" it. Click **Done**, not Move to Trash.
3. Open **System Settings → Privacy & Security**, scroll down to Security, click **Open Anyway**, and confirm. If the button isn't there, open Mkay again first.

The message appears because Apple only checks apps from developers with a paid membership, which Mkay doesn't have. It doesn't mean that anything harmful was found. If Mkay still doesn't open, see [Still not opening?](https://rijan-rayamajhi.github.io/mkay/#help)

You only do this once. From 1.4.0 on, Mkay installs new versions itself, and only if they are signed with its own key. If you have an older version, download the new one once by hand. If you'd rather not trust a download, [build it yourself](#build-it-yourself); each release also lists a SHA-256 checksum.

## Controls

| Keys | |
|---|---|
| Space | Pause or play |
| ← → | Back or forward 10 seconds |
| ↑ ↓ | Volume |
| M | Mute |
| F | Full screen |
| Z | Fit, or zoom to fill |
| P | Picture in Picture |
| Esc | Leave full screen, or go back |
| ⌘O | Add videos |
| ⌘T | Open a link |
| ⌘L | Edit the link of the open site |
| ⌘W | Close the open site |
| ⌃Tab | Next open site |
| ⇧⌘H | Back to your videos from a site |

| Swipe with two fingers | |
|---|---|
| Left or right | Move through the video |
| Up or down, on the left of the trackpad | Screen brightness |
| Up or down, on the right of the trackpad | Volume |
| Pinch | Fit, or zoom to fill |

The pointer can be anywhere on the video. With a mouse, drag on the left or right half of the video instead.

Volume and brightness are the Mac's own, the same as the keyboard keys change, so they stay that way afterwards. Drag the top edge to move the window.

## Build it yourself

You need Xcode 26 or later (it is developed with 27.3). The first build downloads the video libraries.

```sh
git clone https://github.com/rijan-rayamajhi/mkay.git
cd mkay
Tools/release.sh        # makes dist/Mkay.dmg
```

To also use the blocker in Safari, build with `Tools/build.sh` on a Mac that has an Apple development certificate (Xcode makes one for free). Then click **Use the blocker in Safari** in the Internet tab.

Or open `Mkay.xcodeproj` in Xcode and press Run. An app you build yourself opens without the warning above.

## How it works

Mkay is written in SwiftUI. Playback is [mpv](https://mpv.io) through [MPVKit](https://github.com/mpvkit/MPVKit), drawn with Metal.

| Folder | |
|---|---|
| `Mkay/Engine` | The mpv wrapper, video view, gestures, still frames, volume, brightness, Picture in Picture |
| `Mkay/Library` | The saved library and poster cache |
| `Mkay/UI` | Pages, player controls, shared styles |
| `Mkay/Web` | The glass bar and the Internet tab: open and saved sites, redirects |
| `Blocker` | The blocker, a web extension that runs in Mkay and in Safari. `guard.js` stops redirects, `bridge.js` asks about them, `background.js` keeps settings and hides ads |
| `BlockerExtension` | The wrapper Safari needs around it |
| `Tests` | `run.sh` clicks through ad tricks and normal links in WebKit |
| `Mkay/SelfTest.swift`, `PerfTest.swift` | Scripted checks and frame timing, debug builds only |

The library and saved sites are kept in `~/Library/Application Support/Mkay`. `Tools/update-filters.py` gets the newest ad filters, which are part of the app until the next build.

## Known limits

- A copy built for Safari with `Tools/build.sh` doesn't update itself, because the download would take its Safari support away.
- Apple silicon only.
- Some ads get through, such as video ads inside YouTube and sponsored posts.
- In Safari, a frame from another website can still redirect the whole page. Mkay itself catches this.
- Picture in Picture uses a private macOS interface too. If an update removes it, the button disappears.
- After returning from Picture in Picture, frames are paced slightly less evenly until Mkay is reopened. None are dropped.
- Brightness uses a private macOS interface, so a system update could break it. Displays that refuse are dimmed in the picture instead, which hasn't been tested on a real external monitor yet.
- Outputs without their own volume control, such as many HDMI screens, are turned down inside Mkay instead. This hasn't been tested on a real one yet.
- Very fast scrolling in a large library can still hitch slightly.

## What's new

Every version and its changes are on the [What's new page](https://rijan-rayamajhi.github.io/mkay/changelog.html) and in [CHANGELOG.md](CHANGELOG.md).

## Contributing

Bug reports and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md). For security problems, see [SECURITY.md](SECURITY.md).

## License

Mkay's code is under the [MIT License](LICENSE). The app also contains mpv, FFmpeg and other libraries under their own licenses, mainly the LGPL. The ad filters come from [EasyList](https://easylist.to), used under [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). They are listed in [ThirdPartyNotices.txt](Mkay/Legal/ThirdPartyNotices.txt), and in the app under Help → Licenses.

The screenshots show *Tears of Steel*, *Sintel*, *Big Buck Bunny*, *Elephants Dream* and *Caminandes*, © Blender Foundation, [CC BY](https://creativecommons.org/licenses/by/3.0/). They aren't included with the app. The article shown is [Big Buck Bunny](https://en.wikipedia.org/wiki/Big_Buck_Bunny) on Wikipedia, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
