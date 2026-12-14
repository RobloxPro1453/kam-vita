# Generates the LiveArea images (8-bit palette PNGs, as the Vita requires).
#   python make_images.py <KaM Remake ic_launcher.png> <ttf font>
# icon0.png comes from the KaM Remake Android launcher icon (AGPL-3.0, same as this port).
import sys
from PIL import Image, ImageDraw, ImageFont

icon_src, font_path = sys.argv[1], sys.argv[2]
here = __file__.rsplit("/", 1)[0].rsplit("\\", 1)[0]

PARCHMENT = (201, 176, 122)
INK = (52, 36, 20)
RED = (140, 30, 24)


def save(img, path):
    img.convert("RGB").quantize(colors=256, method=Image.Quantize.MEDIANCUT).save(path, optimize=True)


def parchment(w, h):
    img = Image.new("RGB", (w, h), PARCHMENT)
    d = ImageDraw.Draw(img)
    # darker edges
    for i in range(24):
        c = tuple(int(v * (0.70 + 0.30 * i / 24)) for v in PARCHMENT)
        d.rectangle([i, i, w - 1 - i, h - 1 - i], outline=c)
    return img


def centered(d, w, y, text, font, fill):
    tw = d.textlength(text, font=font)
    d.text(((w - tw) / 2, y), text, font=font, fill=fill)


# icon0.png 128x128
icon = Image.open(icon_src).convert("RGB").resize((128, 128), Image.LANCZOS)
save(icon, f"{here}/icon0.png")

# bg.png 840x500
bg = parchment(840, 500)
d = ImageDraw.Draw(bg)
centered(d, 840, 150, "Knights and Merchants", ImageFont.truetype(font_path, 58), INK)
centered(d, 840, 225, "Remake", ImageFont.truetype(font_path, 44), RED)
d.line([300, 300, 540, 300], fill=INK, width=2)
centered(d, 840, 318, "PS Vita port", ImageFont.truetype(font_path, 30), INK)
save(bg, f"{here}/livearea/contents/bg.png")

# startup.png 280x158
st = parchment(280, 158)
d = ImageDraw.Draw(st)
centered(d, 280, 40, "KaM Remake", ImageFont.truetype(font_path, 34), INK)
centered(d, 280, 92, "Start", ImageFont.truetype(font_path, 26), RED)
save(st, f"{here}/livearea/contents/startup.png")

# splash.z 960x544: boot screen, zlib-compressed raw RGB (vitamain.c draws a progress bar
# into the empty frame at y 440..454, x 280..680)
import zlib
sp = parchment(960, 544)
d = ImageDraw.Draw(sp)
centered(d, 960, 150, "Knights and Merchants", ImageFont.truetype(font_path, 66), INK)
centered(d, 960, 234, "Remake", ImageFont.truetype(font_path, 50), RED)
d.line([340, 316, 620, 316], fill=INK, width=2)
centered(d, 960, 334, "PS Vita port", ImageFont.truetype(font_path, 32), INK)
d.rectangle([276, 436, 684, 458], outline=INK, width=2)
with open(f"{here}/../splash.z", "wb") as f:
    f.write(zlib.compress(sp.convert("RGB").tobytes(), 9))
