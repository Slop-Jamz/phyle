"""Makes every icon from art/phyle-icon.png. Needs Pillow."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ART = Image.open(ROOT / "art/phyle-icon.png").convert("RGB")
WIDTH, HEIGHT = ART.size
GREEN = ART.getchannel("G")


def design_box():
    """Where the drawing is. The background is dark, the corners are white."""
    inside = (WIDTH // 16, HEIGHT // 5, WIDTH * 15 // 16, HEIGHT * 4 // 5)
    box = GREEN.crop(inside).point(lambda v: 255 if v > 90 else 0).getbbox()
    return tuple(v + inside[k % 2] for k, v in enumerate(box))


LEFT, TOP, RIGHT, BOTTOM = design_box()
CENTRE = (LEFT + RIGHT) / 2, (TOP + BOTTOM) / 2
SPAN = max(RIGHT - LEFT, BOTTOM - TOP)


def blend(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def shade(y):
    """The background's own colour at a height, from beside the drawing."""
    strip = ART.crop((WIDTH // 2 - 100, y - 20, WIDTH // 2 + 100, y + 20))
    return strip.resize((1, 1), Image.BOX).getpixel((0, 0))


ABOVE, BELOW = shade(HEIGHT // 20), shade(HEIGHT * 19 // 20)
MIDDLE = blend(ABOVE, BELOW, 0.5)


def square(size, fill):
    """The drawing across `fill` of a square, on the same soft background."""
    side = round(SPAN / fill)
    column = Image.new("RGB", (1, side))
    for y in range(side):
        column.putpixel((0, y), blend(ABOVE, BELOW, y / side))
    out = column.resize((side, side))
    # The drawing keeps a little of its own background, which fades out.
    pad = SPAN // 40
    keep = (LEFT - pad, TOP - pad, RIGHT + pad, BOTTOM + pad)
    piece = ART.crop(keep)
    mask = Image.new("L", piece.size, 0)
    ImageDraw.Draw(mask).rectangle((pad // 2, pad // 2, piece.width - pad // 2, piece.height - pad // 2), fill=255)
    out.paste(piece, (round(side / 2 - CENTRE[0] + keep[0]), round(side / 2 - CENTRE[1] + keep[1])),
              mask.filter(ImageFilter.GaussianBlur(pad / 5)))
    return out.resize((size, size), Image.LANCZOS)


def rounded(size, fill, margin=0.0, corner=0.22):
    """The same, as a rounded tile with clear corners."""
    inner = round(size * (1 - 2 * margin))
    big = inner * 8
    mask = Image.new("L", (big, big), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, big - 1, big - 1), big * corner, fill=255)
    tile = square(inner, fill).convert("RGBA")
    tile.putalpha(mask.resize((inner, inner), Image.LANCZOS))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(tile, ((size - inner) // 2,) * 2)
    return out


def tile(size):
    # Small ones need the drawing as large as it gets.
    return rounded(size, 0.88 if size <= 32 else 0.8 if size <= 64 else 0.74)


def save(image, path):
    path = ROOT / path
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, optimize=True)


sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
tiles = [tile(s) for s in sizes]
tiles[-1].save(ROOT / "windows/runner/resources/app_icon.ico", append_images=tiles[:-1],
               sizes=[(s, s) for s in sizes])
for s in (16, 32, 64, 128, 256, 512, 1024):  # Macs expect a margin
    save(rounded(s, 0.86 if s <= 32 else 0.74, margin=0.04 if s <= 32 else 0.098),
         f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{s}.png")

res = "android/app/src/main/res"
for name, scale in dict(mdpi=1, hdpi=1.5, xhdpi=2, xxhdpi=3, xxxhdpi=4).items():
    save(tile(round(48 * scale)), f"{res}/mipmap-{name}/ic_launcher.png")
    # Android cuts its own shape out of this, from the middle two thirds.
    layer = square(round(108 * scale), 0.46)
    save(layer, f"{res}/mipmap-{name}/ic_launcher_foreground.png")
(ROOT / res / "values/ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    f'    <color name="ic_launcher_background">#{"%02X%02X%02X" % MIDDLE}</color>\n</resources>\n')
adaptive = ROOT / res / "mipmap-anydpi-v26/ic_launcher.xml"
adaptive.parent.mkdir(exist_ok=True)
adaptive.write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background"/>\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
    '</adaptive-icon>\n')

save(tile(256), "assets/icon.png")  # in the app
save(tile(112), "docs/icon.png")  # on the web page
save(square(180, 0.72), "docs/icon-home.png")  # iPhone home screen, which rounds it
save(square(512, 0.72), "store/icon-512.png")  # Google Play, which rounds it
print("background", ABOVE, BELOW, "drawing", (LEFT, TOP, RIGHT, BOTTOM))
