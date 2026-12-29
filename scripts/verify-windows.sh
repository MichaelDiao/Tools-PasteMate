#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
compiler="${CXX:-c++}"
mkdir -p .build/verify
"$compiler" -std=c++17 -Wall -Wextra -Werror windows/src/history.cpp windows/tests/history_test.cpp -o .build/verify/windows-history-test
.build/verify/windows-history-test
