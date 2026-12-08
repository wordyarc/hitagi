#!/usr/bin/env bash
set -euo pipefail

usage="usage: scripts/build-app.sh [--release] [--install]"
configuration=debug
install=false
while (($#)); do
  case $1 in
    --release) configuration=release ;;
    --install) install=true ;;
    -h | --help) echo "$usage"; exit 0 ;;
    *) echo "$usage" >&2; exit 2 ;;
  esac
  shift
done

identity=${HITAGI_CODESIGN_IDENTITY:-ashenarx-development}
if [[ $configuration == release ]]; then
  name=Hitagi
  bundle_id=ashen.hitagi
  signing=(--options runtime)
else
  name="Hitagi Debug"
  bundle_id=ashen.hitagi.debug
  signing=()
fi

cd "$(dirname "$0")/.."
swift build --configuration "$configuration"
binaries=$(swift build --configuration "$configuration" --show-bin-path)
app="$binaries/$name.app"
version=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || echo v0.0.0)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binaries/hitagi" "$binaries/hitagi-cli" "$app/Contents/MacOS/"
cp Sources/HitagiApp/hitagi.icns "$app/Contents/Resources/"
cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>hitagi</string>
  <key>CFBundleIconFile</key>
  <string>hitagi</string>
  <key>CFBundleIdentifier</key>
  <string>$bundle_id</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$name</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${version#v}</string>
  <key>CFBundleVersion</key>
  <string>$(git rev-list --count HEAD)</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"

codesign --force --sign "$identity" ${signing[@]+"${signing[@]}"} --identifier "$bundle_id.cli" \
  "$app/Contents/MacOS/hitagi-cli"
codesign --force --sign "$identity" ${signing[@]+"${signing[@]}"} "$app"
codesign --verify --strict "$app"

if $install; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/"$name.app"
  ditto "$app" ~/Applications/"$name.app"
  app=~/Applications/"$name.app"
fi
echo "$app"
