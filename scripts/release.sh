#!/bin/zsh
# Usage: scripts/release.sh <version> [notes.txt] [--publish]
# Makes one release of Sweep in dist/: the disk image (scripts/make-dmg.sh) and appcast.xml, the feed Sweep's
# updater reads. Each non-empty line of notes.txt becomes a bullet in the update window.
# --publish then runs `gh release create v<version>` with both files. Sweep's feed URL points at
# releases/latest/download/appcast.xml, so the newest release always carries the feed.
#
# Once per Mac, before the first release: run build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys.
# It keeps the private key in your login keychain; back it up (generate_keys -x <file>), because without it you
# can never ship another update to people who already have Sweep.
#
# Overrides, for testing: SPARKLE_FEED_URL, SPARKLE_PUBLIC_KEY, SPARKLE_KEY_FILE (a private key file instead of
# the keychain), SWEEP_DOWNLOAD_BASE (where the image will be downloaded from).
set -euo pipefail
cd "$(dirname "$0")/.."

publish=false
args=()
for arg in "$@"; do
  if [[ $arg == --publish ]]; then publish=true; else args+=$arg; fi
done
version=${args[1]:?usage: scripts/release.sh <version> [notes.txt] [--publish]}
notes=${args[2]:-}
[[ $version =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || {
  echo "The version must look like 1.2.3." >&2
  exit 1
}

xcodegen generate --quiet
xcodebuild -project Sweep.xcodeproj -scheme Sweep -derivedDataPath build -resolvePackageDependencies -quiet
bin=build/SourcePackages/artifacts/sparkle/Sparkle/bin

repo=$(git remote get-url origin 2>/dev/null | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##' || true)
feed=${SPARKLE_FEED_URL:-https://github.com/$repo/releases/latest/download/appcast.xml}
base=${SWEEP_DOWNLOAD_BASE:-https://github.com/$repo/releases/download/v$version}
if [[ -z ${SPARKLE_FEED_URL:-} && -z $repo ]]; then
  echo "No GitHub remote named origin, so there is no feed URL. Push the repo first, or set SPARKLE_FEED_URL." >&2
  exit 1
fi
key=${SPARKLE_PUBLIC_KEY:-$($bin/generate_keys -p 2>/dev/null || true)}
[[ -n $key ]] || {
  echo "No update-signing key on this Mac. Run $bin/generate_keys once (see the top of this script)." >&2
  exit 1
}

# A time stamp always grows, which is all Sparkle needs from the build number.
build=$(date -u +%Y%m%d%H%M)
dmg=$(scripts/make-dmg.sh $version $build SPARKLE_FEED_URL=$feed SPARKLE_PUBLIC_KEY=$key | tail -1)

keyFile=()
[[ -n ${SPARKLE_KEY_FILE:-} ]] && keyFile=(--ed-key-file $SPARKLE_KEY_FILE)
signature=$($bin/sign_update $keyFile $dmg) # sparkle:edSignature="…" length="…"

bullets=""
if [[ -n $notes ]]; then
  bullets=$(sed -E '/^[[:space:]]*$/d; s/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/^[-*][[:space:]]*//; s#.*#<li>&</li>#' $notes)
fi
cat >dist/appcast.xml <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Sweep</title>
    <item>
      <title>Sweep $version</title>
      <pubDate>$(LC_ALL=C TZ=UTC date -R)</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<h2>Sweep $version</h2><ul>$bullets</ul>]]></description>
      <enclosure url="$base/${dmg:t}" $signature type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF
xmllint --noout dist/appcast.xml
echo "Made $dmg and dist/appcast.xml (Sweep $version, build $build)."

if $publish; then
  noteArgs=(--notes "Sweep $version")
  [[ -n $notes ]] && noteArgs=(--notes-file $notes)
  gh release create v$version $dmg dist/appcast.xml --title "Sweep $version" $noteArgs
fi
