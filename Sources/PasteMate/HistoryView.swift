import SwiftUI
import PasteMateCore

struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    @ObservedObject var shortcuts: ShortcutManager
    var restore: (HistoryEntry) -> Void
    @FocusState private var searchFocused: Bool
    @State private var cardFrames: [UUID: CGRect] = [:]
    @State private var snapWorkItem: DispatchWorkItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                TextField("搜索文本或文件名", text: $model.query)
                    .textFieldStyle(.roundedBorder).focused($searchFocused)
                    .frame(maxWidth: 340)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 80)
            .frame(height: 36)
            .background(HistoryPalette.header)
            if let error = shortcuts.registrationError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    .font(.caption).lineLimit(2).padding(.horizontal, 18).padding(.vertical, 6)
            }
            if let error = model.storageError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundColor(.red)
                    .font(.caption).lineLimit(2).padding(.horizontal, 18).padding(.vertical, 6)
            }
            if let notice = model.notice {
                Label(notice, systemImage: "info.circle")
                    .font(.caption).foregroundColor(.secondary).lineLimit(2)
                    .padding(.horizontal, 18).padding(.vertical, 6)
            }
            Divider()
            if model.filtered.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: model.entries.isEmpty ? "doc.on.clipboard" : "magnifyingglass").font(.system(size: 28)).foregroundColor(.secondary)
                    Text(model.entries.isEmpty ? "还没有剪贴板历史" : "没有匹配的记录").font(.headline)
                    Text(model.entries.isEmpty ? "复制文本、图片或文件后，记录会显示在这里。" : "试试其他搜索词。")
                        .font(.caption).foregroundColor(.secondary)
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    GeometryReader { viewport in
                        ScrollView(.horizontal, showsIndicators: true) {
                            LazyHStack(alignment: .top, spacing: HistoryCardLayout.spacing) {
                                let firstVisibleIndex = model.firstVisibleIndex
                                ForEach(Array(model.filtered.enumerated()), id: \.element.id) { index, entry in
                                    let frame = cardFrames[entry.id]
                                    let clippedOnLeft = frame.map {
                                        $0.minX < HistoryCardLayout.leadingInset - 0.5 && $0.maxX > 0
                                    } ?? false
                                    Button { model.selectedID = entry.id; restore(entry) } label: {
                                        HistoryCard(entry: entry, selected: model.selectedID == entry.id,
                                                    number: index - firstVisibleIndex + 1,
                                                    showNumber: model.showShortcutNumbers && index >= firstVisibleIndex)
                                    }
                                    .buttonStyle(.plain)
                                    .opacity(clippedOnLeft ? 0 : 1)
                                    .allowsHitTesting(!clippedOnLeft)
                                    .accessibilityHidden(clippedOnLeft)
                                    .background(GeometryReader { geometry in
                                        Color.clear.preference(key: HistoryCardFrames.self,
                                                               value: [entry.id: geometry.frame(in: .named("historyViewport"))])
                                    })
                                    .id(entry.id)
                                }
                            }
                            .padding(.vertical, HistoryCardLayout.padding)
                            .padding(.leading, HistoryCardLayout.leadingInset)
                            // Allow the last card to align at the left with empty space after it.
                            .padding(.trailing, max(HistoryCardLayout.padding, viewport.size.width -
                                                    HistoryCardLayout.width - HistoryCardLayout.leadingInset))
                        }
                        .coordinateSpace(name: "historyViewport")
                        .onPreferenceChange(HistoryCardFrames.self) { frames in
                            cardFrames = frames
                            let first = model.filtered.first { entry in
                                guard let frame = frames[entry.id] else { return false }
                                return frame.minX >= HistoryCardLayout.leadingInset - 0.5 &&
                                    frame.maxX <= viewport.size.width + 0.5
                            }
                            model.setFirstVisibleID(first?.id)
                            scheduleSnap(frames: frames, width: viewport.size.width, proxy: proxy)
                        }
                        .onChange(of: model.selectedID) { id in
                            guard let id = id else { return }
                            if let frame = cardFrames[id] {
                                if frame.minX < HistoryCardLayout.leadingInset - 0.5 {
                                    proxy.scrollTo(id, anchor: HistoryCardLayout.leadingAnchor(viewportWidth: viewport.size.width))
                                } else if frame.maxX > viewport.size.width + 0.5 {
                                    let entries = model.filtered
                                    if let index = entries.firstIndex(where: { $0.id == id }) {
                                        let slots = max(1, Int((viewport.size.width - HistoryCardLayout.leadingInset +
                                                               HistoryCardLayout.spacing) /
                                                               (HistoryCardLayout.width + HistoryCardLayout.spacing)))
                                        proxy.scrollTo(entries[max(0, index - slots + 1)].id,
                                                       anchor: HistoryCardLayout.leadingAnchor(viewportWidth: viewport.size.width))
                                    }
                                }
                            } else {
                                proxy.scrollTo(id, anchor: HistoryCardLayout.leadingAnchor(viewportWidth: viewport.size.width))
                            }
                        }
                        .onChange(of: model.scrollToSelectionRequest) { _ in
                            if let id = model.selectedID {
                                proxy.scrollTo(id, anchor: HistoryCardLayout.leadingAnchor(viewportWidth: viewport.size.width))
                            }
                        }
                        .onDisappear { snapWorkItem?.cancel() }
                    }
                }
            }
        }
        .frame(minWidth: 450, minHeight: 220)
        .background(HistoryPalette.canvas)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: model.searchFocusRequest) { _ in searchFocused = true }
    }

    private func scheduleSnap(frames: [UUID: CGRect], width: CGFloat, proxy: ScrollViewProxy) {
        snapWorkItem?.cancel()
        guard width > 0 else { return }
        let closest = model.filtered.compactMap { entry -> (UUID, CGRect)? in
            guard let frame = frames[entry.id], frame.maxX > 0, frame.minX < width else { return nil }
            return (entry.id, frame)
        }.min { abs($0.1.minX - HistoryCardLayout.leadingInset) < abs($1.1.minX - HistoryCardLayout.leadingInset) }
        guard let (id, frame) = closest, abs(frame.minX - HistoryCardLayout.leadingInset) > 0.5 else { return }
        let work = DispatchWorkItem {
            proxy.scrollTo(id, anchor: HistoryCardLayout.leadingAnchor(viewportWidth: width))
        }
        snapWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }
}

private enum HistoryPalette {
    static let accent = Color(nsColor: .systemBlue)
    static let header = adaptive(light: (0.86, 0.93, 0.99), dark: (0.13, 0.22, 0.31))
    static let canvas = adaptive(light: (0.965, 0.980, 0.995), dark: (0.10, 0.13, 0.17))
    static let card = adaptive(light: (1.0, 1.0, 1.0), dark: (0.16, 0.20, 0.25))
    static let selectedCard = adaptive(light: (0.86, 0.93, 1.0), dark: (0.16, 0.29, 0.42))
    static let border = adaptive(light: (0.84, 0.90, 0.96), dark: (0.26, 0.34, 0.43))

    private static func adaptive(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let components = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: components.0, green: components.1, blue: components.2, alpha: 1)
        })
    }
}

private enum HistoryCardLayout {
    static let width: CGFloat = 220
    static let spacing: CGFloat = 10
    static let leadingInset: CGFloat = spacing
    static let padding: CGFloat = 12

    static func leadingAnchor(viewportWidth: CGFloat) -> UnitPoint {
        UnitPoint(x: leadingInset / max(1, viewportWidth - width), y: 0.5)
    }
}

private struct HistoryCardFrames: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct HistoryCard: View {
    let entry: HistoryEntry
    let selected: Bool
    let number: Int
    let showNumber: Bool
    @State private var thumbnail: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon(entry.kind))
                Text(entry.kind)
                Spacer(minLength: 0)
                if showNumber {
                    Text("\(number)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(HistoryPalette.accent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(HistoryPalette.accent.opacity(0.14))
                        .cornerRadius(4)
                        .accessibilityLabel("快捷编号 \(number)")
                } else {
                    Text(entry.date, style: .relative)
                    Text("前")
                }
            }.font(.caption).foregroundColor(.secondary)
            if let thumbnail = thumbnail {
                if entry.kind != "图片" {
                    Text(entry.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(decorative: thumbnail, scale: 1.0)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .accessibilityLabel("图片预览")
            } else {
                Text(entry.title)
                    .lineLimit(5).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(width: HistoryCardLayout.width)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(selected ? HistoryPalette.selectedCard : HistoryPalette.card)
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? HistoryPalette.accent.opacity(0.6) : HistoryPalette.border, lineWidth: selected ? 1.5 : 1)
        )
        .task(id: entry.id) {
            guard ImagePreview.mayHaveImage(entry) else { return }
            let currentEntry = entry
            let result = await Task.detached(priority: .userInitiated) {
                ImagePreview.thumbnail(for: currentEntry)
            }.value
            if !Task.isCancelled { thumbnail = result }
        }
    }

    private func icon(_ kind: String) -> String {
        switch kind { case "文件": return "doc"; case "图片": return "photo"; default: return "text.alignleft" }
    }
}
