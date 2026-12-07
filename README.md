# Tessera

A small Mac app for driving a Divoom MiniToo (the retro-PC Bluetooth pixel speaker) from the Mac.

- **Pixelate and push** — drop an image, pick a style (sharp, chunky, line art), push it to the display.
- **Library** — everything saved, pushable again any time.
- **Live Claude status** — shows what each Claude Code session is doing (Working / Waiting for you / Done) with the session's name. Several sessions take turns on screen.
- **No LOADING screen** — status pictures are stored in one of the MiniToo's custom faces while it is off screen, then switched to, so the device never shows its upload hourglass.
- **Brightness** slider, and a **Music** switch that plays Chrome's sound on the MiniToo while the rest of the Mac stays on its own speakers.

## Build

Requires macOS 14.2+ and the Swift toolchain.

```bash
./build.sh
```

This builds `build/Tessera.app` and copies it to `~/Applications`.

## Live status setup

Tessera writes `~/Library/Application Support/Tessera/hook.sh`. Add it as an async command hook in `~/.claude/settings.json` for `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `SubagentStop`, `PreCompact`, `PostCompact` and `SessionEnd`.

## Protocol notes

The MiniToo is controlled over Bluetooth Classic, RFCOMM channel 1. Frame: `01 | len u16 LE | payload | checksum u16 LE | 02`. See the comments in `Sources/Tessera/Device.swift`. Protocol details were worked out with the help of the notes at [bugzmanov/divoom-minitoo](https://github.com/bugzmanov/divoom-minitoo).
