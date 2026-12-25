#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh --universal
mkdir -p dist
stage=$(mktemp -d "${TMPDIR:-/tmp}/pastemate-package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

ditto build/PasteMate.app "$stage/PasteMate.app"
ln -s /Applications "$stage/Applications"
cp packaging/安装说明.txt "$stage/安装说明.txt"

dmg="$PWD/dist/PasteMate-1.0-macOS-universal.dmg"
zip="$PWD/dist/PasteMate-1.0-macOS-universal.zip"
hdiutil create -volname "PasteMate" -srcfolder "$stage" -format UDZO -ov "$dmg"
rm -f "$zip"
ditto -c -k --sequesterRsrc --keepParent build/PasteMate.app "$zip"
(
  cd dist
  shasum -a 256 "$(basename "$dmg")" "$(basename "$zip")" > SHA256SUMS
)
printf '已生成 %s\n已生成 %s\n' "$dmg" "$zip"
