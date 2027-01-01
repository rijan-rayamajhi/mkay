#!/bin/bash
# Builds Mkay and packs it as dist/Mkay.dmg, with a checksum next to it.
# With Mkay's signing key in the Keychain it also writes docs/appcast.xml, which tells installed copies about the update.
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

tools=build/SourcePackages/artifacts/sparkle/Sparkle/bin
public=$("$tools/generate_keys" --account mkay -p 2>/dev/null || true)
if [ "$public" != "$(defaults read "$PWD/$app/Contents/Info" SUPublicEDKey)" ]; then
  echo "No signing key for updates on this Mac, so docs/appcast.xml was left alone."; exit 0
fi
version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
mkdir "$stage/update"; cp dist/Mkay.dmg "$stage/update/"
Tools/changelog.py "$version" > "$stage/update/Mkay.md"
"$tools/generate_appcast" --account mkay --maximum-deltas 0 --embed-release-notes \
  --download-url-prefix "https://github.com/rijan-rayamajhi/mkay/releases/download/v$version/" \
  --link https://rijan-rayamajhi.github.io/mkay/ \
  --full-release-notes-url https://rijan-rayamajhi.github.io/mkay/changelog.html \
  -o docs/appcast.xml "$stage/update"
"$tools/sign_update" --account mkay --verify docs/appcast.xml
echo "docs/appcast.xml: $version"
