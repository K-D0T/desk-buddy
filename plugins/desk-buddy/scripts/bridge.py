#!/usr/bin/env python3
# Desk Buddy bridge. Keeps the board's serial port open (opening it resets the
# board) and forwards words from the Claude Code hook sent to 127.0.0.1:47321.
#
# Talk to Claude: press and hold the buddy's puck, talk, let go. The small "Desk Buddy Voice"
# helper app (macOS speech recognition) hears it, and the bridge has it typed into
# the Claude Code chat you used last, which it brings to the front.
#
# Standard library only: no pip installs needed.
import errno, fcntl, glob, hashlib, os, re, select, shutil, socket, socketserver
import struct, subprocess, sys, termios, threading, time
from logging.handlers import RotatingFileHandler
import logging

HERE = os.path.dirname(os.path.abspath(__file__))
HOME = os.path.expanduser("~/.claude/desk-buddy")
os.makedirs(HOME, exist_ok=True)
PORT_TCP = 47321
VOICE_PORT = 47322
GLOBS = ["/dev/cu.usbmodem*", "/dev/cu.wchusbserial*", "/dev/cu.usbserial*", "/dev/cu.SLAB_USBtoUART*", "/dev/ttyACM*", "/dev/ttyUSB*"]
BOOT_WAIT = 3.0
IS_MAC = sys.platform == "darwin"

h = RotatingFileHandler(os.path.join(HOME, "bridge.log"), maxBytes=500_000, backupCount=1)
h.setFormatter(logging.Formatter("%(asctime)s %(message)s", "%H:%M:%S"))
log = logging.getLogger("bridge"); log.addHandler(h); log.setLevel(logging.INFO)

fd, lock, pending = None, threading.Lock(), None   # pending: last word received while connecting

def find_port():
    override = os.environ.get("DESK_BUDDY_PORT")
    if override: return override if os.path.exists(override) else None
    for g in GLOBS:
        hits = sorted(glob.glob(g))
        if hits: return hits[0]

def open_port(path):
    f = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    a = termios.tcgetattr(f)
    a[0] = 0                                                   # iflag: raw
    a[1] = 0                                                   # oflag: raw
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL        # 8N1, no flow control
    a[3] = 0                                                   # lflag: raw
    a[4] = a[5] = termios.B115200
    termios.tcsetattr(f, termios.TCSANOW, a)
    # Deassert DTR and RTS: EN and IO0 both high on the ESP32 auto-reset circuit,
    # so the board boots normally instead of sitting in reset or the bootloader.
    fcntl.ioctl(f, termios.TIOCMBIC, struct.pack("I", termios.TIOCM_DTR | termios.TIOCM_RTS))
    fcntl.fcntl(f, fcntl.F_SETFL, fcntl.fcntl(f, fcntl.F_GETFL) & ~os.O_NONBLOCK)
    return f

def read_some(f, timeout):
    r, _, _ = select.select([f], [], [], timeout)
    if not r: return b""
    data = os.read(f, 512)
    if not data: raise OSError(errno.ENXIO, "port closed")
    return data

def send_word(word):
    """Tell the board which pose to show (queued if it isn't connected yet)."""
    global pending
    if isinstance(word, str): word = word.encode()
    with lock:
        if fd is None:
            pending = word; log.info("queued (board not connected yet): %s", word.decode(errors="replace").replace("\n", " + ")); return
        try:
            os.write(fd, word + b"\n"); log.info("sent: %s", word.decode(errors="replace").replace("\n", " + "))
        except Exception as e:
            log.info("write failed: %s", e)

def log_lines(buf, data):
    buf += data
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        line = line.decode(errors="replace").strip()
        if not line: continue
        log.info("board: %s", line)
        if line == "button: down": voice.button_down()
        elif line == "button: up": voice.button_up()
    return buf

BIRTHDAY_FILE = os.path.join(HOME, "birthday")    # optional: one line, MM-DD
THEME_FILE = os.path.join(HOME, "theme")          # optional: force one theme, e.g. "summer" or "none"
THEMES = ("none", "winter", "spring", "summer", "fall", "xmas", "newyear", "bday", "valentine", "halloween")

def read_small(path):
    try:
        return open(path).read().strip().lower()
    except OSError:
        return ""

def season_now(t):
    forced = read_small(THEME_FILE)
    if forced in THEMES: return forced
    md = (t.tm_mon, t.tm_mday)
    if read_small(BIRTHDAY_FILE) == time.strftime("%m-%d", t): return "bday"
    if md in ((12, 31), (1, 1)): return "newyear"
    if t.tm_mon == 12: return "xmas"
    if t.tm_mon == 10 and t.tm_mday >= 24: return "halloween"
    if t.tm_mon == 2 and 10 <= t.tm_mday <= 14: return "valentine"
    return {1: "winter", 2: "winter", 3: "spring", 4: "spring", 5: "spring", 6: "summer",
            7: "summer", 8: "summer", 9: "fall", 10: "fall", 11: "fall"}[t.tm_mon]

def send_clock():
    """The board has no clock: tell it the time (nightcap, morning coffee) and the season (hats)."""
    t = time.localtime()
    with lock:
        if fd is None: return
        msg = "clock %02d%02d\nseason %s" % (t.tm_hour, t.tm_min, season_now(t))
        try:
            os.write(fd, msg.encode() + b"\n"); log.info("sent: %s", msg.replace("\n", ", "))
        except Exception as e:
            log.info("write failed: %s", e)

def clock_loop():
    while True:
        time.sleep(300)
        send_clock()

def keep_connected():
    global fd, pending
    buf = b""
    while True:
        if fd is None:
            p = find_port()
            if p:
                try:
                    f = open_port(p)
                    log.info("opened %s - waiting for boot", p)
                    end = time.time() + BOOT_WAIT
                    while time.time() < end:
                        read_some(f, 0.2)                      # boot chatter, not button presses
                    with lock:
                        fd = f
                        if pending:
                            os.write(fd, pending + b"\n"); log.info("sent (queued): %s", pending.decode(errors="replace"))
                            pending = None
                    log.info("connected %s", p)
                    send_clock()
                except Exception as e:
                    log.info("open failed: %s", e)
            time.sleep(1)
            continue
        try:
            buf = log_lines(buf, read_some(fd, 0.5))
        except Exception as e:
            log.info("disconnected: %s", e)
            with lock:
                try: os.close(fd)
                except Exception: pass
                fd = None
            buf = b""

class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        # "<word>" or "<word> <session_id>" from the Claude Code hook
        parts = self.rfile.readline().decode(errors="replace").split()
        if not parts or not re.fullmatch(r"[a-z]{1,10}(:[a-z]{1,10})?", parts[0]): return
        # "work:search" goes to the board as two lines in one write: old firmware just
        # shows "work" and ignores "search"; new firmware shows the magnifying glass.
        if parts[0] == "theme":                     # theme file changed: re-send it now
            send_clock(); return
        words = parts[0].split(":")
        word = words[0]
        send_word("\n".join(words))
        if len(parts) > 1 and re.fullmatch(r"[A-Za-z0-9-]{8,64}", parts[1]):
            app = parts[2] if len(parts) > 2 and re.fullmatch(r"[A-Za-z0-9.-]{3,200}", parts[2]) else "-"
            voice.hook_event(word, parts[1], app)

# ---------------------------------------------------------------- talk to Claude

APP = os.path.join(HOME, "Desk Buddy Voice.app")
APP_BIN = os.path.join(APP, "Contents", "MacOS", "DeskBuddyVoice")
NO_CHAT = "Open Claude Code and send a message first, then press the puck and talk."
MIN_HOLD = 0.35                                     # shorter presses are taps: ignored
INFO_PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.deskbuddy.voice</string>
  <key>CFBundleName</key><string>Desk Buddy Voice</string>
  <key>CFBundleDisplayName</key><string>Desk Buddy Voice</string>
  <key>CFBundleExecutable</key><string>DeskBuddyVoice</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSMicrophoneUsageDescription</key><string>Desk Buddy listens while you hold its head, so you can talk to Claude.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Desk Buddy turns what you say into text for Claude.</string>
</dict></plist>
"""

def voice_cmd(cmd, timeout=6.0):
    with socket.create_connection(("127.0.0.1", VOICE_PORT), timeout=timeout) as s:
        s.sendall((cmd + "\n").encode())
        data = b""
        while not data.endswith(b"\n"):
            chunk = s.recv(4096)
            if not chunk: break
            data += chunk
    return data.decode(errors="replace").strip()

def build_voice_app():
    """Compile the helper app once (and again only if its source changes)."""
    src = os.path.join(HERE, "voice-mac.swift")
    stamp = hashlib.sha256(open(src, "rb").read() + INFO_PLIST.encode()).hexdigest()
    stamp_file = os.path.join(APP, "Contents", "Resources", "source.sha256")
    try:
        if open(stamp_file).read().strip() == stamp and os.path.exists(APP_BIN): return True
    except OSError:
        pass
    swiftc = shutil.which("swiftc") or "/usr/bin/swiftc"
    log.info("building Desk Buddy Voice (one time, a few seconds)...")
    tmp = APP + ".building"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(os.path.join(tmp, "Contents", "MacOS"))
    os.makedirs(os.path.join(tmp, "Contents", "Resources"))
    with open(os.path.join(tmp, "Contents", "Info.plist"), "w") as f: f.write(INFO_PLIST)
    r = subprocess.run([swiftc, "-O", src, "-o", os.path.join(tmp, "Contents", "MacOS", "DeskBuddyVoice")],
                       capture_output=True, text=True)
    if r.returncode != 0:
        log.info("voice build failed: %s", (r.stderr or r.stdout).strip()[-1500:])
        return False
    subprocess.run(["codesign", "--force", "--sign", "-", tmp], capture_output=True)
    with open(os.path.join(tmp, "Contents", "Resources", "source.sha256"), "w") as f: f.write(stamp)
    subprocess.run(["pkill", "-f", APP_BIN], capture_output=True)   # old copy, if any
    shutil.rmtree(APP, ignore_errors=True)
    os.rename(tmp, APP)
    # macOS ties each permission to one exact build. Clear the old build's entries so
    # it asks again cleanly, instead of showing a switch that's on but doesn't work.
    for service in ("Accessibility", "Microphone", "SpeechRecognition"):
        subprocess.run(["tccutil", "reset", service, "com.deskbuddy.voice"], capture_output=True)
    log.info("built Desk Buddy Voice")
    return True

def launch_voice_app():
    try:
        if voice_cmd("ping", 1.0) == "pong": return True
    except OSError:
        pass
    subprocess.run(["open", "-g", "-j", APP], capture_output=True)
    for _ in range(40):
        time.sleep(0.25)
        try:
            if voice_cmd("ping", 1.0) == "pong": return True
        except OSError:
            pass
    log.info("Desk Buddy Voice did not start")
    return False

TARGET_FILE = os.path.join(HOME, "last-chat")

DESKTOP_APP = "com.anthropic.claudefordesktop"     # the Claude desktop app

def load_chats():
    """Open chats, oldest first: [(session_id, app bundle id or "-")]."""
    chats = []
    try:
        for line in open(TARGET_FILE):
            f = line.split()
            if len(f) >= 2: chats.append((f[0], f[1]))
    except OSError:
        pass
    return chats[-20:]

def save_chats(chats):
    try:
        with open(TARGET_FILE, "w") as f:
            for sid, app in chats[-20:]: f.write("%s %s\n" % (sid, app or "-"))
    except OSError:
        pass

class Voice:
    """Hold the puck: listen. Let go: type what was said into the last-used Claude Code chat."""
    def __init__(self):
        self.ready = False          # helper app built and running
        self.listening = False
        self.pressed_at = 0.0
        self.chats = load_chats()   # open Claude Code chats and the app each runs in, last used at the end
        self.mu = threading.Lock()

    def setup(self):
        if not IS_MAC: return
        try:
            self.ready = build_voice_app() and launch_voice_app()
        except Exception as e:
            log.info("voice setup failed: %s", e)

    def say(self, text):
        subprocess.Popen(["say", text], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    @property
    def target(self):
        return self.chats[-1] if self.chats else (None, None)

    def forget(self, sid):
        self.chats = [c for c in self.chats if c[0] != sid]
        save_chats(self.chats)

    def hook_event(self, word, sid, app):
        """A Claude Code hook fired in chat `sid`, running inside `app` (macOS bundle id or "-")."""
        if word == "sleep":                        # that chat closed: fall back to the one before it
            self.forget(sid)
            return
        if self.target != (sid, app):
            log.info("chat in use: %s (%s)", sid[:8], app)
            self.chats = [c for c in self.chats if c[0] != sid] + [(sid, app)]
            save_chats(self.chats)
        if word in ("think", "idle") and IS_MAC and self.ready:
            # You just sent a message / opened a chat, so its window is in front: remember it.
            try:
                if voice_cmd("mark %s\t%s" % (sid, app), 2.0) == "skipped":
                    log.info("not marking %s: %s is not in front", sid[:8], app)
            except OSError: pass

    def button_down(self):
        threading.Thread(target=self._down, daemon=True).start()

    def button_up(self):
        threading.Thread(target=self._up, daemon=True).start()

    def _down(self):
        with self.mu:
            self.pressed_at = time.time()
            if not IS_MAC: return
            if not self.ready:
                self.ready = os.path.exists(APP_BIN) and launch_voice_app()
                if not self.ready: log.info("voice not ready yet"); return
            try:
                reply = voice_cmd("start")
            except OSError as e:
                self.ready = False; log.info("voice helper unreachable: %s", e); return
            self.listening = reply == "ok"
            if self.listening: log.info("listening")
            else: log.info("voice: %s", reply)
            if "permission" in reply:
                self.say("I need permission to hear you. In System Settings, Privacy and Security, "
                         "turn on Desk Buddy Voice under Microphone and Speech Recognition.")

    def _up(self):
        with self.mu:
            if not self.listening: return
            self.listening = False
            if time.time() - self.pressed_at < MIN_HOLD:   # a tap, not a question
                try: voice_cmd("cancel")
                except OSError: pass
                return
            try:
                reply = voice_cmd("stop")
            except OSError as e:
                log.info("voice stop failed: %s", e); return
            text = reply[len("text:"):].strip() if reply.startswith("text:") else ""
            text = re.sub(r"\s+", " ", text)
            log.info("heard: %r", text)
            if not text:
                send_word("idle"); return
            reply = self.type_into_chat(text)
            if reply == "ok": return
            send_word("ask")
            if "accessibility" in reply:
                self.say("To type into your chat, turn on Desk Buddy Voice in System Settings, "
                         "Privacy and Security, Accessibility.")
            elif reply == "no chat":
                self.say(NO_CHAT)
            else:
                self.say("I couldn't get to your Claude chat.")

    def type_into_chat(self, text):
        """Type into the chat used last; if its window is gone, try the one before it,
        and with no chat known, the Claude desktop app if it's open."""
        while True:
            sid, app = self.target
            fallback = not sid
            if fallback: sid, app = "claude-desktop-app", DESKTOP_APP
            try:
                reply = voice_cmd("send %s\t%s\t%s" % (sid, app or "-", text), 10.0)
            except OSError as e:
                reply = "error: %s" % e
            if "could not focus" in reply and app and app != "-":
                # macOS won't let a background helper pull another app forward (the Claude
                # desktop app, mostly). Launch Services may, so ask it, then try once more.
                subprocess.run(["open", "-b", app], capture_output=True)
                time.sleep(0.6)
                try:
                    reply = voice_cmd("send %s\t%s\t%s" % (sid, app, text), 10.0)
                except OSError as e:
                    reply = "error: %s" % e
            log.info("typed into chat %s: %s", sid, reply)
            if "gone" not in reply: return reply
            if fallback: return "no chat"
            self.forget(sid)

voice = Voice()

# ---------------------------------------------------------------- startup

def daemonize():
    if os.fork(): os._exit(0)
    os.setsid()
    if os.fork(): os._exit(0)
    devnull = os.open(os.devnull, os.O_RDWR)
    err = os.open(os.path.join(HOME, "bridge-errors.log"), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o644)
    os.dup2(devnull, 0); os.dup2(devnull, 1); os.dup2(err, 2)

if __name__ == "__main__":
    if "--daemon" in sys.argv: daemonize()
    # Claim the TCP port first: if another bridge already has it, leave the board alone.
    socketserver.ThreadingTCPServer.allow_reuse_address = True
    try:
        server = socketserver.ThreadingTCPServer(("127.0.0.1", PORT_TCP), Handler)
    except OSError:
        sys.exit(0)
    with open(os.path.join(HOME, "bridge.where"), "w") as f: f.write(HERE + "\n")
    log.info("bridge starting (%s)", HERE)
    threading.Thread(target=keep_connected, daemon=True).start()
    threading.Thread(target=clock_loop, daemon=True).start()
    threading.Thread(target=voice.setup, daemon=True).start()
    server.serve_forever()
