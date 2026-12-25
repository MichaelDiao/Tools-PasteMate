import AppKit
import SwiftUI
import Combine
import Carbon
import PasteMateCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var window: NSWindow!
    private var model: HistoryModel!
    private var hotkey: GlobalHotKey!
    private var shortcuts: ShortcutManager!
    private var shortcutWindow: NSWindow!
    private var shortcutObserver: AnyCancellable?
    private var keyMonitor: Any?
    private var shortcutDigits = ""
    private var shortcutDigitsBase: UUID?
    private var pendingNumberedRestore: DispatchWorkItem?
    private var pendingNumberedID: UUID?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        model = HistoryModel(store: HistoryStore(url: base.appendingPathComponent("PasteMate/history.plist")))
        model.start()
        hotkey = GlobalHotKey { [weak self] in
            guard let self = self else { return }
            if self.shortcuts.recording { self.shortcuts.cancelRecording() }
            else { self.showHistory() }
        }
        shortcuts = ShortcutManager(hotkey: hotkey)
        let view = HistoryView(model: model, shortcuts: shortcuts) { [weak self] entry in self?.restore(entry) }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 300), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "PasteMate"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false; window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "PasteMate")
        if statusItem.button?.image == nil { statusItem.button?.title = "PM" }
        shortcutWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 320), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        shortcutWindow.title = "快捷键设置"
        shortcutWindow.contentView = NSHostingView(rootView: ShortcutSettingsView(shortcuts: shortcuts))
        shortcutWindow.center(); shortcutWindow.isReleasedWhenClosed = false; shortcutWindow.delegate = self
        shortcutWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        rebuildMenu()
        shortcutObserver = shortcuts.$shortcut.dropFirst().sink { [weak self] shortcut in
            self?.model.feedback = "全局快捷键 \(shortcut.displayName) 已注册"
            // @Published sends before the new value is assigned.
            DispatchQueue.main.async { self?.rebuildMenu() }
        }
        registerHotkey(showAlert: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self = self else { return event }
            return self.handleKey(event)
        }
    }
    func applicationDidResignActive(_ notification: Notification) {
        resetShortcutNumbers()
        window?.orderOut(nil)
    }
    func windowDidResignKey(_ notification: Notification) {
        if let resigningWindow = notification.object as? NSWindow, resigningWindow === window {
            resetShortcutNumbers()
            resigningWindow.orderOut(nil)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor = keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        hotkey?.unregister()
    }
    private func rebuildMenu() {
        let menu = NSMenu()
        let show = NSMenuItem(title: "显示剪贴板历史（\(shortcuts.shortcut.displayName)）", action: #selector(showHistoryMenu), keyEquivalent: "")
        show.target = self; menu.addItem(show)
        let settings = NSMenuItem(title: "快捷键设置…", action: #selector(showShortcutSettings), keyEquivalent: "")
        settings.target = self; menu.addItem(settings)
        let retry = NSMenuItem(title: "重新注册快捷键", action: #selector(retryHotkey), keyEquivalent: "")
        retry.target = self; menu.addItem(retry)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 PasteMate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
    }
    @objc private func showHistoryMenu() { showHistory() }
    @objc private func showShortcutSettings() {
        if shortcuts.recording { shortcuts.cancelRecording() }
        NSApp.activate(ignoringOtherApps: true)
        shortcutWindow.makeKeyAndOrderFront(nil)
    }
    @objc private func retryHotkey() { registerHotkey(showAlert: true) }
    func windowWillClose(_ notification: Notification) {
        if let closingWindow = notification.object as? NSWindow, closingWindow === shortcutWindow {
            shortcuts.cancelRecording()
        }
    }
    private func registerHotkey(showAlert: Bool) {
        if shortcuts.retry() {
            model.feedback = "全局快捷键 \(shortcuts.shortcut.displayName) 已注册"
        } else if showAlert, let message = shortcuts.registrationError {
            let alert = NSAlert(); alert.messageText = "全局快捷键不可用"; alert.informativeText = message + " 仍可从菜单栏打开历史。"; alert.alertStyle = .warning
            alert.addButton(withTitle: "知道了"); alert.runModal()
        }
    }
    private func showHistory() {
        model.query = ""
        model.selectFirst()
        resetShortcutNumbers()
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let visibleFrame = screen.visibleFrame
            let height = min(300, visibleFrame.height)
            window.setFrame(NSRect(x: visibleFrame.minX, y: visibleFrame.minY, width: visibleFrame.width, height: height), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }
    private func restore(_ entry: HistoryEntry) {
        if model.restore(entry) { NSApp.hide(nil) }
    }
    private func resetShortcutNumbers() {
        cancelNumberedRestore()
        shortcutDigits = ""
        shortcutDigitsBase = nil
        model?.showShortcutNumbers = false
    }
    private func cancelNumberedRestore() {
        pendingNumberedRestore?.cancel()
        pendingNumberedRestore = nil
        pendingNumberedID = nil
    }
    private func finishNumberedRestore() {
        let id = pendingNumberedID
        cancelNumberedRestore()
        guard window.isKeyWindow, let id = id,
              let entry = model.filtered.first(where: { $0.id == id }) else { return }
        restore(entry)
    }
    private func restoreNumberedSelection(_ number: Int) {
        guard let entry = model.selectedEntry() else { return }
        pendingNumberedID = entry.id
        // A short pause permits multi-digit labels; releasing Command confirms immediately.
        let available = model.filtered.count - model.firstVisibleIndex
        if number <= available / 10 {
            let work = DispatchWorkItem { [weak self] in self?.finishNumberedRestore() }
            pendingNumberedRestore = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        } else {
            finishNumberedRestore()
        }
    }
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        if event.type == .flagsChanged {
            if window?.isKeyWindow == true {
                let commandHeld = event.modifierFlags.contains(.command)
                model.showShortcutNumbers = commandHeld
                if !commandHeld {
                    finishNumberedRestore()
                    shortcutDigits = ""
                    shortcutDigitsBase = nil
                }
            }
            return event
        }
        if event.window === shortcutWindow && shortcuts.recording {
            shortcuts.record(event)
            return nil
        }
        guard event.window === window else { return event }
        if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let editingSearch = window.firstResponder is NSTextView
        if modifiers == .command {
            if event.keyCode == UInt16(kVK_ANSI_F) {
                cancelNumberedRestore()
                shortcutDigits = ""
                model.focusSearch()
                return nil
            }
            if let digit = shortcutDigit(event.keyCode) {
                guard !event.isARepeat else { return nil }
                cancelNumberedRestore()
                if shortcutDigitsBase != model.firstVisibleID { shortcutDigits = "" }
                shortcutDigitsBase = model.firstVisibleID
                let combined = shortcutDigits + digit
                if let number = Int(combined), model.select(number: number) {
                    shortcutDigits = combined
                    window.makeFirstResponder(nil)
                    restoreNumberedSelection(number)
                } else if let number = Int(digit), model.select(number: number) {
                    shortcutDigits = digit
                    window.makeFirstResponder(nil)
                    restoreNumberedSelection(number)
                } else {
                    shortcutDigits = ""
                }
                return nil
            }
            cancelNumberedRestore()
            shortcutDigits = ""
            if event.keyCode == UInt16(kVK_Delete), !editingSearch {
                model.deleteSelected(); return nil
            }
        } else {
            cancelNumberedRestore()
            shortcutDigits = ""
        }
        if modifiers.isEmpty {
            switch event.keyCode {
            case UInt16(kVK_DownArrow):
                if !editingSearch { model.moveSelection(1); return nil }
            case UInt16(kVK_UpArrow):
                if !editingSearch { model.moveSelection(-1); return nil }
            case UInt16(kVK_LeftArrow):
                if !editingSearch { model.moveSelection(-1); return nil }
            case UInt16(kVK_RightArrow):
                if !editingSearch { model.moveSelection(1); return nil }
            case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
                if editingSearch {
                    if !model.filtered.isEmpty {
                        model.selectFirst()
                        window.makeFirstResponder(nil)
                    }
                } else if let entry = model.selectedEntry() {
                    restore(entry)
                }
                return nil
            case UInt16(kVK_Delete), UInt16(kVK_ForwardDelete):
                if !editingSearch { model.deleteSelected(); return nil }
            case UInt16(kVK_Escape): window.orderOut(nil); return nil
            default: break
            }
        }
        return event
    }
    private func shortcutDigit(_ keyCode: UInt16) -> String? {
        switch Int(keyCode) {
        case kVK_ANSI_0, kVK_ANSI_Keypad0: return "0"
        case kVK_ANSI_1, kVK_ANSI_Keypad1: return "1"
        case kVK_ANSI_2, kVK_ANSI_Keypad2: return "2"
        case kVK_ANSI_3, kVK_ANSI_Keypad3: return "3"
        case kVK_ANSI_4, kVK_ANSI_Keypad4: return "4"
        case kVK_ANSI_5, kVK_ANSI_Keypad5: return "5"
        case kVK_ANSI_6, kVK_ANSI_Keypad6: return "6"
        case kVK_ANSI_7, kVK_ANSI_Keypad7: return "7"
        case kVK_ANSI_8, kVK_ANSI_Keypad8: return "8"
        case kVK_ANSI_9, kVK_ANSI_Keypad9: return "9"
        default: return nil
        }
    }

}

@main struct PasteMateApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
