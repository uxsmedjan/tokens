#!/bin/zsh
set -eu
cd -- "${0:A:h}/.."

name=$(plutil -extract CFBundleExecutable raw macos/Info.plist)
app="$PWD/build/$name.app"
icons="$PWD/build/$name.iconset"
cache="$PWD/build/ModuleCache"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons" "$cache"
plutil -lint macos/Info.plist macos/*.lproj/Localizable.strings
xcrun swiftc -parse-as-library -O -module-cache-path "$cache" \
    -target "$(uname -m)-apple-macosx14.0" \
    macos/Collector.swift macos/Dashboard.swift macos/Breakdown.swift "macos/$name.swift" \
    -o "$app/Contents/MacOS/$name"
xcrun swift -module-cache-path "$cache" macos/Icon.swift "$icons" "$app/Contents/Resources"
iconutil -c icns "$icons" -o "$app/Contents/Resources/$name.icns"
cp macos/Info.plist "$app/Contents/"
cp macos/collect.py "$app/Contents/Resources/"
cp -R macos/*.lproj "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
echo "Built $app"
