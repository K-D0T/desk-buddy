# Desk Buddy

A little pixel pet that lives on your desk and reacts while Claude Code works.

## Install

In Terminal:

    claude plugin marketplace add K-D0T/desk-buddy
    claude plugin install desk-buddy@desk-buddy

Plug the Desk Buddy in with a USB-C data cable and start Claude Code. That's it.

(Inside Claude Code you can use `/plugin marketplace add K-D0T/desk-buddy` and
`/plugin install desk-buddy@desk-buddy` instead, then restart it.)

## What it does

| Claude is...         | The pet...                              |
|----------------------|-----------------------------------------|
| reading your message | thinks (thought bubble)                 |
| using tools          | grabs its laptop and types              |
| finished             | cheers, then relaxes                    |
| waiting on you       | shows a "!"                             |
| quiet for 3 minutes  | falls asleep (screen dims, Z)           |

Hold the button on the side and it listens.

## How it works

The board resets whenever its serial port is opened, so a small background bridge
keeps the port open. Each Claude Code session starts it if it isn't running, and
it reconnects by itself if you unplug the board. Claude Code's hooks send it one
word per event (think, work, done, ask, sleep). macOS only; it needs Python 3 from
Apple's Command Line Tools (`xcode-select --install`), which most developers have.

## Troubleshooting

`tail ~/.claude/desk-buddy/bridge.log`

- `connected /dev/cu.usbmodem...` then `sent:` / `board: pet:` lines: all good.
- No `connected` line: try another cable (some are charge-only) or port.
- Other USB-serial gadgets plugged in: unplug them, or set `DESK_BUDDY_PORT`
  to the right `/dev/cu.*` device in your environment before starting Claude Code.

## Uninstall

    claude plugin uninstall desk-buddy@desk-buddy
    pkill -f "desk-buddy.*bridge.py"

## Changing the art

The sketch is in `firmware/desk_buddy_pet_custom/`. Draw poses in Desk Buddy Pixel
Studio and paste them between PASTE START and PASTE END. Arduino IDE settings:
Board "ESP32S3 Dev Module", USB CDC On Boot **Disabled**, Flash Size 16MB, Upload
Speed 460800, library "GFX Library for Arduino". Run `pkill -f "desk-buddy.*bridge.py"`
before uploading so the port is free; the next Claude Code session restarts it.
