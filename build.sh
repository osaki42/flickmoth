#!/bin/sh
# Tests, builds and wraps Flickmoth as a Mac app: build/Flickmoth.app ("install" also copies it to Applications).
set -e
cd "$(dirname "$0")"
PATH="$HOME/.blood/bin:$PATH"
MPV="$PWD/lib/libmpv.2.dylib"
command -v blood >/dev/null || { echo "Blood is missing. Install 0.0.20 from https://github.com/anomalyco/blood"; exit 1; }
if [ ! -f "$MPV" ]; then   # mpv comes from an installed Flickmoth (with all its parts), or else from Homebrew
  mkdir -p lib
  APPLIBS=/Applications/Flickmoth.app/Contents/Frameworks
  BREW="$(brew --prefix mpv 2>/dev/null || true)/lib/libmpv.2.dylib"
  if [ -f "$APPLIBS/libmpv.2.dylib" ]; then cp "$APPLIBS"/*.dylib lib/
  elif [ -f "$BREW" ]; then cp -L "$BREW" "$MPV" && chmod u+w "$MPV"   # its parts stay in Homebrew, so this app only runs on this Mac
  else echo "mpv is missing. Run: brew install mpv"; exit 1; fi
fi
if ! otool -D "$MPV" | grep -q "^$MPV$"; then
  install_name_tool -id "$MPV" "$MPV"
  otool -l "$MPV" | grep -q "path @loader_path " || install_name_tool -add_rpath @loader_path "$MPV"
  codesign --force --sign - "$MPV"
fi
blood pkg fetch   # Blood's own packages, the versions in package.lock
blood check
blood test
blood build flickmoth.main -o flickmoth
APP="build/Flickmoth.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
if [ assets/icon.swift -nt build/icon.icns ]; then
  mkdir -p build/icon.iconset && swift assets/icon.swift build/icon.iconset && iconutil -c icns build/icon.iconset -o build/icon.icns
fi
cp build/icon.icns build/logo.png "$APP/Contents/Resources/"
rsync -a lib/ "$APP/Contents/Frameworks/"
cp flickmoth "$APP/Contents/MacOS/flickmoth"
install_name_tool -change "$MPV" @executable_path/../Frameworks/libmpv.2.dylib "$APP/Contents/MacOS/flickmoth"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Flickmoth</string>
<key>CFBundleDisplayName</key><string>Flickmoth</string>
<key>CFBundleIdentifier</key><string>local.flickmoth</string>
<key>CFBundleExecutable</key><string>flickmoth</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Plugin link</string><key>CFBundleURLSchemes</key><array><string>flickmoth</string></array></dict></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
# A fixed identity, so macOS keeps any permission across rebuilds.
codesign --force --sign - "$APP"/Contents/Frameworks/*.dylib 2>/dev/null
codesign --force --sign - --identifier local.flickmoth -r='designated => identifier "local.flickmoth"' "$APP"
codesign --verify --strict "$APP" && echo "built $APP"
if [ "$1" = install ]; then
  rm -rf "/Applications/Flickmoth.app" && ditto "$APP" "/Applications/Flickmoth.app" && echo "installed /Applications/Flickmoth.app"
fi
