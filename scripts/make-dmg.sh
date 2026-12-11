#!/bin/zsh
# Usage: scripts/make-dmg.sh <version> <build-number> [extra xcodebuild settings...]
# Builds Sweep in Release and packs it into dist/Sweep-<version>.dmg: the app beside an Applications shortcut, so
# installing is one drag. With a Developer ID Application identity in your keychain the app is signed with it; add
# NOTARY_PROFILE=<notarytool keychain profile> and the image is also notarized and stapled, so it opens with no
# warning. With only an Apple Development identity, people opening it use System Settings › Privacy & Security ›
# Open Anyway once (see README, Install).
set -euo pipefail
cd "$(dirname "$0")/.."
version=$1 build=$2
shift 2

settings=(MARKETING_VERSION=$version CURRENT_PROJECT_VERSION=$build "$@"
  # Source paths baked into the binaries (assertion messages, #filePath) become relative, so the app carries no
  # trace of the folder, or the Mac account, it was built in.
  # Stripped, so the linker's list of object files (full build paths) is not left in the binaries either.
  DEPLOYMENT_POSTPROCESSING=YES
  "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map \"$PWD=.\"" "OTHER_CFLAGS=\$(inherited) \"-ffile-prefix-map=$PWD=.\"")
developerID=$(security find-identity -v -p codesigning | grep -o '"Developer ID Application[^"]*"' | head -1 | tr -d '"' || true)
[[ -n $developerID ]] && settings+=(CODE_SIGN_IDENTITY=$developerID "OTHER_CODE_SIGN_FLAGS=--timestamp")

xcodegen generate --quiet
xcodebuild -project Sweep.xcodeproj -scheme Sweep -configuration Release -derivedDataPath build \
  -destination 'generic/platform=macOS' $settings build -quiet

# The image's contents are staged in a new temporary folder, so nothing in the repo is ever cleared out.
stage=$(mktemp -d)/Sweep
mkdir -p $stage dist
ditto build/Build/Products/Release/Sweep.app $stage/Sweep.app
ln -s /Applications $stage/Applications
dmg=dist/Sweep-$version.dmg
hdiutil create -volname "Sweep $version" -srcfolder $stage -format ULMO -ov $dmg -quiet

if [[ -n $developerID ]]; then
  codesign --sign $developerID --timestamp $dmg
  if [[ -n ${NOTARY_PROFILE:-} ]]; then
    xcrun notarytool submit $dmg --keychain-profile $NOTARY_PROFILE --wait
    xcrun stapler staple $dmg
  fi
fi
# The signing certificate's name is inside every copy, readable with codesign -dvv. Show it, so it's never a surprise.
# (sed reads all of codesign's output; stopping at the first match would end the script with SIGPIPE.)
signers=(${(f)"$(codesign -dvv build/Build/Products/Release/Sweep.app 2>&1 | sed -n 's/^Authority=//p')"})
signer=${signers[1]:-none, ad hoc}
echo "Signed by \"$signer\". Anyone who downloads Sweep can read this name." >&2
echo $dmg
