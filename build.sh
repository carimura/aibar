#!/bin/sh
set -eu
cd "$(dirname "$0")"
app="build/AIBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp LICENSE Resources/* "$app/Contents/Resources/"
cp Info.plist "$app/Contents/Info.plist"
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -O -parse-as-library -module-cache-path "$PWD/build/module-cache" AIBar.swift UsageReaders.swift -o "$app/Contents/MacOS/AIBar"
codesign --force --sign - "$app"
