# Design direction

**Screenroom is a private screening room.** The picture is the event. The room is dark until you reach for something, then the house lights come up just enough to show it.

## Brief

Written from the request: give the app true character rather than another standard screen recorder; show only the media when a capture opens; bring controls out when the pointer nears the top or side; be a direct, minimal player first and an editor second. The rest of this brief is self-authored.

- **For:** people who capture their screen to look at it, check it, and send it.
- **First ten seconds:** take a capture, or open the last one.
- **Feel:** dark, close, unhurried.

## What it replaced

Cream background, terracotta accent, a permanent sidebar, slogans, and rows of cards. The editor's toolbar was always on screen, even just to look at a picture.

**Kept:** every capture mode and source, system audio and microphone, countdown and click settings, storage warnings, search, filters, multi-select, rename, reveal, Trash, all annotation tools, crop, redaction, text recognition, trimming, copy, share, export, shortcuts, menu bar, thumbnail, recording indicator, Arabic.

**Removed:** the sidebar, the separate Capture page, slogans and footnotes, the "Saved to" path under previews, and the light appearance.

## Directions explored

| Direction | Ground | Result |
| --- | --- | --- |
| Private screening room | Dark oxblood | Chosen. Its lights explain why controls hide. |
| Light table | Pale | Polite, and too close to the old look. |
| Picture reel | Saturated color | Fun, but the reel came before the picture. |

**Refused defaults:** neutral grey "pro app" panels, a red record dot as the brand, a permanent toolbar, and a dashboard of cards.

## Tokens

These live in `ScreenroomStyle.swift`.

| Role | Value |
| --- | --- |
| Wall, top to bottom | `#4A141B` to `#2A090E` |
| Lights down | `#0B0506` |
| Booth (console) | `#170507` |
| Lamp, the one accent | `#FFC45C`, with `#260609` on it |
| Recording, only while recording | `#FF5A47` |
| Ink and quiet ink | `#F6E7D3`, `#D3AA9C` |

Display type is SF Compressed Black, for places and days. Everything else is the system font at 13 points or close to it. Lamp yellow marks the main action, the current choice, and the playhead.

## Signature: house lights

1. A capture opens. Lights down: nothing but the picture. The window buttons hide too.
2. The pointer comes within 56 points of the top, side, or bottom. The walls glow dimly and that edge's panel slides in.
3. The pointer leaves. After 350 ms the panel goes and the room is dark.
4. Edit or Trim brings the lights fully up, and the tools stay put.

During playback a resting pointer hides after two seconds. With Reduce Motion, panels fade instead of sliding. VoiceOver, or **Always show controls**, keeps them in place.

## Review

Self-scored from 1 to 5, without an outside critic, so read it as generous. The first round was the first full build; the last was the same screens after fixes.

| | First | Last | Why |
| --- | --- | --- | --- |
| Concept on the screen | 4 | 5 | The lights, the empty screen, and the icon tell one story. |
| Not the category's average | 4 | 4 | The capture console is still a familiar shape. |
| Hierarchy | 4 | 5 | The picture leads everywhere. |
| Typography | 4 | 4 | Compressed Black has a voice; Arabic falls back to the system's heavy weight. |
| Color | 3 | 4 | A muddy light spill was removed. |
| Craft | 3 | 4 | Fixed covered buttons, clipped crop handles, and right-to-left edges. |
| Feels native | 4 | 4 | Real menus, shortcuts, and full screen. |
| Signature | 4 | 4 | Works as drawn. Its timing deserves a few days of real use. |
| Kept features | 5 | 5 | Everything on the list above is still there. |
