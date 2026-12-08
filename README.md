<p align="center"><img src="branding/tessera-cube-mark.png" width="180" alt="Tessera"></p>

# Tessera

A small Mac app for driving a **Divoom MiniToo** — the retro-PC Bluetooth pixel speaker — from your Mac, including a live view of what your Claude Code sessions are doing.

> **You need the hardware.** Tessera only works with a [Divoom MiniToo](https://divoom.com/products/minitoo) paired to your Mac over Bluetooth. It does nothing without one, and it does not support other Divoom devices.
>
> Get one from Divoom's official store: **[divoom.com/products/minitoo](https://divoom.com/products/minitoo)**

Tessera is an independent project. It is not made by, affiliated with, or endorsed by Divoom.

## What it does

- **Pixelate and push** — drop an image, pick a style (sharp, chunky, line art), push it to the display.
- **Library** — everything saved, pushable again any time.
- **Live Claude status** — shows what each Claude Code session is doing (Thinking, Reading, Writing, Waiting for you, Done…) with the session's name. Several sessions take turns on screen, or flip between them with the MiniToo's joystick. When nothing is running it shows the time.
- **No LOADING screen** — status pictures are stored in one of the MiniToo's custom faces while it is off screen, then switched to, so the device never shows its upload hourglass.
- **Mirror** — the app shows what is on the MiniToo's screen right now.
- **Brightness** slider, and a **Music** switch that plays Chrome's sound on the MiniToo while the rest of the Mac stays on its own speakers.

## What you need

- A [Divoom MiniToo](https://divoom.com/products/minitoo), paired with the Mac in System Settings → Bluetooth.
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
