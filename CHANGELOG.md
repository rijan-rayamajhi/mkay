# Changelog

Every change people can notice is listed here, newest first. The [What's new page](https://rijan-rayamajhi.github.io/mkay/changelog.html) is made from this file.

## 1.4.0 (2027-01-01)

### Added

- Automatic updates. Mkay looks for a new version once a day and installs it when you agree, or by itself if you tick that in the update window. It never interrupts a film.
- Check for Updates, in the Mkay menu. Daily checks can be turned off there too.

### Known issues

- Versions before this one can't update themselves, so 1.4.0 has to be downloaded once by hand.
- A copy you build for Safari doesn't update itself, because the download doesn't include Safari support.

## 1.3.0 (2027-01-01)

### Added

- Internet, a new tab. Paste a link and the site fills the window, with ads and redirects blocked.
- One glass pill holds the controls for a site. It shrinks while you scroll, fades when the pointer is still, and can be dragged to the top.
- Mkay asks before a site sends you somewhere else, and can remember your answer. Redirects to known ad networks are always stopped.
- Saved sites, on the Internet tab. ⌘T opens a link from anywhere.

### Changed

- One glass bar at the bottom replaces the tabs at the top. It shrinks while you scroll down, and turns into a site's controls when you open one.
- Home is now called Videos and shows all of your videos, so the separate Library page is gone.
- The + button sits beside the bar.
- The bar is plain system glass. It follows the glass setting of your Mac and turns light over light websites.
- The tab highlight is a drop of glass that lifts, stretches and can be dragged.

### Fixed

- Upright phone videos showed the wrong quality, such as 1080p for a 720p video.

### Known issues

- Some ads get through, such as video ads inside YouTube.
- Mkay can also add its blocker to Safari, but only when you build it yourself with an Apple developer certificate. Safari doesn't accept it from the download.

## 1.2.0 (2026-12-29)

### Added

- Picture in Picture. Press P or the new button to watch in a small window above your other apps, while Mkay goes back to the library.
- Muting with M now shows the volume bar, with a crossed-out speaker.

### Changed

- The side of the trackpad your fingers are on now picks brightness or volume. The pointer can be anywhere on the video, even over a button.
- Volume and mute are now the Mac's own. Mkay used to keep a separate volume, so videos may sound louder than before.
- Mkay keeps up when the volume or brightness is changed outside it.

### Removed

- The volume and brightness sliders at the top of the player. The bar that appears while you swipe already shows the level.

### Known issues

- After you return from Picture in Picture, frames are paced slightly less evenly until Mkay is reopened. None are dropped.

## 1.1.0 (2026-12-28)

### Changed

- Matinee is now called Mkay. Your library, saved positions and settings move over the first time you open it. You can then delete Matinee from Applications.

## 1.0.0 (2026-12-28)

First public release, under the name Matinee.

### Added

- Plays MKV and other common formats, including H.264, HEVC, AV1 and HDR.
- Library with posters, Continue Watching and saved positions.
- Glass bubble scrubbing with live picture and preview.
- Gestures for seeking, volume and brightness.
- Subtitle and audio track menus, fit or fill, full screen.
