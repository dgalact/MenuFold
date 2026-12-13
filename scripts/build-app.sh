#!/bin/zsh
# Собирает MenuFold.app в build/ и (с флагом --install) ставит в /Applications.
set -euo pipefail

root="${0:A:h:h}"
cd "$root"

swift build -c release
bin="$(swift build -c release --show-bin-path)/MenuFold"

app="$root/build/MenuFold.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/MenuFold"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
codesign --force --sign "${MENUFOLD_SIGN_IDENTITY:--}" "$app"
echo "Built: $app"

if [[ "${1:-}" == "--install" ]]; then
    osascript -e 'tell application id "org.menufold.mac" to quit' 2>/dev/null || true
    pkill -x MenuFold 2>/dev/null || true
    sleep 1
    rm -rf /Applications/MenuFold.app
    cp -R "$app" /Applications/MenuFold.app
    echo "Installed: /Applications/MenuFold.app"
fi
