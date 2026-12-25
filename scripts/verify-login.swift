import AppKit
import Foundation

enum FakeError: Error { case failure }

final class FakeNative: LoginItemBackend {
    var status: LoginItemStatus
    var enabledStatus: LoginItemStatus = .enabled
    var shouldFail = false
    var enables = 0
    var disables = 0
    init(_ status: LoginItemStatus) { self.status = status }
    func enable() throws {
        enables += 1
        if shouldFail { throw FakeError.failure }
        status = enabledStatus
    }
    func disable() throws { disables += 1; status = .disabled }
}

final class FakeLegacy: LegacyLoginItemBackend {
    var status: LoginItemStatus
    var isInstalled: Bool
    var targetsCurrentApp: Bool
    var enables = 0
    var disables = 0
    init(_ status: LoginItemStatus, installed: Bool, target: Bool = true) {
        self.status = status; self.isInstalled = installed; self.targetsCurrentApp = target
    }
    func enable() throws { enables += 1; isInstalled = true; status = .enabled }
    func disable() throws { disables += 1; isInstalled = false; status = .disabled }
}

@main struct VerifyLogin {
    static var checks = 0
    static func require(_ condition: @autoclosure () -> Bool, _ label: String) {
        guard condition() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
        checks += 1
    }
    static func main() throws {
        let native = FakeNative(.disabled), legacy = FakeLegacy(.disabled, installed: false)
        let controller = LoginItemController(native: native, legacy: legacy)
        require(controller.status == .disabled, "initially disabled")
        try controller.setEnabled(true)
        require(controller.status == .enabled && native.enables == 1 && legacy.enables == 0, "enable native login item")
        try controller.setEnabled(false)
        require(controller.status == .disabled && native.disables == 1, "disable native login item")

        let nativeMigration = FakeNative(.disabled), legacyMigration = FakeLegacy(.enabled, installed: true)
        let migrate = LoginItemController(native: nativeMigration, legacy: legacyMigration)
        try migrate.migrateLegacyIfNeeded()
        require(migrate.status == .enabled && nativeMigration.enables == 1 && legacyMigration.disables == 1, "migrate enabled legacy item")
        try migrate.migrateLegacyIfNeeded()
        require(nativeMigration.enables == 1 && legacyMigration.disables == 1, "migration is idempotent")

        let failedNative = FakeNative(.disabled), protectedLegacy = FakeLegacy(.enabled, installed: true)
        failedNative.shouldFail = true
        let failedMigration = LoginItemController(native: failedNative, legacy: protectedLegacy)
        do { try failedMigration.migrateLegacyIfNeeded(); require(false, "migration failure throws") }
        catch { require(protectedLegacy.isInstalled && failedMigration.status == .enabled, "failed migration preserves legacy startup") }

        let approvalNative = FakeNative(.disabled), retainedLegacy = FakeLegacy(.enabled, installed: true)
        approvalNative.enabledStatus = .requiresApproval
        let pending = LoginItemController(native: approvalNative, legacy: retainedLegacy)
        try pending.migrateLegacyIfNeeded()
        require(retainedLegacy.isInstalled && pending.status == .enabled, "approval-required migration retains legacy")
        try pending.setEnabled(false)
        require(pending.status == .disabled && !retainedLegacy.isInstalled && approvalNative.disables == 1, "disable removes both registrations")
        let blockedNative = FakeNative(.disabled), blockedLegacy = FakeLegacy(.requiresApproval, installed: true)
        let blocked = LoginItemController(native: blockedNative, legacy: blockedLegacy)
        try blocked.migrateLegacyIfNeeded()
        require(blocked.status == .requiresApproval && blockedNative.enables == 0, "do not bypass a denied legacy item")
        let differentNative = FakeNative(.disabled), differentLegacy = FakeLegacy(.enabled, installed: true, target: false)
        try LoginItemController(native: differentNative, legacy: differentLegacy).migrateLegacyIfNeeded()
        require(differentNative.enables == 0 && differentLegacy.isInstalled, "do not migrate an item for another app path")
        let fallback = FakeLegacy(.disabled, installed: false)
        let oldSystem = LoginItemController(native: nil, legacy: fallback)
        try oldSystem.setEnabled(true)
        require(oldSystem.status == .enabled && fallback.enables == 1, "enable legacy fallback")
        try oldSystem.setEnabled(false)
        require(oldSystem.status == .disabled && fallback.disables == 1, "disable legacy fallback")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundle = directory.appendingPathComponent("测试 文件/改名的 PasteMate.app")
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "local.pastemate.app", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let agents = directory.appendingPathComponent("LaunchAgents")
        var commands: [[String]] = []
        let disk = LaunchAgentLoginItem(bundleURL: bundle, agentDirectory: agents, runLaunchctl: { commands.append($0); return 0 })
        try disk.enable()
        let url = agents.appendingPathComponent(LaunchAgentLoginItem.label + ".plist")
        let saved = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil) as! [String: Any]
        require(disk.isInstalled && disk.targetsCurrentApp && disk.status == .enabled, "recognize created agent")
        require((saved["ProgramArguments"] as? [String]) == ["/usr/bin/open", "-g", bundle.path], "preserve app path with spaces")
        require(saved["RunAtLoad"] as? Bool == true && saved["LimitLoadToSessionType"] as? String == "Aqua", "agent starts at user login")
        try FileManager.default.moveItem(at: bundle, to: directory.appendingPathComponent("moved.app"))
        require(disk.isInstalled, "recognize owned agent after the app is moved")
        try disk.disable()
        require(!FileManager.default.fileExists(atPath: url.path) && commands.first?.first == "bootout", "disable removes agent and unloads it")
        let foreign: [String: Any] = ["Label": "someone.else", "ProgramArguments": ["/usr/bin/true"]]
        let foreignData = try PropertyListSerialization.data(fromPropertyList: foreign, format: .xml, options: 0)
        try foreignData.write(to: url)
        do { try disk.enable(); require(false, "foreign agent is not overwritten") }
        catch { require((try? Data(contentsOf: url)) == foreignData, "preserve conflicting agent") }
        do { try disk.disable(); require(false, "foreign agent is not removed") }
        catch { require((try? Data(contentsOf: url)) == foreignData, "preserve conflicting agent on disable") }
        print("PASS: \(checks) login-item checks")
    }
}
