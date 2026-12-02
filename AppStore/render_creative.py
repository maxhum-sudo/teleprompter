#!/usr/bin/env python3
"""Render the App Store screenshots, product-page header, and search image.

Each image is a headline, a benefits bar, and an iPhone showing the app.
The prompter screen is drawn from the app's own layout (ScriptMetrics,
ScriptOverlayView, StageView) over a front-camera photo. The editor
screen is the real simulator screenshot in creative/source.

Apple creative-asset sizes and safe areas:
  header  3840 x 1646   safe 1646 x 661  at (1097, 493)
  search  3840 x 2560   safe 2168 x 1030 at (836, 765)
Headline, subline, and benefits bar stay inside the safe area.
"""

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = "/Users/max/Documents/Teleprompter/AppStore"
SF = "/System/Library/Fonts/SFNS.ttf"

INK = (22, 22, 24)
INK_2 = (96, 96, 102)
WHITE = (255, 255, 255)
RECORD = (255, 59, 48)
BG_TOP = (255, 248, 242)
BG_BOTTOM = (255, 226, 212)

WOMAN = f"{ROOT}/creative/selfie-woman.jpg"
MAN = f"{ROOT}/creative/selfie-man.jpg"
EDITOR = f"{ROOT}/creative/source/editor-6.9.png"

SCRIPT = "Look into the lens and read this at a steady pace."

# Screen aspect of the 6.9-inch iPhone, 1320 x 2868.
SCREEN_ASPECT = 2868 / 1320
POINTS_WIDE = 440

PAY_BAR = (
    ("Free", "first recording"),
    ("$4.99", "one-time unlock"),
    ("$0.99", "per month"),
)
PRIVACY_BAR = (
    ("No account", "nothing to sign up"),
    ("Private", "script stays on device"),
    ("Clean", "words never recorded"),
)


def font(size, weight):
    size = max(8, int(round(size)))
    face = ImageFont.truetype(SF, size)
    face.set_variation_by_axes([100, max(17, min(96, size)), 400, weight])
    return face


def measure(text, face):
    box = ImageDraw.Draw(Image.new("L", (4, 4))).textbbox((0, 0), text, font=face)
    return box[2] - box[0], box[3] - box[1], box


def put_text(draw, text, x, top, face, fill, anchor="center"):
    width, height, box = measure(text, face)
    left = x - width / 2 if anchor == "center" else x
    draw.text((left - box[0], top - box[1]), text, font=face, fill=fill)
    return left, top, left + width, top + height


def fit(text, max_width, weight, size, floor):
    while size > floor and measure(text, font(size, weight))[0] > max_width:
        size -= 1
    return font(size, weight)


def wrap(text, face, width):
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if measure(trial, face)[0] <= width or not line:
            line = trial
        else:
            lines.append(line)
            line = word
    return lines + [line] if line else lines


def rounded_mask(size, radius):
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=radius, fill=255)
    return mask


def gradient(size, top, bottom):
    strip = Image.new("RGB", (1, size[1]))
    for y in range(size[1]):
        t = y / max(1, size[1] - 1)
        strip.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return strip.resize(size).convert("RGBA")


def glow(canvas, center, radius, color, alpha):
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    cx, cy = center
    ImageDraw.Draw(layer).ellipse((cx - radius, cy - radius, cx + radius, cy + radius), fill=color + (alpha,))
    canvas.alpha_composite(layer.filter(ImageFilter.GaussianBlur(radius * 0.45)))


# ---------------------------------------------------------------- app screens


def cover(path, size, focus_y=0.5, zoom=1.0, headroom=0.0):
    photo = Image.open(path).convert("RGB")
    if headroom:
        # Stretch the plain wall above the head so the face sits below the script.
        band = round(photo.height * 0.12)
        extra = round(photo.height * headroom)
        top = photo.crop((0, 0, photo.width, band)).resize((photo.width, band + extra), Image.Resampling.BICUBIC)
        taller = Image.new("RGB", (photo.width, photo.height + extra))
        taller.paste(top.filter(ImageFilter.GaussianBlur(3)), (0, 0))
        taller.paste(photo.crop((0, band, photo.width, photo.height)), (0, band + extra))
        photo = taller
    scale = max(size[0] / photo.width, size[1] / photo.height) * zoom
    resized = photo.resize((round(photo.width * scale), round(photo.height * scale)), Image.Resampling.LANCZOS)
    left = (resized.width - size[0]) // 2
    top = round((resized.height - size[1]) * focus_y)
    out = resized.crop((left, top, left + size[0], top + size[1]))
    return out.filter(ImageFilter.UnsharpMask(radius=2, percent=60, threshold=2)).convert("RGBA")


def material(screen, box, radius, tint=(0, 0, 0, 92)):
    x0, y0, x1, y1 = [round(v) for v in box]
    patch = screen.crop((x0, y0, x1, y1)).filter(ImageFilter.GaussianBlur((x1 - x0) * 0.05))
    patch = Image.alpha_composite(patch, Image.new("RGBA", patch.size, tint))
    patch = Image.alpha_composite(patch, Image.new("RGBA", patch.size, (255, 255, 255, 18)))
    screen.paste(patch, (x0, y0), rounded_mask(patch.size, round(radius)))


def counterclockwise_arrow(draw, cx, cy, r, width):
    draw.arc((cx - r, cy - r, cx + r, cy + r), start=-90, end=215, fill=WHITE, width=width)
    head = r * 0.46
    draw.polygon(
        [(cx - head, cy - r), (cx + head * 0.35, cy - r - head * 0.75), (cx + head * 0.35, cy - r + head * 0.75)],
        fill=WHITE,
    )


def prompter_screen(size, photo, focus_y=0.0, zoom=1.0, font_size=96, headroom=0.09):
    """StageView: camera preview, reading line, script, close button, control card."""
    w, h = size
    pt = w / POINTS_WIDE
    screen = cover(photo, size, focus_y, zoom, headroom)

    # ScriptOverlayView guide line.
    guide_y = h * 0.22
    margin = w * 0.07
    line = Image.new("RGBA", size, (0, 0, 0, 0))
    ImageDraw.Draw(line).line((margin, guide_y, w - margin, guide_y), fill=(255, 255, 255, 140), width=max(1, round(pt)))
    screen.alpha_composite(line)

    # ScriptPainter: bold, centered, 7% side inset, black shadow, top at the reading line.
    px = font_size * w / 1080
    face = font(px, 700)
    lines = wrap(SCRIPT, face, w * 0.86)
    text = Image.new("RGBA", size, (0, 0, 0, 0))
    td = ImageDraw.Draw(text)
    y = guide_y + px * 0.12
    step = px * 1.2 + px * 0.28
    for row in lines:
        put_text(td, row, w / 2, y, face, WHITE)
        y += step
    shadow = Image.new("RGBA", size, (0, 0, 0, 0))
    shadow.putalpha(text.getchannel("A").point(lambda a: round(a * 0.95)))
    screen.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(px * 0.14)))
    screen.alpha_composite(text)

    # Close button: 44 pt circle, 16 pt in, 66 pt down.
    d = 44 * pt
    cx0, cy0 = 16 * pt, 66 * pt
    material(screen, (cx0, cy0, cx0 + d, cy0 + d), d / 2)

    # Control card: 12 pt sides, 38 pt from the bottom, 16 pt padding, 24 pt corners.
    card_h = 214 * pt
    x0, x1 = 12 * pt, w - 12 * pt
    y1 = h - 38 * pt
    y0 = y1 - card_h
    material(screen, (x0, y0, x1, y1), 24 * pt)

    # Translucent marks go on their own layer so they blend instead of replacing pixels.
    ui = Image.new("RGBA", size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(ui)
    arm = 7 * pt
    mx, my = cx0 + d / 2, cy0 + d / 2
    stroke = max(2, round(2.4 * pt))
    draw.line((mx - arm, my - arm, mx + arm, my + arm), fill=WHITE, width=stroke)
    draw.line((mx + arm, my - arm, mx - arm, my + arm), fill=WHITE, width=stroke)
    label = font(15 * pt, 560)
    row_y = y0 + 16 * pt
    for title, value in (("Speed", (130 - 40) / 240), ("Size", (120 - 72) / 138)):
        mid = row_y + 14 * pt
        put_text(draw, title, x0 + 16 * pt, mid - measure(title, label)[1] / 2, label, WHITE, anchor="left")
        t0, t1 = x0 + 16 * pt + 52 * pt + 12 * pt, x1 - 16 * pt
        track = 6 * pt
        draw.rounded_rectangle((t0, mid - track / 2, t1, mid + track / 2), radius=track / 2, fill=(255, 255, 255, 60))
        knob = t0 + (t1 - t0) * value
        draw.rounded_rectangle((t0, mid - track / 2, knob, mid + track / 2), radius=track / 2, fill=WHITE)
        kw, kh = 38 * pt, 24 * pt
        draw.rounded_rectangle((knob - kw / 2, mid - kh / 2, knob + kw / 2, mid + kh / 2), radius=kh / 2, fill=WHITE)
        row_y += 28 * pt + 14 * pt
    hint = font(13 * pt, 460)
    put_text(draw, "Drag the script to move it", w / 2, row_y, hint, (255, 255, 255, 190))

    by = y1 - 16 * pt - 34 * pt
    left = w / 2 - 236 * pt / 2
    counterclockwise_arrow(draw, left + 28 * pt, by, 9 * pt, max(2, round(2.2 * pt)))
    pcx = left + 56 * pt + 28 * pt + 28 * pt
    draw.ellipse((pcx - 28 * pt, by - 28 * pt, pcx + 28 * pt, by + 28 * pt), fill=(255, 255, 255, 48))
    tri = 9 * pt
    draw.polygon([(pcx - tri * 0.7, by - tri), (pcx - tri * 0.7, by + tri), (pcx + tri, by)], fill=WHITE)
    rcx = left + 236 * pt - 34 * pt
    draw.ellipse((rcx - 34 * pt, by - 34 * pt, rcx + 34 * pt, by + 34 * pt), outline=WHITE, width=round(3 * pt))
    draw.ellipse((rcx - 27 * pt, by - 27 * pt, rcx + 27 * pt, by + 27 * pt), fill=RECORD)
    screen.alpha_composite(ui)
    return screen


def editor_screen(size):
    return Image.open(EDITOR).convert("RGBA").resize(size, Image.Resampling.LANCZOS)


# ---------------------------------------------------------------- iPhone


def iphone(screen):
    """A titanium iPhone with Dynamic Island around a screen image. Returns RGBA."""
    sw, sh = screen.size
    ss = 2
    rim = 0.017 * sw
    bezel = 0.019 * sw
    button = 0.009 * sw
    border = rim + bezel
    screen_r = 0.141 * sw
    bw, bh = sw + 2 * border, sh + 2 * border
    pad = button + 2
    W, H = round((bw + 2 * pad) * ss), round((bh + 2 * pad) * ss)
    big = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)

    def r(v):
        return v * ss

    ox, oy = pad, pad
    metal_dark, metal = (112, 108, 103, 255), (176, 171, 164, 255)
    for side, y_frac, length in (
        ("l", 0.205, 0.045), ("l", 0.285, 0.085), ("l", 0.39, 0.085),
        ("r", 0.31, 0.13),
    ):
        y = oy + bh * y_frac
        if side == "l":
            box = (ox - button, y, ox + rim, y + bh * length)
        else:
            box = (ox + bw - rim, y, ox + bw + button, y + bh * length)
        d.rounded_rectangle([r(v) for v in box], radius=r(button), fill=metal_dark)

    outer_r = screen_r + border
    d.rounded_rectangle([r(ox), r(oy), r(ox + bw), r(oy + bh)], radius=r(outer_r), fill=metal_dark)
    i = rim * 0.3
    d.rounded_rectangle([r(ox + i), r(oy + i), r(ox + bw - i), r(oy + bh - i)], radius=r(outer_r - i), fill=metal)
    i = rim * 0.62
    d.rounded_rectangle([r(ox + i), r(oy + i), r(ox + bw - i), r(oy + bh - i)], radius=r(outer_r - i), fill=(138, 134, 128, 255))
    d.rounded_rectangle(
        [r(ox + rim), r(oy + rim), r(ox + bw - rim), r(oy + bh - rim)],
        radius=r(outer_r - rim), fill=(6, 6, 8, 255),
    )
    phone = big.resize((W // ss, H // ss), Image.Resampling.LANCZOS)

    sx, sy = round(ox + border), round(oy + border)
    shown = screen.copy()
    sd = ImageDraw.Draw(shown)
    iw, ih, it = 0.286 * sw, 0.084 * sw, 0.026 * sw
    sd.rounded_rectangle(((sw - iw) / 2, it, (sw + iw) / 2, it + ih), radius=ih / 2, fill=(0, 0, 0, 255))
    lens = ih * 0.32
    lx, ly = (sw + iw) / 2 - ih * 0.62, it + ih / 2
    sd.ellipse((lx - lens, ly - lens, lx + lens, ly + lens), fill=(16, 20, 30, 255))
    phone.paste(shown, (sx, sy), rounded_mask(shown.size, round(screen_r)))

    glare = Image.new("RGBA", shown.size, (0, 0, 0, 0))
    ImageDraw.Draw(glare).polygon([(0, 0), (sw * 0.62, 0), (0, sh * 0.42)], fill=(255, 255, 255, 7))
    glare.putalpha(Image.composite(glare.getchannel("A"), Image.new("L", glare.size, 0), rounded_mask(glare.size, round(screen_r))))
    phone.alpha_composite(glare, (sx, sy))
    return phone


def place_phone(canvas, screen, center_x, top, height):
    phone = iphone(screen)
    scale = height / phone.height
    phone = phone.resize((round(phone.width * scale), round(height)), Image.Resampling.LANCZOS)
    x = round(center_x - phone.width / 2)
    y = round(top)
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    alpha = phone.getchannel("A").point(lambda a: round(a * 0.30))
    tint = Image.new("RGBA", phone.size, (90, 40, 20, 0))
    tint.putalpha(alpha)
    shadow.alpha_composite(tint, (x, round(y + height * 0.025)))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(height * 0.03)))
    canvas.alpha_composite(phone, (x, y))
    return x, y, x + phone.width, y + phone.height


def phone_screen_size(height):
    """Screen pixels for a phone of this rendered height, so the screen is drawn sharp."""
    sh = height / (1 + 2 * 0.036 / SCREEN_ASPECT)
    return round(sh / SCREEN_ASPECT), round(sh)


# ---------------------------------------------------------------- benefits bar


def benefits_bar(canvas, box, items, value_size, note_size):
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    radius = min(h / 2, h * 0.32)
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((x0, y0 + h * 0.06, x1, y1 + h * 0.06), radius=radius, fill=(120, 50, 30, 46))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(h * 0.12)))
    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle(box, radius=radius, fill=WHITE + (255,))

    cell = w / len(items)
    inner = cell * 0.88
    value_faces = [fit(v, inner, 760, value_size, value_size * 0.5) for v, _ in items]
    note_faces = [fit(n, inner, 500, note_size, note_size * 0.6) for _, n in items]
    value_face = min(value_faces, key=lambda f: f.size)
    note_face = min(note_faces, key=lambda f: f.size)
    vh = measure("$0Ag", value_face)[1]
    nh = measure("Ag", note_face)[1]
    gap = h * 0.07
    top = y0 + (h - vh - gap - nh) / 2
    drawn = []
    for i, (value, note) in enumerate(items):
        cx = x0 + cell * (i + 0.5)
        drawn.append(put_text(draw, value, cx, top, value_face, RECORD if value.startswith("$") or value == "Free" else INK))
        drawn.append(put_text(draw, note, cx, top + vh + gap, note_face, INK_2))
        if i:
            dx = x0 + cell * i
            draw.line((dx, y0 + h * 0.2, dx, y1 - h * 0.2), fill=(232, 226, 222), width=max(2, round(h * 0.012)))
    return drawn


# ---------------------------------------------------------------- layouts


def inside(boxes, safe, label):
    sx, sy, sw, sh = safe
    for left, top, right, bottom in boxes:
        if left < sx or top < sy or right > sx + sw or bottom > sy + sh:
            raise SystemExit(f"{label} leaves the safe area: {left:.0f},{top:.0f}-{right:.0f},{bottom:.0f}")


def text_block(draw, lines, x, top, anchor):
    boxes = []
    y = top
    for text, size, weight, color, after in lines:
        box = put_text(draw, text, x, y, font(size, weight), color, anchor)
        boxes.append(box)
        y = box[3] + after
    return boxes, y


def screenshot(kind):
    W, H = 1320, 2868
    canvas = gradient((W, H), BG_TOP, BG_BOTTOM)
    glow(canvas, (W / 2, 1900), 640, (255, 120, 90), 70)
    draw = ImageDraw.Draw(canvas)
    if kind == "read":
        lines = (("Read your script", 118, 760, INK, 26), ("on camera.", 118, 760, INK, 34), ("The saved video is just you.", 50, 500, INK_2, 0))
        bar = PAY_BAR
    else:
        lines = (("Write the words.", 118, 760, INK, 30), ("Then press Start.", 50, 500, INK_2, 0))
        bar = PRIVACY_BAR
    _, y = text_block(draw, lines, W / 2, 150, "center")
    bar_top = y + 60
    benefits_bar(canvas, (70, bar_top, W - 70, bar_top + 220), bar, 72, 38)

    phone_top = bar_top + 220 + 90
    phone_h = H - phone_top - 70
    size = phone_screen_size(phone_h)
    screen = prompter_screen(size, WOMAN, focus_y=0.0) if kind == "read" else editor_screen(size)
    place_phone(canvas, screen, W / 2, phone_top, phone_h)
    return canvas.convert("RGB")


def bare_prompter(size):
    return prompter_screen(size, WOMAN, focus_y=0.0).convert("RGB")


def creative(size, safe, main, side, text_lines, bar, bar_h, value_size, note_size):
    canvas = gradient(size, BG_TOP, BG_BOTTOM)
    sx, sy, sw, sh = safe
    glow(canvas, (sx + main["cx"] - sx, sy + sh / 2), sh * 0.8, (255, 120, 90), 60)

    for spec in side:
        scr = phone_screen_size(spec["h"])
        screen = prompter_screen(scr, MAN, focus_y=0.0) if spec["screen"] == "man" else editor_screen(scr)
        place_phone(canvas, screen, spec["cx"], spec["top"], spec["h"])

    scr = phone_screen_size(main["h"])
    place_phone(canvas, prompter_screen(scr, WOMAN, focus_y=0.0), main["cx"], main["top"], main["h"])

    draw = ImageDraw.Draw(canvas)
    tx = main["text_x"]
    boxes, y = text_block(draw, text_lines, tx, main["text_top"], "left")
    bar_box = (tx, y + main["bar_gap"], sx + sw - 10, y + main["bar_gap"] + bar_h)
    boxes += benefits_bar(canvas, bar_box, bar, value_size, note_size)
    boxes.append(bar_box)
    inside(boxes, safe, f"{size} text")
    return canvas.convert("RGB")


def header():
    return creative(
        size=(3840, 1646),
        safe=(1097, 493, 1646, 661),
        main={"cx": 1420, "top": 120, "h": 1450, "text_x": 1800, "text_top": 520, "bar_gap": 44},
        side=(
            {"screen": "man", "cx": 560, "top": 330, "h": 1250},
            {"screen": "editor", "cx": 3290, "top": 330, "h": 1250},
        ),
        text_lines=(
            ("Read it at the lens.", 98, 760, INK, 18),
            ("The saved video is just you.", 46, 500, INK_2, 0),
        ),
        bar=PAY_BAR,
        bar_h=250,
        value_size=74,
        note_size=40,
    )


def search():
    return creative(
        size=(3840, 2560),
        safe=(836, 765, 2168, 1030),
        main={"cx": 1300, "top": 300, "h": 1980, "text_x": 1780, "text_top": 860, "bar_gap": 70},
        side=(
            {"screen": "man", "cx": 330, "top": 640, "h": 1700},
            {"screen": "editor", "cx": 3520, "top": 640, "h": 1700},
        ),
        text_lines=(
            ("Read your script", 132, 760, INK, 28),
            ("on camera.", 132, 760, INK, 30),
            ("The saved video is just you.", 56, 500, INK_2, 0),
        ),
        bar=PAY_BAR,
        bar_h=300,
        value_size=90,
        note_size=48,
    )


def save(image, path):
    image.convert("RGB").save(path, "PNG", optimize=True)
    print(path, image.size)


def main():
    save(header(), f"{ROOT}/header.png")
    save(search(), f"{ROOT}/search-results.png")
    for kind, name in (("read", "01-read-on-camera-caption.png"), ("write", "02-write-the-script-caption.png")):
        shot = screenshot(kind)
        save(shot, f"{ROOT}/iphone-6.9/{name}")
        save(shot.resize((1206, 2622), Image.Resampling.LANCZOS), f"{ROOT}/iphone-6.3/{name}")
    save(bare_prompter((1320, 2868)), f"{ROOT}/iphone-6.9/01-read-on-camera.png")
    save(bare_prompter((1206, 2622)), f"{ROOT}/iphone-6.3/01-read-on-camera.png")


if __name__ == "__main__":
    main()
