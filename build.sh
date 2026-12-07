#!/bin/sh
# Builds Kolay EQ for Mac and installs it into ~/Applications.
set -e
cd "$(dirname "$0")"
NAME="Kolay EQ for Mac"
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.4" Sources/*.swift -o "$APP/Contents/MacOS/KolayEQ"
codesign --force --sign - "$APP"
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/$NAME.app"
cp -R "$APP" "$HOME/Applications/"
echo "Installed: ~/Applications/$NAME.app"
