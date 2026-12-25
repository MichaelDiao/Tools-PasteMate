import AppKit
import Foundation

private final class FakeNative: LoginItemBackend {
    var status: LoginItemStatus = .disabled
    func enable() throws { status = .enabled }
    func disable() throws { status = .disabled }
}
private final class FakeLegacy: LegacyLoginItemBackend {
    var status: LoginItemStatus = .disabled
    var isInstalled = false
    var targetsCurrentApp = true
    func enable() throws { status = .enabled; isInstalled = true }
    func disable() throws { status = .disabled; isInstalled = false }
}
@main struct LoginMenuCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(status) }
        let native = FakeNative(), legacy = FakeLegacy()
        let controller = LoginItemController(native: native, legacy: legacy)
        let suite = "PasteMateMenuUITest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcuts = ShortcutManager(hotkey: GlobalHotKey(action: {}), defaults: defaults)
        let delegate = AppDelegate()
        delegate.configureTestMenu(status: status, shortcuts: shortcuts, login: controller)
        guard let item = delegate.testLoginItem, item.title == "登录时启动", item.state == .off else { fatalError("missing disabled menu switch") }
        guard app.sendAction(item.action!, to: item.target, from: item) else { fatalError("action not sent") }
        guard item.state == .on && native.status == .enabled else { fatalError("menu did not enable login") }
        guard app.sendAction(item.action!, to: item.target, from: item) else { fatalError("action not sent") }
        guard item.state == .off && native.status == .disabled else { fatalError("menu did not disable login") }
        native.status = .requiresApproval
        delegate.menuWillOpen(status.menu!)
        guard item.state == .mixed && item.title.contains("需系统允许") else { fatalError("approval state not reflected") }
        print("PASS: menu switch enables, disables and displays system approval state")
    }
}
