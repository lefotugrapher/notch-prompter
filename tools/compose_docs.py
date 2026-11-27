# Builds the README images in docs/ from raw window captures (transparent PNGs from `screencapture -o -l`).
import sys, glob, os
from PIL import Image, ImageDraw, ImageFilter, ImageFont
SH = sys.argv[1]            # folder with following_1.png, hover_1.png, controls_1.png, controls_2.png, auto_1.png, gif/
OUT = sys.argv[2]
F = lambda w, s: ImageFont.truetype(f"/Library/Fonts/SF-Pro-Display-{w}.otf", s)

def wallpaper(W, H):
    img = Image.new("RGB", (W, H))
    top, bot = (28, 34, 64), (86, 52, 92)
    d = ImageDraw.Draw(img)
    for y in range(H):
        t = y / H; d.line([(0, y), (W, y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)))
    blobs = Image.new("RGBA", (W, H), (0, 0, 0, 0)); b = ImageDraw.Draw(blobs)
    b.ellipse([W * 0.05, H * 0.45, W * 0.45, H * 1.2], fill=(242, 166, 59, 70))
    b.ellipse([W * 0.6, H * 0.1, W * 1.05, H * 0.9], fill=(80, 140, 255, 60))
    img = Image.alpha_composite(img.convert("RGBA"), blobs.filter(ImageFilter.GaussianBlur(160)))
    # menu bar (no real apps/text: generic pills)
    mb = Image.new("RGBA", (W, 98), (20, 20, 26, 150)); img.alpha_composite(mb, (0, 0))
    d = ImageDraw.Draw(img)
    x = 60
    for w in (34, 120, 70, 70, 80, 96, 70):
        d.rounded_rectangle([x, 36, x + w, 62], 8, fill=(255, 255, 255, 60)); x += w + 34
    x = W - 60
    for w in (150, 40, 40, 40, 40):
        x -= w; d.rounded_rectangle([x, 36, x + w, 62], 8, fill=(255, 255, 255, 60)); x -= 30
    return img

def label(img, xy, text, anchor_xy=None, align="left", size=38, color=(255, 255, 255, 235)):
    d = ImageDraw.Draw(img); f = F("Semibold", size)
    x, y = xy
    bb = d.textbbox((0, 0), text, font=f); w = bb[2] - bb[0]
    tx = x - w if align == "right" else x
    pad = 18
    d.rounded_rectangle([tx - pad, y - 12, tx + w + pad, y + size + 14], 18, fill=(0, 0, 0, 150))
    d.text((tx, y), text, font=f, fill=color)
    if anchor_xy:
        sx = tx + w + pad if align == "left" and anchor_xy[0] > tx else tx - pad
        if align == "right": sx = tx + w + pad
        else: sx = tx - pad
        sy = y + size / 2 + 2
        d.line([(sx, sy), anchor_xy], fill=(242, 166, 59, 255), width=5)
        ax, ay = anchor_xy; d.ellipse([ax - 9, ay - 9, ax + 9, ay + 9], fill=(242, 166, 59, 255))

def title(img, text, sub):
    d = ImageDraw.Draw(img); W, H = img.size
    d.text((90, H - 190), text, font=F("Bold", 64), fill=(255, 255, 255))
    d.text((92, H - 108), sub, font=F("Medium", 36), fill=(255, 255, 255, 190))

def stage(panel, W=2560, H=1240):
    img = wallpaper(W, H); px = (W - panel.width) // 2; img.alpha_composite(panel, (px, 0)); return img, px

def save(img, name):
    img.convert("RGB").save(os.path.join(OUT, name), quality=92); print("wrote", name)

def tag(img, y, text, edge_x, side, size=38):
    """Label beside the panel/window with a short horizontal leader that stops at its edge (never over text)."""
    d = ImageDraw.Draw(img); f = F("Semibold", size)
    w = d.textbbox((0, 0), text, font=f)[2]; pad = 20; gap = 70
    tx = edge_x - gap - w - pad if side == "left" else edge_x + gap + pad
    d.rounded_rectangle([tx - pad, y - size / 2 - 14, tx + w + pad, y + size / 2 + 14], 20, fill=(0, 0, 0, 155))
    d.text((tx, y - size / 2 - 4), text, font=f, fill=(255, 255, 255, 240))
    x0 = tx + w + pad if side == "left" else tx - pad
    d.line([(x0, y), (edge_x, y)], fill=(242, 166, 59, 255), width=5)
    d.ellipse([edge_x - 9, y - 9, edge_x + 9, y + 9], fill=(242, 166, 59, 255))

# 1. voice following
p = Image.open(f"{SH}/following_1.png").convert("RGBA")
img, px = stage(p)
L, R = px, px + p.width
tag(img, 150, "The camera is in the notch above", R, "right", 34)
tag(img, 250, "Lines you've already read", L, "left")
tag(img, 377, "Words you've said turn white", L, "left")
tag(img, 377, "Words still to say stay grey", R, "right")
tag(img, 560, "The next 5 lines", R, "right")
tag(img, 712, "What it heard you say", R, "right")
title(img, "It follows your voice", "Read at your own pace. Stop and it waits. Retake a line and it stays put. Move on and it follows.")
save(img, "01-follows-your-voice.jpg")

# 2. hover controls: the panel, plus a zoomed strip of the buttons with a label under each
p = Image.open(f"{SH}/hover_1.png").convert("RGBA")
img, px = stage(p, H=1500)
bar = p.crop((345, 686, 935, 740)); Z = 3
bar = bar.resize((bar.width * Z, bar.height * Z), Image.LANCZOS)
bx, by = (2560 - bar.width) // 2, 880
d = ImageDraw.Draw(img)
d.rounded_rectangle([bx - 30, by - 24, bx + bar.width + 30, by + bar.height + 24], 40, fill=(0, 0, 0, 235))
img.alpha_composite(bar, (bx, by))
d.rounded_rectangle([px + 335, 682, px + 945, 744], 18, outline=(242, 166, 59, 255), width=4)
d.line([(px + 640, 744), (px + 640, by - 24)], fill=(242, 166, 59, 160), width=3)
names = [(377, "Start"), (433, "Back"), (495, "Play /\npause"), (558, "Next"), (624, "Text\nsmaller"), (680, "Text\nbigger"), (767, "Voice /\nAuto"), (845, "All\ncontrols"), (902, "Close")]
f = F("Semibold", 30)
for x, t in names:
    cx = bx + (x - 345) * Z
    d.line([(cx, by + bar.height + 26), (cx, by + bar.height + 60)], fill=(242, 166, 59, 255), width=4)
    for k, ln in enumerate(t.split("\n")):
        w = d.textbbox((0, 0), ln, font=f)[2]
        d.text((cx - w / 2, by + bar.height + 70 + k * 38), ln, font=f, fill=(255, 255, 255, 235))
title(img, "Hover the notch for controls", "Everything you need while recording, right under the camera. No window to switch to.")
save(img, "02-hover-controls.jpg")

# 3. control window on its own, labels beside it
cw = Image.open(f"{SH}/controls_2.png").convert("RGBA")
img = wallpaper(2560, 1760)
wx, wy = 700, 200
sh = Image.new("RGBA", img.size, (0, 0, 0, 0)); ImageDraw.Draw(sh).rounded_rectangle([wx + 20, wy + 30, wx + cw.width + 20, wy + cw.height + 30], 40, fill=(0, 0, 0, 150))
img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(40))); img.alpha_composite(cw, (wx, wy))
L, R = wx, wx + cw.width
tag(img, wy + 125, "Paste a script or open a file", R, "right", 32)
tag(img, wy + 460, "Edit it right here", L, "left")
tag(img, wy + 326, "Use / and // for breaths and pauses", L, "left", 34)
tag(img, wy + 912, "Play, pause, skip lines", L, "left")
tag(img, wy + 912, "Voice-follow or Auto-scroll", R, "right", 32)
tag(img, wy + 1115, "Text size, speed, width, context", L, "left", 34)
tag(img, wy + 1253, "Shortcuts work in any app", R, "right", 30)
title(img, "", "")
save(img, "03-control-window.jpg")

# 4. auto scroll
p = Image.open(f"{SH}/auto_1.png").convert("RGBA")
img, px = stage(p)
tag(img, 712, "Moving at the speed you set", px, "left")
title(img, "Or let it scroll on its own", "Auto-scroll moves at a speed you pick (words per minute) and holds a little longer at //.")
save(img, "04-auto-scroll.jpg")

# 5. demo GIF frames -> composited on wallpaper strip
frames = sorted(glob.glob(f"{SH}/gif/f*.png"))
bg = wallpaper(1600, 560)
out = []
for f in frames:
    fr = Image.open(f).convert("RGBA").resize((800, 494))
    im = bg.copy(); im.alpha_composite(fr, ((1600 - 800) // 2, 0)); out.append(im.convert("RGB").resize((960, 336)))
out[0].save(os.path.join(OUT, "demo.gif"), save_all=True, append_images=out[1:], duration=150, loop=0, optimize=True)
print("wrote demo.gif", len(out), "frames")
