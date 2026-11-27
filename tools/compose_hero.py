# Hero banner for the README: the same line at three moments, words lighting up as you speak.
import sys, os
from PIL import Image, ImageDraw, ImageFilter, ImageFont
SH, OUT = sys.argv[1], sys.argv[2]
F = lambda w, s: ImageFont.truetype(f"/Library/Fonts/SF-Pro-Display-{w}.otf", s)
W, H = 2560, 1260
img = Image.new("RGB", (W, H)); d = ImageDraw.Draw(img)
for y in range(H):
    t = y / H; d.line([(0, y), (W, y)], fill=(int(22 + 40 * t), int(24 + 18 * t), int(44 + 38 * t)))
img = img.convert("RGBA")
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0)); g = ImageDraw.Draw(glow)
g.ellipse([W * 0.25, -300, W * 0.75, 500], fill=(242, 166, 59, 60))
img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(180)))
d = ImageDraw.Draw(img)

def center(text, y, font, fill):
    w = d.textbbox((0, 0), text, font=font)[2]; d.text(((W - w) / 2, y), text, font=font, fill=fill)
center("It moves with your voice.", 70, F("Bold", 112), (255, 255, 255))
center("No scroll speed to set. Talk, and the words light up as you say them.", 215, F("Medium", 44), (255, 255, 255, 200))

shots = [("hero_2_2.png", "“When I…”", "two words in"), ("hero_2_4.png", "“…talk, the…”", "it keeps up as you go"), ("hero_2_9.png", "“…light up as I…”", "one word left, then the next line")]
y = 330
for i, (f, said, note) in enumerate(shots):
    p = Image.open(os.path.join(SH, f)).convert("RGBA")
    c = p.crop((40, 318, 1240, 436))                     # just the current line, full width
    sw = 1640; c = c.resize((sw, int(c.height * sw / c.width)), Image.LANCZOS)
    x = W - 140 - sw
    sh = Image.new("RGBA", img.size, (0, 0, 0, 0)); ImageDraw.Draw(sh).rounded_rectangle([x - 30, y - 6, x + sw + 30, y + c.height + 26], 34, fill=(0, 0, 0, 140))
    img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(24)))
    ImageDraw.Draw(img).rounded_rectangle([x - 30, y - 20, x + sw + 30, y + c.height + 20], 34, fill=(0, 0, 0, 255))
    img.alpha_composite(c, (x, y))
    lx = 150; cy = y + c.height // 2
    d.ellipse([lx, cy - 52, lx + 24, cy - 28], fill=(255, 69, 69))
    d.text((lx + 40, cy - 62), "You say", font=F("Medium", 34), fill=(255, 255, 255, 160))
    d.text((lx, cy - 16), said, font=F("Semibold", 50), fill=(242, 166, 59))
    d.text((lx, cy + 48), note, font=F("Medium", 30), fill=(255, 255, 255, 130))
    y += c.height + 90

center("Stop and it waits.   Retake a line and it stays put.   Skip ahead and it follows.", 1110, F("Semibold", 44), (255, 255, 255, 235))
center("Speech is recognised on your Mac. Nothing is uploaded.", 1180, F("Medium", 34), (255, 255, 255, 150))
img.convert("RGB").save(os.path.join(OUT, "00-moves-with-your-voice.jpg"), quality=92)
print("ok")
