import AppKit
import Carbon
import Combine

private let hotKeySignature: OSType = 0x504D4154 // PMAT
private let hotKeyCallback: EventHandlerUPP = { _, event, context in
    guard let event = event, let context = context else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard result == noErr, id.signature == hotKeySignature else { return OSStatus(eventNotHandledErr) }
    Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue().handle(id: id.id)
    return noErr
}

struct Shortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String

    static let defaultShortcut = Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | optionKey), keyLabel: "V")
    private static let allowedModifiers = UInt32(cmdKey | optionKey | controlKey | shiftKey)

    var isValid: Bool {
        keyCode <= UInt32(UInt16.max) && keyCode != UInt32(kVK_Escape) &&
        modifiers & ~Self.allowedModifiers == 0 &&
        modifiers & UInt32(cmdKey | optionKey | controlKey) != 0 &&
        !keyLabel.isEmpty && keyLabel.count <= 20
    }

    var displayName: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + keyLabel
    }

    static func from(event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        let specialKeys: [UInt16: String] = [
            UInt16(kVK_Return): "↩", UInt16(kVK_Tab): "⇥", UInt16(kVK_Space): "Space",
            UInt16(kVK_Delete): "⌫", UInt16(kVK_ForwardDelete): "⌦",
            UInt16(kVK_LeftArrow): "←", UInt16(kVK_RightArrow): "→",
            UInt16(kVK_UpArrow): "↑", UInt16(kVK_DownArrow): "↓",
            UInt16(kVK_Home): "Home", UInt16(kVK_End): "End",
            UInt16(kVK_PageUp): "Page Up", UInt16(kVK_PageDown): "Page Down",
            UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3", UInt16(kVK_F4): "F4",
            UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6", UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8",
            UInt16(kVK_F9): "F9", UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12",
            UInt16(kVK_F13): "F13", UInt16(kVK_F14): "F14", UInt16(kVK_F15): "F15", UInt16(kVK_F16): "F16",
            UInt16(kVK_F17): "F17", UInt16(kVK_F18): "F18", UInt16(kVK_F19): "F19", UInt16(kVK_F20): "F20"
        ]
        let characters = event.charactersIgnoringModifiers ?? ""
        let label = specialKeys[event.keyCode] ?? (characters.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } ? characters.uppercased() : "")
        let shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: label)
        return shortcut.isValid ? shortcut : nil
    }
}

final class GlobalHotKey {
    var action: () -> Void
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var registeredShortcut: Shortcut?
    private var currentID: UInt32 = 0
    init(action: @escaping () -> Void) { self.action = action }

    func register(_ shortcut: Shortcut) -> OSStatus {
        guard shortcut.isValid else { return OSStatus(paramErr) }
        if let current = registeredShortcut, ref != nil,
           current.keyCode == shortcut.keyCode && current.modifiers == shortcut.modifiers { return noErr }
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let installed = InstallEventHandler(GetApplicationEventTarget(), hotKeyCallback, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard installed == noErr else { return installed }
        }
        let newID: UInt32 = currentID == 1 ? 2 : 1
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: hotKeySignature, id: newID), GetApplicationEventTarget(), 0, &newRef)
        guard status == noErr else {
            if ref == nil, let handler = handler { RemoveEventHandler(handler); self.handler = nil }
            return status
        }
        if let ref = ref { UnregisterEventHotKey(ref) }
        ref = newRef
        registeredShortcut = shortcut
        currentID = newID
        return noErr
    }
    func handle(id: UInt32) { if id == currentID { action() } }
    func unregister() {
        if let ref = ref { UnregisterEventHotKey(ref); self.ref = nil }
        if let handler = handler { RemoveEventHandler(handler); self.handler = nil }
        registeredShortcut = nil
        currentID = 0
    }
    deinit { unregister() }
}

final class ShortcutManager: ObservableObject {
    private static let defaultsKey = "globalShortcut"
    @Published private(set) var shortcut: Shortcut
    @Published private(set) var registrationError: String?
    @Published var recording = false
    @Published var message = "点击“录制快捷键”，然后按下新的组合键。"
    private let hotkey: GlobalHotKey
    private let defaults: UserDefaults

    init(hotkey: GlobalHotKey, defaults: UserDefaults = .standard) {
        self.hotkey = hotkey
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode(Shortcut.self, from: data), saved.isValid {
            shortcut = saved
        } else {
            shortcut = .defaultShortcut
        }
    }

    @discardableResult func retry() -> Bool {
        let status = hotkey.register(shortcut)
        if status == noErr {
            registrationError = nil
            return true
        }
        registrationError = "\(shortcut.displayName) 注册失败（\(status)），可能与其他应用冲突。请释放该快捷键后从菜单栏重试。"
        return false
    }

    func beginRecording() {
        message = "请按下新的组合键；按 Esc 取消。"
        recording = true
    }

    func cancelRecording() {
        recording = false
        message = "已取消录制。"
    }

    func record(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { cancelRecording(); return }
        guard let candidate = Shortcut.from(event: event) else {
            message = "请同时按住 ⌘、⌥ 或 ⌃，再按一个按键；按 Esc 取消。"
            return
        }
        apply(candidate)
    }

    func apply(_ candidate: Shortcut) {
        recording = false
        let status = hotkey.register(candidate)
        guard status == noErr else {
            message = "\(candidate.displayName) 注册失败（\(status)），可能与其他应用冲突；当前快捷键未更改。"
            return
        }
        shortcut = candidate
        defaults.set(try? JSONEncoder().encode(candidate), forKey: Self.defaultsKey)
        registrationError = nil
        message = "快捷键已设置为 \(candidate.displayName)。"
    }
}
