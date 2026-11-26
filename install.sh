#!/bin/bash
# Construit Atelier Preview et l'installe dans le dossier Applications.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Installe d'abord les outils Apple : xcode-select --install" >&2
  exit 1
fi

BUILD="$HOME/Library/Caches/atelier-preview-build"
APP="/Applications/Atelier Preview.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

python3 build.py

# Anciens nom et emplacement de l'application : on les retire pour éviter des extensions en double.
for old in "$HOME/Applications/Apercu Atelier.app" "$HOME/Applications/Atelier Preview.app" "$APP"; do
  if [ -d "$old" ]; then "$LSREGISTER" -u "$old" || true; rm -rf "$old"; fi
done

ditto "$BUILD/Atelier Preview.app" "$APP"
"$LSREGISTER" -u "$BUILD/Atelier Preview.app" 2>/dev/null || true
rm -rf "$BUILD"
pkill -f 'Atelier Preview.app/Contents/PlugIns' 2>/dev/null || true
"$LSREGISTER" -f "$APP"
open -g "$APP"          # s'ouvre en arrière-plan et se ferme aussitôt
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true

echo
echo "Atelier Preview est installé."
echo "Si d'anciennes icônes restent : Option + clic droit sur le Finder dans le Dock, puis « Relancer »."
