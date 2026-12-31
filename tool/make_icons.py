"""Makes every icon from art/phyle-icon.png. Needs Pillow."""
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ART = Image.open(ROOT / "art/phyle-icon.png").convert("RGB")
NAVY = ART.resize((1, 1), Image.BOX, box=(0, 0, 40, 40)).getpixel((0, 0))


def design_box():
    """Where the drawing is, without the plain background around it."""
    off = ImageChops.difference(ART, Image.new("RGB", ART.size, NAVY)).convert("L")
    return off.point(lambda v: 255 if v > 60 else 0).getbbox()


LEFT, TOP, RIGHT, BOTTOM = design_box()
CENTRE = (LEFT + RIGHT) / 2, (TOP + BOTTOM) / 2
SPAN = max(RIGHT - LEFT, BOTTOM - TOP)


def square(size, fill):
    """The drawing across `fill` of a square, on its own background."""
    half = SPAN / fill / 2
    box = [round(v) for v in (CENTRE[0] - half, CENTRE[1] - half, CENTRE[0] + half, CENTRE[1] + half)]
    out = Image.new("RGB", (box[2] - box[0],) * 2, NAVY)
    out.paste(ART, (-box[0], -box[1]))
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
    save(rounded(s, 0.84 if s <= 32 else 0.74, margin=0.04 if s <= 32 else 0.098),
         f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{s}.png")

res = "android/app/src/main/res"
for name, scale in dict(mdpi=1, hdpi=1.5, xhdpi=2, xxhdpi=3, xxxhdpi=4).items():
    save(tile(round(48 * scale)), f"{res}/mipmap-{name}/ic_launcher.png")
    # Android cuts its own shape out of two layers, and shows the middle two
    # thirds. The edge fades so that no box shows on the background.
    size = round(108 * scale)
    layer = square(size, 0.47).convert("RGBA")
    fade = Image.new("L", (size, size), 0)
    edge = size // 12
    ImageDraw.Draw(fade).rectangle((edge, edge, size - edge, size - edge), fill=255)
    layer.putalpha(fade.filter(ImageFilter.GaussianBlur(edge / 3)))
    save(layer, f"{res}/mipmap-{name}/ic_launcher_foreground.png")
(ROOT / res / "values/ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    f'    <color name="ic_launcher_background">#{"%02X%02X%02X" % NAVY}</color>\n</resources>\n')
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
save(square(180, 0.7), "docs/icon-home.png")  # iPhone home screen, which rounds it
print("background", "#%02X%02X%02X" % NAVY, "drawing", (LEFT, TOP, RIGHT, BOTTOM))
