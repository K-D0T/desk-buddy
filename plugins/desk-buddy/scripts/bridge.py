#!/usr/bin/env python3
# Desk Buddy bridge. Keeps the board's serial port open (opening it resets the
# board) and forwards words from the Claude Code hook sent to 127.0.0.1:47321.
# Standard library only: no pip installs needed.
import errno, fcntl, glob, os, select, socketserver, struct, sys, termios, threading, time
from logging.handlers import RotatingFileHandler
import logging

HOME = os.path.expanduser("~/.claude/desk-buddy")
os.makedirs(HOME, exist_ok=True)
PORT_TCP = 47321
GLOBS = ["/dev/cu.usbmodem*", "/dev/cu.wchusbserial*", "/dev/cu.usbserial*", "/dev/cu.SLAB_USBtoUART*", "/dev/ttyACM*", "/dev/ttyUSB*"]
BOOT_WAIT = 3.0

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

def log_lines(buf, data):
    buf += data
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        line = line.decode(errors="replace").strip()
        if line: log.info("board: %s", line)
    return buf

def keep_connected():
    global fd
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
                        buf = log_lines(buf, read_some(f, 0.2))
                    global pending
                    with lock:
                        fd = f
                        if pending:
                            os.write(fd, pending + b"\n"); log.info("sent (queued): %s", pending.decode(errors="replace"))
                            pending = None
                    log.info("connected %s", p)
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
        word = self.rfile.readline().strip()[:20]
        if not word: return
        with lock:
            global pending
            if fd is None:
                pending = word; log.info("queued (board not connected yet): %s", word.decode(errors="replace")); return
            try:
                os.write(fd, word + b"\n"); log.info("sent: %s", word.decode(errors="replace"))
            except Exception as e:
                log.info("write failed: %s", e)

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
    log.info("bridge starting")
    threading.Thread(target=keep_connected, daemon=True).start()
    server.serve_forever()
