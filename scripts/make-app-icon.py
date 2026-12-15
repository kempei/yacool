# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "shapely"]
# ///
"""アプリのアイコン (Resources/AppIcon.icon) を作る。

色の違う 2 枚のガラス (原文と訳文) が重なって、角と長い毛のヤクの顔と Yacool の Y になる。
使い方: uv run scripts/make-app-icon.py
"""
import json
import re
from pathlib import Path

import numpy as np
from shapely.geometry import Polygon

ICON = Path(__file__).resolve().parent.parent / "Resources/AppIcon.icon"

# 左の角から右下の毛先へ流れる 1 枚。もう 1 枚は左右を反転したもの
BLADE = "M214 58C90 290 180 440 348 530C462 592 490 790 620 980C796 800 780 524 606 412C484 334 294 310 214 58Z"
TIP_RADIUS = 20  # 先の丸み
SMOOTHING = 26  # 丸みの始まりをならす長さ

BLUE = ("#42D3F5", "#4A73FF", "#6A55F0")
PINK = ("#FF9E66", "#FF5FAF", "#9A5CFF")


def flatten(path, steps=160):
    """M と C だけのパスを点の列にする"""
    points = []
    for command, args in re.findall(r"([MC])([^MCZ]*)", path):
        v = list(map(float, args.split()))
        if command == "M":
            points.append((v[0], v[1]))
            continue
        for k in range(0, len(v), 6):
            p = np.array([points[-1], v[k : k + 2], v[k + 2 : k + 4], v[k + 4 : k + 6]])
            for t in np.linspace(0, 1, steps + 1)[1:]:
                b = np.array([(1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t**3])
                points.append(tuple(b @ p))
    return points


def rounded(path):
    """尖った先を丸めてから、輪郭に沿ってならす (丸みの始まりが角張らないように)"""
    ring = Polygon(flatten(path)).buffer(0).buffer(-TIP_RADIUS, 64).buffer(TIP_RADIUS, 64).exterior
    n = int(ring.length / 2)
    points = np.array([ring.interpolate(ring.length * k / n).coords[0] for k in range(n)])
    frequency = np.fft.fftfreq(n, d=ring.length / n)
    weight = np.exp(-2 * (np.pi * frequency * SMOOTHING) ** 2)
    points = np.real(np.fft.ifft(np.fft.fft(points, axis=0) * weight[:, None], axis=0))
    return np.array(Polygon(points).simplify(0.12).exterior.coords[:-1])


def layer(points, colors, start, end, opacity):
    stops = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in zip((0, 0.5, 1), colors))
    path = "M" + "L".join(f"{x:.1f} {y:.1f}" for x, y in points) + "Z"
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="{start[0]}" y1="{start[1]}" x2="{end[0]}" y2="{end[1]}">{stops}</linearGradient></defs>
<g transform="translate(512 512) scale(.91) translate(-512 -518)"><path d="{path}" fill="url(#g)" fill-opacity="{opacity}"/></g>
</svg>
"""


def group(name, opacity, translucency):
    return {
        "name": name,
        "layers": [{
            "name": name, "image-name": f"{name}.svg", "glass": True,
            # 色付き表示では明るさだけが使われるので、白くして沈まないようにする
            "fill-specializations": [{"appearance": "tinted", "value": {"solid": f"extended-gray:1.00000,{opacity:.5f}"}}],
        }],
        "shadow": {"kind": "layer-color", "opacity": 0.5},
        "translucency": {"enabled": True, "value": translucency},
        "specular": True,
    }


def main():
    blade = rounded(BLADE)
    mirrored = blade * [-1, 1] + [1024, 0]
    assets = ICON / "Assets"
    assets.mkdir(parents=True, exist_ok=True)
    (assets / "front.svg").write_text(layer(blade, BLUE, (200, 120), (620, 900), 0.86))
    (assets / "back.svg").write_text(layer(mirrored, PINK, (824, 120), (404, 900), 1))
    icon = {
        "fill": {"linear-gradient": ["srgb:1.00000,1.00000,1.00000,1.00000", "srgb:0.83529,0.87451,0.96471,1.00000"]},
        "groups": [group("front", 0.9, 0.4), group("back", 0.75, 0.2)],
        "supported-platforms": {"squares": "shared"},
    }
    (ICON / "icon.json").write_text(json.dumps(icon, indent=2) + "\n")


if __name__ == "__main__":
    main()
