import SwiftUI

struct ShortcutSettingsView: View {
    @ObservedObject var shortcuts: ShortcutManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("快捷键设置").font(.title2.weight(.semibold))
            Text("显示剪贴板历史")
                .font(.headline)
            HStack(spacing: 12) {
                Text(shortcuts.shortcut.displayName)
                    .font(.system(.title3, design: .monospaced))
                    .frame(minWidth: 90, alignment: .leading)
                    .accessibilityLabel("当前快捷键 \(shortcuts.shortcut.displayName)")
                Button(shortcuts.recording ? "取消录制" : "录制快捷键") {
                    if shortcuts.recording { shortcuts.cancelRecording() }
                    else { shortcuts.beginRecording() }
                }
                Button("恢复默认") { shortcuts.apply(.defaultShortcut) }
            }
            Text(shortcuts.message)
                .font(.callout).foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("组合键须包含 ⌘、⌥ 或 ⌃；按 Esc 取消录制。")
                .font(.caption).foregroundColor(.secondary)
            if let error = shortcuts.registrationError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundColor(.orange)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: 460)
        .frame(minHeight: 300, alignment: .topLeading)
    }
}
