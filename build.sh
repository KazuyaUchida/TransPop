#!/bin/zsh
# 使い方: ./build.sh          → build/TransPop.app を作成
#         ./build.sh install  → ~/Applications/TransPop.app にコピーして起動
set -euo pipefail
cd "$(dirname "$0")"
APP=build/TransPop.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  -framework Cocoa -framework WebKit -framework Carbon -framework ServiceManagement \
  Sources/main.swift -o "$APP/Contents/MacOS/TransPop"

# アプリアイコン（tools/make_icon.swift で描画 → .icns）
if [[ ! -f Resources/AppIcon.icns || tools/make_icon.swift -nt Resources/AppIcon.icns ]]; then
  ICONSET=$(mktemp -d)/AppIcon.iconset; mkdir -p "$ICONSET"
  swift tools/make_icon.swift "$ICONSET/icon_512x512@2x.png"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.transpop</string>
  <key>CFBundleName</key><string>TransPop</string>
  <key>CFBundleExecutable</key><string>TransPop</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "built: $APP"
if [[ "${1:-}" == "install" ]]; then
  mkdir -p ~/Applications
  pkill -x TransPop 2>/dev/null || true
  rm -rf ~/Applications/TransPop.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/TransPop.app
  echo "installed: ~/Applications/TransPop.app"
fi
