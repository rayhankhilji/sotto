#!/bin/zsh
# Builds Sotto for Apple silicon and Intel, packages DMGs, and publishes them as a GitHub release on
# rayhankhilji/sotto-app (the download page links to /releases/latest, so it updates automatically).
#   scripts/release.sh            # uses MARKETING_VERSION from project.yml
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(grep -m1 MARKETING_VERSION project.yml | sed -E 's/.*"(.*)".*/\1/')
xcodegen generate >/dev/null
rm -rf dist && mkdir -p dist
for pair in arm64:AppleSilicon x86_64:Intel; do
  arch=${pair%%:*}; name=${pair##*:}
  xcodebuild -project Sotto.xcodeproj -scheme Sotto -configuration Release -derivedDataPath .build/rel-$arch \
    ARCHS=$arch ONLY_ACTIVE_ARCH=NO build | grep -E "error:|BUILD"
  stage=$(mktemp -d)
  cp -R .build/rel-$arch/Build/Products/Release/Sotto.app "$stage/"
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname Sotto -srcfolder "$stage" -ov -format UDZO -imagekey zlib-level=9 dist/Sotto-$name.dmg
  rm -rf "$stage"
done
gh release create "v$VERSION" dist/Sotto-AppleSilicon.dmg dist/Sotto-Intel.dmg --repo rayhankhilji/sotto-app \
  --title "Sotto $VERSION" --notes "Apple silicon: Sotto-AppleSilicon.dmg · Intel: Sotto-Intel.dmg · macOS 14+"
echo "Published v$VERSION → https://rayhankhilji.github.io/sotto-app/"
