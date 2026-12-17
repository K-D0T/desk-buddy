# Desk Buddy: instructions for Claude

Desk Buddy is a little USB pixel pet (ESP32-S3 board with a screen and a button on
its head, called the puck). It reacts while Claude Code works, and pressing the puck lets the user talk:
what they say is typed into the Claude Code chat they used last and sent.

The person you're helping is probably not a developer and got this as a gift. Keep
it friendly and short, do the work yourself, and only ask them to do physical things
(plug in, click Allow, press the puck). The board already has its program on it:
never flash firmware unless they ask.

## When they ask you to set it up

1. **Which computer.** Run `uname -s` (macOS: `Darwin`; Windows Git Bash: `MINGW…`).

2. **macOS only: Apple's Command Line Tools** (they give Python 3 and the Swift
   compiler the plugin needs). Check with `xcode-select -p`. If that fails, run
   `xcode-select --install`, tell them to click **Install** in the window that
   appears, and wait until `xcode-select -p` succeeds before continuing.

3. **Install the plugin** (if the marketplace is already added, update it instead):

       claude plugin marketplace add K-D0T/desk-buddy   # or: claude plugin marketplace update desk-buddy
       claude plugin install desk-buddy@desk-buddy

4. **Plug it in.** Ask them to plug the buddy in with a USB-C *data* cable (some
   cables only charge). Check it showed up:
   - macOS: `ls /dev/cu.usbmodem* /dev/cu.wchusbserial* 2>/dev/null`
   - Windows: `powershell -NoProfile -Command "Get-CimInstance Win32_PnPEntity | Where-Object { $_.Name -match 'COM\d+' } | Select-Object Name"`
     (the buddy's chip is a WCH CH343; if no COM port appears, they need WCH's
     CH343 driver from wch-ic.com)

5. **Restart.** Tell them to quit Claude Code and open it again. The plugin starts
   its background helper when a session starts, and the pet wakes up.

6. **Permissions (macOS).** On the first start, macOS asks to let **Desk Buddy Voice**
   use **Speech Recognition** and the **Microphone** (click **Allow**), and to use
   **Accessibility** (click **Open System Settings** and turn **Desk Buddy Voice**
   on). Accessibility is what lets the buddy type into the chat. Windows asks nothing.

7. **Try it.** They send you any message first (that's how the buddy learns which
   chat is theirs), then press and hold the puck, say something, and let go. Their
   words should appear in this chat and be sent. Then check the log (below) with them.

## When something isn't working

Read the log first: `~/.claude/desk-buddy/bridge.log`
(Windows: `%USERPROFILE%\.claude\desk-buddy\bridge.log`). Python errors on macOS
go to `~/.claude/desk-buddy/bridge-errors.log`.

| Log shows | Meaning / fix |
|---|---|
| no `connected …` line | Board not found: other cable or port, unplug other USB-serial gadgets, or set `DESK_BUDDY_PORT` |
| `button: down` / `up` but no `listening` | macOS voice helper not running: see `voice:` lines; restart Claude Code |
| `voice: error: … permission` | Turn on Desk Buddy Voice in System Settings > Privacy & Security > Microphone and Speech Recognition |
| `heard: ''` | Heard nothing: check the Mac/PC microphone, speak while holding, hold a bit longer |
| `typed into chat …: error: accessibility permission` | Accessibility is off, or the switch belongs to an older build. Run `tccutil reset Accessibility com.deskbuddy.voice`, then `pkill -f DeskBuddyVoice` and restart Claude Code; it asks again |
| `Open Claude Code and send a message first` (spoken) | It doesn't know their chat and the Claude desktop app isn't open: send any message in Claude Code, then try again |
| Windows `microphone error` or always `heard:` empty | Settings > Privacy & security > Microphone > allow desktop apps |
| Windows `no Windows speech recognizer installed` | Settings > Time & language > Speech: add an English speech pack |
| every pose sent twice | Old Desk Buddy hooks in `~/.claude/settings.json` from an earlier kit: remove the ones calling `desk-buddy.sh` outside the plugin |

Restart the helper: macOS `pkill -f "desk-buddy.*bridge.py"; pkill -f DeskBuddyVoice`,
Windows: stop the hidden `powershell.exe` running `bridge.ps1`. The next Claude Code
session starts it again.

## How it fits together

- `plugins/desk-buddy/hooks/hooks.json`: Claude Code hooks send one word per event
  (`think`, `work`, `done`, `ask`, `idle`, `sleep`, plus `oops`, `party`, `helper`,
  `helped`, `squish`, `pop`) and the chat's session id and app to the bridge on
  127.0.0.1:47321 (`scripts/desk-buddy.sh`). `work` becomes `work:search`,
  `work:edit` or `work:run` by tool; the bridge sends both words, so older firmware
  just shows `work`. `party` is only sent after a `git push` or `gh pr merge`.
- The bridge also sends `clock HHMM` and `season <theme>` on connect and every 5
  minutes. Themes follow the calendar (northern hemisphere) with holidays on top;
  `~/.claude/desk-buddy/birthday` (`MM-DD`) adds the birthday, and
  `~/.claude/desk-buddy/theme` forces one (`winter`, `spring`, `summer`, `fall`,
  `valentine`, `halloween`, `xmas`, `newyear`, `bday`, `none`). After changing that
  file, send `theme` to the bridge to apply it right away.
- `scripts/start-bridge.sh` (SessionStart): starts the bridge if needed, and replaces
  one left over from an older plugin version.
- `scripts/bridge.py` (macOS/Linux) and `scripts/bridge.ps1` (Windows): keep the serial
  port open (opening it resets the board), forward poses, and handle the button.
- `scripts/voice-mac.swift`: built once by the bridge into
  `~/.claude/desk-buddy/Desk Buddy Voice.app`. It owns the mic, speech recognition and
  Accessibility, so macOS asks under its own name. Listens on 127.0.0.1:47322.
- Windows uses only built-in pieces: winmm to record, System.Speech to transcribe,
  SendKeys to paste into the chat window.
- `firmware/`: the board's Arduino sketch. Prints `button: down` / `button: up`
  (and `trick` / `petted` for 2 or 3+ quick taps, handled on the board). The 8 studio
  poses sit between PASTE START/END; the extra poses after it come from
  `firmware/gen_extra_poses.py`. Flash with USB CDC On Boot Disabled, 16MB flash,
  460800 baud, after stopping the bridge.
