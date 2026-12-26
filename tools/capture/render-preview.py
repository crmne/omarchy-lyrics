#!/usr/bin/env python3
"""Render preview.png, the README and marketplace image, from the real UI.

tools/capture/shell.qml shows the production widget on a made-up desktop (a
stock theme's wallpaper under a stand-in for the Omarchy bar) with the reader
open beneath it, following an invented song (fixtures.json, and a cover drawn
here). The copied service reads no media player and looks nothing up. The
theme is a stock one, generated with Omarchy's own templates into a throwaway
HOME, never the theme in use here; fonts still come from ~/.config.

Quickshell is scaled to draw at exactly 3x device pixels and the windows are
grabbed directly, so nothing is resampled. It needs a running Wayland
session, since the desktop is a layer-shell surface: it is on screen for a
few seconds and never takes the keyboard. The marketplace card shows only a
band from the middle, about 2.7 times as wide as it is tall, so the bar and
the sung line sit in that band, below a title.

    tools/capture/render-preview.py [--keep DIR]
"""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFilter, ImageFont


ROOT = Path(__file__).resolve().parents[2]
TOOLS = Path(__file__).resolve().parent
OMARCHY = Path(os.environ.get("OMARCHY_PATH", "/usr/share/omarchy"))
SHELL = OMARCHY / "shell"
THEMES = OMARCHY / "themes"

THEME, WALLPAPER = "rose-pine", "1-funky-shapes.webp"
SCALE = 3
TITLE = "Lyrics Synced with Music"
TAGLINE = "The words to whatever is playing, in time with the song."


def replace_once(text, old, new):
    if text.count(old) != 1:
        sys.exit("expected exactly one %r" % old)
    return text.replace(old, new)


def fixture_service(text):
    """The service with no MPRIS source and no lookups; the host sets a player."""
    text = replace_once(text, "readonly property var players: Mpris.players ? Mpris.players.values : []",
                        "readonly property var players: []")
    text = replace_once(text, "readonly property var activePlayer: chooseActivePlayer()",
                        "property var activePlayer: null")
    text = replace_once(text, "onTriggered: root.startLookup()", "onTriggered: {}")
    text = replace_once(text, "Qt.callLater(function () { getProc.running = true })", "")
    return replace_once(text, "Qt.callLater(function () { searchProc.running = true })", "")


def draw_cover(path):
    """An abstract cover: a warm gradient with a few soft rings."""
    size = 256
    image = Image.new("RGB", (size, size))
    pixels = image.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * size)
            pixels[x, y] = (int(40 + 190 * t), int(28 + 90 * t * t), int(70 - 40 * t))
    rings = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(rings)
    for cx, cy, r, alpha in [(170, 90, 46, 150), (90, 170, 70, 90), (190, 200, 24, 200)]:
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 214, 160, alpha))
    rings = rings.filter(ImageFilter.GaussianBlur(3))
    image.paste(rings, (0, 0), rings)
    image.save(path)


def monitor_scale():
    monitors = json.loads(subprocess.check_output(["hyprctl", "monitors", "-j"]))
    focused = next((m for m in monitors if m.get("focused")), monitors[0])
    return float(focused["scale"])


def theme_colors(theme):
    colors = {}
    for line in (THEMES / theme / "colors.toml").read_text().splitlines():
        m = re.match(r'\s*([a-z_]+)\s*=\s*"(#[0-9A-Fa-f]{6})"', line)
        if m:
            colors[m.group(1)] = m.group(2)
    return colors


def fake_home(work, theme):
    """A HOME whose current theme is a stock one, rendered from templates."""
    home = Path(tempfile.mkdtemp(prefix=f"home-{theme}.", dir=work))
    state = home / ".local/state/omarchy/current"
    (state / "next-theme").mkdir(parents=True)
    (home / ".config").symlink_to(Path.home() / ".config")
    (home / ".local/share").symlink_to(Path.home() / ".local/share")
    for name in ("colors.toml", "shell.toml"):
        if (THEMES / theme / name).exists():
            shutil.copy(THEMES / theme / name, state / "next-theme" / name)
    subprocess.run([str(OMARCHY / "bin/omarchy-theme-set-templates")], check=True, stdout=subprocess.DEVNULL,
                   env=dict(os.environ, HOME=str(home), OMARCHY_PATH=str(OMARCHY)))
    if (THEMES / theme / "shell.toml").exists():
        shutil.copy(THEMES / theme / "shell.toml", state / "next-theme/shell.toml")
    (state / "next-theme").rename(state / "theme")
    return home


def run(work, wallpaper):
    """Runs the harness once; returns its output directory, geometry and log."""
    home = fake_home(work, THEME)
    cfg = work / "cfg"
    cfg.mkdir()
    (cfg / "Commons").symlink_to(SHELL / "Commons")
    (cfg / "Ui").symlink_to(SHELL / "Ui")
    shutil.copy(TOOLS / "shell.qml", cfg / "shell.qml")
    plugin = work / "plugin"
    plugin.mkdir()
    for name in ["BarWidget.qml", "LyricsView.qml", "Model.js", "Bridge.js", "Artwork.qml", "Artwork.js", "bin/artwork"]:
        (plugin / name).parent.mkdir(exist_ok=True)
        shutil.copy(ROOT / name, plugin / name)
    (plugin / "Service.qml").write_text(fixture_service((ROOT / "Service.qml").read_text()))
    cover = work / "cover.png"
    draw_cover(cover)
    out = work / "out"
    out.mkdir()
    env = dict(os.environ, HOME=str(home), XDG_CACHE_HOME=str(home / ".cache"),
               LYRICS_PREVIEW_PLUGIN=str(plugin), LYRICS_PREVIEW_OUT=str(out),
               LYRICS_PREVIEW_FIXTURES=str(TOOLS / "fixtures.json"), LYRICS_PREVIEW_COVER=str(cover),
               LYRICS_PREVIEW_WALLPAPER=str(wallpaper),
               QT_SCALE_FACTOR=f"{SCALE / monitor_scale():.6f}")
    log = subprocess.run(["timeout", "90s", "quickshell", "-p", str(cfg), "--no-color"],
                         env=env, capture_output=True, text=True)
    text = log.stdout + log.stderr
    # A script error in the plugin is a bug even when an image comes out.
    errors = [line for line in text.splitlines()
              if re.search(r"TypeError|ReferenceError|SyntaxError|is not a function|is not defined"
                           r"|not attached to a window|Unable to assign|LYRICS-ERROR", line)]
    if errors:
        sys.exit("QML errors while rendering:\n" + "\n".join(errors))
    found = {}
    for line in text.splitlines():
        for tag in ("LYRICS-GEOMETRY", "LYRICS-STATE"):
            if tag + " " in line:
                found[tag] = json.loads(line.split(tag + " ", 1)[1])
    for name in ("desktop.png", "card.png"):
        if not (out / name).exists():
            sys.exit(f"missing {name}\n{text}")
    for tag in ("LYRICS-GEOMETRY", "LYRICS-STATE"):
        if tag not in found:
            sys.exit(f"no {tag} line\n{text}")
    return out, found


def check(found):
    state = found["LYRICS-STATE"]
    if state.get("state") != "ready" or not state.get("synced") or state.get("activeIndex", -1) < 0:
        sys.exit(f"the reader is not following the song: {state}")
    print(f"sung line: {state['line']!r}, panel height {state['panelHeight']}%")


def font(size, weight="Regular"):
    for family in (f"IBM Plex Sans:style={weight}", f"sans:style={weight}"):
        path = subprocess.check_output(["fc-match", "-f", "%{file}", family], text=True)
        if path:
            return ImageFont.truetype(path, size)


def rgb(hex_):
    return tuple(int(hex_[i:i + 2], 16) for i in (1, 3, 5))


def rounded_top_left(image, radius):
    w, h = image.size
    big = 4  # drawn large and scaled down, for a smooth edge
    mask = Image.new("L", (w * big, h * big), 255)
    draw = ImageDraw.Draw(mask)
    r = radius * big
    draw.rectangle((0, 0, r, r), fill=0)
    draw.ellipse((0, 0, 2 * r, 2 * r), fill=255)
    image = image.convert("RGBA")
    image.putalpha(mask.resize((w, h), Image.LANCZOS))
    return image


def shadow(canvas, box, radius, blur, opacity):
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle(box, radius, fill=(0, 0, 0, int(255 * opacity)))
    canvas.alpha_composite(layer.filter(ImageFilter.GaussianBlur(blur)))


def hero(work):
    """The bar on a desktop, the reader open beneath it, under a title."""
    wallpaper = THEMES / THEME / "backgrounds" / WALLPAPER
    out, found = run(work, wallpaper)
    check(found)
    g = found["LYRICS-GEOMETRY"]
    desk = Image.open(out / "desktop.png").convert("RGBA")
    card = Image.open(out / "card.png").convert("RGBA")
    desk.alpha_composite(card, (round(g["card"]["x"] * SCALE), round(g["card"]["y"] * SCALE)))

    W, H, left, top = 2560, 1600, 180, 360
    colors = theme_colors(THEME)
    canvas = Image.open(wallpaper).convert("RGB")
    scale = max(W / canvas.width, H / canvas.height)
    canvas = canvas.resize((round(canvas.width * scale), round(canvas.height * scale)), Image.LANCZOS)
    x0, y0 = (canvas.width - W) // 2, (canvas.height - H) // 2
    canvas = canvas.crop((x0, y0, x0 + W, y0 + H)).filter(ImageFilter.GaussianBlur(40))
    canvas = Image.blend(canvas, Image.new("RGB", (W, H), rgb(colors["background"])), 0.72).convert("RGBA")

    # The screen's top right corner: the right part of the bar and the reader.
    view = desk.crop((desk.width - (W - left), 0, desk.width, H - top))
    shadow(canvas, (left, top, W + 60, H + 60), 30, 36, 0.55)
    canvas.alpha_composite(rounded_top_left(view, 30), (left, top))

    draw = ImageDraw.Draw(canvas)
    draw.text((left, 118), TITLE, font=font(92, "SemiBold"), fill=rgb(colors["foreground"]))
    draw.text((left + 4, 236), TAGLINE, font=font(40), fill=rgb(colors["foreground"]) + (170,))
    return canvas.convert("RGB")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--keep", help="keep the work directory here")
    args = parser.parse_args()
    work = Path(tempfile.mkdtemp(prefix="lyrics-preview."))
    try:
        image = hero(work)
        image.save(ROOT / "preview.png", optimize=True)
        print(f"preview.png: {image.width}x{image.height}")
    finally:
        if args.keep:
            shutil.copytree(work, args.keep, dirs_exist_ok=True, symlinks=True)
        shutil.rmtree(work)


if __name__ == "__main__":
    main()
