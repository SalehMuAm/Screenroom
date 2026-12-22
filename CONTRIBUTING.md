# Contributing to Screenroom

Bug reports, focused fixes, documentation improvements, and accessibility improvements are welcome. For a substantial feature or architectural change, open an issue first to explain the problem and proposed behavior.

## Fork and build

1. Fork [SalehMuAm/Screenroom](https://github.com/SalehMuAm/Screenroom) on GitHub.
2. Clone your fork, replacing `YOUR_USERNAME` below:

```sh
git clone https://github.com/YOUR_USERNAME/Screenroom.git
cd Screenroom
git remote add upstream https://github.com/SalehMuAm/Screenroom.git
git switch -c fix/describe-the-change
```

3. Follow [SETUP.md](docs/SETUP.md) for Xcode, signing, and installation. Use macOS 15 or later with a macOS 15+ SDK. No third-party dependencies are needed.
4. Make and validate your change, then push your branch:

```sh
git push -u origin fix/describe-the-change
```

5. Open a pull request against upstream `main`. Explain the problem, resulting behavior, and what you tested. Include before/after images for visible changes when useful, with private screen content removed.

To update an unchanged local `main` from upstream:

```sh
git fetch upstream
git switch main
git merge --ff-only upstream/main
```

If you have your own commits on `main`, reconcile them deliberately rather than discarding them. Use your own signing identity for local builds; signing keys and Apple account credentials must never be committed.

## Project map

| File or folder | Responsibility |
| --- | --- |
| `Sources/Screenroom/ScreenroomApp.swift` | App entry point, window lifecycle, menus, and menu bar controls. |
| `Sources/Screenroom/AppModel.swift` | Coordinates capture, editing, library navigation, and persisted user options. |
| `Sources/Screenroom/CapturePresentation.swift` | Returns focus to the app being captured and prepares window visibility. |
| `Sources/Screenroom/CaptureService.swift` | ScreenCaptureKit selection, screenshots, system audio, recording, and delegate callbacks. |
| `Sources/Screenroom/RecordingStreamLifecycle.swift` | Recording start/stop state and interruption handling. |
| `Sources/Screenroom/ScreenCapturePermission.swift` | Capture authorization policy. |
| `Sources/Screenroom/CaptureSourcePreferences.swift` | Separate screenshot and recording target preferences. |
| `Sources/Screenroom/RecordingStorage.swift` | Available-space checks and recording warnings. |
| `Sources/Screenroom/CaptureGeometry.swift` | Coordinate conversion and output dimensions. |
| `Sources/Screenroom/AnnotationEditor.swift` | Editor window: toolbar, undo/redo, autosave, copy, and export. |
| `Sources/Screenroom/AnnotationCanvas.swift` | Native drawing canvas: pointer, keyboard, crop, and zoom. |
| `Sources/Screenroom/AnnotationModel.swift` | Annotation types, geometry, and the renderer used for every exported image. |
| `Sources/Screenroom/EditStore.swift` | Saved edits next to the library index, and rendered images for sharing. |
| `Sources/Screenroom/TextRecognizer.swift` | On-device text recognition. |
| `Sources/Screenroom/CaptureThumbnail.swift`, `RecordingIndicator.swift` | Floating panels shown after a capture and while recording. |
| `Sources/Screenroom/RecordingTrimmer.swift`, `Thumbnails.swift` | Recording trims, library previews, and file details. |
| `Sources/Screenroom/CaptureLibrary.swift` | Media destinations and the local capture index. |
| `Sources/Screenroom/HomeView.swift`, `Booth.swift` | Capture browsing, and the console that starts captures. |
| `Sources/Screenroom/RoomView.swift`, `HouseLights.swift` | The viewer, and when its controls appear. |
| `Sources/Screenroom/RecordingPlayer.swift` | Playback, the timeline, and trimming. |
| `Sources/Screenroom/ScreenroomStyle.swift` | Colors, type, and button styles. See [the design direction](docs/design/DIRECTION.md). |
| `Sources/Screenroom/HotKeyManager.swift`, `KeyShortcut.swift` | Global shortcuts, their settings, and key-repeat suppression. |
| `Sources/Screenroom/WorkspaceView.swift`, `SettingsView.swift` | Window layout and settings. |
| `Tests/ScreenroomTests/` | XCTest coverage of logic that can run without interactive capture permissions. |
| `Resources/`, `scripts/` | Bundle metadata, translations, native icon generation, building, signing, and installation. |

Screenroom is a Swift package written in Swift 5 language mode. The UI uses SwiftUI and AppKit. ScreenCaptureKit captures media, `SCRecordingOutput` writes MP4 files, and AVKit plays them. Keep media processing native and avoid adding a dependency for functionality the platform already supplies.

## Validate your change

Run the relevant automated tests from the repository root:

```sh
swift build
swift test
```

For a release configuration check:

```sh
swift test --configuration release
```

For changes to installation or release scripts, run the isolated shell checks:

```sh
./scripts/tests/shell-regressions.sh
```

These use temporary fixtures and do not install or open Screenroom.

If you change text people see, update `Resources/ar.lproj/Localizable.strings` and run:

```sh
./scripts/tests/localization.sh
```

It reports missing, unused, and mismatched translations. English text lives in the source, where it is also the key. To see the app in Arabic, open the bundle with `open dist/Screenroom.app --args -AppleLanguages "(ar)"`.

These checks do not establish that macOS permissions, global shortcuts, audio capture, or video playback work. Test those through the installed `.app` bundle when your change affects them. Running `swift run` or the executable under `.build` does not reproduce the normal installed-app identity and permission flow.

Build a bundle with your usual signing identity, quit the running app, and install it:

```sh
./scripts/build-app.sh
./scripts/install-app.sh --no-build
./scripts/run.sh --no-build
```

Use the temporary `SIGNING_IDENTITY=-` option from [SETUP.md](docs/SETUP.md#temporary-option-build-without-a-certificate) only when needed; a changed ad-hoc build may require capture permission again.

For capture or lifecycle changes, check the affected flows manually:

- Start a full-display recording with **⌘⇧7**, let it run beyond a few seconds, then stop with the same physical shortcut. Confirm the saved duration, framing, and playback. Also try the capture button and menu bar controls.
- Record with **System audio** on while another app plays sound, and listen to the saved file. Repeat with it off. The preview's audio-track label alone does not prove audible audio was captured.
- Select Area and Window; test cancellation, permission denial, and repeated start/stop without a crash or a leftover recording session.
- Capture a test webpage from a normal browser window, a full-screen browser on another Space, and with Stage Manager enabled. Try area screenshots and display/area recordings from the shortcut, menu bar, and main window. The browser must remain visible during selection and capture; Escape must cancel area selection, and a second recording shortcut must cancel preparation.
- For screenshot/editor changes, draw and move annotations, undo/redo, copy/export, then reopen the capture and confirm the edits are still there. For redaction changes, check the copied, exported, and dragged images, not only the canvas.
- If recording is interrupted, verify the app reports the reason and keeps any finalized file. Do not fill your disk deliberately to simulate low storage; test the storage policy with unit tests.

State which macOS version, Mac architecture, signing method, and manual flows you checked in the pull request. Be explicit about anything you could not test. Use test content that does not expose private windows, notifications, or conversations.

## Reporting a bug

Use the [issue tracker](https://github.com/SalehMuAm/Screenroom/issues). Include:

- Screenroom version, macOS version, and Apple silicon or Intel Mac.
- Whether you downloaded a release or built from source; for source builds, include the commit and signing method.
- Exact reproduction steps, capture target, System audio setting, and expected/actual behavior.
- The complete error message and available disk space if recording stops early.
- A relevant crash report excerpt if the app crashes, with personal paths and captured content redacted.

Do not upload recordings containing private information or full system logs without reviewing them first. A small reproduction with synthetic content is usually more useful.

## Change guidelines

Keep changes focused. Preserve the separation between screenshot and recording preferences, explicit system-audio opt-in, explicit microphone opt-in, automatic saving of annotations, and redactions in every image that leaves the app. Add targeted tests for changed state transitions or calculations. UI-only changes generally need a manual check rather than tests that mirror implementation details.

Do not commit `.build/`, `dist/`, recordings, developer certificates, provisioning profiles, or account credentials. Installation scripts must continue to preserve active recordings and avoid changing the user's privacy grants automatically.
