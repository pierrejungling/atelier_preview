#!/bin/bash
set -euo pipefail
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for APP in "/Applications/Atelier Preview.app" "$HOME/Applications/Atelier Preview.app"; do
  if [ -d "$APP" ]; then "$LSREGISTER" -u "$APP" || true; rm -rf "$APP"; fi
done
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true
echo "Atelier Preview est désinstallé. Relance le Finder pour rafraîchir les icônes."
