import AppKit
import Carbon
import Foundation
import PasteMateCore

private final class TestKeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

@main struct VerifyNumbered {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(url: directory.appendingPathComponent("history.plist"))
        let entries = (1...14).map { index in
            let text = [3, 6, 12].contains(index) ? "匹配记录 \(index)" : "普通记录 \(index)"
            return HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "public.utf8-plain-text", data: Data(text.utf8))])], title: text, searchText: text, kind: "文本")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(entries).write(to: store.url)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let model = HistoryModel(pasteboard: pasteboard, store: store)
        let suite = "PasteMateNumberedTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = ShortcutManager(hotkey: GlobalHotKey(action: {}), defaults: defaults)
        let window = TestKeyWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 250), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let delegate = AppDelegate()
        delegate.attachTest(model: model, shortcuts: shortcuts, window: window)
        window.delegate = delegate
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
        }
        func send(_ type: NSEvent.EventType, _ key: Int, _ flags: NSEvent.ModifierFlags = [], _ characters: String = "") {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(key))!
            _ = delegate.handleTestEvent(event)
        }
        func command() { send(.flagsChanged, kVK_Command, .command) }
        func release() { send(.flagsChanged, kVK_Command) }
        func key(_ code: Int, _ text: String) { send(.keyDown, code, .command, text) }

        command(); key(kVK_ANSI_3, "3")
        require(pasteboard.string(forType: .string) == entries[2].title, "single digit restores without Return")
        app.unhide(nil)
        command(); key(kVK_ANSI_1, "1")
        require(pasteboard.string(forType: .string) == entries[2].title, "ambiguous prefix permits a second digit")
        release()
        require(pasteboard.string(forType: .string) == entries[0].title, "releasing Command confirms the prefix")
        app.unhide(nil)
        command(); key(kVK_ANSI_1, "1"); key(kVK_ANSI_2, "2")
        require(pasteboard.string(forType: .string) == entries[11].title, "multiple digits restore the matching entry")
        app.unhide(nil)
        command(); key(kVK_ANSI_1, "1")
        delegate.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
        require(pasteboard.string(forType: .string) == entries[11].title, "losing focus cancels pending restore")
        app.unhide(nil)
        command(); key(kVK_ANSI_1, "1")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
        require(pasteboard.string(forType: .string) == entries[0].title, "held single-digit prefix restores after a short pause")
        app.unhide(nil)
        model.query = "匹配"
        command(); key(kVK_ANSI_2, "2")
        require(pasteboard.string(forType: .string) == entries[5].title, "filtered shortcut restores the matching entry")
        app.unhide(nil)
        model.query = ""
        model.setFirstVisibleID(entries[4].id)
        command(); key(kVK_ANSI_2, "2")
        require(pasteboard.string(forType: .string) == entries[5].title, "numbering starts at the first visible entry")
        print("PASS: numbered shortcut restore, multi-digit input, focus cancellation, filtering and visible numbering")
    }
}
