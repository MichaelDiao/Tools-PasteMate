#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift_build() {
  if [[ -n "${SDKROOT:-}" ]]; then
    swift build "$@" --sdk "$SDKROOT"
  else
    swift build "$@"
  fi
}

case "${1:-}" in
  "")
    swift_build -c release
    bin_dir=$(swift_build -c release --show-bin-path)
    binaries=("$bin_dir/PasteMate")
    ;;
  --universal)
    binaries=()
    # Separate SwiftPM builds also work with Command Line Tools without full Xcode.
    for arch in arm64 x86_64; do
      build_path=".build/universal-$arch"
      triple="$arch-apple-macosx12.0"
      swift_build -c release --build-path "$build_path" --triple "$triple"
      bin_dir=$(swift_build -c release --build-path "$build_path" --triple "$triple" --show-bin-path)
      binaries+=("$bin_dir/PasteMate")
    done
    ;;
  *)
    printf '用法：%s [--universal]\n' "$0" >&2
    exit 2
    ;;
esac

app="$PWD/build/PasteMate.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
if [[ ${#binaries[@]} -eq 1 ]]; then
  cp "${binaries[0]}" "$app/Contents/MacOS/PasteMate"
else
  lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/PasteMate"
fi
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>PasteMate</string>
<key>CFBundleDisplayName</key><string>PasteMate</string>
<key>CFBundleIdentifier</key><string>local.pastemate.app</string>
<key>CFBundleExecutable</key><string>PasteMate</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>12.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# A Developer ID build enables the hardened runtime and a secure timestamp.
# Without an identity, retain the local ad-hoc signing behavior.
identity="${CODE_SIGN_IDENTITY:--}"
if [[ "$identity" == "-" ]]; then
  codesign --force --deep --sign - "$app"
else
  codesign --force --deep --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --deep --strict "$app"
printf '已生成 %s\n' "$app"
