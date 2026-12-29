import AppKit
import Combine
import PasteMateCore

final class HistoryModel: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []
    @Published var query = "" { didSet { ensureSelection() } }
    @Published var selectedID: UUID?
    @Published var showShortcutNumbers = false
    @Published private(set) var firstVisibleID: UUID?
    @Published private(set) var searchFocusRequest = 0
    @Published private(set) var scrollToSelectionRequest = 0
    @Published var feedback = "选择一条记录，将其恢复到剪贴板。"
    @Published private(set) var notice: String?
    @Published var storageError: String?
    private var history: History
    private let store: HistoryStore
    private let pasteboard: NSPasteboard
    private var lastChange: Int
    private var timer: Timer?
    private var canSave = true

    init(pasteboard: NSPasteboard = .general, store: HistoryStore) {
        self.pasteboard = pasteboard; self.store = store; self.lastChange = pasteboard.changeCount
        do {
            let loaded = try store.load()
            history = History(entries: loaded.map(PasteboardSnapshot.repairingDisplayMetadata))
        }
        catch {
            history = History()
            storageError = "历史记录读取失败，已暂停保存以保护原文件：\(error.localizedDescription)"
            canSave = false
        }
        entries = history.entries
        selectedID = entries.first?.id
    }
    var filtered: [HistoryEntry] { entries.filter { $0.matches(query) } }
    var firstVisibleIndex: Int {
        filtered.firstIndex { $0.id == firstVisibleID } ?? 0
    }
    func setFirstVisibleID(_ id: UUID?) {
        if firstVisibleID != id { firstVisibleID = id }
    }
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
        if let timer = timer { RunLoop.main.add(timer, forMode: .common) }
    }
    func poll() {
        let change = pasteboard.changeCount
        guard change != lastChange else { return }
        let result = PasteboardSnapshot.capture(pasteboard)
        // A second copy during a read must be captured on the next poll.
        guard pasteboard.changeCount == change else { return }
        lastChange = change
        switch result {
        case .ignored(let reason):
            feedback = reason
            notice = reason
        case .entry(let entry):
            if history.add(entry) {
                entries = history.entries
                ensureSelection()
                persist()
                feedback = "已保存\(entry.kind)到历史记录"
                notice = nil
            }
        }
    }
    func restore(_ entry: HistoryEntry) -> Bool {
        let success = PasteboardSnapshot.restore(entry, to: pasteboard)
        // Never re-import the write we just performed.
        lastChange = pasteboard.changeCount
        if success {
            var restored = entry
            restored.date = Date()
            if history.add(restored) {
                entries = history.entries
                ensureSelection()
                persist()
            }
        }
        feedback = success ? "已恢复到剪贴板，可粘贴。" : "恢复失败，请重试。"
        notice = success ? nil : feedback
        return success
    }
    func deleteSelected() {
        guard let id = selectedID else { return }
        history.delete(id: id); entries = history.entries; ensureSelection(); persist()
        feedback = "已删除该条历史记录"
    }
    func moveSelection(_ delta: Int) {
        let list = filtered
        guard !list.isEmpty else { selectedID = nil; return }
        let current = list.firstIndex { $0.id == selectedID } ?? (delta > 0 ? -1 : list.count)
        selectedID = list[max(0, min(list.count - 1, current + delta))].id
    }
    func selectFirst() {
        selectedID = filtered.first?.id
        scrollToSelectionRequest &+= 1
    }
    @discardableResult func select(number: Int) -> Bool {
        let list = filtered
        let start = list.firstIndex { $0.id == firstVisibleID } ?? 0
        guard number > 0 && number <= list.count - start else { return false }
        selectedID = list[start + number - 1].id
        return true
    }
    func focusSearch() { searchFocusRequest &+= 1 }
    func selectedEntry() -> HistoryEntry? { filtered.first { $0.id == selectedID } }
    private func ensureSelection() {
        let list = filtered
        if !list.contains(where: { $0.id == selectedID }) { selectedID = list.first?.id }
    }
    private func persist() {
        guard canSave else { return }
        do { try store.save(entries); storageError = nil }
        catch { storageError = "历史记录保存失败：\(error.localizedDescription)" }
    }
}
