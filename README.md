<p align="center"><img src="branding/tessera-cube-mark.png" width="180" alt="Tessera"></p>

# Tessera

## Inspiration

There's no practical reason for this. A menu bar icon could do the same job.

But a tiny retro computer on the desk, glowing with pixel art, is more fun. While Claude works, it puts on a show: amber for thinking, blue for reading, a flourish when something's done, the session's name underneath. Flick the orange joystick to see the next session. When nothing's running, it quietly becomes a clock. Its speaker thumps along to whatever's playing.

Tessera exists because it's delightful to have a small, silly, programmable companion that reacts to the work happening on the big machine. It's part desk toy, part pixel canvas, part sidekick. And it's a fun thing to hack on.

## What it is

A small Mac app for driving a **Divoom MiniToo** — the retro-PC Bluetooth pixel speaker — from your Mac, including a live view of what your Claude Code sessions are doing.

> **You need the hardware.** The desk display needs a [Divoom MiniToo](https://divoom.com/products/minitoo) paired to your Mac over Bluetooth. Other Divoom devices aren't supported.
>
> Get one from Divoom's official store: **[divoom.com/products/minitoo](https://divoom.com/products/minitoo)**
>
> No MiniToo? Tessera also runs on its own as a **[notch island](#notch-island-no-minitoo-needed)** for your Claude sessions.

Tessera is an independent project. It is not made by, affiliated with, or endorsed by Divoom.

## What it does

- **Pixelate and push** — drop an image, pick a style (sharp, chunky, line art), push it to the display.
- **Library** — everything saved, pushable again any time.
- **Live Claude status** — shows what each Claude Code session is doing (Thinking, Reading, Writing, Waiting for you, Done…) with the session's name. Several sessions take turns on screen, or flip between them with the MiniToo's joystick. When nothing is running it shows the time.
- **Notch island** — Claude sessions live on the MacBook's notch, like a Dynamic Island: beside the camera it shows the most important session's sign and name (a coral pulse when it needs you, amber bars while it works) and how many sessions you have; when everything is done it shrinks to a single green tick. It drops down to tell you when a session needs you or finishes; hover over it for the list, and click a session to jump to its app. On Macs without a notch, the same appears as dots in the menu bar.
- **Mirror** — the app shows what is on the MiniToo's screen right now.
- **Brightness** slider, and a **Music** switch that plays Chrome's sound on the MiniToo while the rest of the Mac stays on its own speakers.

## Notch island (no MiniToo needed)

On a MacBook with a notch, Tessera turns the black strip around the camera into a little Dynamic Island for Claude Code. It works whether or not a MiniToo is connected.

<p align="center"><img src="docs/notch-island.png" width="600" alt="The notch island: amber bars and a session's name while it works, a coral pulse when a session needs you, and how many sessions there are"></p>

- **Amber bars** and the session's name while it works; a **coral pulse** when one needs you; a single **green tick** when everything is done. The number is how many sessions you have.
- It drops down for a moment when a session needs you or finishes. Hover over it for every session, and click one to go to it: a session in the Claude desktop app opens right there; one in Terminal or an editor brings that app forward.
- To run it: [build Tessera](#build), set up the [Claude Code hooks](#live-status-setup), and open the app. Turn it on or off under Display → Show Claude Sessions on the Notch.

## What you need

- A [Divoom MiniToo](https://divoom.com/products/minitoo), paired with the Mac in System Settings → Bluetooth (not needed for the notch island).
- macOS 14.2 or later (the Music switch uses Core Audio process taps).
- The Swift toolchain (Xcode or the Command Line Tools).
- [Claude Code](https://claude.com/claude-code), for the live status.

## Build

```bash
./build.sh
```

This builds `build/Tessera.app` and copies it to `~/Applications`. macOS asks for audio capture permission the first time you turn on Music.

## Live status setup

Tessera writes `~/Library/Application Support/Tessera/hook.sh`. Add it as an async command hook in `~/.claude/settings.json` for `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `SubagentStop`, `PreCompact`, `PostCompact` and `SessionEnd`.

## Protocol notes

The MiniToo is controlled over Bluetooth Classic, RFCOMM channel 1. Frame: `01 | len u16 LE | payload | checksum u16 LE | 02`. See the comments in `Sources/Tessera/Device.swift`. Protocol details were worked out with the help of the notes at [bugzmanov/divoom-minitoo](https://github.com/bugzmanov/divoom-minitoo).

Everything here was found by talking to one device; firmware updates from Divoom may change how it behaves.

## Also in this repo

- `branding/` — the Tessera marks and the scripts that draw them, plus `.minitoo` animations you can push to the device.
- `teaser/` — the Blender scripts for the Tessera teaser film (see `teaser/README.md`).
