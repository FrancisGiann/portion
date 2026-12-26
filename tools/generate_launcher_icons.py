"""Regenerate legacy launcher PNGs and the mask preview with ImageMagick 7."""

from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "android/app/src/main/res"
ANDROID = "{http://schemas.android.com/apk/res/android}"


def foreground_paths():
    vector = ET.parse(RES / "drawable/ic_launcher_foreground.xml").getroot()
    paths = []
    for path in vector:
        attrs = path.attrib
        fill = attrs.get(ANDROID + "fillColor", "#000000")
        if fill == "@android:color/transparent":
            fill = "none"
        style = f'fill="{fill}"'
        if ANDROID + "strokeColor" in attrs:
            style += (
                f' stroke="{attrs[ANDROID + "strokeColor"]}"'
                f' stroke-width="{attrs[ANDROID + "strokeWidth"]}"'
                f' stroke-linecap="{attrs[ANDROID + "strokeLineCap"]}"'
            )
        paths.append(f'<path d="{attrs[ANDROID + "pathData"]}" {style}/>')
    return "".join(paths)


def render(svg, output, size):
    # Rasterize at higher resolution before downsampling the legacy assets.
    with tempfile.TemporaryDirectory() as temporary:
        source = Path(temporary) / "icon.svg"
        source.write_text(svg, encoding="utf-8")
        subprocess.run(
            ["magick", "-background", "none", f"RSVG:{source}",
             "-filter", "Lanczos", "-resize", size, f"PNG32:{output}"],
            check=True,
        )


def main():
    paths = foreground_paths()
    colors = ET.parse(RES / "values/colors.xml").getroot()
    background = next(
        color.text for color in colors if color.get("name") == "tracker_background"
    )
    for name, shape in (
        ("ic_launcher", f'<rect x="18" y="18" width="72" height="72" rx="15" fill="{background}"/>'),
        ("ic_launcher_round", f'<circle cx="54" cy="54" r="36" fill="{background}"/>'),
    ):
        svg = (
            '<svg xmlns="http://www.w3.org/2000/svg" width="864" height="864" '
            f'viewBox="18 18 72 72">{shape}{paths}</svg>'
        )
        for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                              ("xxhdpi", 144), ("xxxhdpi", 192)):
            render(svg, RES / f"mipmap-{density}/{name}.png", f"{size}x{size}")

    masks = (
        '<rect x="0" y="0" width="72" height="72" rx="16"/>',
        '<circle cx="36" cy="36" r="36"/>',
        '<path d="M36 0 C62 0 72 10 72 36 S62 72 36 72 S0 62 0 36 S10 0 36 0Z"/>',
    )
    definitions = "".join(f'<clipPath id="m{i}">{mask}</clipPath>'
                          for i, mask in enumerate(masks))
    icons = "".join(
        f'<g transform="translate({12 + i * 88} 12)" clip-path="url(#m{i})">'
        f'<rect width="72" height="72" fill="{background}"/>'
        f'<g transform="translate(-18 -18)">{paths}</g></g>'
        for i in range(len(masks))
    )
    preview = (
        '<svg xmlns="http://www.w3.org/2000/svg" width="560" height="192" '
        f'viewBox="0 0 272 96"><defs>{definitions}</defs>'
        f'<rect width="272" height="96" fill="#24262B"/>{icons}</svg>'
    )
    render(preview, ROOT / "branding/launcher-preview.png", "544x192")


if __name__ == "__main__":
    main()
