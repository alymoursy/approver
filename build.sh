#!/bin/sh
# Build from source with --local. Without flags also install the app.
set -e
cd "$(dirname "$0")"
DIR="$(pwd)"
INSTALL_DIR="${APPROVER_INSTALL_DIR:-/Applications}"
case "$*" in
  ""|--local) ;;
  *) echo "usage: ./build.sh [--local]" >&2; exit 1 ;;
esac
if [ "$(uname -s)" != Darwin ] || [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "Building Approver requires macOS 14 or newer." >&2
  exit 1
fi
sh scripts/bootstrap.sh

export MACOSX_DEPLOYMENT_TARGET=14.0
APP=build/Approver.app
rm -rf "$APP" build/AppIcon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset

# A shared copy (package.sh) carries a ready-built Approver.prebuilt, for Macs whose Command Line
# Tools can't compile Swift (seen: a compiler that doesn't match its own SDK).
if [ "${1:-}" != --local ] && [ -f Approver.prebuilt ]; then
  if ! swiftc -O -parse-as-library -o "$APP/Contents/MacOS/Approver" Approver.swift 2>build/swiftc.log; then
    echo "This Mac's Swift compiler can't build the app (details in build/swiftc.log), so using the ready-built copy."
    cp Approver.prebuilt "$APP/Contents/MacOS/Approver"
    chmod +x "$APP/Contents/MacOS/Approver"
  fi
else
  swiftc -O -parse-as-library -o "$APP/Contents/MacOS/Approver" Approver.swift
fi

# Icon: a white check on a green rounded square.
.venv/bin/python - build/AppIcon.iconset <<'PY'
import sys
from PIL import Image, ImageDraw

S = 1024
gradient = Image.new("RGB", (S, S))
draw = ImageDraw.Draw(gradient)
top, bottom = (52, 211, 120), (10, 132, 90)
for y in range(S):
    t = y / (S - 1)
    draw.line([(0, y), (S, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(top, bottom)))
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle((100, 100, 924, 924), radius=185, fill=255)
icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
icon.paste(gradient, (0, 0), mask)
pen = ImageDraw.Draw(icon)
check = [(340, 530), (460, 650), (700, 395)]
pen.line(check, fill="white", width=96, joint="curve")
for x, y in (check[0], check[-1]):
    pen.ellipse((x - 48, y - 48, x + 48, y + 48), fill="white")
for size in (16, 32, 128, 256, 512):
    icon.resize((size, size), Image.LANCZOS).save(f"{sys.argv[1]}/icon_{size}x{size}.png")
    icon.resize((size * 2, size * 2), Image.LANCZOS).save(f"{sys.argv[1]}/icon_{size}x{size}@2x.png")
PY
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Approver</string>
  <key>CFBundleDisplayName</key><string>Approver</string>
  <key>CFBundleIdentifier</key><string>local.approver</string>
  <key>CFBundleExecutable</key><string>Approver</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
plutil -insert ApproverEngineDir -string "$DIR" "$APP/Contents/Info.plist"

codesign --force --sign - "$APP"
if [ "${1:-}" = --local ]; then
  echo "Built $APP from source."
  exit 0
fi
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/Approver.app"
cp -R "$APP" "$INSTALL_DIR/"
echo "Installed $INSTALL_DIR/Approver.app"
