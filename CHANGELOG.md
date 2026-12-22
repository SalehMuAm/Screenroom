# Changelog

## 1.2.0 — 2026-12-23

- Redesign Screenroom as a small private screening room: one dark look, a new icon, and a library that leads with your latest capture.
- Open a capture with nothing else on screen. Controls slide in when the pointer nears the top, side, or bottom, and stay put with **Always show controls** or VoiceOver.
- Play recordings as soon as they open, with a timeline made of their own frames and keys for playing, skipping, and stepping by frame.
- Trim on the timeline by dragging its ends or pressing I and O.
- Move between captures with the arrow keys or the strip at the side.
- View screenshots without changing them. Editing starts from Edit, a double-click, or a tool's key.
- Take captures from a console at the bottom of the library. The separate Capture page and the sidebar are gone.
- Screenroom no longer follows the system's light appearance.

### Preview limitations

The downloadable app requires macOS 15 or later and is Apple-silicon-only, ad-hoc signed, and not notarized. New captures, full-screen viewing, and the floating thumbnail's buttons have not been checked by hand since the redesign. Manual checks with full-screen apps, Spaces, and Stage Manager remain incomplete. Intel source builds are not runtime-verified.

## 1.1.0 — 2026-12-23

- Save annotations automatically and keep them editable. Leaving the editor no longer risks losing them.
- Resize, recolor, and restyle annotations after drawing them, and double-click text to edit it.
- Add a highlighter, straight lines, numbered steps, redaction (pixelated or solid), and crop.
- Add zoom, ⌘S to save, single-letter tool keys, and full keyboard control of the canvas.
- Copy the text in a screenshot, recognized on the Mac.
- Open an image from the clipboard or by dropping it on the window.
- Show a floating thumbnail after captures from a shortcut or the menu bar. Optionally copy every screenshot.
- Trim recordings to a new file without re-encoding.
- Add a countdown, visible mouse clicks, a menu bar timer, and screenshots during a recording.
- Change the global shortcuts, choose save folders, and open Screenroom at login.
- Rename, select several, drag out, and move captures to the Trash. The library shows size and length.
- Follow the system's dark appearance.
- Add Arabic, including right-to-left layout.
- Save screenshots at the display's true resolution, so they paste at the right size.
- Keep window corners transparent in window screenshots.
- Keep the original color space when exporting annotated screenshots.
- Return focus to the app being captured after pressing Escape.
- Add a recording to the library when macOS ends it early but the file is usable.
- Show a floating recording indicator with a timer and Stop button while the main window is hidden. It is left out of the video.
- Keep the menu bar icon red while recording.
- Open the main window when asked, even if Screenroom started in the background without one.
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

### Preview limitations

The downloadable app requires macOS 15 or later and is Apple-silicon-only, ad-hoc signed, and not notarized. Manual checks with full-screen apps, Spaces, and Stage Manager remain incomplete. Opening at login has been switched on and off but not checked through a real login. A window captured while it is resizing can have empty space around it. Intel source builds are not runtime-verified.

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
