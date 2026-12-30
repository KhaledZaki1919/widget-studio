"""Read native snapshots without modifying them. Requires Pillow and NumPy.
Usage: python check-tracker-renders.py candidate [--reference trusted_same_platform]
"""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image

FIXTURES = Path(__file__).resolve().parents[1] / "ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState"


def pixels(path):
    with Image.open(path) as image:
        return np.array(image.convert("RGBA"), dtype=np.int16)


def box(layer):
    frame = layer["frame"]
    x, y, w, h = (frame[key] * 2 for key in "xywh")
    return np.s_[y:y + h, x:x + w]


def check(candidate, reference=None):
    failures = []
    images = 0
    worst = 0.0
    for name in ("daily-habits", "water"):
        spec = json.loads((FIXTURES / (name + ".json")).read_text())
        layers = spec["layers"]
        water = name == "water"
        size = (340, 340) if water else (764, 728)
        for layer in layers:
            if layer["type"] == "button" and min(layer["frame"][k] for k in "wh") < 48:
                failures.append(name + " undersized button")
        for lang in ("ar", "en"):
            for theme in ("dark", "light"):
                def read(step):
                    nonlocal images, worst
                    filename = f"{name}.{lang}.{theme}.{step}.png"
                    data = pixels(candidate / filename)
                    images += 1
                    if data.shape[:2] != size:
                        raise ValueError(f"{filename} expected 2x native canvas {size}")
                    if reference:
                        original = pixels(reference / filename)
                        if original.shape != data.shape:
                            raise ValueError(filename + " mismatched reference canvas")
                        # Allow minor rasterization noise. Fail locally even when most of the card is unchanged.
                        diff = np.max(np.abs(data - original), axis=2) > 12
                        for index, layer in enumerate(layers):
                            ratio = float(diff[box(layer)].mean())
                            worst = max(worst, ratio)
                            if ratio > 0.01:
                                failures.append(f"{filename} layer {index} changed {ratio:.2%}")
                    return data

                start = read("initial")
                for i in range(1 if water else 4):
                    delta = np.max(np.abs(start - read(f"tap-{i}")), axis=2)
                    changed = delta > 12
                    active = [0, 1, 2] if water else [0, 3 + 5 * i, 4 + 5 * i]
                    for index in active:
                        region = box(layers[index])
                        if not changed[region].any():
                            failures.append(f"{name}.{lang}.{theme} tap {i} froze layer {index}")
                        # Core Graphics rounds corners one channel level beyond the 2x edge.
                        # Ignore only that fringe. A single changed pixel elsewhere still fails.
                        if layers[index]["type"] == "progressBar":
                            y, x = region
                            fringe = np.s_[y.start-1:y.stop+1, x.start-1:x.stop+1]
                            edge = delta[fringe]
                            edge[edge <= 1] = 0
                        delta[region] = 0
                    if delta.any():
                        failures.append(f"{name}.{lang}.{theme} tap {i} changed unrelated pixels")
                    if not np.array_equal(start, read(f"undo-{i}")):
                        failures.append(f"{name}.{lang}.{theme} undo {i} mismatch")
                finished = read("complete")
                if np.array_equal(start, finished):
                    failures.append(f"{name}.{lang}.{theme} unchanged completion")
    print(f"{images} images, {len(failures)} failures")
    if reference:
        print(f"Worst regional difference {worst:.2%}")
    if failures:
        raise SystemExit("\n".join(failures))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--reference", type=Path)
    args = parser.parse_args()
    check(args.candidate, args.reference)
