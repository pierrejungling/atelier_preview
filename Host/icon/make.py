#!/usr/bin/env python3
"""Régénère Host/AppIcon.icns depuis icon.html. Demande Google Chrome et la police Timeless."""
import os, subprocess, tempfile, shutil
HERE = os.path.dirname(os.path.abspath(__file__))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
with tempfile.TemporaryDirectory() as tmp:
    png = os.path.join(tmp, "icon.png")
    subprocess.run([CHROME, "--headless", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                    f"--user-data-dir={tmp}/profil", "--default-background-color=00000000", "--window-size=1024,1024",
                    "--virtual-time-budget=3000", f"--screenshot={png}", f"file://{HERE}/icon.html"],
                   check=True, timeout=90, capture_output=True)
    iconset = os.path.join(tmp, "AppIcon.iconset")
    os.mkdir(iconset)
    for s in (16, 32, 128, 256, 512):
        for k, suffix in ((1, ""), (2, "@2x")):
            subprocess.run(["sips", "-z", str(s * k), str(s * k), png, "--out",
                            f"{iconset}/icon_{s}x{s}{suffix}.png"], check=True, capture_output=True)
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(HERE, "..", "AppIcon.icns")], check=True)
    if os.environ.get("APERCU_PNG"):
        shutil.copy(png, os.environ["APERCU_PNG"])
print("OK Host/AppIcon.icns")
