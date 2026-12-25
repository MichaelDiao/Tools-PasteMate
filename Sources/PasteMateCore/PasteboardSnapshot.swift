import AppKit

public enum CaptureResult {
    case entry(HistoryEntry)
    case ignored(String)
}

public enum PasteboardSnapshot {
    // Preserve common interchange formats, not arbitrary application-private data.
    public static let allowedTypes: Set<String> = [
        "public.utf8-plain-text", "public.utf16-plain-text", "public.utf16-external-plain-text",
        "com.apple.traditional-mac-plain-text", "public.html", "public.rtf",
        "public.png", "public.tiff", "public.jpeg", "public.file-url"
    ]
    public static let privateMarkers: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
    private static let textTypes = [
        "public.utf8-plain-text", "public.utf16-plain-text", "public.utf16-external-plain-text",
        "com.apple.traditional-mac-plain-text"
    ]

    public static func capture(_ pasteboard: NSPasteboard) -> CaptureResult {
        let pasteboardItems = pasteboard.pasteboardItems ?? []
        if !(Set((pasteboard.types ?? []).map(\.rawValue)).intersection(privateMarkers)).isEmpty ||
            pasteboardItems.contains(where: { !Set($0.types.map(\.rawValue)).intersection(privateMarkers).isEmpty }) {
            return .ignored("已忽略标记为敏感或临时的剪贴板内容")
        }
        var result: [ClipboardItem] = []
        var filenames: [String] = []
        var hasImage = false
        var total = 0
        for item in pasteboardItems {
            var representations: [Representation] = []
            for type in item.types where allowedTypes.contains(type.rawValue) {
                guard let data = item.data(forType: type), !data.isEmpty else { continue }
                total += data.count
                if total > History.maxEntryBytes { return .ignored("剪贴板内容超过 8 MB，未保存") }
                representations.append(Representation(type: type.rawValue, data: data))
                if type.rawValue == "public.file-url" {
                    if let string = item.string(forType: type), let url = URL(string: string), url.isFileURL {
                        filenames.append(url.lastPathComponent)
                    }
                } else if ["public.png", "public.tiff", "public.jpeg"].contains(type.rawValue) {
                    hasImage = true
                }
            }
            if !representations.isEmpty { result.append(ClipboardItem(representations: representations)) }
        }
        guard !result.isEmpty else { return .ignored("此剪贴板格式暂不支持") }
        let texts = result.flatMap { decodedTexts(in: $0.representations) }
        let kind: String
        let title: String
        if !filenames.isEmpty {
            kind = "文件"; title = filenames.joined(separator: "、")
        } else if let text = texts.first {
            kind = "文本"; title = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（空白文本）" : text
        } else if hasImage {
            kind = "图片"; title = "图片"
        } else {
            kind = "富文本"; title = "富文本"
        }
        // File names and plain text are searchable; rich-text markup is not indexed.
        let searchText = (filenames + texts).joined(separator: "\n")
        return .entry(HistoryEntry(items: result, title: title, searchText: searchText, kind: kind))
    }

    /// Rebuild derived display and search text without changing the stored clipboard data.
    public static func repairingDisplayMetadata(_ entry: HistoryEntry) -> HistoryEntry {
        let texts = entry.items.flatMap { decodedTexts(in: $0.representations) }
        guard let first = texts.first else { return entry }
        var repaired = entry
        if repaired.kind == "文本" {
            repaired.title = first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（空白文本）" : first
        }
        for text in texts where !repaired.searchText.contains(text) {
            if !repaired.searchText.isEmpty { repaired.searchText += "\n" }
            repaired.searchText += text
        }
        return repaired
    }

    private static func decodedTexts(in representations: [Representation]) -> [String] {
        textTypes.compactMap { type in
            guard let representation = representations.first(where: { $0.type == type }),
                  let text = decodeText(representation), !text.isEmpty else { return nil }
            return text
        }
    }

    private static func decodeText(_ representation: Representation) -> String? {
        let data = representation.data
        switch representation.type {
        case "public.utf8-plain-text":
            return String(data: data, encoding: .utf8)
        case "public.utf16-plain-text", "public.utf16-external-plain-text":
            // Native UTF-16 uses the Mac's little-endian byte order. External UTF-16
            // defaults to big-endian; either form may start with a byte-order mark.
            if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
                return String(data: data, encoding: .utf16)
            }
            let encoding: String.Encoding = representation.type == "public.utf16-plain-text"
                ? .utf16LittleEndian : .utf16BigEndian
            return String(data: data, encoding: encoding)
        case "com.apple.traditional-mac-plain-text":
            let item = NSPasteboardItem()
            let type = NSPasteboard.PasteboardType(representation.type)
            guard item.setData(data, forType: type) else { return nil }
            return item.string(forType: type)
        default:
            return nil
        }
    }

    @discardableResult public static func restore(_ entry: HistoryEntry, to pasteboard: NSPasteboard) -> Bool {
        let items: [NSPasteboardItem] = entry.items.map { item in
            let result = NSPasteboardItem()
            // Keep the legacy representation for compatibility, but offer it after
            // Unicode and rich-text representations that may preserve more content.
            let modern = item.representations.filter { $0.type != "com.apple.traditional-mac-plain-text" }
            let legacy = item.representations.filter { $0.type == "com.apple.traditional-mac-plain-text" }
            for rep in modern + legacy { result.setData(rep.data, forType: NSPasteboard.PasteboardType(rep.type)) }
            return result
        }
        guard !items.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items)
    }
}
