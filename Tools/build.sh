#!/bin/bash
# Builds Mkay for this Mac, signed with your Apple development certificate if there is one,
# so Safari accepts the blocker. Usage: Tools/build.sh [Release|Debug]   Prints the app's path.
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-Release}; mkdir -p build
id=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development.*\)".*/\1/p' | head -1)
sign=()
if [ -n "$id" ]; then
  team=$(security find-certificate -c "$id" -p | openssl x509 -noout -subject -nameopt multiline | sed -n 's/.*organizationalUnitName *= //p' | head -1)
  sign=(CODE_SIGN_IDENTITY="$id" DEVELOPMENT_TEAM="$team")
fi
if ! xcodebuild -project Mkay.xcodeproj -scheme Mkay -configuration "$config" -derivedDataPath build ${sign[@]+"${sign[@]}"} build > build/build.log 2>&1; then
  grep -E 'error:' build/build.log | sort -u; exit 1
fi
app="$PWD/build/Build/Products/$config/Mkay.app"
codesign --verify --deep --strict "$app"
# macOS lists every copy it sees, and a second blocker confuses Safari. Only an installed copy should be listed.
pluginkit -r "$app/Contents/PlugIns/Mkay Blocker.appex" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app" >/dev/null 2>&1 || true
echo "$app"
