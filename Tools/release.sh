#!/bin/bash
# Builds Mkay and packs it as dist/Mkay.dmg, with a checksum next to it.
set -euo pipefail
cd "$(dirname "$0")/.."
Tools/changelog.py --check  # no release without a changelog entry
xcodebuild -project Mkay.xcodeproj -scheme Mkay -configuration Release -derivedDataPath build -quiet \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_STYLE=non-global build  # stripping removes local folder paths
app=build/Build/Products/Release/Mkay.app
codesign --verify --deep --strict "$app"
stage=$(mktemp -d); trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Mkay.app"
ln -s /Applications "$stage/Applications"
mkdir -p dist
hdiutil create -volname Mkay -srcfolder "$stage" -format UDZO -ov -quiet dist/Mkay.dmg
(cd dist && shasum -a 256 Mkay.dmg | tee Mkay.dmg.sha256)
