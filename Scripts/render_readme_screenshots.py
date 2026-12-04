#!/usr/bin/env python3
"""Render the README gallery from the screenshots the app ships in its guide.

The guide's images (Vela/Resources/GuideScreenshots.xcassets) are raw
simulator captures: 16-bit PNGs, square-cornered and flush with the edge. On
GitHub that reads badly in the light theme, where a white page has no visible
boundary. This script keeps the pixels, trims the bit depth to 8 bits per
channel and adds only presentation -- transparent margin, rounded corners, a
hairline border and a soft shadow -- so the README shows the real surface
with an edge.

Usage: python -I Scripts/render_readme_screenshots.py
"""

from pathlib import Path
import sys

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Vela" / "Resources" / "GuideScreenshots.xcassets"
DESTINATION = ROOT / "docs" / "images"

MARGIN = 14
RADIUS = 18
BORDER = 2
SHADOW_BLUR = 12
SHADOW_OFFSET = 5
SHADOW_OPACITY = 40
BORDER_COLOR = (128, 128, 128, 96)
SUPERSAMPLE = 4

SHOTS = {
    "iphone-home.png": "guide-phone-home",
    "iphone-browser.png": "guide-phone-browser",
    "iphone-tabs.png": "guide-phone-tabs",
    "iphone-menu.png": "guide-phone-menu",
    "iphone-settings.png": "guide-phone-settings",
    "iphone-private.png": "guide-phone-private",
    "ipad-home.png": "guide-pad-home",
    "ipad-tabs.png": "guide-pad-tabs",
    "ipad-menu.png": "guide-pad-menu",
    "ipad-settings.png": "guide-pad-settings",
}


def rounded_mask(size, radius):
    """An antialiased rounded-rectangle mask, drawn oversized and reduced."""
    mask = Image.new("L", (size[0] * SUPERSAMPLE, size[1] * SUPERSAMPLE), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, mask.width - 1, mask.height - 1),
        radius=radius * SUPERSAMPLE,
        fill=255,
    )
    return mask.resize(size, Image.LANCZOS)


def compose(picture, radius, bordered):
    """Float a picture on a transparent margin with rounded corners."""
    inner = (picture.width, picture.height)
    canvas_size = (inner[0] + MARGIN * 2, inner[1] + MARGIN * 2)

    # The shadow follows the picture's outline, not the padded canvas.
    shadow_alpha = Image.new("L", canvas_size, 0)
    shadow_alpha.paste(rounded_mask(inner, radius), (MARGIN, MARGIN))
    shadow_alpha = shadow_alpha.filter(ImageFilter.GaussianBlur(SHADOW_BLUR))
    shadow_alpha = shadow_alpha.point(lambda value: value * SHADOW_OPACITY // 255)
    shadow = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    shadow.putalpha(shadow_alpha)
    shifted = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    shifted.paste(shadow, (0, SHADOW_OFFSET))

    canvas = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    canvas.alpha_composite(shifted)

    picture = picture.convert("RGBA")
    picture.putalpha(rounded_mask(inner, radius))
    canvas.alpha_composite(picture, (MARGIN, MARGIN))

    # A hairline border sits on the picture's edge, so it reads in both themes.
    if bordered:
        scale = SUPERSAMPLE
        border = Image.new("RGBA", (canvas_size[0] * scale, canvas_size[1] * scale), (0, 0, 0, 0))
        ImageDraw.Draw(border).rounded_rectangle(
            (
                MARGIN * scale,
                MARGIN * scale,
                (MARGIN + inner[0]) * scale - 1,
                (MARGIN + inner[1]) * scale - 1,
            ),
            radius=radius * scale,
            outline=BORDER_COLOR,
            width=BORDER * scale,
        )
        canvas.alpha_composite(border.resize(canvas_size, Image.LANCZOS))
    return canvas


def render(name):
    source = SOURCE / f"{name}.imageset" / "Screenshot.png"
    if not source.exists():
        sys.exit(f"missing guide screenshot: {source}")

    with Image.open(source) as original:
        picture = original.convert("RGB")
    return compose(picture, RADIUS, bordered=True)


def main():
    DESTINATION.mkdir(parents=True, exist_ok=True)
    for filename, name in SHOTS.items():
        rendered = render(name)
        rendered.save(DESTINATION / filename, optimize=True)
        print(f"{filename:24s} {rendered.width}x{rendered.height}")

    # The icon is drawn rounded the way iOS masks it on the Home Screen.
    icon_source = ROOT / "Vela" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
    with Image.open(icon_source) as original:
        icon = compose(original.convert("RGB").resize((256, 256), Image.LANCZOS), 56, bordered=False)
    icon.save(DESTINATION / "app-icon.png", optimize=True)
    print(f"{'app-icon.png':24s} {icon.width}x{icon.height}")


if __name__ == "__main__":
    main()
