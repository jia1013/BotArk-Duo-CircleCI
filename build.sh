#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p artifacts
work=$(mktemp -d "$PWD/.duo.XXXXXX")
log=$(mktemp)
trap 'rm -f "$log"; if [ -n "${work:-}" ]; then rm -rf "$work"; fi' EXIT
build_duo() {
python3 -B -m unittest checks
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version

swiftc BotArk/Sources/Models/SyncProtocol.swift Regression/Duo024.swift -o "$work/duo024"
"$work/duo024"
bundle=${BUNDLE_ID:-com.personal.botark.duo}
xcodebuild -project BotArk/BotArk.xcodeproj -scheme BotArk -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$work/DD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
  SWIFT_VERSION=5.0 PRODUCT_BUNDLE_IDENTIFIER="$bundle" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build
app="$work/DD/Build/Products/Release-iphoneos/BotArk.app"
plutil -lint "$app/Info.plist"
xcrun lipo -verify_arch arm64 "$app/BotArk"
mkdir -p "$work/Payload" artifacts
ditto "$app" "$work/Payload/BotArk.app"
name=BotArk-Duo-unsigned.ipa
(cd "$work" && /usr/bin/zip -qry "$name" Payload)
python3 verify.py "$work/$name" "$bundle"
mv "$work/$name" artifacts/
(cd artifacts && shasum -a 256 "$name" > "$name.sha256")
}
trap 'rc=$?; grep -E "error:|BUILD FAILED|AssertionError|FAILED \(" "$log" > artifacts/build-errors.txt || true; exit "$rc"' ERR
build_duo 2>&1 | tee "$log"
