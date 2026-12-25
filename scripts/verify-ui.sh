#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/verify
test_target="$(uname -m)-apple-macosx12.0"

run_swiftc() {
  if [[ -n "${SDKROOT:-}" ]]; then
    swiftc -sdk "$SDKROOT" "$@"
  else
    swiftc "$@"
  fi
}

run_swiftc -target "$test_target" -emit-library -emit-module -module-name PasteMateCore Sources/PasteMateCore/*.swift -emit-module-path .build/verify/PasteMateCore.swiftmodule -o .build/verify/libPasteMateCore.dylib
# Compile the real app delegate with a fixture-only extension instead of its normal entry point.
awk '/^@main struct PasteMateApp/ { exit } { print }' Sources/PasteMate/App.swift > .build/verify/AppDelegateForUITest.swift
cat >> .build/verify/AppDelegateForUITest.swift <<'SWIFT'
extension AppDelegate {
    func attachTest(model testModel: HistoryModel, shortcuts testShortcuts: ShortcutManager, window testWindow: NSWindow) {
        model = testModel; shortcuts = testShortcuts; window = testWindow
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self = self else { return event }
            return self.handleKey(event)
        }
    }
    func showTestHistory() { showHistory() }
    func handleTestEvent(_ event: NSEvent) -> NSEvent? { handleKey(event) }
    func configureTestMenu(status testStatus: NSStatusItem, shortcuts testShortcuts: ShortcutManager, login testLogin: LoginItemController) {
        statusItem = testStatus; shortcuts = testShortcuts; loginItems = testLogin
        rebuildMenu()
    }
    var testLoginItem: NSMenuItem? { loginItemMenu }
}
SWIFT
run_swiftc -target "$test_target" -I .build/verify -L .build/verify -lPasteMateCore -Xlinker -rpath -Xlinker "$PWD/.build/verify" \
  .build/verify/AppDelegateForUITest.swift Sources/PasteMate/HistoryModel.swift Sources/PasteMate/HistoryView.swift \
  Sources/PasteMate/HotKey.swift Sources/PasteMate/ImagePreview.swift Sources/PasteMate/ShortcutSettingsView.swift Sources/PasteMate/LoginItem.swift \
  scripts/verify-numbered.swift -framework Carbon -framework ServiceManagement -o .build/verify/check-numbered
.build/verify/check-numbered
run_swiftc -target "$test_target" -I .build/verify -L .build/verify -lPasteMateCore -Xlinker -rpath -Xlinker "$PWD/.build/verify" \
  .build/verify/AppDelegateForUITest.swift Sources/PasteMate/HistoryModel.swift Sources/PasteMate/HistoryView.swift \
  Sources/PasteMate/HotKey.swift Sources/PasteMate/ImagePreview.swift Sources/PasteMate/ShortcutSettingsView.swift Sources/PasteMate/LoginItem.swift \
  scripts/verify-login-menu.swift -framework Carbon -framework ServiceManagement -o .build/verify/check-login-menu
.build/verify/check-login-menu
run_swiftc -target "$test_target" -I .build/verify -L .build/verify -lPasteMateCore -Xlinker -rpath -Xlinker "$PWD/.build/verify" \
  .build/verify/AppDelegateForUITest.swift Sources/PasteMate/HistoryModel.swift Sources/PasteMate/HistoryView.swift \
  Sources/PasteMate/HotKey.swift Sources/PasteMate/ImagePreview.swift Sources/PasteMate/ShortcutSettingsView.swift Sources/PasteMate/LoginItem.swift \
  scripts/verify-numbered-ui.swift -framework Carbon -framework ServiceManagement -o .build/verify/check-numbered-ui
.build/verify/check-numbered-ui
