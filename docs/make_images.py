"""Renders the illustration images used in README.md (docs/images/*.png and *.gif).

These are drawn with Pillow from MeetBar's layout rules and colour themes, with made-up meeting
data. They are illustrations, not captures of a real calendar. Run:  python docs/make_images.py
"""
import math, os, random
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'images')
os.makedirs(OUT, exist_ok=True)
SS = 2  # supersampling

FD = '/usr/share/fonts/truetype/lato/'


def sym(sz):
    return ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf', int(round(sz * SS)))


def font(sz, bold=False):
    return ImageFont.truetype(FD + ('Lato-Bold.ttf' if bold else 'Lato-Regular.ttf'), int(round(sz * SS)))


def hexrgb(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def mix(a, b, t):
    a = hexrgb(a) if isinstance(a, str) else a
    b = hexrgb(b) if isinstance(b, str) else b
    return tuple(int(round(a[i] * (1 - t) + b[i] * t)) for i in range(3))


def lum(c):
    c = hexrgb(c) if isinstance(c, str) else c
    return 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]


BASE = dict(free='#2ecc71', accepted='#e74c3c', tentative='#f1c40f', noresponse='#e67e22', oof='#9b59b6', focus='#3498db')
THEMES = {
    'dark': dict(bg='#202020', fg='#ffffff', edge='#3a3a3a', join='#5b5fc7', **BASE),
    'light': dict(bg='#f3f3f3', fg='#1a1a1a', edge='#d0d0d0', join='#5b5fc7', **BASE),
    'nord': dict(bg='#2e3440', fg='#eceff4', edge='#4c566a', join='#5e81ac', free='#a3be8c', accepted='#bf616a',
                 tentative='#ebcb8b', noresponse='#d08770', oof='#b48ead', focus='#81a1c1'),
    'sunset': dict(bg='#2a1a2e', fg='#fff1e6', edge='#523458', join='#f78c6b', free='#06d6a0', accepted='#ef476f',
                   tentative='#ffd166', noresponse='#ff9f68', oof='#b388eb', focus='#4cc9f0'),
    'contrast': dict(bg='#000000', fg='#ffffff', edge='#ffffff', join='#0000ff', free='#00e676', accepted='#ff1744',
                     tentative='#ffff00', noresponse='#ff9100', oof='#d500f9', focus='#00b0ff'),
    'accent': dict(bg='#202020', fg='#ffffff', edge='#3a3a3a', join='#0f7b6c', **dict(BASE, focus='#0f7b6c')),
}

# Made-up day (hours as decimals): start, end, name, kind, has join link
EVENTS = [
    (11.0, 11.5, 'Stand-up', 'accepted', True),
    (12.0, 13.0, 'Lunch', 'oof', False),
    (13.5, 15.0, 'Sprint planning', 'accepted', True),
    (14.0, 15.0, 'Design review', 'tentative', True),
    (15.5, 16.0, 'Vendor call', 'noresponse', True),
    (16.5, 17.5, 'Focus time', 'focus', False),
]


class Canvas:
    def __init__(self, w, h, bg=(0, 0, 0, 0)):
        self.im = Image.new('RGBA', (w * SS, h * SS), bg)
        self.d = ImageDraw.Draw(self.im, 'RGBA')

    def rr(self, x0, y0, x1, y1, fill=None, outline=None, r=3, width=1):
        if x1 - x0 < 1 or y1 - y0 < 1:
            return
        self.d.rounded_rectangle([x0 * SS, y0 * SS, x1 * SS - 1, y1 * SS - 1], radius=r * SS, fill=fill,
                                 outline=outline, width=width * SS)

    def text(self, x, y, s, f, fill, anchor='lm'):
        self.d.text((x * SS, y * SS), s, font=f, fill=fill, anchor=anchor)

    def tw(self, s, f):
        return self.d.textlength(s, font=f) / SS

    def ell(self, cx, cy, r, fill):
        self.d.ellipse([(cx - r) * SS, (cy - r) * SS, (cx + r) * SS, (cy + r) * SS], fill=fill)

    def rect(self, x0, y0, x1, y1, fill):
        self.d.rectangle([x0 * SS, y0 * SS, x1 * SS, y1 * SS], fill=fill)

    def paste(self, other, x, y):
        self.im.alpha_composite(other.im, (int(x * SS), int(y * SS)))

    def final(self, scale=1):
        w, h = self.im.size
        return self.im.resize((int(w / SS * scale), int(h / SS * scale)), Image.LANCZOS)


def draw_bar(cv, ox, oy, W, th, now=14.25, H=40, start=11, end=22, past_fade=0.45, compress=False, glow=True,
             pulse=0.0, cheer=None, friday=None, countdown=True, message=None, show_time=False,
             events=EVENTS, day='Thu 3 Dec'):
    """Draws the bar at (ox, oy), width W. Returns geometry helpers."""
    T = THEMES[th]
    cv.rr(ox, oy, ox + W, oy + H, fill=T['bg'], outline=T['edge'], r=0)
    inset = 4
    bh = H - 2 * inset
    f = font(10.5)
    fb = font(10.5, True)
    fs = font(9.5)
    dw = cv.tw(day, fb) + 16
    cv.rr(ox + 2, oy + inset, ox + 2 + dw, oy + inset + bh, fill=T['edge'], r=3)
    cv.text(ox + 2 + dw / 2, oy + H / 2, day, fb, T['fg'], 'mm')
    left = ox + 2 + dw + 3
    right = ox + W - 2
    top = oy + inset
    if message is not None:
        cw = max(bh, 18)
        mx1 = right - cw - 3
        col = T['focus'] if message == 'early' else T['noresponse']
        cv.rr(left, top, mx1, top + bh, fill=T['edge'], outline=col, r=3)
        txt = {'early': 'You are too early to work', 'late': 'Been a long day! Time to go!', 'mood': 'Go touch grass'}[message]
        cv.text((left + mx1) / 2, oy + H / 2, txt, font(13, True), T['fg'], 'mm')
        cv.rr(mx1 + 3, top, mx1 + 3 + cw, top + bh, fill=T['edge'], outline=T['edge'], r=3)
        cv.text(mx1 + 3 + cw / 2, oy + H / 2 - 1, '×', font(15), T['fg'], 'mm')
        return dict(left=left, right=right, top=top, bh=bh, T=T, oy=oy, H=H, hx=None)

    pills = []
    if countdown:
        nxt = [e[0] for e in events if e[0] > now and e[3] != 'focus']
        if nxt:
            mins = int(round((min(nxt) - now) * 60))
            pills.append(('next in %s' % ('%d min' % mins if mins < 60 else '%d h %02d min' % (mins // 60, mins % 60)), T['join'], -1))
    if friday is not None:
        pills.append(('Weekend loading... %d%%' % friday, T['accepted'], friday / 100.0))
    pw = [cv.tw(p[0], fs) + 14 for p in pills]
    tl_right = right - sum(w + 4 for w in pw)

    def hx(t):
        t0, t1 = start, end
        if compress and t0 < now < t1:
            wp = 0.55
            tot = (now - t0) * wp + (t1 - now)
            tt = min(max(t, t0), t1)
            c = (tt - t0) * wp if tt <= now else (now - t0) * wp + (tt - now)
            return left + (tl_right - left) * c / tot
        return left + (tl_right - left) * (min(max(t, t0), t1) - t0) / (t1 - t0)

    def faded(c, t_end):
        return mix(c, T['bg'], past_fade) if t_end <= now else hexrgb(c)

    busy = [(e[0], e[1]) for e in events]
    for i in range(int((end - start) * 2)):
        a = start + i * 0.5
        b = a + 0.5
        if any(s < b - 1e-6 and e > a + 1e-6 for s, e in busy):
            continue
        x0, x1 = hx(a), hx(b)
        cv.rr(x0 + 0.5, top, x1 - 0.5, top + bh, fill=faded(T['free'], b), r=3)
        if a == int(a) and x1 - x0 > 16:
            col = (20, 20, 20) if lum(T['free']) > 140 else (255, 255, 255)
            cv.text((x0 + x1) / 2, oy + H / 2, '%d' % a, fs, col + (230 if b > now else 150,), 'mm')

    # lanes for clashing meetings
    order = sorted(range(len(events)), key=lambda i: events[i][0])
    groups, cur = [], []
    for i in order:
        if cur and events[i][0] >= max(events[j][1] for j in cur):
            groups.append(cur)
            cur = []
        cur.append(i)
    if cur:
        groups.append(cur)
    geo = {}
    for g in groups:
        ends = []
        lane = {}
        for i in g:
            for ln, en in enumerate(ends):
                if en <= events[i][0]:
                    ends[ln] = events[i][1]
                    lane[i] = ln
                    break
            else:
                lane[i] = len(ends)
                ends.append(events[i][1])
        for i in g:
            geo[i] = (lane[i], len(ends))

    joins = []
    for i, (s, e, name, kind, jn) in enumerate(events):
        ln, nl = geo[i]
        lh = bh / nl
        y0 = top + ln * lh
        y1 = y0 + lh - (1 if nl > 1 else 0)
        x0, x1 = hx(s), hx(e)
        col = faded(T[kind], e)
        cv.rr(x0 + 0.5, y0, x1 - 0.5, y1, fill=col, r=3)
        tc = (20, 20, 20) if lum(col) > 150 else (255, 255, 255)
        label = name
        if show_time:
            label = ('%d:%02d  ' % (int(s), round((s % 1) * 60))) + name
        fz = fs if nl > 1 else f
        shortened = False
        while cv.tw(label, fz) > x1 - x0 - 8 and len(label) > 3:
            label = label[:-1]
            shortened = True
        if shortened:
            label = label[:-1] + '..'
        cv.text(x0 + 5, (y0 + y1) / 2, label, fz, tc + ((255,) if e > now else (170,)), 'lm')
        if jn and e > now:
            txt = 'Join' if s <= now else 'Join %d:%02d' % (int(s), round((s % 1) * 60))
            jw = cv.tw(txt, fs) + 12
            jx = hx(now) + 4 if (s <= now < e and nl == 1) else x1 - jw - 3
            if jx + jw > x1 - 2:
                jx = max(x0 + 2, hx(now) - jw - 4)
            joins.append((jx, y0 + 2, jw, y1 - y0 - 4, txt))
    for jx, jy, jw, jh, txt in joins:
        cv.rr(jx, jy, jx + jw, jy + jh, fill=T['join'], r=3)
        cv.text(jx + jw / 2, jy + jh / 2, txt, fs, (255, 255, 255), 'mm')

    if cheer:
        a, label = cheer
        x0, x1 = hx(a), hx(a + 1.5)
        cv.rr(x0 + 2, top, x1 - 2, top + bh, fill=hexrgb(T['edge']) + (235,), outline=T['free'], r=3)
        cv.text((x0 + x1) / 2, oy + H / 2, label, font(10.5, True), T['fg'], 'mm')

    px = tl_right + 4
    for (txt, col, fr), w in zip(pills, pw):
        cv.rr(px, top, px + w, top + bh, fill=T['edge'], outline=col, r=3)
        if fr >= 0:
            cv.rr(px + 1, top + 1, px + 1 + max(1, (w - 2) * fr), top + bh - 1, fill=hexrgb(col) + (100,), r=2)
        cv.text(px + w / 2, oy + H / 2, txt, fs, T['fg'], 'mm')
        px += w + 4

    if start < now < end:  # now line, drawn last
        nx = hx(now)
        fg = hexrgb(T['fg'])
        if glow:
            for k, a in ((6, 25), (4, 45), (2.5, 70)):
                cv.rect(nx - k / 2, oy + 1, nx + k / 2, oy + H - 1, fg + (a,))
        if pulse > 0:
            wd = 2 + 3 * pulse
            cv.rect(nx - wd / 2, oy + 1, nx + wd / 2, oy + H - 1, fg + (int(60 + 190 * pulse),))
        cv.rect(nx - 1, oy + 1, nx + 1, oy + H - 1, fg + (255,))
    return dict(hx=hx, left=left, right=right, top=top, bh=bh, T=T, oy=oy, H=H)


def desktop(W, Hh, th='dark', taskbar=48, wallpaper=0, bar_h=40):
    """A neutral mock desktop (generic window, taskbar). Returns canvas and the taskbar's top."""
    cv = Canvas(W, Hh, (0, 0, 0, 255))
    pals = [((38, 62, 112), (118, 74, 138)), ((20, 80, 100), (60, 130, 120))]
    c0, c1 = pals[wallpaper % 2]
    for y in range(Hh):
        t = y / Hh
        cv.rect(0, y, W, y + 1, tuple(int(c0[i] * (1 - t) + c1[i] * t) for i in range(3)) + (255,))
    wx0, wx1 = W * 0.12, W * 0.88
    cv.rr(wx0, 14, wx1, Hh - taskbar - bar_h + 4, fill=(250, 250, 250, 245), r=8)
    cv.rr(wx0, 14, wx1, 40, fill=(235, 235, 240, 255), r=8)
    for k in range(3):
        cv.ell(wx0 + 18 + k * 16, 27, 4, (200, 200, 205))
    rnd = random.Random(4)
    for k in range(5):
        wl = rnd.uniform(0.25, 0.7) * (wx1 - wx0 - 60)
        cv.rr(wx0 + 24, 60 + k * 22, wx0 + 24 + wl, 66 + k * 22, fill=(220, 222, 228), r=3)
    ty = Hh - taskbar
    light = (th == 'light')
    cv.rr(0, ty, W, Hh, fill=(232, 234, 240, 240) if light else (24, 26, 32, 235), r=0)
    for k, cc in enumerate([(70, 140, 230), (230, 140, 60), (90, 190, 120), (200, 90, 140), (140, 140, 160)]):
        cv.rr(W / 2 - 100 + k * 40, ty + 8, W / 2 - 74 + k * 40, ty + min(taskbar - 8, 38), fill=cc, r=7)
    return cv, ty


def save(cv, name):
    cv.final().convert('RGB').save(os.path.join(OUT, name), optimize=True)
    print('wrote', name)


def card(cv, x, y, w, T, rows):
    h = 8 + len(rows) * 26
    cv.rr(x, y, x + w, y + h, fill=T['bg'], outline=T['edge'], r=6)
    f = font(10.5)
    fs = font(9.5)
    for i, (name, tm, kind, join, past) in enumerate(rows):
        yy = y + 5 + i * 26
        col = hexrgb(T[kind]) if not past else mix(T[kind], T['bg'], 0.45)
        cv.rr(x + 5, yy, x + w - 5, yy + 24, fill=col, r=4)
        tc = (20, 20, 20) if lum(col) > 150 else (255, 255, 255)
        cv.text(x + 12, yy + 12, name, f, tc, 'lm')
        cv.text(x + w - 12 - (52 if join else 0), yy + 12, tm, fs, tc, 'rm')
        if join:
            cv.rr(x + w - 53, yy + 4, x + w - 9, yy + 20, fill=T['join'], r=3)
            cv.text(x + w - 31, yy + 12, 'Join', fs, (255, 255, 255), 'mm')
    return h


def shot(name, th='dark', W=1280, Hh=250, wallpaper=0, extra=None, **bar_kw):
    cv, ty = desktop(W, Hh, th, wallpaper=wallpaper)
    by = ty - 40
    info = draw_bar(cv, 0, by, W, th, **bar_kw)
    if extra:
        extra(cv, info, by)
    save(cv, name)


def popup_extra(cv, info, by):
    x0, x1 = info['hx'](13.5), info['hx'](15.0)
    rows = [('Sprint planning', '13:30 - 15:00', 'accepted', True, False),
            ('Design review', '14:00 - 15:00', 'tentative', True, False)]
    card(cv, x0, by - (8 + 2 * 26) - 2, max(300, x1 - x0), info['T'], rows)


def particles(seed, n, W):
    r = random.Random(seed)
    cols = ['#e74c3c', '#f1c40f', '#2ecc71', '#3498db', '#9b59b6', '#e67e22']
    return [dict(x=r.uniform(8, W - 8), bt=r.uniform(0, 1.1), dur=r.uniform(0.9, 1.7), sz=r.choice([4, 5, 6]),
                 col=cols[r.randrange(6)], round=(i % 3 == 0), dist=r.uniform(8, 24), dx=r.uniform(-10, 10))
            for i in range(n)]


def draw_particles(cv, parts, t, y_edge, dirn, loop=False):
    """dirn=-1 rises from y_edge, +1 falls from it (like the real edge strips)."""
    for p in parts:
        u = t - p['bt']
        if u < 0:
            continue
        if loop:
            u = u % p['dur']
        elif u > p['dur']:
            continue
        k = u / p['dur']
        a = 0.9 * (k / 0.15) if k < 0.15 else 0.9 * (1 - (k - 0.15) / 0.85)
        x = p['x'] + p['dx'] * k
        y = y_edge + dirn * p['dist'] * k
        col = hexrgb(p['col']) + (int(255 * max(0, a)),)
        if p['round']:
            cv.ell(x, y, p['sz'] / 2, col)
        else:
            cv.rect(x - p['sz'] / 2, y - p['sz'] / 2, x + p['sz'] / 2, y + p['sz'] / 2, col)


# ----------------------------------------------------------------------------- settings window
def read_texts():
    t = {}
    for ln in open(os.path.join(HERE, '..', 'texts.ini'), encoding='utf-8'):
        ln = ln.strip()
        if not ln or ln[0] in '#;' or '=' not in ln:
            continue
        k, v = ln.split('=', 1)
        t[k.strip()] = v.strip()
    return t


def settings_images():
    T = read_texts()
    W = 640
    # kind: h heading, c checkbox (checked), d dropdown, n number box, t colour box; last = indent level
    items = [
        ('h', 'HeadingHoursShownOnTheBar'), ('c', 'Time24Hour', True, 0), ('d', 'StartHour', '11 AM', 0),
        ('d', 'EndHour', '10 PM', 0), ('n', 'RefreshSeconds', '60', 0),
        ('h', 'HeadingMeetingsAndAlerts'), ('n', 'AlertMinutes', '3', 0), ('c', 'SoundPing', False, 0),
        ('d', 'Countdown', 'On the bar', 0), ('c', 'ShowNames', True, 0), ('c', 'ShowTimeInLabel', False, 0),
        ('c', 'ShowFocus', True, 0), ('d', 'PastFade', '40', 0),
        ('h', 'HeadingHoverAndLayout'), ('c', 'CompressPast', False, 0), ('c', 'HoverExpand', True, 0),
        ('c', 'HoverPopup', True, 0), ('c', 'PopupActiveOnly', False, 1),
        ('h', 'HeadingLook'), ('d', 'Theme', 'Windows light/dark (default)', 0), ('c', 'NowGlow', True, 0),
        ('c', 'NowPulse', True, 0), ('n', 'PulseMinutes', '10', 1), ('c', 'SmoothNow', True, 0),
        ('h', 'HeadingWorkLifeBalance'), ('c', 'BalanceMode', True, 0), ('c', 'MoodMessages', True, 1),
        ('c', 'BalanceAutoClose', True, 1), ('n', 'BalanceSeconds', '5', 2), ('c', 'FridayMode', True, 0),
        ('c', 'FridayAutoClose', False, 1), ('n', 'FridaySeconds', '60', 2), ('n', 'ConfettiSeconds', '3', 1),
        ('c', 'FreeStreak', True, 0), ('c', 'BalanceConfetti', True, 0),
        ('h', 'HeadingWindowAndBehaviour'), ('d', 'Mode', 'Docked above taskbar', 0), ('c', 'SlowWhenHidden', True, 0),
        ('c', 'DimWhenIdle', True, 0), ('n', 'IdleSeconds', '10', 0), ('c', 'HideFullScreen', True, 0),
        ('c', 'HideFromCapture', False, 0), ('c', 'ClickThrough', False, 0), ('c', 'Startup', True, 0),
        ('h', 'HeadingColours'), ('t', 'ColorFree', '#2ecc71', 0), ('t', 'ColorAccepted', '#e74c3c', 0),
        ('t', 'ColorTentative', '#f1c40f', 0), ('t', 'ColorNoResponse', '#e67e22', 0),
        ('t', 'ColorOof', '#9b59b6', 0), ('t', 'ColorFocus', '#3498db', 0),
    ]
    f = font(11)
    fb = font(11, True)
    meas = Canvas(10, 10)

    def wrap(txt, maxw):
        lines, cur = [], ''
        for w in txt.split():
            t2 = (cur + ' ' + w).strip()
            if meas.tw(t2, f) <= maxw:
                cur = t2
            else:
                lines.append(cur)
                cur = w
        lines.append(cur)
        return lines

    y = 14
    rows = []
    for it in items:
        kind, key = it[0], it[1]
        txt = T.get(key, key)
        ind = 24 * it[3] if kind != 'h' else 0
        if kind == 'h':
            y += 10
            lines = wrap(txt, W - 36)
            rows.append((y, it, lines, 0))
            y += 18 * len(lines) + 4
        elif kind == 'c':
            lines = wrap(txt, W - 36 - ind - 26)
            rows.append((y, it, lines, ind))
            y += len(lines) * 16 + 10
        else:
            lines = wrap(txt, 245 - ind)
            rows.append((y, it, lines, ind))
            y += max(len(lines) * 16, 24) + 8
    total = y + 56

    def render(y_from, y_to):
        hh = y_to - y_from
        cv = Canvas(W, hh, (252, 252, 253, 255))
        for (yy, it, lines, ind) in rows:
            if yy + 40 < y_from or yy > y_to:
                continue
            y0 = yy - y_from
            kind = it[0]
            if kind == 'h':
                for i, l in enumerate(lines):
                    cv.text(18, y0 + 9 + i * 18, l, fb, (20, 20, 20))
            elif kind == 'c':
                bx = 18 + ind
                on = it[2]
                cv.rr(bx, y0 + 1, bx + 14, y0 + 15, fill=(0, 103, 192) if on else (255, 255, 255),
                      outline=(0, 103, 192) if on else (110, 110, 110), r=3)
                if on:
                    cv.text(bx + 7, y0 + 8, '✓', font(10, True), (255, 255, 255), 'mm')
                for i, l in enumerate(lines):
                    cv.text(bx + 24, y0 + 8 + i * 16, l, f, (30, 30, 30))
            else:
                for i, l in enumerate(lines):
                    cv.text(18 + ind, y0 + 12 + i * 16, l, f, (30, 30, 30))
                bx = 18 + 250
                bw = {'n': 70, 'd': 110, 't': 110}[kind]
                if it[1] in ('Theme', 'Mode'):
                    bw = 200
                if it[1] == 'Countdown':
                    bw = 150
                cv.rr(bx, y0, bx + bw, y0 + 24, fill=(255, 255, 255), outline=(150, 150, 150), r=3)
                cv.text(bx + 8, y0 + 12, it[2], f, (30, 30, 30))
                if kind == 'd':
                    cv.text(bx + bw - 12, y0 + 12, '▾', f, (60, 60, 60), 'mm')
                if kind == 't':
                    cv.rr(bx + bw + 8, y0 + 3, bx + bw + 26, y0 + 21, fill=hexrgb(it[2]), r=3)
        if y_to >= total - 1:
            cv.rr(W - 98, hh - 44, W - 18, hh - 14, fill=(0, 103, 192), r=4)
            cv.text(W - 58, hh - 29, T.get('ButtonSave', 'Save'), f, (255, 255, 255), 'mm')
            cv.rr(W - 186, hh - 44, W - 106, hh - 14, fill=(245, 245, 245), outline=(180, 180, 180), r=4)
            cv.text(W - 146, hh - 29, T.get('ButtonCancel', 'Cancel'), f, (30, 30, 30), 'mm')
        cv.d.rectangle([0, 0, W * SS - 1, hh * SS - 1], outline=(200, 200, 205, 255), width=SS)
        return cv

    cuts = [0]
    for (yy, it, lines, ind) in rows:
        if it[0] == 'h' and yy - cuts[-1] > 560:
            cuts.append(yy - 6)
    cuts.append(total)
    for i in range(len(cuts) - 1):
        body = render(cuts[i], cuts[i + 1])
        if i == 0:
            title = Canvas(W, 32, (255, 255, 255, 255))
            title.text(14, 16, T.get('WindowTitle', 'MeetBar settings'), font(11), (30, 30, 30))
            title.text(W - 22, 16, '×', font(16), (30, 30, 30), 'mm')
            out = Canvas(W, 32 + cuts[i + 1] - cuts[i])
            out.paste(title, 0, 0)
            out.paste(body, 0, 32)
        else:
            out = body
        save(out, 'settings-part%d.png' % (i + 1))


# ----------------------------------------------------------------------------- GIFs
def gif(name, frames, fps):
    p = os.path.join(OUT, name)
    fr = [im.convert('P', palette=Image.ADAPTIVE, colors=128) for im in frames]
    fr[0].save(p, save_all=True, append_images=fr[1:], duration=int(1000 / fps), loop=0, optimize=True, disposal=2)
    print('wrote', name, '%.1f MB' % (os.path.getsize(p) / 1e6), len(frames), 'frames')


def make_gifs():
    W, Hh, fps = 1000, 130, 12

    # 1. Launch outside working hours: calendar, then message + confetti together, then calendar again
    parts = particles(7, 22, W)
    frames = []
    for fi in range(int(9.5 * fps)):
        t = fi / fps
        cv, tb = desktop(W, Hh, 'dark', taskbar=36)
        by = tb - 40
        msg = 2.0 <= t < 7.0
        draw_bar(cv, 0, by, W, 'dark', now=22.4, message='late' if msg else None)
        if msg:
            draw_particles(cv, parts, t - 2.0, by, -1, loop=True)
        frames.append(cv.final())
    gif('wlb-message-confetti.gif', frames, fps)

    # 2. Friday mode: the weekend bar fills, confetti falls inside the bar at the end of the day
    r = random.Random(3)
    cols = ['#e74c3c', '#f1c40f', '#2ecc71', '#3498db', '#9b59b6', '#e67e22']
    fp = [dict(x=r.uniform(4, W - 4), bt=r.uniform(0, 0.8), dur=r.uniform(0.9, 1.5), col=cols[r.randrange(6)])
          for _ in range(40)]
    frames = []
    for fi in range(int(8 * fps)):
        t = fi / fps
        cv, tb = desktop(W, Hh, 'dark', taskbar=36, wallpaper=1)
        by = tb - 40
        pct = min(99, int(55 + t * 22))
        if t < 4.6:
            draw_bar(cv, 0, by, W, 'dark', now=min(12 + pct / 100.0 * 10, 21.99), friday=pct, countdown=False, day='Fri 4 Dec')
        else:
            draw_bar(cv, 0, by, W, 'dark', now=22.4, message='late', day='Fri 4 Dec')
        if 3.0 < t:
            for p in fp:
                u = t - 3.0 - p['bt']
                if 0 <= u <= p['dur']:
                    k = u / p['dur']
                    y = by - 6 + 54 * k
                    if by <= y <= by + 40:
                        cv.rect(p['x'], y, p['x'] + 5, y + 5, hexrgb(p['col']) + (int(255 * (1 - k)),))
        frames.append(cv.final())
    gif('friday-mode-confetti.gif', frames, fps)

    # 3. Free-time cheer inside 3 free blocks + a short burst along the bar's edge
    parts = particles(11, 22, W)
    frames = []
    for fi in range(int(6 * fps)):
        t = fi / fps
        cv, tb = desktop(W, Hh, 'nord', taskbar=36)
        by = tb - 40
        ch = (17.5, 'Yay! Free time!') if t >= 1.0 else None
        draw_bar(cv, 0, by, W, 'nord', now=17.45, cheer=ch, countdown=False)
        if t >= 1.0:
            draw_particles(cv, parts, t - 1.0, by, -1)
        frames.append(cv.final())
    gif('free-time-cheer.gif', frames, fps)

    # 4. The now line pulses faster as the next meeting gets close
    frames = []
    for fi in range(int(7 * fps)):
        t = fi / fps
        nowh = 15.0 + (t / 7.0) * 0.45
        mins_left = (15.5 - nowh) * 60
        speed = 1.0 + (10 - min(10, mins_left)) / 3.0
        ph = 0.5 + 0.5 * math.sin(t * 2 * math.pi * speed * 0.6)
        cv, tb = desktop(W, Hh, 'sunset', taskbar=36, wallpaper=1)
        draw_bar(cv, 0, tb - 40, W, 'sunset', now=nowh, pulse=ph, glow=True, countdown=True)
        frames.append(cv.final())
    gif('now-line-pulse.gif', frames, fps)


if __name__ == '__main__':
    shot('01-overview-dark.png', 'dark', now=14.25)
    shot('02-overview-light.png', 'light', wallpaper=1, now=14.25)
    shot('03-hover-popup.png', 'dark', Hh=280, extra=popup_extra, now=14.25)
    shot('04-compress-past-and-times.png', 'dark', now=15.2, compress=True, show_time=True)
    shot('05-free-time-cheer.png', 'nord', now=17.45, cheer=(17.5, 'Free time - treat yourself!'), countdown=False)
    shot('06-friday-mode.png', 'sunset', wallpaper=1, now=16.2, friday=68, day='Fri 4 Dec')
    shot('07-balance-message-late.png', 'dark', now=22.4, message='late')
    shot('08-balance-message-early.png', 'light', wallpaper=1, now=9.5, message='early')
    shot('09-theme-high-contrast.png', 'contrast', now=14.25)
    shot('10-theme-accent.png', 'accent', wallpaper=1, now=14.25)
    settings_images()
    make_gifs()
