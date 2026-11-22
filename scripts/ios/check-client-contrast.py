#!/usr/bin/env python3
"""Check representative GRUNTR client color pairs without a simulator."""
import json
import re
from pathlib import Path

APP = Path(__file__).resolve().parents[2] / "FWB-iOS-App" / "FWBCoach"


def asset(name, dark=False):
    variants = json.loads((APP / "Assets.xcassets" / (name + ".colorset") / "Contents.json").read_text())["colors"]
    color = next((v for v in variants if v.get("appearances", []) == [{"appearance": "luminosity", "value": "dark"}]), variants[0]) if dark else variants[0]
    components = color["color"]["components"]
    return tuple(int(components[channel], 16) for channel in ("red", "green", "blue"))


def rgb(value):
    return tuple((value >> shift) & 255 for shift in (16, 8, 0))


def contrast(foreground, background):
    def luminance(color):
        def linear(channel):
            normalized = channel / 255
            return normalized / 12.92 if normalized <= 0.04045 else ((normalized + 0.055) / 1.055) ** 2.4
        return sum(w * linear(channel) for w, channel in zip((0.2126, 0.7152, 0.0722), color))
    low, high = sorted((luminance(foreground), luminance(background)))
    return (high + 0.05) / (low + 0.05)


def blend(foreground, background, alpha):
    return tuple(f * alpha + b * (1 - alpha) for f, b in zip(foreground, background))


def check(dark):
    mode = "dark" if dark else "light"
    src = (APP / "BrandStyle.swift").read_text()
    statuses = {name: rgb(int(d if dark else l, 16)) for name, l, d in re.findall(
        r"static let (\w+) = Adaptive\(light: (0x[\da-fA-F]+), dark: (0x[\da-fA-F]+)\)", src)}
    assert set(statuses) == {"attention", "warmUp", "drop", "timed", "danger", "success", "inputBorder"}
    pairs = []
    surfaces = [asset(name, dark) for name in ("Canvas", "Surface", "SurfaceSoft")]
    gold = asset("BrandPrimary", dark)

    def pair(name, fg, bg, minimum=4.5):
        ratio = contrast(fg, bg)
        assert ratio >= minimum, f"{mode} {name}: {ratio:.2f} < {minimum:.1f}"
        pairs.append((name, ratio, minimum))

    for bg in surfaces:
        for name, fg in statuses.items():
            minimum = 3 if name == "inputBorder" else 4.5
            pair(name, fg, bg, minimum)
            if name not in {"inputBorder", "attention"}:
                pair(name + " on status fill", fg, blend(fg, bg, 0.12))
        for role in ("TextMuted", "Ink"):
            fill = blend(gold, bg, 0.24)
            pair(role, asset(role, dark), bg)
            pair(role + " on workout highlight", asset(role, dark), fill)
        if not dark:
            pair("system links", asset("AccentColor"), bg)
    pair("primary action", asset("BrandPrimaryInk"), gold)
    minimum_text = min(r for _, r, limit in pairs if limit == 4.5)
    minimum_outline = min(r for _, r, limit in pairs if limit == 3)
    print(f"{mode}: {len(pairs)} passing pairs; worst text {minimum_text:.2f}:1; input outline {minimum_outline:.2f}:1")


check(False)
check(True)
