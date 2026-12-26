#!/bin/bash
# 이 맥에서 직접 빌드한다. 다시 빌드하면 macOS가 권한을 다시 물을 수 있다.
set -e
cd "$(dirname "$0")/app"
D="${1:-$HOME/Applications}/AdSmsOptout.app"
command -v swiftc >/dev/null || { echo "먼저 xcode-select --install 을 실행해 주세요"; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || { echo "macOS 26 이상이 필요해요"; exit 1; }
rm -rf "$D"; mkdir -p "$D/Contents/MacOS"
cat > "$D/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.bam-bam-2.ad-sms-optout</string>
<key>CFBundleName</key><string>광고 문자 수신거부</string>
<key>CFBundleExecutable</key><string>optout</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>수신거부 전화의 안내 음성을 듣고 어떤 버튼을 누를지 정합니다. 전화 소리만 듣고, 소리는 저장하지 않습니다.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>수신거부 안내 음성을 이 맥 안에서 글로 바꿉니다.</string>
</dict></plist>
P
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos26.0" Judge.swift main.swift -o "$D/Contents/MacOS/optout"
codesign --force --sign - "$D" 2>/dev/null
echo "$D"
