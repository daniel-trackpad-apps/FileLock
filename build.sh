#!/bin/bash
# Builds and signs File Lock and produces one installer: "dist/File Lock <version>.dmg"
# (a drag-to-Applications window). Nothing is installed and no copy of the app is left behind.
# Requirements: macOS 14+, Xcode Command Line Tools, and an "Apple Development" signing certificate.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
SRC="$ROOT/Sources"
LOG="$ROOT/build.log"
exec > >(tee "$LOG") 2>&1

VERSION="1.2"
BUILD="$(date +%Y%m%d%H%M)"
APPNAME="File Lock"
OUTDIR="$ROOT/dist"
TMP="$ROOT/.build-tmp"
LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

cleanup() {
  [ -d "/Volumes/$APPNAME" ] && [ -f "$TMP/rw.dmg" ] && hdiutil detach "/Volumes/$APPNAME" -force >/dev/null 2>&1 || true
  if [ -d "$TMP" ]; then
    [ -d "$TMP/root/Applications/$APPNAME.app" ] && "$LSREG" -u "$TMP/root/Applications/$APPNAME.app" >/dev/null 2>&1 || true
    [ -d "$TMP/dmg/$APPNAME.app" ] && "$LSREG" -u "$TMP/dmg/$APPNAME.app" >/dev/null 2>&1 || true
    rm -rf "$TMP"
  fi
}
trap cleanup EXIT

echo "== Signing identity"
LINE=$(security find-identity -v -p codesigning | grep "Apple Development" | head -1 || true)
if [ -z "$LINE" ]; then echo "ERROR: no \"Apple Development\" signing certificate found. Sign in with your Apple ID in Xcode > Settings > Accounts and create one (a free account works)."; exit 1; fi
HASH=$(echo "$LINE" | awk '{print $2}')
CERTNAME=$(echo "$LINE" | sed -E 's/^[^"]*"(.*)"$/\1/')
TEAM=$(security find-certificate -c "$CERTNAME" -p | openssl x509 -noout -subject | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1)
if [ -z "$TEAM" ]; then echo "ERROR: team id not found"; exit 1; fi
GROUP="$TEAM.local.filelock"
echo "cert: $CERTNAME | team: $TEAM"

SDK=$(xcrun --sdk macosx --show-sdk-path)
ARCH=$(uname -m)
TARGET="$ARCH-apple-macos14.0"
SWIFTC=(xcrun swiftc -O -sdk "$SDK" -target "$TARGET")

cleanup
APP="$TMP/root/Applications/$APPNAME.app"
C="$APP/Contents"
mkdir -p "$C/MacOS" "$C/Resources" "$C/PlugIns" "$TMP/icons"

subst() { sed -e "s/__GROUP__/$GROUP/g" -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD__/$BUILD/g" "$1" > "$2"; }

echo "== Icons"
xcrun swift "$SRC/Tools/make_icons.swift" "$TMP/icons"
iconutil -c icns "$TMP/icons/AppIcon.iconset" -o "$C/Resources/AppIcon.icns"
iconutil -c icns "$TMP/icons/LockedDoc.iconset" -o "$C/Resources/LockedDoc.icns"

echo "== Main app"
subst "$SRC/Resources/App-Info.plist" "$C/Info.plist"
"${SWIFTC[@]}" -module-name FileLock "$SRC"/App/*.swift -o "$C/MacOS/FileLock"

echo "== Finder extension"
FX="$C/PlugIns/FinderExt.appex/Contents"
mkdir -p "$FX/MacOS"
subst "$SRC/Resources/FinderExt-Info.plist" "$FX/Info.plist"
"${SWIFTC[@]}" -module-name FinderExt -parse-as-library -application-extension \
  "$SRC"/FinderExt/*.swift -o "$FX/MacOS/FinderExt" -Xlinker -e -Xlinker _NSExtensionMain

echo "== Quick Look extension"
PX="$C/PlugIns/PreviewExt.appex/Contents"
mkdir -p "$PX/MacOS"
subst "$SRC/Resources/PreviewExt-Info.plist" "$PX/Info.plist"
"${SWIFTC[@]}" -module-name PreviewExt -parse-as-library -application-extension \
  "$SRC"/PreviewExt/*.swift -o "$PX/MacOS/PreviewExt" -Xlinker -e -Xlinker _NSExtensionMain

echo "== Code signing"
for e in App FinderExt PreviewExt; do subst "$SRC/Resources/$e.entitlements" "$TMP/$e.entitlements"; done
codesign --force --timestamp=none --sign "$HASH" --entitlements "$TMP/FinderExt.entitlements" "$C/PlugIns/FinderExt.appex"
codesign --force --timestamp=none --sign "$HASH" --entitlements "$TMP/PreviewExt.entitlements" "$C/PlugIns/PreviewExt.appex"
codesign --force --timestamp=none --sign "$HASH" --entitlements "$TMP/App.entitlements" "$APP"
codesign --verify --deep --strict "$APP"
echo "signature ok"

echo "== DMG"
VOL="$APPNAME"
STAGE="$TMP/dmg"
mkdir -p "$STAGE/.background"
mv "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
xcrun swift "$SRC/Tools/make_dmg_bg.swift" "$STAGE/.background/bg.png"
cp "$STAGE/$APPNAME.app/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"

[ -d "/Volumes/$VOL" ] && hdiutil detach "/Volumes/$VOL" -force >/dev/null 2>&1 || true
hdiutil create -srcfolder "$STAGE" -volname "$VOL" -fs HFS+ -format UDRW -ov "$TMP/rw.dmg" >/dev/null
hdiutil attach "$TMP/rw.dmg" -readwrite -noverify -noautoopen >/dev/null
MNT="/Volumes/$VOL"
if command -v SetFile >/dev/null 2>&1; then SetFile -a C "$MNT"; elif [ -x "$(xcrun -f SetFile 2>/dev/null)" ]; then "$(xcrun -f SetFile)" -a C "$MNT"; fi

osascript <<OSA || echo "WARN: Finder layout not applied"
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 548}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 128
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:bg.png"
    set position of item "$APPNAME.app" of container window to {180, 190}
    set position of item "Applications" of container window to {480, 190}
    close
    open
    delay 1
    close
  end tell
end tell
OSA
sync
sleep 1
"$LSREG" -u "$MNT/$APPNAME.app" >/dev/null 2>&1 || true
hdiutil detach "$MNT" >/dev/null || hdiutil detach "$MNT" -force >/dev/null

mkdir -p "$OUTDIR"
rm -f "$OUTDIR"/*.pkg "$OUTDIR"/*.dmg
hdiutil convert "$TMP/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUTDIR/$APPNAME $VERSION.dmg" >/dev/null
codesign --force --timestamp=none --sign "$HASH" "$OUTDIR/$APPNAME $VERSION.dmg"

echo "== Done"
ls -la "$OUTDIR"
echo "BUILD OK $VERSION ($BUILD)"
