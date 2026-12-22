<p align="center">
  <img src="docs/images/screenroom-icon.png" width="96" height="96" alt="Screenroom app icon">
</p>

# Screenroom

A free, open-source screen recorder and screenshot editor for macOS, released under the [MIT license](LICENSE). Capture your screen, include app audio when you want it, and annotate, crop, or redact screenshots.

Built with **SwiftUI, AppKit, and ScreenCaptureKit**. No web runtime, third-party dependencies, audio drivers, accounts, or uploads.

[![macOS CI](https://github.com/SalehMuAm/Screenroom/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/SalehMuAm/Screenroom/actions/workflows/ci.yml)

**[Download v1.2.0 for Apple silicon](https://github.com/SalehMuAm/Screenroom/releases/download/v1.2.0/Screenroom-1.2.0-macos-arm64.zip)** · [Checksum](https://github.com/SalehMuAm/Screenroom/releases/download/v1.2.0/Screenroom-1.2.0-macos-arm64.zip.sha256) · [Release notes](https://github.com/SalehMuAm/Screenroom/releases/tag/v1.2.0)

[Installation](#install) · [Usage](#use-screenroom) · [Build from source](#build-from-source) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

**Public preview:** macOS 15+, Apple silicon (M1 or later). The download is ad-hoc signed and not notarized. See [installation](#install) for first-launch guidance and [known limitations](#permissions-storage-and-limitations) before relying on it for an important session.

## What it does

- **Only your capture on screen:** open a screenshot or recording and nothing else is shown. Controls appear when the pointer nears an edge.
- **Screenshots:** capture an area, a window, or a full display as PNG.
- **Recordings:** record an entire display immediately, or choose an area or window. Save MP4 at 30 or 60 fps, with dimensions capped at 4K.
- **Optional system audio:** include sound from the captured software.
- **Optional microphone:** narrate with your Mac's built-in microphone, or pick another connected one. It is off by default.
- **Recording indicator:** a floating timer with a Stop button stays on screen while you record and is left out of the video.
- **Recording extras:** an optional 3, 5, or 10 second countdown, visible mouse clicks, and screenshots while you record.
- **Quick annotations:** drawing, highlighter, arrows, lines, shapes, text, and numbered steps. Edits save as you work and stay editable.
- **Redact and crop:** pixelate or cover private details, and crop without losing the original.
- **Copy text:** pull the text out of a screenshot, recognized on your Mac.
- **Floating thumbnail:** after a shortcut or menu bar capture, copy, annotate, or drag the result without leaving your app.
- **Native library:** search, rename, select several, drag out, or move captures to the Trash. Trim recordings to a new file.
- **Menu bar and shortcuts:** capture without keeping the main window open, with shortcuts you can change.
- **English and Arabic**, including right-to-left layout.

## Install

### Download the app

Requires **macOS 15 or later** and **Apple silicon (M1 or later)**. You do not need Xcode, a developer account, or an audio driver to run the download. There is no prebuilt Intel or universal app.

1. Download the [app ZIP](https://github.com/SalehMuAm/Screenroom/releases/download/v1.2.0/Screenroom-1.2.0-macos-arm64.zip) and [SHA-256 checksum](https://github.com/SalehMuAm/Screenroom/releases/download/v1.2.0/Screenroom-1.2.0-macos-arm64.zip.sha256) into the same folder.
2. In Terminal, open that folder and verify the download. For the usual Downloads folder:

   ```sh
   cd ~/Downloads
   shasum -a 256 -c Screenroom-1.2.0-macos-arm64.zip.sha256
   ```

   Continue only when the result says `OK`.

3. Unzip the app and move **Screenroom.app** into **Applications**. Quit an older copy before replacing it.
4. Open Screenroom from Applications. If macOS blocks this unnotarized preview, follow the app-specific guidance below.
5. Start a capture and grant access in **System Settings → Privacy & Security → Screen & System Audio Recording** when prompted. Quit and reopen Screenroom if macOS asks.

**Preview signing status:** this download is ad-hoc signed and **not notarized by Apple**. macOS may block its first launch. If you trust the source and verified the download, follow [Apple’s instructions for opening an unnotarized app](https://support.apple.com/en-us/102445). This preview’s Screen Recording permission may need to be granted again after an update. A Developer ID-signed, notarized distribution is not available yet.

The [installation guide](docs/SETUP.md) also covers permission problems, updating, installing for one user, and uninstalling.

### Build from source

Install **Xcode 16 or later**, with a macOS 15+ SDK, and Git. A stable code-signing identity is recommended so capture permissions survive rebuilds.

```sh
git clone https://github.com/SalehMuAm/Screenroom.git
cd Screenroom
./scripts/build-app.sh
./scripts/install-app.sh --no-build
./scripts/run.sh --no-build
```

The build automatically chooses an available Developer ID Application or Apple Development certificate. [Setup](docs/SETUP.md) explains how to create a development identity, select Xcode, and install into `~/Applications`.

For a temporary local build without a certificate:

```sh
SIGNING_IDENTITY=- ./scripts/build-app.sh
./scripts/install-app.sh --no-build
./scripts/run.sh --no-build
```

Ad-hoc signing is suitable for trying the app, but changed builds can invalidate macOS capture permissions. The build targets the architecture of the Mac running it; Intel source builds have not been runtime-verified.

## Use Screenroom

| Action | Shortcut |
| --- | --- |
| Take a screenshot | **⌘⇧6** |
| Start recording; press again to stop and save | **⌘⇧7** |

You can change both in **Settings → Global shortcuts**.

Keep Screenroom running for global shortcuts. Closing the window leaves it in the menu bar; quitting the app disables them.

**Your first screenshot:** open the webpage or app you want to capture, then press **⌘⇧6**. On a fresh installation, drag to select an area and release to capture it; press **Esc** to cancel. A thumbnail appears in the corner of the screen: click it to open it, use its buttons, or drag it into another app. To open captures right away instead, change **Settings → After a capture**. If you previously chose Window or Screen, Screenroom remembers that choice; choose **Screenshot → Area** to restore area selection.

Recording defaults to the **entire display under your pointer**, with no selection dialog. To record a smaller target, select **Recording → Area** or **Window** first. Those modes ask you to select the target. Recording and screenshot source choices are remembered separately.

Turn **System audio** on before recording to capture app sounds. It is off by default and your choice is remembered. The player shows whether the saved file contains an audio track.

### Watch and look

Opening a capture shows only the capture. Recordings start playing. Move the pointer near an edge to bring out what waits there:

| Edge | What appears |
| --- | --- |
| Top | Library, name, copy, share, and **Edit** or **Trim** |
| Side | Your other captures |
| Bottom | Timeline and sound for recordings, zoom for screenshots |

To keep the controls in view, turn on **Settings → Viewing → Always show controls**, or press **⌥⌘T**. They also stay in view while VoiceOver is on.

| Action | Key |
| --- | --- |
| Play or pause | Space or K |
| Back or forward 5 seconds | ← → |
| Back or forward one frame | , . |
| Previous or next capture | ↑ ↓ |
| Mute | M |
| Full screen | F |
| Trim a recording or edit a screenshot | Return or ⌘E |
| Back to the library | Esc or ⌘L |

### Edit a screenshot

Open a screenshot, then choose **Edit**, double-click it, or press a tool’s key. **Done** or **Esc** returns to viewing. Bring in any image with **Open image**, **⌘⇧V**, or by dropping it on the window. Edits are saved automatically and can be changed later. Use **Copy** (**⌘⇧C**) or **Save PNG** (**⌘S**) to get the finished image.

| Tool | Key | Tool | Key |
| --- | --- | --- | --- |
| Select | V | Ellipse | O |
| Pen | P | Text | T |
| Highlighter | H | Numbered step | N |
| Arrow | A | Redact | B |
| Line | L | Crop | C |
| Rectangle | R | | |

You can also annotate without a pointer. Press **Return** to add the chosen annotation, **[** and **]** to select one, the arrow keys to move it, and **Option** with the arrow keys to resize it.

**Sharing something private?** Use the **Solid** redaction style for passwords and account numbers; pixelated text can sometimes be guessed. Share the image with **Copy**, **Save PNG**, or by dragging it from Screenroom. The original file in your screenshots folder still shows everything, so don't send that one from Finder.

### Trim a recording

Open a recording and choose **Trim**, or press **T**. Drag the ends of the timeline, or press **I** and **O** to set them at the current position. Screenroom saves the shorter version as a new file and keeps the original. The video is not re-encoded.

## Permissions, storage, and limitations

- Grant access in **System Settings → Privacy & Security → Screen & System Audio Recording**. Reopen the installed app when macOS requests it. Use the same installed copy rather than switching between build folders.
- A window recording follows that window’s content filter; protected media may not be capturable.
- Annotations on video, webcam overlays, GIF export, and scrolling capture are not included.
- macOS can stop recording under storage pressure. Screenroom warns below 5 GiB free and refuses to start below 1 GiB, but that minimum cannot prevent every system interruption.
- Global shortcuts can conflict with other apps. Registration failures appear in Settings; another app can also intercept a shortcut. See [troubleshooting](docs/SETUP.md#troubleshooting).
- In the 1.2.0 preview, manual checks with full-screen apps, Spaces, and Stage Manager remain incomplete.
- This is an early preview. Test a short recording before relying on it for an important session.

## Your files stay on your Mac

| Content | Default location |
| --- | --- |
| Screenshots | `~/Pictures/Screenroom/` |
| Recordings | `~/Movies/Screenroom/` |
| Library index | `~/Library/Application Support/Screenroom/library.json` |
| Screenshot edits | `~/Library/Application Support/Screenroom/Edits/` |

You can choose other folders for screenshots and recordings in **Settings → Saved on your Mac**. If a chosen folder is unavailable, such as on a disconnected drive, Screenroom uses the default one and tells you.

Screenroom does not upload captures or include analytics. It asks for microphone access only if you turn on **Microphone** and start a recording. **Remove from Library** keeps the media file; **Move to Trash** moves it to the macOS Trash. Both delete the annotations you added in Screenroom.

## Develop and contribute

Fork the repository, make a focused change, and open a pull request. [CONTRIBUTING.md](CONTRIBUTING.md) covers setup, the project layout, tests, and manual capture checks.

```sh
swift build --configuration release
swift test --configuration release
```

GitHub Actions checks the Swift tests and app packaging on macOS. Capturing the screen and exercising macOS privacy prompts still require a real Mac and manual testing. [Release instructions](docs/RELEASING.md) cover packaging, checksums, signing, and notarization.

## Documentation and support

| Guide | What it covers |
| --- | --- |
| [Installation and troubleshooting](docs/SETUP.md) | Downloads, source builds, capture permissions, updates, and uninstalling. |
| [Contributing](CONTRIBUTING.md) | Forking, project structure, tests, and manual verification. |
| [Changelog](CHANGELOG.md) | Changes and known limitations by version. |
| [Releasing](docs/RELEASING.md) | Signing, packaging, checksums, and publishing. |

[Report a bug or request a feature](https://github.com/SalehMuAm/Screenroom/issues/new/choose). Include your Screenroom version, macOS version, Mac chip, and steps to reproduce. Use harmless sample content and remove private information from attachments.

## License

[MIT](LICENSE) © 2026 SalehMuAm. You can use, modify, and distribute Screenroom, including forks, under the license’s terms.
