import AppKit
import Foundation
import ServiceManagement

enum LoginItemStatus: Equatable {
    case disabled
    case enabled
    case requiresApproval
}

protocol LoginItemBackend {
    var status: LoginItemStatus { get }
    func enable() throws
    func disable() throws
}

protocol LegacyLoginItemBackend: LoginItemBackend {
    var isInstalled: Bool { get }
    var targetsCurrentApp: Bool { get }
}

final class LoginItemController {
    private let native: LoginItemBackend?
    private let legacy: LegacyLoginItemBackend

    init(native: LoginItemBackend?, legacy: LegacyLoginItemBackend) {
        self.native = native
        self.legacy = legacy
    }

    static func system() -> LoginItemController {
        let legacy = LaunchAgentLoginItem()
        if #available(macOS 13.0, *) {
            return LoginItemController(native: NativeLoginItem(), legacy: legacy)
        }
        return LoginItemController(native: nil, legacy: legacy)
    }

    var status: LoginItemStatus {
        let nativeStatus = native?.status ?? .disabled
        let legacyStatus = legacy.status
        if nativeStatus == .enabled || legacyStatus == .enabled { return .enabled }
        if nativeStatus == .requiresApproval || legacyStatus == .requiresApproval { return .requiresApproval }
        return .disabled
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if let native = native { try native.enable() }
            else { try legacy.enable() }
        } else {
            if let native = native, native.status != .disabled { try native.disable() }
            if legacy.isInstalled { try legacy.disable() }
        }
    }

    /// Preserve a previously enabled legacy item when moving to the native API.
    func migrateLegacyIfNeeded() throws {
        guard let native = native, legacy.isInstalled, legacy.targetsCurrentApp,
              legacy.status == .enabled else { return }
        if native.status == .disabled { try native.enable() }
        if native.status == .enabled { try legacy.disable() }
    }
}

@available(macOS 13.0, *)
struct NativeLoginItem: LoginItemBackend {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .disabled
        }
    }
    func enable() throws {
        if status == .disabled { try SMAppService.mainApp.register() }
    }
    func disable() throws {
        if status != .disabled { try SMAppService.mainApp.unregister() }
    }
}

struct LaunchAgentLoginItem: LegacyLoginItemBackend {
    static let label = "local.pastemate.launch-on-login"
    private let agentURL: URL
    private let bundleURL: URL
    private let expectedBundleID: String
    private let runLaunchctl: ([String]) -> Int32

    init(bundleURL: URL = Bundle.main.bundleURL,
         expectedBundleID: String = "local.pastemate.app",
         agentDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true),
         runLaunchctl: @escaping ([String]) -> Int32 = LaunchAgentLoginItem.launchctl) {
        self.bundleURL = bundleURL
        self.expectedBundleID = expectedBundleID
        self.agentURL = agentDirectory.appendingPathComponent(Self.label + ".plist")
        self.runLaunchctl = runLaunchctl
    }

    private var recordedBundleURL: URL? {
        guard let data = try? Data(contentsOf: agentURL),
              let plist = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              plist["Label"] as? String == Self.label,
              let arguments = plist["ProgramArguments"] as? [String],
              arguments.count == 3, arguments[0] == "/usr/bin/open", arguments[1] == "-g",
              arguments[2].hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: arguments[2], isDirectory: true).standardizedFileURL
        guard url.pathExtension.lowercased() == "app" else { return nil }
        if FileManager.default.fileExists(atPath: url.path) {
            guard Bundle(url: url)?.bundleIdentifier == expectedBundleID else { return nil }
        } else {
            let environment = plist["EnvironmentVariables"] as? [String: String]
            guard environment?["PASTEMATE_LOGIN_ITEM_OWNER"] == expectedBundleID ||
                    url.lastPathComponent.lowercased().hasPrefix("pastemate") else { return nil }
        }
        return url
    }

    var isInstalled: Bool { recordedBundleURL != nil }
    var targetsCurrentApp: Bool {
        recordedBundleURL?.resolvingSymlinksInPath() == bundleURL.standardizedFileURL.resolvingSymlinksInPath()
    }
    var status: LoginItemStatus {
        guard isInstalled else { return .disabled }
        if #available(macOS 13.0, *), SMAppService.statusForLegacyPlist(at: agentURL) == .requiresApproval {
            return .requiresApproval
        }
        return .enabled
    }

    func enable() throws {
        if isInstalled && targetsCurrentApp { return }
        if FileManager.default.fileExists(atPath: agentURL.path) && !isInstalled {
            throw LoginItemError.conflictingLaunchAgent
        }
        guard bundleURL.pathExtension == "app", Bundle(url: bundleURL)?.bundleIdentifier == expectedBundleID else {
            throw LoginItemError.notAnApplication
        }
        let plist: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": ["/usr/bin/open", "-g", bundleURL.standardizedFileURL.path],
            "EnvironmentVariables": ["PASTEMATE_LOGIN_ITEM_OWNER": expectedBundleID],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: agentURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: agentURL.path)
    }

    func disable() throws {
        guard FileManager.default.fileExists(atPath: agentURL.path) else { return }
        guard isInstalled else { throw LoginItemError.conflictingLaunchAgent }
        let service = "gui/\(getuid())/\(Self.label)"
        if runLaunchctl(["bootout", service]) != 0 && runLaunchctl(["print", service]) == 0 {
            throw LoginItemError.unloadFailed
        }
        try FileManager.default.removeItem(at: agentURL)
    }

    private static func launchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus }
        catch { return -1 }
    }
}

enum LoginItemError: LocalizedError {
    case conflictingLaunchAgent
    case notAnApplication
    case unloadFailed

    var errorDescription: String? {
        switch self {
        case .conflictingLaunchAgent: return "已有同名启动项，无法安全修改。"
        case .notAnApplication: return "请先将 PasteMate 安装到“应用程序”文件夹后再开启。"
        case .unloadFailed: return "无法停用原有启动项，请稍后重试。"
        }
    }
}
