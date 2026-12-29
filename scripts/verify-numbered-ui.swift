import AppKit
import Carbon
import Foundation
import SwiftUI
import PasteMateCore

@main struct VerifyNumberedUI {
    @MainActor static func main() throws {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.bundleIdentifier != "com.apple.loginwindow" else {
            print("SKIP: UI checks require an unlocked graphical session")
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = HistoryStore(url: directory.appendingPathComponent("history.plist"))
        let entries = (1...14).map { index in
            let text = [3, 6, 12].contains(index) ? "匹配记录 \(index)" : "普通记录 \(index)"
            return HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "public.utf8-plain-text", data: Data(text.utf8))])], title: text, searchText: text, kind: "文本")
        }
        try store.save(entries)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let model = HistoryModel(pasteboard: pasteboard, store: store)
        let suite = "PasteMateNumberedUITest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let shortcuts = ShortcutManager(hotkey: GlobalHotKey(action: {}), defaults: defaults)
        let view = NSHostingView(rootView: HistoryView(model: model, shortcuts: shortcuts, restore: { _ in }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 300), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.contentView = view; window.isReleasedWhenClosed = false
        let delegate = AppDelegate()
        delegate.attachTest(model: model, shortcuts: shortcuts, window: window)
        window.delegate = delegate
        func cleanup() {
            pasteboard.releaseGlobally()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else { fputs("FAIL: \(message)\n", stderr); cleanup(); exit(1) }
        }
        func send(_ type: NSEvent.EventType, _ key: Int, _ flags: NSEvent.ModifierFlags = [], _ chars: String = "") {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: chars,
                                         charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(key))!
            app.sendEvent(event)
        }
        func pause(_ seconds: Double = 0.5) async {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        @MainActor func scrollViews(in view: NSView) -> [NSScrollView] {
            let current = (view as? NSScrollView).map { [$0] } ?? []
            return current + view.subviews.flatMap { scrollViews(in: $0) }
        }
        var openings = 0
        func openHistory() async {
            openings += 1
            delegate.showTestHistory()
            await pause(0.7)
            require(window.isKeyWindow && window.isVisible,
                    "history can be reopened (\(openings); active=\(app.isActive), hidden=\(app.isHidden), visible=\(window.isVisible))")
        }
        func startCommand() { send(.flagsChanged, kVK_Command, .command) }
        func releaseCommand() { send(.flagsChanged, kVK_Command) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            Task { @MainActor in
                await openHistory()
                startCommand()
                send(.keyDown, kVK_ANSI_3, .command, "3")
                await pause(0.15)
                require(pasteboard.string(forType: .string) == entries[2].title && !window.isVisible, "single digit restores and closes without Return")
                require(model.entries.first?.id == entries[2].id, "restored record is first in history")

                await openHistory()
                let firstAfterRestore = model.entries[0]
                startCommand()
                send(.keyDown, kVK_ANSI_1, .command, "1")
                require(window.isVisible, "ambiguous prefix waits for a possible second digit")
                releaseCommand()
                await pause(0.15)
                require(pasteboard.string(forType: .string) == firstAfterRestore.title && !window.isVisible, "releasing Command confirms a single-digit prefix")

                await openHistory()
                let twelfth = model.filtered[11]
                startCommand()
                send(.keyDown, kVK_ANSI_1, .command, "1")
                send(.keyDown, kVK_ANSI_2, .command, "2")
                await pause(0.15)
                require(pasteboard.string(forType: .string) == twelfth.title && model.entries.first?.id == twelfth.id && !window.isVisible, "multi-digit number restores and promotes the matching record")

                await openHistory()
                startCommand()
                send(.keyDown, kVK_ANSI_1, .command, "1")
                window.orderOut(nil)
                await pause(0.5)
                require(pasteboard.string(forType: .string) == twelfth.title,
                        "closing the window cancels a pending restore")

                await openHistory()
                startCommand()
                send(.keyDown, kVK_ANSI_1, .command, "1")
                await pause(0.5)
                require(pasteboard.string(forType: .string) == twelfth.title && !window.isVisible, "held single-digit prefix restores after a short pause")

                await openHistory()
                startCommand()
                send(.keyDown, kVK_ANSI_1, .command, "1")
                send(.keyDown, kVK_ANSI_F, .command, "f")
                await pause(0.5)
                require(window.isVisible && window.firstResponder is NSTextView && pasteboard.string(forType: .string) == twelfth.title,
                        "another command cancels a pending restore")
                model.query = "匹配"
                await pause()
                let filteredSecond = model.filtered[1]
                send(.keyDown, kVK_ANSI_2, .command, "2")
                await pause(0.15)
                require(pasteboard.string(forType: .string) == filteredSecond.title && model.entries.first?.id == filteredSecond.id && !window.isVisible,
                        "numbered shortcut restores a filtered result")

                await openHistory()
                guard let scroll = scrollViews(in: view).first(where: {
                    ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width
                }) else { fatalError("Horizontal scroll missing") }
                scroll.contentView.scroll(to: NSPoint(x: 300, y: 0))
                scroll.reflectScrolledClipView(scroll.contentView)
                await pause()
                let firstVisible = model.firstVisibleIndex
                require(firstVisible > 0 && firstVisible + 1 < entries.count, "scroll changes the visible numbering")
                let visibleSecond = model.filtered[firstVisible + 1]
                startCommand()
                send(.keyDown, kVK_ANSI_2, .command, "2")
                await pause(0.15)
                require(pasteboard.string(forType: .string) == visibleSecond.title && model.entries.first?.id == visibleSecond.id && !window.isVisible,
                        "numbered shortcut restores the matching visible record after scrolling")
                cleanup()
                print("PASS: numbered shortcuts restore immediately, close the window, support multi-digit labels and search")
                exit(0)
            }
        }
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
