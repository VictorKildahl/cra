#!/usr/bin/env python3
"""Takes the macOS 27 features (refraction, the specular highlight inside a group) out of an Icon Composer icon's
icon.json, in place, so Xcode 26's actool and ictool can read it. For day-to-day builds on an older Xcode only: a
release ships the icons as designed (scripts/compile-app-icon.sh, scripts/compile-layered-app-icons.sh).
  scripts/icon-without-macos27-features.py <icon dir>/icon.json
"""
import json
import sys

path = sys.argv[1]
icon = json.load(open(path))
icon.pop("features", None)
for group in icon.get("groups", []):
    if isinstance(group.get("specular"), str):
        group["specular"] = True
json.dump(icon, open(path, "w"), indent=2)
