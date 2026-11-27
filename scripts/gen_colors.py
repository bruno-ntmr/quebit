#!/usr/bin/env python3
"""Generates the color sets in QueBit/Assets.xcassets (light + dark variants).

Edit COLORS and re-run:  python3 scripts/gen_colors.py
"""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent / "QueBit" / "Assets.xcassets"

# name: (light, dark)
COLORS = {
    # Brand: amber of the magnet's arrow. Red stays reserved for errors.
    "AccentColor": ("#B45309", "#F5A524"),
    # torrent status
    "Status/StatusDownloading": ("#B45309", "#FBBF24"),
    "Status/StatusSeeding": ("#0F8A5F", "#34D399"),
    "Status/StatusStalled": ("#64748B", "#94A3B8"),
    "Status/StatusStopped": ("#6E6E73", "#98989D"),
    "Status/StatusQueued": ("#6E6E73", "#A1A1A6"),
    "Status/StatusChecking": ("#7C3AED", "#A78BFA"),
    "Status/StatusMoving": ("#2563EB", "#60A5FA"),
    "Status/StatusError": ("#DC2626", "#F87171"),
    "Status/PiecePartial": ("#F3C98B", "#7A5A1E"),
    "Status/ProgressEnd": ("#D97706", "#F59E0B"),
    # file type glyphs
    "Glyph/GlyphVideo": ("#7C3AED", "#C4B5FD"),
    "Glyph/GlyphDisc": ("#2563EB", "#7DD3FC"),
    "Glyph/GlyphArchive": ("#C2410C", "#FDBA74"),
    "Glyph/GlyphAudio": ("#DB2777", "#F9A8D4"),
    "Glyph/GlyphFolder": ("#B45309", "#FCD34D"),
    "Glyph/GlyphOther": ("#6E6E73", "#A1A1A6"),
    # colored icon set
    "Icon/IconAll": ("#B45309", "#FBBF24"),
    "Icon/IconCompleted": ("#0F8A5F", "#34D399"),
    "Icon/IconActive": ("#D97706", "#FBBF24"),
    "Icon/IconInactive": ("#8E8E93", "#8E8E93"),
    "Icon/IconCategory": ("#B45309", "#FCD34D"),
    "Icon/IconTag": ("#7C3AED", "#C4B5FD"),
    "Icon/IconTracker": ("#5E5E63", "#A1A1A6"),
    "Icon/IconPlay": ("#0F8A5F", "#34D399"),
    "Icon/IconDelete": ("#DC2626", "#F87171"),
    "Icon/IconAltSpeed": ("#2563EB", "#60A5FA"),
    "Icon/IconServer": ("#DC2626", "#F87171"),
}

INFO = {"author": "xcode", "version": 1}


def components(hex_color: str) -> dict:
    h = hex_color.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))
    return {
        "color-space": "srgb",
        "components": {"alpha": "1.000", "red": f"{r:.3f}", "green": f"{g:.3f}", "blue": f"{b:.3f}"},
    }


def write(path: pathlib.Path, data: dict) -> None:
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps(data, indent=2) + "\n")


def main() -> None:
    write(ROOT, {"info": INFO})
    for folder in {name.split("/")[0] for name in COLORS if "/" in name}:
        write(ROOT / folder, {"info": INFO, "properties": {"provides-namespace": False}})
    for name, (light, dark) in COLORS.items():
        write(ROOT / f"{name}.colorset", {
            "colors": [
                {"color": components(light), "idiom": "universal"},
                {"appearances": [{"appearance": "luminosity", "value": "dark"}],
                 "color": components(dark), "idiom": "universal"},
            ],
            "info": INFO,
        })
    # AppIcon.appiconset is produced by scripts/make_icon.swift.
    print(f"wrote {len(COLORS)} colors to {ROOT}")


if __name__ == "__main__":
    main()
