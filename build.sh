#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="${1:-$HOME/Applications/Vitrum.app}"
BIN="$HOME/.local/bin/vitrum"

mkdir -p "$APP/Contents/MacOS"

swiftc -O -swift-version 6 -framework AppKit -framework WebKit \
  "$DIR/FariAppStateGen.swift" \
  "$DIR/FariMenusGen.swift" \
  "$DIR/FariThemeGen.swift" \
  "$DIR/VitrumCore.swift" \
  "$DIR/main.swift" \
  -o "$APP/Contents/MacOS/Vitrum"

cp "$DIR/Info.plist" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "Built $APP ($(du -h "$APP/Contents/MacOS/Vitrum" | awk '{print $1}'))"

if [ $# -eq 0 ]; then
  mkdir -p "$HOME/.local/bin"
  cat > "$BIN" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
APP="$HOME/Applications/Vitrum.app"
if [ $# -gt 0 ]; then
  if pgrep -qx Vitrum; then
    open -a "$APP"
    echo "Vitrum is already open (single-window); press Cmd+L to open: $1" >&2
  else
    open -a "$APP" --args "$1"
  fi
else
  open -a "$APP"
fi
EOF
  chmod +x "$BIN"
  echo "Installed CLI launcher at $BIN"
fi
