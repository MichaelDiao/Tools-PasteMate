import AppKit
import CoreGraphics
import Foundation
import PasteMateCore

@main struct VerifyPreview {
    static var checks = 0
    static func require(_ condition: @autoclosure () -> Bool, _ label: String) {
        guard condition() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
        checks += 1
    }
    static func main() throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
        let png = bitmap.representation(using: .png, properties: [:])!
        let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
        let tiff = bitmap.representation(using: .tiff, properties: [:])!
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }

        for (type, data) in [("public.png", png), ("public.jpeg", jpeg), ("public.tiff", tiff)] {
            pasteboard.clearContents()
            let item = NSPasteboardItem(); item.setData(data, forType: .init(type))
            require(pasteboard.writeObjects([item]), "write \(type)")
            guard case .entry(let entry) = PasteboardSnapshot.capture(pasteboard) else { fatalError("image capture") }
            require(entry.kind == "图片" && ImagePreview.mayHaveImage(entry), "detect \(type)")
            let thumbnail = ImagePreview.thumbnail(for: entry)
            require(thumbnail?.width == 600 && thumbnail?.height == 400, "bounded \(type) thumbnail")
        }
        pasteboard.clearContents()
        let mixed = NSPasteboardItem(); mixed.setString("图片附带文字", forType: .string); mixed.setData(png, forType: .png)
        require(pasteboard.writeObjects([mixed]), "write mixed text and image")
        guard case .entry(let mixedEntry) = PasteboardSnapshot.capture(pasteboard) else { fatalError("mixed capture") }
        require(mixedEntry.kind == "文本" && ImagePreview.thumbnail(for: mixedEntry) != nil, "preview image even with accompanying text")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("示例 image.png")
        try png.write(to: url)
        pasteboard.clearContents()
        let file = NSPasteboardItem(); file.setString(url.absoluteString, forType: .fileURL)
        require(pasteboard.writeObjects([file]), "write image file URL")
        guard case .entry(let fileEntry) = PasteboardSnapshot.capture(pasteboard) else { fatalError("file capture") }
        require(fileEntry.kind == "文件" && ImagePreview.thumbnail(for: fileEntry)?.width == 600, "preview copied image file")
        try FileManager.default.removeItem(at: url)
        require(ImagePreview.thumbnail(for: fileEntry) == nil, "missing image file falls back")
        let textEntry = HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "public.utf8-plain-text", data: Data("text".utf8))])], title: "text", searchText: "text", kind: "文本")
        require(!ImagePreview.mayHaveImage(textEntry) && ImagePreview.thumbnail(for: textEntry) == nil, "text has no image preview")
        let brokenEntry = HistoryEntry(items: [ClipboardItem(representations: [Representation(type: "public.jpeg", data: Data([1, 2, 3])), Representation(type: "public.png", data: png)])], title: "图片", searchText: "", kind: "图片")
        require(ImagePreview.thumbnail(for: brokenEntry) != nil, "try another image representation if first is invalid")
        print("PASS: \(checks) image preview checks")
    }
}
