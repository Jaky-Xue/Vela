#!/usr/bin/env python3
"""Render flagship studio hardware mockups and hero showcase for README.md.

Reads the real simulator captures stored in
`Vela/Resources/GuideScreenshots.xcassets` and wraps them in precision-crafted
iPhone Pro (Titanium) and iPad Pro (Space Black Aluminum) device frames with:

- Supersampled 4x antialiased bezels, metallic highlights, and side buttons
- Authentic Dynamic Island (iPhone) and TrueDepth lens (iPad) details
- Adaptive Home Indicator matching screen luminance
- Realistic iOS sheet compositing for menu panels over dimmed browser backdrops
- Multi-layer diffused studio ambient shadows transparent to Light & Dark GitHub
- A flagship multi-device studio hero banner (`docs/images/hero-showcase.png`)

Usage: python -I Scripts/render_readme_screenshots.py
"""

from pathlib import Path
import math
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageChops

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Vela" / "Resources" / "GuideScreenshots.xcassets"
DESTINATION = ROOT / "docs" / "images"

SUPERSAMPLE = 3

PHONE_SHOTS = {
    "iphone-home.png": ("guide-phone-home", None),
    "iphone-browser.png": ("guide-phone-browser", None),
    "iphone-tabs.png": ("guide-phone-tabs", None),
    "iphone-menu.png": ("guide-phone-menu", "guide-phone-browser"),
    "iphone-settings.png": ("guide-phone-settings", None),
    "iphone-private.png": ("guide-phone-private", None),
}

PAD_SHOTS = {
    "ipad-home.png": ("guide-pad-home", None),
    "ipad-browser.png": ("guide-pad-browser", None),
    "ipad-tabs.png": ("guide-pad-tabs", None),
    "ipad-menu.png": ("guide-pad-menu", "guide-pad-home"),
    "ipad-settings.png": ("guide-pad-settings", None),
}


def load_guide(name: str) -> Image.Image:
    path = SOURCE / f"{name}.imageset" / "Screenshot.png"
    if not path.exists():
        sys.exit(f"missing guide screenshot: {path}")
    with Image.open(path) as img:
        return img.convert("RGB")


def rounded_mask(size: tuple[int, int], radius: float, scale: int = SUPERSAMPLE) -> Image.Image:
    w, h = size
    mask = Image.new("L", (w * scale, h * scale), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, mask.width - 1, mask.height - 1),
        radius=radius * scale,
        fill=255,
    )
    return mask.resize(size, Image.LANCZOS)


def make_linear_gradient(
    size: tuple[int, int],
    c0: tuple[int, int, int],
    c1: tuple[int, int, int],
    angle_deg: float = 135.0,
) -> Image.Image:
    """Fast smooth RGB linear gradient via small projected strip + bicubic upscale."""
    w, h = size
    small_w, small_h = max(64, w // 8), max(64, h // 8)
    rad = math.radians(angle_deg)
    dx, dy = math.cos(rad), math.sin(rad)
    # Normalize projection across [0, 1]
    corners = [0.0, dx, dy, dx + dy]
    lo, hi = min(corners), max(corners)
    span = max(hi - lo, 1e-6)

    img = Image.new("RGB", (small_w, small_h))
    px = img.load()
    for y in range(small_h):
        ny = y / max(small_h - 1, 1)
        for x in range(small_w):
            nx = x / max(small_w - 1, 1)
            t = max(0.0, min(1.0, (nx * dx + ny * dy - lo) / span))
            r = int(c0[0] + (c1[0] - c0[0]) * t)
            g = int(c0[1] + (c1[1] - c0[1]) * t)
            b = int(c0[2] + (c1[2] - c0[2]) * t)
            px[x, y] = (r, g, b)
    return img.resize(size, Image.BICUBIC)


def average_luma(image: Image.Image, box: tuple[int, int, int, int]) -> float:
    crop = image.crop(box).convert("L").resize((16, 16), Image.BILINEAR)
    getter = getattr(crop, "get_flattened_data", crop.getdata)
    data = list(getter())
    return sum(data) / max(len(data), 1)


def composite_phone_sheet(sheet: Image.Image, backdrop: Image.Image) -> Image.Image:
    """Place a bottom-sheet capture cleanly inside a full-height iPhone screen."""
    w, h = backdrop.size
    base = backdrop.copy().convert("RGBA")
    # Subtle dimming veil behind the rising sheet (authentic iOS presentation)
    veil = Image.new("RGBA", (w, h), (10, 14, 24, 92))
    base.alpha_composite(veil)

    # Fit sheet horizontally if needed and round its top corners
    if sheet.width != w:
        target_h = int(round(sheet.height * (w / sheet.width)))
        sheet = sheet.resize((w, target_h), Image.LANCZOS)
    sh = min(sheet.height, h - 108)
    if sheet.height > sh:
        sheet = sheet.crop((0, 0, w, sh))

    sheet_rgba = sheet.convert("RGBA")
    # Round only top corners cleanly using oversized rounded rect mask
    radius = 44
    mask = Image.new("L", (w * 2, sh * 2), 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle((0, 0, w * 2 - 1, sh * 2 + radius * 2), radius=radius * 2, fill=255)
    mask = mask.resize((w, sh), Image.LANCZOS)
    sheet_rgba.putalpha(mask)

    # Subtle top shadow above the sheet edge
    y_top = h - sh
    shadow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle((0, y_top - 4, w - 1, h + 40), radius=radius, fill=(0, 0, 0, 68))
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    base.alpha_composite(shadow)
    base.alpha_composite(sheet_rgba, (0, y_top))
    return base.convert("RGB")


def composite_pad_sheet(sheet: Image.Image, backdrop: Image.Image) -> Image.Image:
    """Place an iPad modal menu sheet centered over a dimmed iPad backdrop."""
    w, h = backdrop.size
    base = backdrop.copy().convert("RGBA")
    veil = Image.new("RGBA", (w, h), (10, 14, 24, 98))
    base.alpha_composite(veil)

    max_w = int(w * 0.78)
    max_h = int(h * 0.80)
    scale = min(max_w / sheet.width, max_h / sheet.height)
    sw = int(round(sheet.width * scale))
    sh = int(round(sheet.height * scale))
    card = sheet.resize((sw, sh), Image.LANCZOS).convert("RGBA")
    radius = 36
    card.putalpha(rounded_mask((sw, sh), radius))

    x0 = (w - sw) // 2
    y0 = (h - sh) // 2
    shadow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (x0, y0 + 10, x0 + sw, y0 + sh + 10), radius=radius, fill=(0, 0, 0, 96)
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(28))
    base.alpha_composite(shadow)
    base.alpha_composite(card, (x0, y0))

    # Crisp glass rim around modal card
    rim = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(rim).rounded_rectangle(
        (x0, y0, x0 + sw - 1, y0 + sh - 1),
        radius=radius,
        outline=(255, 255, 255, 130),
        width=2,
    )
    base.alpha_composite(rim)
    return base.convert("RGB")


def add_dual_shadow(
    canvas_size: tuple[int, int],
    body_rect: tuple[int, int, int, int],
    outer_radius: float,
) -> Image.Image:
    """Multi-layer Apple-style studio drop shadow (contact + diffused ambient)."""
    w, h = canvas_size
    x0, y0, x1, y1 = body_rect
    bw, bh = x1 - x0, y1 - y0
    mask = rounded_mask((bw, bh), outer_radius)

    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))

    # Layer 1: Wide soft ambient floor shadow
    ambient_alpha = Image.new("L", (w, h), 0)
    ambient_alpha.paste(mask, (x0, y0 + 26))
    ambient_alpha = ambient_alpha.filter(ImageFilter.GaussianBlur(34))
    ambient_alpha = ambient_alpha.point(lambda v: int(v * 0.28))
    ambient = Image.new("RGBA", (w, h), (8, 12, 24, 255))
    ambient.putalpha(ambient_alpha)
    layer.alpha_composite(ambient)

    # Layer 2: Tighter directional contact shadow
    contact_alpha = Image.new("L", (w, h), 0)
    contact_alpha.paste(mask, (x0, y0 + 10))
    contact_alpha = contact_alpha.filter(ImageFilter.GaussianBlur(12))
    contact_alpha = contact_alpha.point(lambda v: int(v * 0.24))
    contact = Image.new("RGBA", (w, h), (6, 10, 20, 255))
    contact.putalpha(contact_alpha)
    layer.alpha_composite(contact)

    return layer


def render_iphone_frame(screen: Image.Image) -> Image.Image:
    """Wrap an iPhone @2x screen in a precision Natural Titanium iPhone Pro bezel."""
    sw, sh = screen.size  # 786 x 1704
    bezel = 26            # Black OLED border
    frame_rim = 11        # Brushed titanium metallic rail
    pad_x = 64
    pad_top = 44
    pad_bottom = 84

    body_w = sw + (bezel + frame_rim) * 2
    body_h = sh + (bezel + frame_rim) * 2
    canvas_w = body_w + pad_x * 2
    canvas_h = body_h + pad_top + pad_bottom

    x0 = pad_x
    y0 = pad_top
    x1 = x0 + body_w
    y1 = y0 + body_h

    screen_r = 92
    bezel_r = screen_r + bezel
    outer_r = bezel_r + frame_rim

    canvas = add_dual_shadow((canvas_w, canvas_h), (x0, y0, x1, y1), outer_r)

    # Subtle machined titanium side buttons (protruding 4px outside chassis)
    btn_layer = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(btn_layer)
    btn_color = (146, 144, 138, 255)
    btn_hi = (206, 204, 198, 220)
    # Left: Action button + Vol Up + Vol Down
    for by, bh in [(y0 + 272, 68), (y0 + 388, 126), (y0 + 544, 126)]:
        bd.rounded_rectangle((x0 - 5, by, x0 + 4, by + bh), radius=3, fill=btn_color)
        bd.line((x0 - 4, by + 4, x0 - 4, by + bh - 4), fill=btn_hi, width=1)
    # Right: Side Power button
    bd.rounded_rectangle((x1 - 4, y0 + 416, x1 + 5, y0 + 602), radius=3, fill=btn_color)
    bd.line((x1 + 4, y0 + 420, x1 + 4, y0 + 598), fill=btn_hi, width=1)
    canvas.alpha_composite(btn_layer)

    # Titanium metallic outer shell with directional sheen
    metal = make_linear_gradient((body_w, body_h), (192, 189, 182), (96, 94, 90), angle_deg=142)
    metal_rgba = metal.convert("RGBA")
    metal_rgba.putalpha(rounded_mask((body_w, body_h), outer_r))
    canvas.alpha_composite(metal_rgba, (x0, y0))

    # Crisp inner metallic chamfer highlight
    s = SUPERSAMPLE
    chamfer = Image.new("RGBA", (body_w * s, body_h * s), (0, 0, 0, 0))
    cd = ImageDraw.Draw(chamfer)
    cd.rounded_rectangle(
        (2 * s, 2 * s, (body_w - 2) * s - 1, (body_h - 2) * s - 1),
        radius=(outer_r - 2) * s,
        outline=(245, 243, 238, 135),
        width=2 * s,
    )
    canvas.alpha_composite(chamfer.resize((body_w, body_h), Image.LANCZOS), (x0, y0))

    # Matte obsidian glass bezel
    bx, by = x0 + frame_rim, y0 + frame_rim
    bw, bh = sw + bezel * 2, sh + bezel * 2
    bezel_img = Image.new("RGBA", (bw, bh), (14, 15, 18, 255))
    bezel_img.putalpha(rounded_mask((bw, bh), bezel_r))
    canvas.alpha_composite(bezel_img, (bx, by))

    # Actual app screen clipped to exact OLED corner radius
    sx, sy = bx + bezel, by + bezel
    scr = screen.convert("RGBA")
    scr.putalpha(rounded_mask((sw, sh), screen_r))
    canvas.alpha_composite(scr, (sx, sy))

    # Dynamic Island (subtle, authentic proportions centered near top of screen)
    di_w, di_h = 224, 62
    di_x = sx + (sw - di_w) // 2
    di_y = sy + 20
    di_layer = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    dd = ImageDraw.Draw(di_layer)
    dd.rounded_rectangle(
        (di_x, di_y, di_x + di_w, di_y + di_h),
        radius=di_h // 2,
        fill=(10, 10, 12, 255),
        outline=(38, 40, 46, 175),
        width=1,
    )
    # Subtle front camera lens glint inside Dynamic Island
    lens_cx = di_x + di_w - 38
    lens_cy = di_y + di_h // 2
    dd.ellipse((lens_cx - 12, lens_cy - 12, lens_cx + 12, lens_cy + 12), fill=(20, 24, 34, 255))
    dd.ellipse((lens_cx - 6, lens_cy - 6, lens_cx + 6, lens_cy + 6), fill=(36, 54, 92, 190))
    dd.ellipse((lens_cx - 3, lens_cy - 4, lens_cx, lens_cy - 1), fill=(150, 195, 255, 165))
    canvas.alpha_composite(di_layer)

    # Adaptive iOS Home Indicator positioned cleanly in the bottom safe strip
    luma = average_luma(screen, (sw // 4, sh - 60, sw * 3 // 4, sh - 8))
    bar_color = (24, 26, 32, 155) if luma > 130 else (244, 246, 252, 175)
    hi_w, hi_h = 264, 8
    hi_x = sx + (sw - hi_w) // 2
    hi_y = sy + sh - 16
    hi_layer = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    ImageDraw.Draw(hi_layer).rounded_rectangle(
        (hi_x, hi_y, hi_x + hi_w, hi_y + hi_h),
        radius=hi_h // 2,
        fill=bar_color,
    )
    canvas.alpha_composite(hi_layer)

    # Micro inner glass border around the OLED screen for razor-sharp edge
    inner_rim = Image.new("RGBA", (sw * s, sh * s), (0, 0, 0, 0))
    ImageDraw.Draw(inner_rim).rounded_rectangle(
        (0, 0, sw * s - 1, sh * s - 1),
        radius=screen_r * s,
        outline=(255, 255, 255, 42),
        width=2,
    )
    canvas.alpha_composite(inner_rim.resize((sw, sh), Image.LANCZOS), (sx, sy))

    return canvas


def render_ipad_frame(screen: Image.Image) -> Image.Image:
    """Wrap an iPad @2x screen in a precision Space-Black Aluminum iPad Pro bezel."""
    sw, sh = screen.size  # 1640 x 1880
    bezel = 46
    frame_rim = 12
    pad_x = 74
    pad_top = 48
    pad_bottom = 92

    body_w = sw + (bezel + frame_rim) * 2
    body_h = sh + (bezel + frame_rim) * 2
    canvas_w = body_w + pad_x * 2
    canvas_h = body_h + pad_top + pad_bottom

    x0 = pad_x
    y0 = pad_top
    x1 = x0 + body_w
    y1 = y0 + body_h

    screen_r = 40
    bezel_r = screen_r + bezel
    outer_r = bezel_r + frame_rim

    canvas = add_dual_shadow((canvas_w, canvas_h), (x0, y0, x1, y1), outer_r)

    # Space-black anodized aluminum shell
    metal = make_linear_gradient((body_w, body_h), (126, 130, 138), (52, 55, 62), angle_deg=140)
    metal_rgba = metal.convert("RGBA")
    metal_rgba.putalpha(rounded_mask((body_w, body_h), outer_r))
    canvas.alpha_composite(metal_rgba, (x0, y0))

    # Crisp chamfered metallic highlight
    s = 2
    chamfer = Image.new("RGBA", (body_w * s, body_h * s), (0, 0, 0, 0))
    ImageDraw.Draw(chamfer).rounded_rectangle(
        (2 * s, 2 * s, (body_w - 2) * s - 1, (body_h - 2) * s - 1),
        radius=(outer_r - 2) * s,
        outline=(225, 230, 240, 110),
        width=2 * s,
    )
    canvas.alpha_composite(chamfer.resize((body_w, body_h), Image.LANCZOS), (x0, y0))

    # Precision black bezel
    bx, by = x0 + frame_rim, y0 + frame_rim
    bw, bh = sw + bezel * 2, sh + bezel * 2
    bezel_img = Image.new("RGBA", (bw, bh), (14, 15, 18, 255))
    bezel_img.putalpha(rounded_mask((bw, bh), bezel_r))
    canvas.alpha_composite(bezel_img, (bx, by))

    # Screen content
    sx, sy = bx + bezel, by + bezel
    scr = screen.convert("RGBA")
    scr.putalpha(rounded_mask((sw, sh), screen_r))
    canvas.alpha_composite(scr, (sx, sy))

    # Subtle front camera dot centered in top bezel
    cam_cx = bx + bw // 2
    cam_cy = by + bezel // 2
    cam_layer = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    cd = ImageDraw.Draw(cam_layer)
    cd.ellipse((cam_cx - 9, cam_cy - 9, cam_cx + 9, cam_cy + 9), fill=(26, 30, 40, 255))
    cd.ellipse((cam_cx - 4, cam_cy - 4, cam_cx + 4, cam_cy + 4), fill=(52, 76, 128, 185))
    canvas.alpha_composite(cam_layer)

    # Adaptive iPad Home Indicator
    luma = average_luma(screen, (sw // 3, sh - 48, sw * 2 // 3, sh - 6))
    bar_color = (24, 26, 32, 155) if luma > 130 else (244, 246, 252, 175)
    hi_w, hi_h = 340, 10
    hi_x = sx + (sw - hi_w) // 2
    hi_y = sy + sh - 20
    hi_layer = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    ImageDraw.Draw(hi_layer).rounded_rectangle(
        (hi_x, hi_y, hi_x + hi_w, hi_y + hi_h),
        radius=hi_h // 2,
        fill=bar_color,
    )
    canvas.alpha_composite(hi_layer)

    return canvas


def render_hero_showcase(
    ipad_tabs: Image.Image,
    iphone_home: Image.Image,
    iphone_browser: Image.Image,
    iphone_tabs: Image.Image,
    iphone_private: Image.Image,
) -> Image.Image:
    """Create a flagship Apple-studio multi-device hero banner for README top."""
    w, h = 2360, 1020
    card_radius = 48

    # Deep refined luminous aurora studio backdrop that looks iconic on BOTH
    # GitHub Light and GitHub Dark themes.
    bg = make_linear_gradient((w, h), (13, 20, 38), (22, 36, 66), angle_deg=128).convert("RGBA")

    # Soft radial ambient glows behind the device cluster
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((80, -140, 1180, 880), fill=(56, 130, 246, 88))
    gd.ellipse((1160, 40, 2280, 1080), fill=(6, 182, 212, 74))
    gd.ellipse((840, 200, 1660, 980), fill=(99, 102, 241, 66))
    glow = glow.filter(ImageFilter.GaussianBlur(145))
    bg.alpha_composite(glow)

    # Subtle specular top-edge sheen across the hero card
    sheen = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    sd.ellipse((-220, -520, w + 220, 320), fill=(255, 255, 255, 24))
    sheen = sheen.filter(ImageFilter.GaussianBlur(80))
    bg.alpha_composite(sheen)

    def scaled(img: Image.Image, target_h: int) -> Image.Image:
        tw = int(round(img.width * (target_h / img.height)))
        return img.resize((tw, target_h), Image.LANCZOS)

    # Clean, non-cluttered 5-device showcase with generous breathing room so
    # every device's chrome and typography stay legible without harsh clipping.
    d_pad = scaled(ipad_tabs, 800)
    d_home = scaled(iphone_home, 760)
    d_browser = scaled(iphone_browser, 855)
    d_tabs = scaled(iphone_tabs, 760)
    d_private = scaled(iphone_private, 710)

    # Paste back-to-front with graceful spacing across the 2360px studio stage
    bg.alpha_composite(d_pad, (52, 138))
    bg.alpha_composite(d_private, (1910, 182))
    bg.alpha_composite(d_home, (775, 162))
    bg.alpha_composite(d_tabs, (1525, 162))
    bg.alpha_composite(d_browser, (1120, 94))

    # Clip hero stage to rounded card with subtle luminous hairline border
    bg.putalpha(rounded_mask((w, h), card_radius, scale=2))

    border = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(border).rounded_rectangle(
        (1, 1, w - 2, h - 2),
        radius=card_radius,
        outline=(255, 255, 255, 58),
        width=2,
    )
    bg.alpha_composite(border)

    # Outer transparent margin + subtle ambient lift
    margin = 24
    out_w, out_h = w + margin * 2, h + margin * 2
    out = Image.new("RGBA", (out_w, out_h), (0, 0, 0, 0))
    sh_alpha = Image.new("L", (out_w, out_h), 0)
    sh_alpha.paste(rounded_mask((w, h), card_radius, scale=2), (margin, margin + 8))
    sh_alpha = sh_alpha.filter(ImageFilter.GaussianBlur(16))
    sh_alpha = sh_alpha.point(lambda v: int(v * 0.22))
    sh_layer = Image.new("RGBA", (out_w, out_h), (8, 12, 24, 255))
    sh_layer.putalpha(sh_alpha)
    out.alpha_composite(sh_layer)
    out.alpha_composite(bg, (margin, margin))
    return out


def render_app_icon() -> Image.Image:
    icon_source = ROOT / "Vela" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
    with Image.open(icon_source) as original:
        pic = original.convert("RGBA").resize((256, 256), Image.LANCZOS)

    radius = 58
    margin = 22
    cw, ch = 256 + margin * 2, 256 + margin * 2
    mask = rounded_mask((256, 256), radius)
    pic.putalpha(mask)

    canvas = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    sh_alpha = Image.new("L", (cw, ch), 0)
    sh_alpha.paste(mask, (margin, margin + 8))
    sh_alpha = sh_alpha.filter(ImageFilter.GaussianBlur(14))
    sh_alpha = sh_alpha.point(lambda v: int(v * 0.28))
    sh = Image.new("RGBA", (cw, ch), (8, 16, 36, 255))
    sh.putalpha(sh_alpha)
    canvas.alpha_composite(sh)
    canvas.alpha_composite(pic, (margin, margin))

    rim = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    ImageDraw.Draw(rim).rounded_rectangle(
        (margin, margin, margin + 255, margin + 255),
        radius=radius,
        outline=(255, 255, 255, 90),
        width=1,
    )
    canvas.alpha_composite(rim)
    return canvas


def main():
    DESTINATION.mkdir(parents=True, exist_ok=True)
    rendered_frames: dict[str, Image.Image] = {}

    for filename, (guide_name, backdrop_name) in PHONE_SHOTS.items():
        raw = load_guide(guide_name)
        if backdrop_name is not None:
            raw = composite_phone_sheet(raw, load_guide(backdrop_name))
        framed = render_iphone_frame(raw)
        rendered_frames[filename] = framed
        # Downscale cleanly to crisp @2x GitHub presentation width (~540px)
        out = framed.resize((540, int(round(framed.height * (540 / framed.width)))), Image.LANCZOS)
        out.save(DESTINATION / filename, optimize=True)
        print(f"{filename:24s} {out.width}x{out.height}")

    for filename, (guide_name, backdrop_name) in PAD_SHOTS.items():
        raw = load_guide(guide_name)
        if backdrop_name is not None:
            raw = composite_pad_sheet(raw, load_guide(backdrop_name))
        framed = render_ipad_frame(raw)
        rendered_frames[filename] = framed
        # Crisp high-res iPad mockup (~860px wide)
        out = framed.resize((860, int(round(framed.height * (860 / framed.width)))), Image.LANCZOS)
        out.save(DESTINATION / filename, optimize=True)
        print(f"{filename:24s} {out.width}x{out.height}")

    hero = render_hero_showcase(
        ipad_tabs=rendered_frames["ipad-tabs.png"],
        iphone_home=rendered_frames["iphone-home.png"],
        iphone_browser=rendered_frames["iphone-browser.png"],
        iphone_tabs=rendered_frames["iphone-tabs.png"],
        iphone_private=rendered_frames["iphone-private.png"],
    )
    hero_out = hero.resize((1600, int(round(hero.height * (1600 / hero.width)))), Image.LANCZOS)
    hero_out.save(DESTINATION / "hero-showcase.png", optimize=True)
    print(f"{'hero-showcase.png':24s} {hero_out.width}x{hero_out.height}")

    icon = render_app_icon()
    icon.save(DESTINATION / "app-icon.png", optimize=True)
    print(f"{'app-icon.png':24s} {icon.width}x{icon.height}")


if __name__ == "__main__":
    main()
