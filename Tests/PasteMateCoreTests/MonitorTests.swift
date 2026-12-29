import XCTest
import AppKit
import PasteMateCore
@testable import PasteMate

final class MonitorTests: XCTestCase {
    func testPollingRestoreAndDeletion() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(url: directory.appendingPathComponent("history.plist"))
        let model = HistoryModel(pasteboard: pasteboard, store: store)
        pasteboard.clearContents(); XCTAssertTrue(pasteboard.setString("first", forType: .string)); model.poll()
        pasteboard.clearContents(); XCTAssertTrue(pasteboard.setString("second", forType: .string)); model.poll()
        XCTAssertEqual(model.entries.count, 2)
        let first = try XCTUnwrap(model.entries.last)
        XCTAssertTrue(model.restore(first)); model.poll()
        XCTAssertEqual(model.entries.map(\.title), ["first", "second"])
        XCTAssertEqual(model.entries.first?.id, first.id)
        XCTAssertEqual(pasteboard.string(forType: .string), "first")
        XCTAssertEqual(try store.load().map(\.title), ["first", "second"])
        model.selectedID = first.id; model.deleteSelected()
        XCTAssertEqual(model.entries.map(\.title), ["second"])
        XCTAssertEqual(try store.load().map(\.title), ["second"])
    }
    func testDamagedStoreIsNotOverwritten() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.plist")
        let damaged = Data("invalid".utf8); try damaged.write(to: url)
        let model = HistoryModel(pasteboard: pasteboard, store: HistoryStore(url: url))
        XCTAssertNotNil(model.storageError)
        pasteboard.clearContents(); XCTAssertTrue(pasteboard.setString("new", forType: .string)); model.poll()
        XCTAssertEqual(try Data(contentsOf: url), damaged)
    }
    func testNoticesForIgnoredContentAndRestoreFailure() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        let model = HistoryModel(pasteboard: pasteboard, store: HistoryStore(url: directory.appendingPathComponent("history.plist")))
        let concealed = NSPasteboardItem()
        concealed.setString("secret", forType: .string)
        concealed.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([concealed]))
        model.poll()
        XCTAssertTrue(model.notice?.contains("忽略") == true)
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("正常内容", forType: .string))
        model.poll()
        XCTAssertNil(model.notice)
        let invalid = HistoryEntry(items: [], title: "", searchText: "", kind: "文本")
        XCTAssertFalse(model.restore(invalid))
        XCTAssertTrue(model.notice?.contains("恢复失败") == true)
        XCTAssertTrue(model.restore(try XCTUnwrap(model.entries.first)))
        XCTAssertNil(model.notice)
    }
}
