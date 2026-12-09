#!/usr/bin/env python3
"""Generate the tvOS layered app icon + Top Shelf images for MediaDeck.

tvOS needs a "brand assets" bundle in the asset catalog:
  - App Icon (400x240 @1x, 800x480 @2x), layered (2-5 layers, parallax on focus)
  - App Icon - App Store (1280x768), layered
  - Top Shelf Image (1920x720 @1x, 3840x1440 @2x)
  - Top Shelf Image Wide (2320x720 @1x, 4640x1440 @2x)

Usage:  pip install pillow && python3 scripts/make_icons.py [--accent "#2E5CF2"]
Replace draw_symbol() with your own artwork if you want a custom logo.
"""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "MediaDeck" / "Resources" / "Assets.xcassets"
BRAND = CATALOG / "App Icon & Top Shelf Image.brandassets"
INFO = {"author": "xcode", "version": 1}


def hex_rgb(value):
    value = value.lstrip("#")
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def gradient(size, top, bottom):
    w, h = size
    img = Image.new("RGB", size)
    px = img.load()
    for y in range(h):
        for x in range(w):
            t = (x / w * 0.4) + (y / h * 0.6)
            px[x, y] = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return img


def fast_gradient(size, top, bottom):
    # Build a small gradient and upscale: much faster for 4K top-shelf images.
    small = gradient((max(2, size[0] // 16), max(2, size[1] // 16)), top, bottom)
    return small.resize(size, Image.BICUBIC)


def draw_symbol(size):
    """Front layer: a rounded 'screen' with a play triangle, transparent background."""
    w, h = size
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    sw, sh = int(w * 0.46), int(h * 0.50)
    x0, y0 = (w - sw) // 2, (h - sh) // 2 - int(h * 0.02)
    r = int(sh * 0.16)
    stroke = max(2, int(h * 0.035))
    d.rounded_rectangle([x0, y0, x0 + sw, y0 + sh], radius=r, outline=(255, 255, 255, 245), width=stroke)
    # stand
    d.rounded_rectangle([w // 2 - int(sw * 0.18), y0 + sh + int(h * 0.05),
                         w // 2 + int(sw * 0.18), y0 + sh + int(h * 0.05) + stroke],
                        radius=stroke // 2, fill=(255, 255, 255, 230))
    # play triangle
    cx, cy = w // 2 + int(sw * 0.03), y0 + sh // 2
    t = int(sh * 0.22)
    d.polygon([(cx - t * 0.8, cy - t), (cx - t * 0.8, cy + t), (cx + t, cy)], fill=(255, 255, 255, 255))
    shadow = layer.split()[3].filter(ImageFilter.GaussianBlur(max(1, h // 60)))
    out = Image.new("RGBA", size, (0, 0, 0, 0))
    out.paste((0, 0, 0, 90), (0, int(h * 0.015)), shadow)
    out.alpha_composite(layer)
    return out


def write_json(path, data):
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps(data, indent=2) + "\n")


def image_stack(name, base_size, scales, idiom, top, bottom):
    stack = BRAND / f"{name}.imagestack"
    layers = [("Front", lambda s: draw_symbol(s)),
              ("Back", lambda s: fast_gradient(s, top, bottom).convert("RGBA"))]
    for layer_name, painter in layers:
        layer_dir = stack / f"{layer_name}.imagestacklayer"
        imageset = layer_dir / "Content.imageset"
        images = []
        for scale in scales:
            size = (base_size[0] * scale, base_size[1] * scale)
            filename = f"{layer_name.lower()}@{scale}x.png"
            imageset.mkdir(parents=True, exist_ok=True)
            img = painter(size)
            if layer_name == "Back":
                img = img.convert("RGB")  # back layer must be opaque
            img.save(imageset / filename)
            images.append({"filename": filename, "idiom": idiom, "scale": f"{scale}x"})
        write_json(imageset, {"images": images, "info": INFO})
        write_json(layer_dir, {"info": INFO})
    write_json(stack, {"info": INFO, "layers": [{"filename": f"{n}.imagestacklayer"} for n, _ in layers]})


def top_shelf(name, base_size, top, bottom):
    imageset = BRAND / f"{name}.imageset"
    imageset.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in (1, 2):
        size = (base_size[0] * scale, base_size[1] * scale)
        img = fast_gradient(size, top, bottom).convert("RGBA")
        sym = draw_symbol((size[1] * 5 // 3, size[1]))
        img.alpha_composite(sym, ((size[0] - sym.width) // 2, 0))
        filename = f"topshelf@{scale}x.png"
        img.convert("RGB").save(imageset / filename)
        images.append({"filename": filename, "idiom": "tv", "scale": f"{scale}x"})
    write_json(imageset, {"images": images, "info": INFO})


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--accent", default="#2E5CF2", help="top-left gradient colour")
    parser.add_argument("--accent2", default="#7A2ED9", help="bottom-right gradient colour")
    args = parser.parse_args()
    top, bottom = hex_rgb(args.accent), hex_rgb(args.accent2)

    write_json(CATALOG, {"info": INFO})
    image_stack("App Icon", (400, 240), (1, 2), "tv", top, bottom)
    image_stack("App Icon - App Store", (1280, 768), (1,), "tv-marketing", top, bottom)
    top_shelf("Top Shelf Image", (1920, 720), top, bottom)
    top_shelf("Top Shelf Image Wide", (2320, 720), top, bottom)
    write_json(BRAND, {
        "assets": [
            {"filename": "App Icon - App Store.imagestack", "idiom": "tv",
             "role": "primary-app-icon", "size": "1280x768"},
            {"filename": "App Icon.imagestack", "idiom": "tv",
             "role": "primary-app-icon", "size": "400x240"},
            {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv",
             "role": "top-shelf-image-wide", "size": "2320x720"},
            {"filename": "Top Shelf Image.imageset", "idiom": "tv",
             "role": "top-shelf-image", "size": "1920x720"},
        ],
        "info": INFO,
    })
    print(f"Icons written to {BRAND}")


if __name__ == "__main__":
    main()
