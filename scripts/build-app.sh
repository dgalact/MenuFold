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
cp "$root/Resources/MenuFoldIcon.icns" "$app/Contents/Resources/MenuFoldIcon.icns"
codesign --force --sign "${MENUFOLD_SIGN_IDENTITY:--}" -- "$app"
echo "Built: $app"

if [[ "${1:-}" == "--install" ]]; then
    target="/Applications/MenuFold.app"
    staging="/Applications/.MenuFold.app.installing"

    # Копируем рядом с целью заранее: если копирование оборвётся, старая версия останется.
    rm -rf "$staging"
    ditto "$app" "$staging"

    # Закрываем запущенную копию, только если она есть (AppleScript-команда quit
    # запустила бы программу, если та не запущена), и ждём её завершения.
    if pgrep -x MenuFold >/dev/null; then
        osascript -e 'tell application id "org.menufold.mac" to quit' >/dev/null 2>&1 || true
        for _ in {1..50}; do
            pgrep -x MenuFold >/dev/null || break
            sleep 0.1
        done
        if pgrep -x MenuFold >/dev/null; then
            pkill -x MenuFold || true
            sleep 0.5
        fi
    fi

    rm -rf "$target"
    mv "$staging" "$target"
    echo "Installed: $target"
fi
