#!/bin/bash
# 把 handsfree.swift 做成點兩下就能開的 App 和 zip（Apple 晶片、Intel 都能跑）
set -euo pipefail
cd "$(dirname "$0")"
VER="${1:-0.1.0}"; NAME="Handsfree for Claude"
T="$(mktemp -d "${TMPDIR:-/tmp}/hfapp.XXXXXX")"; A="$T/$NAME.app/Contents"
mkdir -p "$A/MacOS" "$A/Resources" dist
for arch in arm64 x86_64; do swiftc -O -target "$arch-apple-macos13.0" -module-cache-path "$T/mc" handsfree.swift -o "$T/h-$arch"; done
lipo -create "$T/h-arm64" "$T/h-x86_64" -output "$A/MacOS/handsfree"
[ -f icon.icns ] && cp icon.icns "$A/Resources/icon.icns"
cp LICENSE "$A/Resources/LICENSE"
cat > "$A/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>io.github.kirinmok.claude-handsfree</string>
<key>CFBundleExecutable</key><string>handsfree</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VER</string>
<key>CFBundleVersion</key><string>$VER</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>It only checks how loud you are, to know when you stop talking. Nothing is recorded. 只看音量，知道你講完了沒，不錄音。</string>
</dict></plist>
P
plutil -lint "$A/Info.plist"
cat > "$T/e.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
P
# hardened runtime：不讓別的程式塞東西進來借用權限；只開麥克風
codesign --force --options runtime --entitlements "$T/e.plist" -s - "$T/$NAME.app"
INFO="$(codesign -dv "$T/$NAME.app" 2>&1)"
[[ "$INFO" == *runtime* ]] || { echo "✘ 沒有 hardened runtime，停"; exit 1; }
codesign --verify --strict "$T/$NAME.app"
"$A/MacOS/handsfree" --selftest | tail -1
lipo -archs "$A/MacOS/handsfree"
Z="Handsfree-for-Claude-$VER.zip"
ditto -c -k --keepParent "$T/$NAME.app" "$T/$Z"; cp "$T/$Z" "dist/$Z"
echo "✔ dist/$Z"; shasum -a 256 "dist/$Z"
