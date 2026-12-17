#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(tr -d '[:space:]' < VERSION)
out="$PWD/build/ios"
name="PasteAnywhere-$version-ios-release-unsigned.ipa"
rm -rf "$out/Payload"
mkdir -p "$out/Payload" dist
xcodegen generate --spec clients/ios/project.yml
xcodebuild -project clients/ios/PasteAnywhere.xcodeproj -scheme PasteAnywhere \
  -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$out/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" build
app="$out/Payload/PasteAnywhere.app"
ditto "$out/DerivedData/Build/Products/Release-iphoneos/PasteAnywhere.app" "$app"
for bundle in "$app" "$app/PlugIns/Share.appex"; do
  plutil -lint "$bundle/Info.plist"
  exe=$(plutil -extract CFBundleExecutable raw "$bundle/Info.plist")
  [[ $(plutil -extract CFBundleShortVersionString raw "$bundle/Info.plist") == "$version" ]]
  lipo "$bundle/$exe" -verify_arch arm64
  if codesign -dv "$bundle" 2>/dev/null; then echo "Unexpected signature: $bundle"; exit 1; fi
done
ditto -c -k --keepParent --norsrc "$out/Payload" "dist/$name"
cd dist
unzip -tq "$name"
shasum -a 256 "$name" > "$name.sha256"
