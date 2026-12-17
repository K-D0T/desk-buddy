#!/usr/bin/env python3
# Generates the extra Desk Buddy poses (C source) plus a PNG preview sheet.
# Usage: python3 gen_extra_poses.py desk_buddy_pet_custom/desk_buddy_pet_custom.ino extra.h preview.png
# then replace the EXTRA POSES block in the sketch with extra.h. The Talk pose is
# built from the studio's listening pose, so re-run this after pasting new studio art.
import re, sys, zlib, struct, random

INO = sys.argv[1]
OUT_C = sys.argv[2]
OUT_PNG = sys.argv[3]

src = open(INO).read()
base_rows = re.findall(r'"([.a-zA-Z]{30})"', src)[:480]
def studio(p, f): return [list(r) for r in base_rows[(p*2+f)*30:(p*2+f)*30+30]]

def blank(): return [['.']*30 for _ in range(30)]
def put(g, x, y, c):
    if 0 <= x < 30 and 0 <= y < 30 and c != ' ': g[y][x] = c
def stamp(g, x, y, art):
    for j, row in enumerate(art):
        for i, c in enumerate(row):
            if c not in ' .': put(g, x+i, y+j, c)

def body(g, dx=0, dy=0, eyes='normal', arms='down', legs='a', mouth=None, blush=False, hl=True):
    """The buddy from the idle pose, with swappable eyes / arms / legs / mouth."""
    X = lambda x: x+dx; Y = lambda y: y+dy
    for x in range(11, 19): put(g, X(x), Y(11), 'o')
    for x in range(11, 19): put(g, X(x), Y(12), 'o')
    if hl: put(g, X(12), Y(12), 'h'); put(g, X(13), Y(12), 'h')
    for x in range(11, 19): put(g, X(x), Y(13), 'o')
    for x in range(10, 20): put(g, X(x), Y(14), 'o')
    for y in (15, 16):
        for x in range(11, 19): put(g, X(x), Y(y), 'o')
    for x in range(11, 19): put(g, X(x), Y(17), 'd')
    lx = {'a': [(11,18),(13,18),(16,18),(18,18),(11,19),(13,19),(16,19),(18,19)],
          'b': [(11,18),(13,18),(16,18),(18,18),(13,19),(18,19)],
          'c': [(11,18),(13,18),(16,18),(18,18),(11,19),(16,19)],
          'none': []}[legs]
    for x, y in lx: put(g, X(x), Y(y), 'd')
    e = {'normal': [(13,13),(13,14),(16,13),(16,14)],
         'left':   [(12,13),(12,14),(15,13),(15,14)],
         'right':  [(14,13),(14,14),(17,13),(17,14)],
         'up':     [(13,12),(13,13),(16,12),(16,13)],
         'closed': [(12,14),(13,14),(16,14),(17,14)],
         'half':   [(13,14),(16,14)],
         'happy':  [(13,13),(12,14),(14,14),(16,13),(15,14),(17,14)],
         'squeeze':[(12,13),(13,14),(12,15),(17,13),(16,14),(17,15)],
         'wide':   [(13,12),(13,13),(13,14),(16,12),(16,13),(16,14)],
         'side_r': [(17,13),(17,14)],
         'side_l': [(12,13),(12,14)],
         'none': []}[eyes]
    if eyes == 'wide':
        for x in (12, 14, 15, 17): put(g, X(x), Y(13), 'w')
    for x, y in e: put(g, X(x), Y(y), 'k')
    if blush: put(g, X(11), Y(15), 'p'); put(g, X(18), Y(15), 'p')
    if mouth == 'small': put(g, X(14), Y(16), 'd'); put(g, X(15), Y(16), 'd')
    if mouth == 'open':
        for x in (14, 15):
            put(g, X(x), Y(15), 'k'); put(g, X(x), Y(16), 'k')
    if mouth == 'big':
        for x in (13, 14, 15, 16): put(g, X(x), Y(16), 'k')
        for x in (14, 15): put(g, X(x), Y(15), 'k'); put(g, X(x), Y(17), 'E')
    if mouth == 'smile':
        put(g, X(13), Y(15), 'd'); put(g, X(14), Y(16), 'd'); put(g, X(15), Y(16), 'd'); put(g, X(16), Y(15), 'd')
    L = {'down': [(9,15),(9,16)], 'up': [(9,11),(9,12),(9,13)], 'out': [(8,13),(9,14)],
         'none': []}
    R = {'down': [(20,15),(20,16)], 'up': [(20,11),(20,12),(20,13)], 'out': [(21,13),(20,14)],
         'wave': [(21,10),(21,11),(20,12)], 'hold': [(20,14),(21,14)], 'none': []}
    la, ra = (arms, arms) if not isinstance(arms, tuple) else arms
    for x, y in L.get(la, []): put(g, X(x), Y(y), 'o')
    for x, y in R.get(ra, []): put(g, X(x), Y(y), 'o')

def heart(g, x, y, c='p'): stamp(g, x, y, [c+'.'+c, c*3, '.'+c+'.'])

POSES = []   # (name, ms, [frames])
def pose(name, ms, frames): POSES.append((name, ms, frames))

# ---- tool poses -------------------------------------------------------------
def search(f):
    g = blank(); up = f
    body(g, eyes='right', arms=('down', 'hold'))
    stamp(g, 22, 11-up, ['.www.', 'wbbbw', 'wbwbw' if f else 'wbbbw', 'wbbbw', '.www.'])
    put(g, 22, 16-up, 'd'); put(g, 21, 15-up if up else 16, 'd')
    return g
pose('Search', 420, [search(0), search(1)])

def edit(f):
    g = blank()
    stamp(g, 21, 18, ['KKKK', 'mmmm'])                       # the thing being fixed
    if f == 0:
        body(g, eyes='right', arms=('down', 'up'))
        stamp(g, 20, 7, ['mmm', 'mmm']); put(g, 21, 9, 'd'); put(g, 21, 10, 'd')
    else:
        body(g, eyes='right', arms=('down', 'out'))
        stamp(g, 22, 16, ['mm', 'mm']); put(g, 21, 15, 'd'); put(g, 22, 14, 'd')
        for x, y in [(25, 15), (26, 17), (24, 14), (20, 17)]: put(g, x, y, 'y')
    return g
pose('Edit', 260, [edit(0), edit(1)])

def run(f):
    g = blank()
    body(g, eyes='normal', arms='none', dy=-2)
    stamp(g, 9, 15, ['mmmmmmmmmmmm', 'mKKKKKKKKKKm', 'mKKKKKKKKKKm', 'mKKKKKKKKKKm', 'mKKKKKKKKKKm', 'mmmmmmmmmmmm', '...mmmmmm...'])
    stamp(g, 10, 16, ['g.ggggg', 'g.ggg..', ('g.' + ('w' if f else 'g') )])
    if f: stamp(g, 10, 18, ['g.w'])
    put(g, 8, 17, 'o'); put(g, 21, 17, 'o')
    return g
pose('Run', 330, [run(0), run(1)])

def oops(f):
    g = blank()
    body(g, dx=(0 if f == 0 else 1), eyes='squeeze', arms='out', mouth='small')
    sx = 21 + (0 if f == 0 else 1)
    stamp(g, sx, 8, ['.b', 'bb', 'bb'])
    stamp(g, 6 + (0 if f == 0 else 1), 8, ['y', 'y', 'y', '.', 'y'])
    return g
pose('Oops', 130, [oops(0), oops(1)])

def confetti(g, seed, n=22):
    r = random.Random(seed)
    for _ in range(n):
        x, y = r.randrange(3, 27), r.randrange(2, 28)
        if g[y][x] == '.': g[y][x] = r.choice('pygbw')
def party(f):
    g = blank()
    body(g, dy=(-1 if f % 2 else 0), eyes='happy', arms='up', mouth='open', legs=('c' if f % 2 else 'a'))
    confetti(g, f + 7)
    return g
pose('Party', 150, [party(i) for i in range(4)])

# ---- helpers / chat compression ----------------------------------------------
def squish(f):
    g = blank(); w = f
    for x in range(10-w, 20+w): put(g, x, 15, 'o')
    for x in range(9-w, 21+w): put(g, x, 16, 'o')
    for x in range(9-w, 21+w): put(g, x, 17, 'o')
    for x in range(10-w, 20+w): put(g, x, 18, 'd')
    put(g, 12-w//2, 16, 'h'); put(g, 13-w//2, 16, 'h')
    for x in (13, 16): put(g, x, 17, 'k')
    for x in (11, 13, 16, 18): put(g, x, 19, 'd')
    stamp(g, 13, 11 + f, ['mmmm']); stamp(g, 13, 13 + f, ['.mm.'])   # squeezed from above
    return g
pose('Squish', 600, [squish(0), squish(1)])

def pop(f):
    g = blank()
    body(g, dy=-2, eyes='wide', arms='up', mouth='open')
    for x, y in ([(6, 9), (23, 9), (5, 14), (24, 14), (8, 5), (21, 5)] if f == 0 else
                 [(5, 8), (24, 8), (4, 14), (25, 14), (7, 4), (22, 4), (14, 4)]):
        put(g, x, y, 'y')
    return g
pose('Pop', 160, [pop(0), pop(1)])

# ---- puck tricks --------------------------------------------------------------
def wave(f):
    g = blank()
    body(g, eyes='happy', arms=('down', 'wave' if f else 'up'), mouth='smile')
    if f: put(g, 23, 9, 'y'); put(g, 23, 12, 'y')
    return g
pose('Wave', 260, [wave(0), wave(1)])

def spin(f):
    g = blank()
    if f == 0: body(g, eyes='normal', mouth='smile')
    elif f == 2: body(g, eyes='none', hl=False)
    else:
        for y in range(11, 17):
            for x in range(12, 18): put(g, x, y, 'o')
        for x in range(12, 18): put(g, x, 17, 'd')
        for x in (13, 16): put(g, x, 18, 'd'); put(g, x, 19, 'd')
        if f == 1: put(g, 17, 13, 'k'); put(g, 17, 14, 'k'); put(g, 18, 15, 'o')
        else:      put(g, 12, 13, 'k'); put(g, 12, 14, 'k'); put(g, 11, 15, 'o')
        put(g, 14 if f == 1 else 15, 12, 'h')
    for x, y in [(7, 20), (22, 20)] if f % 2 else [(8, 21), (21, 21)]: put(g, x, y, 'm')
    return g
pose('Spin', 140, [spin(i) for i in range(4)])

def dance(f):
    g = blank()
    dx = [-1, 0, 1, 0][f]
    arms = [('up', 'down'), ('down', 'down'), ('down', 'up'), ('down', 'down')][f]
    body(g, dx=dx, dy=(-1 if f % 2 else 0), eyes='happy', arms=arms, mouth='smile', legs=['b', 'a', 'c', 'a'][f])
    nx, ny = [(22, 7), (6, 6), (5, 8), (23, 6)][f]
    stamp(g, nx, ny, ['.bb', '.b.', 'bb.'])
    return g
pose('Dance', 220, [dance(i) for i in range(4)])

def hearts(f):
    g = blank()
    body(g, eyes='happy', arms='down', mouth='smile', blush=True, dy=(-1 if f % 2 else 0))
    for i, (x, y) in enumerate([(5, 13), (22, 11), (7, 6), (20, 4)]):
        heart(g, x + (f % 2), y - f)
    return g
pose('Hearts', 220, [hearts(i) for i in range(4)])

# ---- sleepy / surprised -------------------------------------------------------
def yawn(f):
    g = blank()
    body(g, eyes=['half', 'closed', 'closed'][f], arms=['down', 'up', 'up'][f], mouth=['small', 'open', 'big'][f], dy=(-1 if f == 2 else 0))
    return g
pose('Yawn', 650, [yawn(0), yawn(1), yawn(2)])

def startled(f):
    g = blank()
    body(g, dy=-3 + f, eyes='wide', arms='out', mouth='open')
    stamp(g, 14 + f, 2 + f, ['yy', 'yy', 'yy', '..', 'yy'])
    for x, y in [(8, 18), (21, 18)] if f == 0 else [(9, 19), (20, 19)]: put(g, x, y, 'm')
    return g
pose('Startled', 140, [startled(0), startled(1)])

# ---- talking while the puck is held (the studio's listening pose + a moving mouth)
def talk(f):
    g = studio(6, f)
    if f == 0:
        for x in (12, 13): g[16][x] = 'k'; g[17][x] = 'k'
    else:
        g[16][12] = 'd'; g[16][13] = 'd'
    return g
pose('Talk', 170, [talk(0), talk(1)])

# ---- idle fidgets -------------------------------------------------------------
def look(f):
    g = blank(); body(g, eyes=['left', 'normal', 'right', 'up'][f]); return g
pose('Look', 480, [look(i) for i in range(4)])
def blink(f):
    g = blank(); body(g, eyes='closed' if f == 0 else 'normal'); return g
pose('Blink', 130, [blink(0), blink(1)])
def stretch(f):
    g = blank(); body(g, eyes='closed', arms='up', dy=-f, mouth='small', legs='a'); return g
pose('Stretch', 520, [stretch(0), stretch(1)])
def coffee(f):
    g = blank()
    body(g, eyes='closed' if f else 'happy', arms=('down', 'hold'), mouth='smile')
    stamp(g, 21, 13, ['ccc', 'www.', 'wwww', 'www.'])
    stamp(g, 21, 10 + f, ['.m', 'm.', '.m'] if f else ['m.', '.m', 'm.'])
    return g
pose('Coffee', 600, [coffee(0), coffee(1)])

# -------------------------------------------------------------------- output C
NX = len(POSES)
MAXF = max(len(p[2]) for p in POSES)
out = []
out.append('// ===== EXTRA POSES (generated by gen_art.py; same format as the studio art) =====')
out.append('// Extra colours on top of PAL_CHARS.')
out.append('const char XPAL_CHARS[] = "rcnWROvF";')
out.append('const uint8_t XPAL_RGB[][3] = {')
out.append('  { 225, 50, 55 },    // r Red (hats)')
out.append('  { 120, 72, 45 },    // c Coffee')
out.append('  { 70, 90, 200 },    // n Night blue')
out.append('  { 215, 230, 255 },  // W Snow')
out.append('  { 150, 25, 40 },   // R Dark red')
out.append('  { 240, 130, 30 },  // O Leaf orange')
out.append('  { 110, 50, 160 },  // v Witch violet')
out.append('  { 60, 140, 70 }    // F Leaf green')
out.append('};')
out.append('enum ExtraPose { ' + ', '.join('X_%s' % p[0].upper() for p in POSES) + ', X_COUNT };')
out.append('const uint16_t XPOSE_MS[] = { %s };' % ', '.join(str(p[1]) for p in POSES))
out.append('const uint8_t XPOSE_FRAMES[] = { %s };' % ', '.join(str(len(p[2])) for p in POSES))
out.append('const char* const XART[%d][%d][30] = {' % (NX, MAXF))
for pi, (name, ms, frames) in enumerate(POSES):
    out.append('  { // %s' % name)
    for fi, fr in enumerate(frames):
        out.append('    {')
        out.append(',\n'.join('      "%s"' % ''.join(r) for r in fr))
        out.append('    }' + (',' if fi < len(frames) - 1 else ''))
    out.append('  }' + (',' if pi < NX - 1 else ''))
out.append('};')
out.append('// ===== EXTRA POSES END =====')
open(OUT_C, 'w').write('\n'.join(out) + '\n')

# ------------------------------------------------------------------ preview PNG
PAL = {'o': (235,125,80), 'h': (255,178,135), 'd': (178,84,52), 'k': (30,22,32), 'w': (250,250,250),
       'p': (255,120,150), 'y': (255,225,100), 'g': (120,235,150), 'b': (110,200,255), 'm': (110,100,135),
       'K': (80,74,104), 'L': (255,225,140), 'e': (255,160,115), 'E': (200,95,80),
       'r': (225,50,55), 'c': (120,72,45), 'n': (70,90,200), 'W': (215,230,255), 'R': (150,25,40), '.': (22,20,30)}
S = 6; cols = MAXF; W = cols * (30*S + 8); H = NX * (30*S + 8)
img = [[(8,8,12)]*W for _ in range(H)]
for pi, (_, _, frames) in enumerate(POSES):
    for fi, fr in enumerate(frames):
        ox, oy = fi*(30*S+8), pi*(30*S+8)
        for y in range(30):
            for x in range(30):
                if (x-14.5)**2 + (y-14.5)**2 > 14.6**2: continue
                c = PAL[fr[y][x]]
                for j in range(S-1):
                    for i in range(S-1): img[oy+y*S+j][ox+x*S+i] = c
raw = b''.join(b'\x00' + bytes(v for p in row for v in p) for row in img)
def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t+d) & 0xffffffff)
open(OUT_PNG, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))
print(NX, 'poses;', ', '.join(p[0] for p in POSES))
