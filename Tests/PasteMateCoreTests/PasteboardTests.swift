import XCTest
import AppKit
@testable import PasteMateCore

final class PasteboardTests: XCTestCase {
    func testCaptureRestoreTextAndFileItems() throws {
        let source = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let dest = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { source.releaseGlobally(); dest.releaseGlobally() }
        let text = NSPasteboardItem(); text.setString("你好 Clipboard", forType: .string)
        let file = NSPasteboardItem(); file.setString("file:///tmp/My%20File.txt", forType: .fileURL)
        XCTAssertTrue(source.writeObjects([text, file]))
        guard case .entry(let entry) = PasteboardSnapshot.capture(source) else { return XCTFail("capture failed") }
        XCTAssertEqual(entry.items.count, 2)
        XCTAssertTrue(entry.matches("file.txt 你好"))
        XCTAssertTrue(PasteboardSnapshot.restore(entry, to: dest))
        XCTAssertEqual(dest.pasteboardItems?.count, 2)
        XCTAssertEqual(dest.pasteboardItems?[0].string(forType: .string), "你好 Clipboard")
        XCTAssertEqual(dest.pasteboardItems?[1].string(forType: .fileURL), "file:///tmp/My%20File.txt")
    }
    func testPrivacyMarkersAndUnsupportedDataAreIgnored() {
        let pb = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pb.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("secret", forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        XCTAssertTrue(pb.writeObjects([item]))
        guard case .ignored = PasteboardSnapshot.capture(pb) else { return XCTFail("privacy marker ignored") }
        pb.clearContents()
        let unsupported = NSPasteboardItem(); unsupported.setData(Data([1]), forType: .init("com.example.private"))
        XCTAssertTrue(pb.writeObjects([unsupported]))
        guard case .ignored = PasteboardSnapshot.capture(pb) else { return XCTFail("unsupported data captured") }
    }
    func testImageBytesRoundTrip() {
        let pb = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pb.releaseGlobally() }
        let bytes = Data([137,80,78,71])
        let image = NSPasteboardItem(); image.setData(bytes, forType: .png)
        XCTAssertTrue(pb.writeObjects([image]))
        guard case .entry(let entry) = PasteboardSnapshot.capture(pb) else { return XCTFail("capture failed") }
        XCTAssertEqual(entry.kind, "图片")
        XCTAssertTrue(PasteboardSnapshot.restore(entry, to: pb))
        XCTAssertEqual(pb.data(forType: .png), bytes)
    }
    func testUnicodeTakesPriorityOverLossyLegacyText() throws {
        let source = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let dest = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { source.releaseGlobally(); dest.releaseGlobally() }
        let legacyType = NSPasteboard.PasteboardType("com.apple.traditional-mac-plain-text")
        let item = NSPasteboardItem()
        let legacy = Data("?? iOS ? Max SD".utf8)
        let text = "中文 iOS 与 Max SD"
        XCTAssertTrue(item.setData(legacy, forType: legacyType))
        XCTAssertTrue(item.setString(text, forType: .string))
        XCTAssertTrue(source.writeObjects([item]))
        guard case .entry(let entry) = PasteboardSnapshot.capture(source) else { return XCTFail("capture failed") }
        XCTAssertEqual(entry.title, text)
        XCTAssertTrue(entry.matches("中文 Max"))
        XCTAssertTrue(PasteboardSnapshot.restore(entry, to: dest))
        let restored = try XCTUnwrap(dest.pasteboardItems?.first)
        XCTAssertEqual(restored.string(forType: .string), text)
        XCTAssertEqual(restored.data(forType: legacyType), legacy)
        XCTAssertLessThan(try XCTUnwrap(restored.types.firstIndex(of: .string)),
                          try XCTUnwrap(restored.types.firstIndex(of: legacyType)))
    }
    func testUTF16TextAndRepairOfSavedMetadata() throws {
        let text = "你好，世界"
        let native = Representation(type: "public.utf16-plain-text", data: try XCTUnwrap(text.data(using: .utf16LittleEndian)))
        let external = Representation(type: "public.utf16-external-plain-text", data: try XCTUnwrap(text.data(using: .utf16BigEndian)))
        let legacy = Representation(type: "com.apple.traditional-mac-plain-text", data: Data("?????".utf8))
        for representation in [native, external] {
            let entry = HistoryEntry(items: [ClipboardItem(representations: [legacy, representation])],
                                     title: "?????", searchText: "?????", kind: "文本")
            let repaired = PasteboardSnapshot.repairingDisplayMetadata(entry)
            XCTAssertEqual(repaired.title, text)
            XCTAssertTrue(repaired.matches("你好"))
            XCTAssertEqual(repaired.id, entry.id)
            XCTAssertEqual(repaired.date, entry.date)
            XCTAssertEqual(repaired.items, entry.items)
            XCTAssertEqual(PasteboardSnapshot.repairingDisplayMetadata(repaired), repaired)
        }
    }
}
