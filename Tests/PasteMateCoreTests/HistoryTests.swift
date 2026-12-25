import XCTest
@testable import PasteMateCore

final class HistoryTests: XCTestCase {
    func entry(_ value: String, title: String? = nil) -> HistoryEntry {
        HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "public.utf8-plain-text", data: Data(value.utf8))])], title: title ?? value, searchText: title ?? value, kind: "文本")
    }
    func testDedupMovesToFrontAndKeepsIdentity() {
        var h = History()
        let a = entry("a"), b = entry("b")
        XCTAssertTrue(h.add(a)); XCTAssertTrue(h.add(b)); XCTAssertTrue(h.add(entry("a")))
        XCTAssertEqual(h.entries.map(\.id), [a.id, b.id])
    }
    func testSearchAllTermsAndDelete() {
        let a = entry("你好 File.TXT")
        XCTAssertTrue(a.matches("file 你好")); XCTAssertFalse(a.matches("file absent")); XCTAssertTrue(a.matches(" "))
        var h = History(entries: [a]); h.delete(id: a.id); XCTAssertTrue(h.entries.isEmpty)
    }
    func testLimits() {
        var h = History()
        for i in 0..<101 { XCTAssertTrue(h.add(entry("\(i)"))) }
        XCTAssertEqual(h.entries.count, 100); XCTAssertEqual(h.entries.last?.title, "1")
        let oversized = HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "x", data: Data(count: History.maxEntryBytes + 1))])], title: "large", searchText: "large", kind: "图片")
        XCTAssertFalse(h.add(oversized)); XCTAssertEqual(h.entries.count, 100)
        let chunk = Data(count: History.maxEntryBytes)
        var limited = History()
        for i in 0..<6 {
            let e = HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "\(i)", data: chunk)])], title: "\(i)", searchText: "", kind: "图片")
            XCTAssertTrue(limited.add(e))
        }
        XCTAssertEqual(limited.entries.count, 5)
    }
    func testStoreRoundTripAndPermissions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(url: dir.appendingPathComponent("history.plist"))
        XCTAssertEqual(try store.load(), [])
        let items = [entry("one"), entry("two")]
        try store.save(items); XCTAssertEqual(try store.load(), items)
        let attrs = try FileManager.default.attributesOfItem(atPath: store.url.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }
}
