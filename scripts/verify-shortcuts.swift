import AppKit
import Carbon
import Foundation

@main struct VerifyShortcuts {
    static var checks = 0
    static func require(_ condition: @autoclosure () -> Bool, _ label: String) {
        guard condition() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
        checks += 1
    }
    static func main() {
        _ = NSApplication.shared
        let suite = "PasteMateShortcutTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Shortcut(keyCode: UInt32(kVK_F18), modifiers: UInt32(controlKey | optionKey | shiftKey), keyLabel: "F18")
        let second = Shortcut(keyCode: UInt32(kVK_F19), modifiers: UInt32(controlKey | optionKey | shiftKey), keyLabel: "F19")
        var actions = 0
        let hotkey = GlobalHotKey(action: { actions += 1 })
        let manager = ShortcutManager(hotkey: hotkey, defaults: defaults)
        require(manager.shortcut == .defaultShortcut, "default shortcut")
        require(first.displayName == "⌃⌥⇧F18", "modifier display")
        manager.apply(first)
        require(manager.shortcut == first, "register and save first shortcut")
        hotkey.handle(id: 1)
        require(actions == 1, "first registered shortcut dispatches")
        require(ShortcutManager(hotkey: GlobalHotKey(action: {}), defaults: defaults).shortcut == first, "load saved shortcut")

        var occupied: EventHotKeyRef?
        let status = RegisterEventHotKey(second.keyCode, second.modifiers, EventHotKeyID(signature: 0x54535431, id: 42), GetApplicationEventTarget(), 0, &occupied)
        require(status == noErr && occupied != nil, "reserve conflicting shortcut")
        manager.apply(second)
        require(manager.shortcut == first && manager.message.contains("注册失败"), "conflict keeps previous shortcut")
        hotkey.handle(id: 1)
        require(actions == 2, "previous shortcut still dispatches after conflict")
        require(ShortcutManager(hotkey: GlobalHotKey(action: {}), defaults: defaults).shortcut == first, "conflict does not change saved shortcut")
        var oldProbe: EventHotKeyRef?
        let probe = RegisterEventHotKey(first.keyCode, first.modifiers, EventHotKeyID(signature: 0x54535432, id: 43), GetApplicationEventTarget(), 0, &oldProbe)
        if let oldProbe = oldProbe { UnregisterEventHotKey(oldProbe) }
        require(probe != noErr, "previous shortcut remains registered after conflict")
        if let occupied = occupied { UnregisterEventHotKey(occupied) }
        manager.apply(second)
        require(manager.shortcut == second, "replace after conflict cleared")
        hotkey.handle(id: 1); hotkey.handle(id: 2)
        require(actions == 3, "only replacement shortcut dispatches")
        require(ShortcutManager(hotkey: GlobalHotKey(action: {}), defaults: defaults).shortcut == second, "replacement persists")
        var oldReleased: EventHotKeyRef?
        let released = RegisterEventHotKey(first.keyCode, first.modifiers, EventHotKeyID(signature: 0x54535433, id: 44), GetApplicationEventTarget(), 0, &oldReleased)
        if let oldReleased = oldReleased { UnregisterEventHotKey(oldReleased) }
        require(released == noErr, "old shortcut released after replacement")

        func event(_ code: Int, _ flags: NSEvent.ModifierFlags, _ characters: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))!
        }
        require(Shortcut.from(event: event(kVK_ANSI_V, [.command, .shift], "v"))?.displayName == "⇧⌘V", "record modifiers and key")
        require(Shortcut.from(event: event(kVK_ANSI_V, [.shift], "v")) == nil, "reject unmodified typing")
        manager.beginRecording()
        manager.record(event(kVK_ANSI_V, [], "v"))
        require(manager.recording && manager.shortcut == second, "invalid key keeps recording")
        manager.record(event(kVK_Escape, [], "\u{1b}"))
        require(!manager.recording && manager.shortcut == second, "escape cancels recording")
        hotkey.unregister()
        print("PASS: \(checks) shortcut checks")
    }
}
