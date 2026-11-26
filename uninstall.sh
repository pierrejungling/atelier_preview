#!/bin/bash
set -euo pipefail
APP="$HOME/Applications/Atelier Preview.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ -d "$APP" ]; then "$LSREGISTER" -u "$APP" || true; rm -rf "$APP"; fi
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true
echo "Atelier Preview est désinstallé. Relance le Finder pour rafraîchir les icônes."
