#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cxx="${MINGW_CXX:-x86_64-w64-mingw32-g++}"
windres="${MINGW_WINDRES:-x86_64-w64-mingw32-windres}"
nsis="${MAKENSIS:-makensis}"
for tool in "$cxx" "$windres" "$nsis"; do
  if ! command -v "$tool" >/dev/null 2>&1; then printf '缺少构建工具：%s\n' "$tool" >&2; exit 1; fi
done
mkdir -p build/windows dist
app="$PWD/build/windows/PasteMate.exe"
installer="$PWD/dist/PasteMate-Setup-1.0.0-win-x64.exe"
(
  cd windows/installer
  "$windres" -c 65001 resources.rc -O coff -o "$OLDPWD/build/windows/resources.o"
)
"$cxx" -std=c++17 -O2 -Wall -Wextra -Werror -DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 \
  windows/src/history.cpp windows/src/platform.cpp windows/src/preview.cpp windows/src/app.cpp build/windows/resources.o \
  -municode -mwindows -static -static-libgcc -static-libstdc++ -s \
  -Wl,--nxcompat -Wl,--dynamicbase -Wl,--high-entropy-va -Wl,--major-subsystem-version,10 -Wl,--minor-subsystem-version,0 \
  -o "$app" -lcomctl32 -lshell32 -lole32 -luuid -lgdiplus -lgdi32 -luser32 -ladvapi32
(
  cd windows/installer
  "$nsis" -V2 "-DAPP_EXE=$app" "-DOUTPUT=$installer" setup.nsi
)
(
  cd dist
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$(basename "$installer")" > PasteMate-Setup-1.0.0-win-x64.exe.sha256
  else
    shasum -a 256 "$(basename "$installer")" > PasteMate-Setup-1.0.0-win-x64.exe.sha256
  fi
)
printf '已生成 %s\n' "$installer"
