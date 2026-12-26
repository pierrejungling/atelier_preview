#!/usr/bin/env python3
"""Construit « Atelier Preview.app » avec les seuls Command Line Tools (signature locale)."""
import os, platform, plistlib, shutil, subprocess, glob

ROOT = os.path.dirname(os.path.abspath(__file__))
# Hors de Documents : la synchronisation y ajoute des attributs que codesign refuse.
BUILD = os.path.expanduser("~/Library/Caches/atelier-preview-build")
APP = os.path.join(BUILD, "Atelier Preview.app")
ID = "be.lagravisterie.apercu"
VERSION = "1.0"

# identifiant propre à l'atelier -> (description, extensions de fichier)
OWN = {
    "dxf": ("Dessin DXF", ["dxf"]),
    "3mf": ("Modele 3MF", ["3mf"]),
    "glb": ("Modele 3D glTF", ["glb"]),
    "lbrn": ("Projet LightBurn", ["lbrn", "lbrn2"]),
    "lbart": ("Bibliotheque LightBurn", ["lbart"]),
    "gcode": ("G-code", ["gcode", "gc", "nc", "ngc"]),
    "dwg": ("Dessin DWG", ["dwg"]),
    "pes": ("Broderie PES", ["pes", "pec"]),
    "dst": ("Broderie DST", ["dst"]),
    "exp": ("Broderie EXP", ["exp"]),
    "jef": ("Broderie JEF", ["jef"]),
    "vp3": ("Broderie VP3", ["vp3"]),
}
# Identifiants déjà définis ailleurs. SVG, STL, AI et PDF ne sont volontairement pas listés.
OTHERS = ["com.bambulab.3mf", "org.khronos.glb", "com.adobe.encapsulated-postscript", "com.apple.disk-image-cdr",
          "com.apple.symbol-export"]  # .exp : ce type d'Xcode passe devant la broderie EXP
TYPES = [f"{ID}.{k}" for k in OWN] + OTHERS

def plist(path, data):
    with open(path, "wb") as f:
        plistlib.dump(data, f)

def base(name, ident, exe, kind):
    return {"CFBundleName": name, "CFBundleDisplayName": name, "CFBundleIdentifier": ident,
            "CFBundleExecutable": exe, "CFBundlePackageType": kind, "CFBundleVersion": VERSION,
            "CFBundleShortVersionString": VERSION, "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleSupportedPlatforms": ["MacOSX"], "LSMinimumSystemVersion": "14.0"}

def run(*a):
    subprocess.run(a, check=True)

shutil.rmtree(BUILD, ignore_errors=True)
os.makedirs(os.path.join(APP, "Contents", "MacOS"))
sources = sorted(glob.glob(os.path.join(ROOT, "Sources", "*.swift")))
swiftc = ["swiftc", "-O", "-target", f"{platform.machine()}-apple-macosx14.0"]

ent = os.path.join(BUILD, "sandbox.entitlements")
plist(ent, {"com.apple.security.app-sandbox": True})

# Les 3MF et les GLB ont leur propre aperçu : une vraie vue 3D.
TYPES_3D = ["com.bambulab.3mf", f"{ID}.3mf", f"{ID}.glb", "org.khronos.glb"]

for kind, point, cls in [("Thumbnail", "com.apple.quicklook.thumbnail", "ThumbnailProvider"),
                         ("Preview", "com.apple.quicklook.preview", "PreviewProvider"),
                         ("Preview3D", "com.apple.quicklook.preview", "Preview3DController")]:
    ext = os.path.join(APP, "Contents", "PlugIns", f"Atelier{kind}.appex")
    os.makedirs(os.path.join(ext, "Contents", "MacOS"))
    run(*swiftc, "-application-extension", "-parse-as-library", "-module-name", f"Atelier{kind}",
        *sources, os.path.join(ROOT, "Extensions", f"{kind}.swift"),
        "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
        "-o", os.path.join(ext, "Contents", "MacOS", f"Atelier{kind}"))
    info = base(f"Atelier Preview ({kind})", f"{ID}.{kind.lower()}", f"Atelier{kind}", "XPC!")
    attrs = {"QLSupportedContentTypes": TYPES}
    if kind == "Preview":
        attrs["QLSupportedContentTypes"] = [t for t in TYPES if t not in TYPES_3D]
    if kind == "Preview3D":
        attrs = {"QLSupportedContentTypes": TYPES_3D, "QLSupportsSearchableItems": False}
    elif kind == "Preview":
        attrs.update({"QLIsDataBasedPreview": True, "QLSupportsSearchableItems": False})
    else:
        attrs["QLThumbnailMinimumDimension"] = 0
    info["NSExtension"] = {"NSExtensionPointIdentifier": point, "NSExtensionPrincipalClass": cls,
                           "NSExtensionAttributes": attrs}
    plist(os.path.join(ext, "Contents", "Info.plist"), info)
    run("codesign", "--force", "--sign", "-", "--entitlements", ent, ext)

run(*swiftc, os.path.join(ROOT, "Host", "main.swift"), "-o", os.path.join(APP, "Contents", "MacOS", "AtelierPreviewHost"))
info = base("Atelier Preview", ID, "AtelierPreviewHost", "APPL")
info["LSUIElement"] = True
info["CFBundleIconFile"] = "AppIcon"
os.makedirs(os.path.join(APP, "Contents", "Resources"))
shutil.copyfile(os.path.join(ROOT, "Host", "AppIcon.icns"), os.path.join(APP, "Contents", "Resources", "AppIcon.icns"))
# Types « importés » : si le logiciel propriétaire du format en déclare un, le sien reste prioritaire.
# Aucun CFBundleDocumentTypes : l'application ne se propose pour ouvrir aucun fichier.
info["UTImportedTypeDeclarations"] = [
    {"UTTypeIdentifier": f"{ID}.{k}", "UTTypeDescription": d, "UTTypeConformsTo": ["public.data"],
     "UTTypeTagSpecification": {"public.filename-extension": e}} for k, (d, e) in OWN.items()]
plist(os.path.join(APP, "Contents", "Info.plist"), info)
run("codesign", "--force", "--sign", "-", APP)
run("codesign", "--verify", "--deep", "--strict", APP)
print("OK", APP)
