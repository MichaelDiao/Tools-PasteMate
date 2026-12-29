import Foundation
import AppKit
import PasteMateCore

@main struct Verify {
    static var checks = 0
    static func require(_ condition: @autoclosure () -> Bool, _ label: String) {
        guard condition() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
        checks += 1
    }
    static func main() throws {
        func entry(_ value: String) -> HistoryEntry {
            HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "public.utf8-plain-text", data: Data(value.utf8))])], title: value, searchText: value, kind: "文本")
        }
        var history = History()
        let a = entry("你好 File.TXT"), b = entry("another")
        require(history.add(a) && history.add(b) && history.add(entry("你好 File.TXT")), "add and deduplicate")
        require(history.entries.map(\.id) == [a.id, b.id], "dedup order and identity")
        require(a.matches("file 你好") && !a.matches("file missing"), "search terms")
        history.delete(id: a.id)
        require(history.entries.map(\.id) == [b.id], "delete")
        var countLimited = History()
        for i in 0..<101 { _ = countLimited.add(entry("\(i)")) }
        require(countLimited.entries.count == 100 && countLimited.entries.last?.title == "1", "count limit")
        let large = HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "x", data: Data(count: History.maxEntryBytes + 1))])], title: "large", searchText: "", kind: "图片")
        require(!countLimited.add(large), "oversize limit")
        var bytesLimited = History()
        for i in 0..<6 {
            let part = Representation(type: "\(i)", data: Data(count: History.maxEntryBytes))
            _ = bytesLimited.add(HistoryEntry(items: [ClipboardItem(representations: [part])], title: "\(i)", searchText: "", kind: "图片"))
        }
        require(bytesLimited.entries.count == 5, "total size limit")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let protectionProbe = dir.appendingPathComponent("protection-probe")
        do {
            try Data("probe".utf8).write(to: protectionProbe, options: [.atomic, .completeFileProtectionUnlessOpen])
            _ = try Data(contentsOf: protectionProbe)
        } catch {
            let nsError = error as NSError
            let session = CGSessionCopyCurrentDictionary() as? [String: Any]
            if session?["CGSSessionScreenIsLocked"] as? Bool == true,
               nsError.domain == NSCocoaErrorDomain,
               [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(nsError.code) {
                print("PASS: \(checks) in-memory checks; SKIP: protected-file checks require an unlocked session")
                return
            }
            throw error
        }
        let store = HistoryStore(url: dir.appendingPathComponent("history.plist"))
        try store.save([a, b])
        let loaded = try store.load()
        require(loaded == [a, b], "persistent round trip")
        let attrs = try FileManager.default.attributesOfItem(atPath: store.url.path)
        require((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "file permissions")
        let pb = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let dest = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pb.releaseGlobally(); dest.releaseGlobally() }
        let text = NSPasteboardItem(); text.setString("你好 Clipboard", forType: .string)
        let file = NSPasteboardItem(); file.setString("file:///tmp/My%20File.txt", forType: .fileURL)
        require(pb.writeObjects([text, file]), "write text and file")
        guard case .entry(let snapshot) = PasteboardSnapshot.capture(pb) else { fatalError("text/file capture failed") }
        require(snapshot.items.count == 2 && snapshot.matches("file.txt 你好"), "capture and file search")
        require(PasteboardSnapshot.restore(snapshot, to: dest), "restore text and file")
        require(dest.pasteboardItems?.count == 2 && dest.pasteboardItems?.first?.string(forType: .string) == "你好 Clipboard", "restored contents")
        pb.clearContents()
        let legacyType = NSPasteboard.PasteboardType("com.apple.traditional-mac-plain-text")
        let legacyBytes = Data("?? iOS ? Max SD".utf8)
        let unicodeText = "中文 iOS 与 Max SD"
        let mixedText = NSPasteboardItem()
        require(mixedText.setData(legacyBytes, forType: legacyType) && mixedText.setString(unicodeText, forType: .string), "write legacy and Unicode representations")
        require(pb.writeObjects([mixedText]), "write mixed text formats")
        guard case .entry(let unicodeEntry) = PasteboardSnapshot.capture(pb) else { fatalError("mixed text capture failed") }
        require(unicodeEntry.title == unicodeText && unicodeEntry.matches("中文 Max"), "prefer Unicode over lossy legacy text")
        require(PasteboardSnapshot.restore(unicodeEntry, to: dest), "restore mixed text formats")
        let restoredText = dest.pasteboardItems?.first
        require(restoredText?.string(forType: .string) == unicodeText && restoredText?.data(forType: legacyType) == legacyBytes, "preserve Unicode and legacy bytes")
        require((restoredText?.types.firstIndex(of: .string) ?? .max) < (restoredText?.types.firstIndex(of: legacyType) ?? .min), "offer Unicode before legacy when restoring")
        let utf16Text = "你好，世界"
        let oldRep = Representation(type: legacyType.rawValue, data: Data("?????".utf8))
        for (type, encoding) in [("public.utf16-plain-text", String.Encoding.utf16LittleEndian),
                                 ("public.utf16-external-plain-text", String.Encoding.utf16BigEndian)] {
            let rep = Representation(type: type, data: utf16Text.data(using: encoding)!)
            let saved = HistoryEntry(items: [ClipboardItem(representations: [oldRep, rep])], title: "?????", searchText: "?????", kind: "文本")
            let fixed = PasteboardSnapshot.repairingDisplayMetadata(saved)
            require(fixed.title == utf16Text && fixed.matches("你好"), "repair \(type) metadata")
            require(fixed.id == saved.id && fixed.date == saved.date && fixed.items == saved.items, "preserve \(type) snapshot")
            require(PasteboardSnapshot.repairingDisplayMetadata(fixed) == fixed, "metadata repair is idempotent")
        }
        let markedUTF16 = Representation(type: "public.utf16-plain-text",
                                         data: Data([0xff, 0xfe]) + utf16Text.data(using: .utf16LittleEndian)!)
        let invalidUTF8 = Representation(type: "public.utf8-plain-text", data: Data([0xff]))
        let fallback = HistoryEntry(items: [ClipboardItem(representations: [oldRep, markedUTF16, invalidUTF8])],
                                    title: "?????", searchText: "?????", kind: "文本")
        require(PasteboardSnapshot.repairingDisplayMetadata(fallback).title == utf16Text, "fall back from invalid UTF-8 to marked UTF-16")
        pb.clearContents()
        let utf16Item = NSPasteboardItem()
        require(utf16Item.setData(oldRep.data, forType: legacyType) &&
                utf16Item.setData(markedUTF16.data, forType: .init(markedUTF16.type)) &&
                pb.writeObjects([utf16Item]), "write UTF-16 clipboard data")
        guard case .entry(let utf16Entry) = PasteboardSnapshot.capture(pb) else { fatalError("UTF-16 capture failed") }
        require(utf16Entry.title == utf16Text, "capture UTF-16 ahead of legacy text")
        let fileWithText = HistoryEntry(items: fallback.items, title: "文件.png", searchText: "文件.png", kind: "文件")
        let repairedFile = PasteboardSnapshot.repairingDisplayMetadata(fileWithText)
        require(repairedFile.title == "文件.png" && repairedFile.matches("你好 文件"), "preserve file title and enrich search")
        let repairStore = HistoryStore(url: dir.appendingPathComponent("repair.plist"))
        var oldEntry = unicodeEntry
        oldEntry.title = "?? iOS ? Max SD"
        oldEntry.searchText = oldEntry.title
        try repairStore.save([oldEntry])
        let originalFile = try Data(contentsOf: repairStore.url)
        let repairedModel = HistoryModel(pasteboard: pb, store: repairStore)
        require(repairedModel.entries.first?.title == unicodeText && repairedModel.entries.first?.matches("中文") == true, "repair saved title on load")
        require(repairedModel.entries.first?.items == oldEntry.items, "repair keeps saved clipboard representations")
        let afterRepairLoad = try Data(contentsOf: repairStore.url)
        require(afterRepairLoad == originalFile, "loading repaired metadata does not rewrite the store")
        pb.clearContents()
        let sensitive = NSPasteboardItem(); sensitive.setString("secret", forType: .string); sensitive.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        require(pb.writeObjects([sensitive]), "write sensitive marker")
        if case .ignored = PasteboardSnapshot.capture(pb) { require(true, "skip sensitive marker") } else { require(false, "skip sensitive marker") }
        pb.clearContents()
        let image = NSPasteboardItem(); let bytes = Data([137, 80, 78, 71]); image.setData(bytes, forType: .png)
        require(pb.writeObjects([image]), "write image")
        guard case .entry(let imageEntry) = PasteboardSnapshot.capture(pb) else { fatalError("image capture failed") }
        require(imageEntry.kind == "图片" && PasteboardSnapshot.restore(imageEntry, to: dest) && dest.data(forType: .png) == bytes, "image round trip")
        let modelStore = HistoryStore(url: dir.appendingPathComponent("model.plist"))
        let model = HistoryModel(pasteboard: pb, store: modelStore)
        pb.clearContents(); require(pb.setString("first", forType: .string), "write first"); model.poll()
        pb.clearContents(); require(pb.setString("second", forType: .string), "write second"); model.poll()
        require(model.entries.count == 2, "polling changes")
        let first = model.entries.last!
        require(model.restore(first), "model restore")
        model.poll()
        require(model.entries.map(\.title) == ["first", "second"], "restore moves the selected record to the front without duplication")
        require(model.entries.first?.id == first.id && model.entries.first!.date >= first.date, "restore preserves identity and updates timestamp")
        let afterRestore = try modelStore.load()
        require(afterRestore.map(\.title) == ["first", "second"], "restored order persists")
        let invalidRestore = HistoryEntry(items: [], title: "", searchText: "", kind: "文本")
        require(!model.restore(invalidRestore) && model.entries.map(\.title) == ["first", "second"], "failed restore leaves history unchanged")
        model.selectedID = first.id; model.deleteSelected()
        let afterDelete = try modelStore.load()
        require(model.entries.count == 1 && afterDelete.count == 1, "deletion persists")
        let selectionStore = HistoryStore(url: dir.appendingPathComponent("selection.plist"))
        let selectionEntries = (1...15).map { entry("记录 \($0)") }
        try selectionStore.save(selectionEntries)
        let selectionModel = HistoryModel(pasteboard: pb, store: selectionStore)
        require(selectionModel.selectedID == selectionEntries.first?.id, "initial selection is first")
        require(selectionModel.select(number: 12) && selectionModel.selectedID == selectionEntries[11].id, "select numbered record")
        require(!selectionModel.select(number: 0) && !selectionModel.select(number: 16) && selectionModel.selectedID == selectionEntries[11].id, "invalid number leaves selection unchanged")
        selectionModel.selectFirst()
        require(selectionModel.selectedID == selectionEntries.first?.id && selectionModel.scrollToSelectionRequest == 1, "reset selection and request scroll")
        selectionModel.setFirstVisibleID(selectionEntries[5].id)
        require(selectionModel.firstVisibleIndex == 5, "track first visible history item")
        require(selectionModel.select(number: 1) && selectionModel.selectedID == selectionEntries[5].id, "number one selects first visible item")
        require(selectionModel.select(number: 3) && selectionModel.selectedID == selectionEntries[7].id, "subsequent numbers follow first visible item")
        require(!selectionModel.select(number: 11) && selectionModel.selectedID == selectionEntries[7].id, "visible numbering cannot select beyond history")
        selectionModel.query = "记录 1"
        require(selectionModel.firstVisibleIndex == 0 && selectionModel.select(number: 2) && selectionModel.selectedID == selectionEntries[9].id, "numbering follows filtered results")
        selectionModel.setFirstVisibleID(selectionEntries[10].id)
        require(selectionModel.firstVisibleIndex == 2 && selectionModel.select(number: 1) && selectionModel.selectedID == selectionEntries[10].id, "numbering follows the visible filtered item")
        selectionModel.query = "does not match"
        selectionModel.selectFirst()
        require(selectionModel.selectedID == nil && !selectionModel.select(number: 1), "empty search has no selection")
        let damagedURL = dir.appendingPathComponent("damaged.plist")
        let damaged = Data("invalid".utf8); try damaged.write(to: damagedURL)
        let protectedModel = HistoryModel(pasteboard: pb, store: HistoryStore(url: damagedURL))
        pb.clearContents(); require(pb.setString("new", forType: .string), "write after damaged store"); protectedModel.poll()
        let afterError = try Data(contentsOf: damagedURL)
        require(protectedModel.storageError != nil && afterError == damaged, "damaged store protected")
        let noticePB = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { noticePB.releaseGlobally() }
        let noticeModel = HistoryModel(pasteboard: noticePB, store: HistoryStore(url: dir.appendingPathComponent("notice.plist")))
        let concealed = NSPasteboardItem()
        concealed.setString("secret", forType: .string)
        concealed.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        noticePB.clearContents()
        require(noticePB.writeObjects([concealed]), "write ignored clipboard item for notice")
        noticeModel.poll()
        require(noticeModel.notice?.contains("忽略") == true, "show notice for ignored clipboard content")
        noticePB.clearContents()
        require(noticePB.setString("正常内容", forType: .string), "write accepted clipboard item after notice")
        noticeModel.poll()
        require(noticeModel.notice == nil && noticeModel.entries.count == 1, "accepted content clears notice")
        let invalidEntry = HistoryEntry(items: [], title: "", searchText: "", kind: "文本")
        require(!noticeModel.restore(invalidEntry) && noticeModel.notice?.contains("恢复失败") == true, "show notice for restore failure")
        require(noticeModel.restore(noticeModel.entries[0]) && noticeModel.notice == nil, "successful restore clears failure notice")
        print("PASS: \(checks) checks")
    }
}
