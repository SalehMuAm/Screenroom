# Changelog

## Unreleased

- Show a floating recording indicator with a timer and Stop button while the main window is hidden. It is left out of the video.
- Keep the menu bar icon red while recording.
- Add an optional microphone for recordings. It is off by default and uses the Mac's built-in microphone unless another is chosen.
- Keep Screenroom's own windows out of full-display and area captures when the main window is hidden.
- Keep the original image in the editor after saving over it, so removed annotations do not return in later exports.
- Wrap or shrink text that is too wide for a small screenshot instead of cutting it off.
- Select annotations that sit inside a rectangle or ellipse.
- Record the display under the pointer when the pointer is at the top edge of the screen.
- Explain when a recording is stopped before any video could be saved.
- Never stop a recording when "Keep Screenroom Open" is chosen.
- Keep the rest of the library when one entry cannot be read.
- Capture from the main window even if the previously used app has quit or is hidden.
- Ask about unsaved annotations only once, after permissions and disk space are checked.

## 1.0.4 — 2026-10-14

- Keep capture selection over the active app and return focus before screenshots and recordings started from Screenroom.
- Handle cancellation and failed focus restoration before recording starts.
- Keep an open screenshot editor and its unsaved annotations when a recording finishes.
- Preserve unsaved-change tracking when reopening the same image.
- Back up unreadable library indexes before replacing them; leave the original intact if backup fails.
- Validate build/run options before taking action, and support `--help` without installing anything.
- Reject release output inside the app even through case or symlink aliases on macOS.
- Remove local debug-map paths from release bundles before signing.
- Add regression coverage for editor preservation, library recovery, and release scripts.

### Preview limitations

The downloadable app requires macOS 15 or later and is Apple-silicon-only, ad-hoc signed, and not notarized. Manual checks with full-screen apps, Spaces, Stage Manager, and physical keyboard shortcuts remain incomplete. Intel source builds are not runtime-verified.

## 1.0.3 — 2026-10-14

First public preview.

- Native screenshots, screenshot annotations, and MP4 screen recordings.
- Optional software audio; microphone capture remains disabled.
- Full-display recording by default, with separate saved source choices for screenshots and recordings.
- One recording shortcut to start and stop; held-key repeats are ignored.
- Native playback view and explicit AVKit linking to fix the recording-preview crash.
- Recording cleanup handles startup, completion, and system-stop callbacks without stopping the same stream twice.
- Low-storage guidance and clearer messages when macOS interrupts a recording.
- Build and install scripts use one installed app location and support stable signing identities.
- Source setup, contribution instructions, macOS CI, and a preview archive with a SHA-256 checksum.

### Preview limitations

The downloadable app is Apple-silicon-only, ad-hoc signed, and not notarized. Global shortcut delivery has not been fully verified across other applications. Low-storage conditions can still cause macOS to stop a capture. Intel source builds are not runtime-verified. Video editing is not included.
