#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/verify
run_swiftc() {
  if [[ -n "${SDKROOT:-}" ]]; then
    swiftc -sdk "$SDKROOT" "$@"
  else
    swiftc "$@"
  fi
}
run_swiftc -emit-library -emit-module -module-name PasteMateCore Sources/PasteMateCore/*.swift -emit-module-path .build/verify/PasteMateCore.swiftmodule -o .build/verify/libPasteMateCore.dylib
run_swiftc -I .build/verify -L .build/verify -lPasteMateCore -Xlinker -rpath -Xlinker "$PWD/.build/verify" Sources/PasteMate/HistoryModel.swift scripts/verify.swift -o .build/verify/check
.build/verify/check

run_swiftc Sources/PasteMate/HotKey.swift scripts/verify-shortcuts.swift -framework Carbon -o .build/verify/check-shortcuts
.build/verify/check-shortcuts

run_swiftc -I .build/verify -L .build/verify -lPasteMateCore -Xlinker -rpath -Xlinker "$PWD/.build/verify" Sources/PasteMate/ImagePreview.swift scripts/verify-preview.swift -o .build/verify/check-preview
.build/verify/check-preview

run_swiftc -target "$(uname -m)-apple-macosx12.0" Sources/PasteMate/LoginItem.swift scripts/verify-login.swift -framework ServiceManagement -o .build/verify/check-login
.build/verify/check-login
