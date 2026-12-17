# Desk Buddy

A little pixel pet that lives on your desk and reacts while Claude Code works.

## Install

Open Claude Code and say:

> **Clone github.com/K-D0T/desk-buddy and set up my Desk Buddy.**

Claude does the rest and tells you when to plug it in and what to click.

Prefer to do it yourself? In Claude Code type `/plugin marketplace add K-D0T/desk-buddy`,
then `/plugin install desk-buddy@desk-buddy`, plug the buddy in with a USB-C data cable,
and restart Claude Code.

## What it does

| Claude is...                  | The pet...                                   |
|-------------------------------|----------------------------------------------|
| reading your message          | thinks (thought bubble)                      |
| reading or searching files    | peers through a magnifying glass             |
| editing code                  | hammers away                                 |
| running commands              | types at a little terminal                   |
| using other tools             | grabs its laptop and types                   |
| running helper agents         | gets a tiny buddy beside it                  |
| hitting an error              | winces, sweat drop, red flash                |
| pushing to GitHub / merging   | throws a confetti party, rainbow lights      |
| compressing a long chat       | gets squished flat, then pops back up        |
| finished                      | cheers, then relaxes                         |
| waiting on you                | shows a "!"                                  |
| quiet for 3 minutes           | yawns, then falls asleep (screen dims, Z)    |

**Its own life, too:** between jobs it blinks, looks around and stretches (and sips
coffee in the morning). Wake it after a long nap and it jumps with a "!". After
midnight it wears a nightcap, and if you're still working late it yawns at you.

**Seasons and holidays:** it dresses for the time of year.

| When                 | Theme                                        |
|----------------------|----------------------------------------------|
| January, February    | knit beanie, snow                            |
| March to May         | flower on its head, drifting petals          |
| June to August       | straw sun hat, shining sun                   |
| September to November| a leaf on its head, falling leaves           |
| February 10 to 14    | floating hearts                              |
| October 24 to 31     | witch hat, bats                              |
| December             | Santa hat, snow                              |
| December 31, January 1 | fireworks                                  |
| your birthday        | party hat, confetti                          |

For the birthday, put the date in `~/.claude/desk-buddy/birthday` as `MM-DD` (for
example `03-14`). To pick a theme yourself, put its name (`winter`, `spring`,
`summer`, `fall`, `valentine`, `halloween`, `xmas`, `newyear`, `bday` or `none`) in
`~/.claude/desk-buddy/theme`; delete the file to go back to the calendar.

**The puck:** hold it to talk (below). Tap it twice quickly for a trick (wave, spin or
dance); tap it three or more times to pet it (hearts).

Firmware older than the one in this repo still works with the plugin: it just shows
the laptop pose for every tool and skips the new tricks.

## Talk to Claude

Press and hold the puck, say what you want, let go. Your words are typed into the
Claude Code chat you used last (it pops to the front) and sent, and Claude answers
there like any other message.

- Uses your own Claude Code: no API key, no extra account.
- Works from any app: you can be in your browser when you press.
- **First time on a Mac:** macOS asks to let **Desk Buddy Voice** use speech
  recognition and the microphone (click **Allow**) and Accessibility (turn it on in
  System Settings; that's what lets it type into your chat).
- **Windows:** nothing to set up. If it never hears you, check Settings > Privacy &
  security > Microphone > "Let desktop apps access your microphone".

## How it works

The board resets whenever its serial port is opened, so a small background bridge
keeps the port open. Each Claude Code session starts it if it isn't running, and
it reconnects by itself if you unplug the board. Claude Code's hooks send it one
word per event (think, work, done, ask, sleep).

- **macOS:** uses Python 3 from Apple's Command Line Tools (`xcode-select --install`),
  which most developers already have.
- **Windows 10/11:** uses the built-in PowerShell, nothing to install. The board's
  USB chip (WCH CH343) normally works with Windows' own driver; if no COM port
  appears in Device Manager, install WCH's CH343 driver.

## Troubleshooting

Log: `~/.claude/desk-buddy/bridge.log` (Windows: `%USERPROFILE%\.claude\desk-buddy\bridge.log`)

- `connected /dev/cu.usbmodem...` then `sent:` / `board: pet:` lines: all good.
- No `connected` line: try another cable (some are charge-only) or port.
- Other USB-serial gadgets plugged in: unplug them, or set `DESK_BUDDY_PORT`
  (e.g. `/dev/cu.usbmodem1234` or `COM5`) before starting Claude Code.
- Pressing the puck does nothing (Mac): look for `voice:` lines in the log. If it says
  permission denied, turn on Desk Buddy Voice in System Settings > Privacy & Security
  > Microphone and > Speech Recognition.
- `heard:` lines show what it understood; `claude:` lines show the answer.

## Uninstall

    claude plugin uninstall desk-buddy@desk-buddy
    pkill -f "desk-buddy.*bridge"; pkill -f DeskBuddyVoice   # Windows: close the hidden powershell.exe running bridge.ps1

## Changing the art

The sketch is in `firmware/desk_buddy_pet_custom/`. Draw poses in Desk Buddy Pixel
Studio and paste them between PASTE START and PASTE END. Arduino IDE settings:
Board "ESP32S3 Dev Module", USB CDC On Boot **Disabled**, Flash Size 16MB, Upload
Speed 460800, library "GFX Library for Arduino". Run `pkill -f "desk-buddy.*bridge.py"`
before uploading so the port is free; the next Claude Code session restarts it.
