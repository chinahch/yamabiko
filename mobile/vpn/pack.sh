#!/bin/sh
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
#
#     sh pack.sh YamabikoVPN.app yamabiko-vpn-unsigned.ipa
#
# packs the application, built without signing, for the holder of a developer identity to
# sign or for TrollStore as it is.
#
# TrollStore goes by the entitlements that a binary carries, and one built unsigned carries
# none: they are put in here. Two of them are in no .entitlements file, since an identity
# puts in its own: who the application is, and whose. Without those two the system runs
# the tunnel and lets the application ask it nothing ("process ... is not entitled to
# establish IPC with plugins of type ..."), and TrollStore adds them only to an
# application that has no entitlement at all.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/Payload"
cp -R "$1" "$work/Payload/"
app=$work/Payload/$(basename "$1")
team=TROLLTROLL # nobody's, and what TrollStore writes for it

# Copy explicit uncompressed opaque RGB icon PNGs directly into the bundle root
# and drop CFBundleIconName so iOS 15 SpringBoard/TrollStore never fails decoding
# an Assets.car compiled by newer Xcode toolchains.
iconset="$here/App/Assets.xcassets/AppIcon.appiconset"
cp "$iconset/icon-iphone-60@2x.png" "$app/AppIcon60x60@2x.png"
cp "$iconset/icon-iphone-60@3x.png" "$app/AppIcon60x60@3x.png"
cp "$iconset/icon-iphone-40@2x.png" "$app/AppIcon40x40@2x.png"
cp "$iconset/icon-iphone-40@3x.png" "$app/AppIcon40x40@3x.png"
cp "$iconset/icon-iphone-29@2x.png" "$app/AppIcon29x29@2x.png"
cp "$iconset/icon-iphone-29@3x.png" "$app/AppIcon29x29@3x.png"
cp "$iconset/icon-ipad-76@1x.png" "$app/AppIcon76x76~ipad.png"
cp "$iconset/icon-ipad-76@2x.png" "$app/AppIcon76x76@2x~ipad.png"
cp "$iconset/icon-ipad-83.5@2x.png" "$app/AppIcon83.5x83.5@2x~ipad.png"

for req in AppIcon60x60@2x.png AppIcon60x60@3x.png; do
  [ -f "$app/$req" ] || { echo "missing required icon $app/$req" >&2; exit 1; }
done

plist="$app/Info.plist"
for key in :CFBundleIcons :CFBundleIcons~ipad :CFBundleIconFiles :CFBundleIconName; do
  /usr/libexec/PlistBuddy -c "Delete $key" "$plist" >/dev/null 2>&1 || true
done
/usr/libexec/PlistBuddy \
  -c "Add :CFBundleIcons dict" \
  -c "Add :CFBundleIcons:CFBundlePrimaryIcon dict" \
  -c "Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles array" \
  -c "Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles:0 string AppIcon60x60" \
  -c "Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles:1 string AppIcon40x40" \
  -c "Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles:2 string AppIcon29x29" \
  -c "Add :CFBundleIcons~ipad dict" \
  -c "Add :CFBundleIcons~ipad:CFBundlePrimaryIcon dict" \
  -c "Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles array" \
  -c "Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles:0 string AppIcon76x76" \
  -c "Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles:1 string AppIcon83.5x83.5" \
  -c "Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles:2 string AppIcon60x60" \
  -c "Add :CFBundleIconFiles array" \
  -c "Add :CFBundleIconFiles:0 string AppIcon60x60@3x.png" \
  -c "Add :CFBundleIconFiles:1 string AppIcon60x60@2x.png" \
  -c "Add :CFBundleIconFiles:2 string AppIcon76x76@2x~ipad.png" \
  "$plist"

entitle() { # entitle FILE BUNDLE
  id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$2/Info.plist")
  bin=$2/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$2/Info.plist")
  cp "$1" "$work/entitlements"
  /usr/libexec/PlistBuddy -c "Add :application-identifier string $team.$id" \
    -c "Add :com.apple.developer.team-identifier string $team" "$work/entitlements"
  ldid "-S$work/entitlements" "$bin"
  for has in "<string>$team.$id</string>" "<string>$team</string>" packet-tunnel-provider; do
    ldid -e "$bin" | grep -qF "$has" || { echo "$bin does not carry $has" >&2; exit 1; }
  done
}
entitle "$here/App/App.entitlements" "$app"
entitle "$here/Tunnel/Tunnel.entitlements" "$app/PlugIns/YamabikoTunnel.appex"

rm -f "$2"
out=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
(cd "$work" && zip -qr "$out" Payload)
ls -la "$out"
