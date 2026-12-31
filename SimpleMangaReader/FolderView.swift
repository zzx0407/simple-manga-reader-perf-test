import SwiftUI

enum FolderItemKind: Hashable, Sendable {
    case directory
    case archive
    case pdf
    case epub
    case imageFolder

    var typeLabel: String {
        switch self {
        case .directory: return "文件夹"
        case .archive: return "ZIP"
        case .pdf: return "PDF"
        case .epub: return "EPUB"
        case .imageFolder: return "图片文件夹"
        }
    }

    var placeholderIcon: String {
        switch self {
        case .directory: return "folder.fill"
        case .archive: return "book.closed"
        case .pdf: return "doc.richtext"
        case .epub: return "book"
        case .imageFolder: return "photo.on.rectangle"
        }
    }
}

struct FolderItem: Identifiable, Hashable, Sendable {
    let url: URL
    let kind: FolderItemKind

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var isDirectory: Bool { kind == .directory }
    var isReadable: Bool { kind != .directory }
}

enum FolderListFilter: String, CaseIterable, Identifiable {
    case all
    case unread
    case reading
    case read

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .unread: return "未读"
        case .reading: return "在读"
        case .read: return "已读"
        }
    }
}

struct ReaderDestination: Identifiable, Hashable {
    let id = UUID()
    let volumes: [URL]
    let startIndex: Int
    let resumeAtSaved: Bool
}

struct FolderView: View {
    let url: URL

    @EnvironmentObject private var settings: ReaderSettings
    @EnvironmentObject private var history: ReadingHistoryStore
    @EnvironmentObject private var personalization: AppPersonalization
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReadingContinuationPreferences.enabledKey) private var autoResumeEnabled = true

    @State private var items: [FolderItem] = []
    @State private var volumeURLs: [URL] = []
    @State private var volumeIndexByURL: [URL: Int] = [:]
    @State private var loadError: String?
    @State private var filter: FolderListFilter = .all
    @State private var searchText = ""
    @State private var isSelecting = false
    @State private var selectedURLs: Set<URL> = []
    @State private var resumeDestination: ReaderDestination?
    @State private var revealRows = false

    @Namespace private var filterNamespace

    private var motionActive: Bool {
        personalization.motionEnabled && !reduceMotion
    }

    private var filteredItems: [FolderItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            if !query.isEmpty {
                guard item.name.lowercased().contains(query) else { return false }
            }

            if item.isDirectory {
                return filter == .all
            }

            let record = history.record(for: item.url)
            let isRead = (record?.markedRead ?? false) || ((record?.percent ?? 0) >= 100)
            switch filter {
            case .all:
                return true
            case .unread:
                return record == nil
            case .reading:
                return record != nil && !isRead
            case .read:
                return isRead
            }
        }
    }

    private var visibleItems: [FolderItem] {
        let base = filteredItems
        if isSelecting {
            return base.filter { $0.isReadable }
        }
        return base
    }

    private struct FolderStats {
        var total = 0
        var reading = 0
        var read = 0
    }

    private var stats: FolderStats {
        var result = FolderStats()
        for item in items where item.isReadable {
            result.total += 1
            guard let record = history.record(for: item.url) else { continue }
            if record.markedRead || record.percent >= 100 {
                result.read += 1
            } else {
                result.reading += 1
            }
        }
        return result
    }

    private func filterCounts() -> [FolderListFilter: Int] {
        var counts: [FolderListFilter: Int] = [.all: 0, .unread: 0, .reading: 0, .read: 0]
        for item in items where item.isReadable {
            counts[.all, default: 0] += 1
            let record = history.record(for: item.url)
            let isRead = (record?.markedRead ?? false) || ((record?.percent ?? 0) >= 100)
            if record == nil {
                counts[.unread, default: 0] += 1
            } else if isRead {
                counts[.read, default: 0] += 1
            } else {
                counts[.reading, default: 0] += 1
            }
        }
        return counts
    }

    private var continueItem: (item: FolderItem, record: ReadingRecord)? {
        guard filter == .all,
              searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !isSelecting else { return nil }
        var best: (FolderItem, ReadingRecord)?
        for item in items where item.isReadable {
            guard history.hasResumableProgress(for: item.url),
                  let record = history.record(for: item.url),
                  !record.markedRead,
                  record.percent < 100 else { continue }
            if best == nil || record.updatedAt > best!.1.updatedAt {
                best = (item, record)
            }
        }
        return best
    }

    var body: some View {
        Group {
            if let loadError {
                ContentUnavailableView(
                    "读取失败",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
            } else if items.isEmpty {
                ContentUnavailableView(
                    "这里没有可阅读的漫画",
                    systemImage: "folder",
                    description: Text("支持子文件夹、ZIP/CBZ、PDF、EPUB 和图片文件夹")
                )
            } else {
                libraryScroll
            }
        }
        .navigationTitle(url.lastPathComponent.isEmpty ? "漫画" : url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索名称"
        )
        .navigationDestination(item: $resumeDestination) { destination in
            VolumeReaderView(
                volumes: destination.volumes,
                startIndex: destination.startIndex,
                resumeAtSaved: destination.resumeAtSaved
            )
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isSelecting {
                    Button("完成") {
                        finishSelection()
                    }
                } else if items.contains(where: { $0.isReadable }) {
                    Button("选择") {
                        startSelection()
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                selectionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(motionActive ? .spring(response: 0.34, dampingFraction: 0.82) : nil, value: isSelecting)
        .onChange(of: filter) { _, _ in
            replayReveal()
        }
        .onChange(of: personalization.libraryLayout) { _, _ in
            replayReveal()
        }
        .task(id: url) {
            await load()
        }
    }

    // MARK: - 主滚动区

    private var libraryScroll: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if personalization.showLibraryInsights {
                    insightsRow
                }

                filterBar

                if let continueItem {
                    continueReadingCard(item: continueItem.item, record: continueItem.record)
                        .transition(.scale(scale: 0.97).combined(with: .opacity))
                }

                if visibleItems.isEmpty {
                    emptyFilterState
                } else {
                    libraryContent
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, isSelecting ? 24 : 36)
        }
        .scrollIndicators(.hidden)
        .animation(motionActive ? .spring(response: 0.38, dampingFraction: 0.84) : nil, value: filter)
        .animation(motionActive ? .spring(response: 0.38, dampingFraction: 0.84) : nil, value: searchText)
    }

    private var insightsRow: some View {
        let currentStats = stats
        return HStack(spacing: 8) {
            LibraryStatTile(
                icon: "books.vertical.fill",
                value: "\(currentStats.total)",
                label: "藏书",
                tint: personalization.accentColor
            )
            LibraryStatTile(
                icon: "eye.fill",
                value: "\(currentStats.reading)",
                label: "在读",
                tint: personalization.accentSecondaryColor
            )
            LibraryStatTile(
                icon: "checkmark.seal.fill",
                value: "\(currentStats.read)",
                label: "已读",
                tint: Color.green
            )
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var filterBar: some View {
        let counts = filterCounts()
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FolderListFilter.allCases) { option in
                    Button {
                        guard filter != option else { return }
                        withAnimation(motionActive ? .spring(response: 0.34, dampingFraction: 0.8) : nil) {
                            filter = option
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(option.title)
                            Text("\(counts[option] ?? 0)")
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .opacity(0.78)
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(filter == option ? Color.white : Color.primary.opacity(0.70))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background {
                            if filter == option {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                personalization.accentColor,
                                                personalization.accentSecondaryColor.opacity(0.86)
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .shadow(color: personalization.accentColor.opacity(0.24), radius: 5, y: 2)
                                    .matchedGeometryEffect(id: "folder-filter-pill", in: filterNamespace)
                            } else {
                                Capsule()
                                    .fill(Color.primary.opacity(0.065))
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func continueReadingCard(item: FolderItem, record: ReadingRecord) -> some View {
        Button {
            resumeReading(item)
        } label: {
            HStack(spacing: 13) {
                CoverThumbnail(url: item.url, kind: item.kind, width: 58, height: 80, cornerRadius: 12)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "play.circle.fill")
                        Text("接着读")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(personalization.accentColor)

                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)

                    PillProgressBar(
                        progress: Double(record.percent) / 100.0,
                        tint: personalization.accentColor,
                        secondary: personalization.accentSecondaryColor,
                        height: 5
                    )

                    Text("已读 \(record.percent)% · 第 \(min(record.index + 1, max(record.total, 1))) / \(max(record.total, 1)) 页")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    personalization.accentColor,
                                    personalization.accentSecondaryColor.opacity(0.86)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 36, height: 36)
                        .shadow(color: personalization.accentColor.opacity(0.28), radius: 6, y: 3)
                    Image(systemName: "arrow.left")
                        .font(.footnote.weight(.heavy))
                        .foregroundStyle(.white)
                }
            }
            .padding(13)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(personalization.accentColor.opacity(0.24), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.07), radius: 10, y: 4)
        }
        .buttonStyle(CardPressButtonStyle())
        .accessibilityLabel("接着读 \(item.name)，已读 \(record.percent)%")
    }

    private var emptyFilterState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(personalization.accentColor)
            Text("没有符合条件的漫画")
                .font(.headline)
            Text(filter == .all ? "换个关键词试试" : "换个筛选条件试试")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("查看全部") {
                withAnimation(motionActive ? .spring(response: 0.34, dampingFraction: 0.82) : nil) {
                    filter = .all
                    searchText = ""
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(personalization.accentColor)
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .background(personalization.accentColor.opacity(0.12), in: Capsule())
        }
        .padding(.vertical, 42)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - 列表 / 网格

    @ViewBuilder
    private var libraryContent: some View {
        if personalization.libraryLayout == .grid {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 102, maximum: 150), spacing: 13)],
                spacing: 16
            ) {
                ForEach(visibleItems.indices, id: \.self) { index in
                    let item = visibleItems[index]
                    gridCell(item, index: index)
                }
            }
            .transition(.opacity)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(visibleItems.indices, id: \.self) { index in
                    let item = visibleItems[index]
                    cardCell(item, index: index)
                }
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func cardCell(_ item: FolderItem, index: Int) -> some View {
        Group {
            if item.isDirectory {
                NavigationLink {
                    FolderView(url: item.url)
                } label: {
                    directoryCard(item)
                }
                .buttonStyle(CardPressButtonStyle())
            } else if isSelecting {
                Button {
                    toggleSelection(item.url)
                } label: {
                    fileCard(item, showSelectionMark: true)
                }
                .buttonStyle(CardPressButtonStyle())
            } else {
                NavigationLink {
                    VolumeReaderView(
                        volumes: volumeURLs,
                        startIndex: volumeIndexByURL[item.url] ?? 0,
                        resumeAtSaved: autoResumeEnabled && history.hasResumableProgress(for: item.url)
                    )
                } label: {
                    fileCard(item, showSelectionMark: false)
                }
                .buttonStyle(CardPressButtonStyle())
                .contextMenu {
                    fileActions(item)
                }
            }
        }
        .opacity(revealRows ? 1 : 0)
        .offset(y: revealRows ? 0 : 14)
        .animation(
            motionActive
                ? .spring(response: 0.42, dampingFraction: 0.86).delay(Double(min(index, 10)) * 0.028)
                : nil,
            value: revealRows
        )
    }

    @ViewBuilder
    private func gridCell(_ item: FolderItem, index: Int) -> some View {
        Group {
            if item.isDirectory {
                NavigationLink {
                    FolderView(url: item.url)
                } label: {
                    directoryGridCard(item)
                }
                .buttonStyle(CardPressButtonStyle())
            } else if isSelecting {
                Button {
                    toggleSelection(item.url)
                } label: {
                    fileGridCard(item, showSelectionMark: true)
                }
                .buttonStyle(CardPressButtonStyle())
            } else {
                NavigationLink {
                    VolumeReaderView(
                        volumes: volumeURLs,
                        startIndex: volumeIndexByURL[item.url] ?? 0,
                        resumeAtSaved: autoResumeEnabled && history.hasResumableProgress(for: item.url)
                    )
                } label: {
                    fileGridCard(item, showSelectionMark: false)
                }
                .buttonStyle(CardPressButtonStyle())
                .contextMenu {
                    fileActions(item)
                }
            }
        }
        .opacity(revealRows ? 1 : 0)
        .scaleEffect(revealRows ? 1 : 0.94)
        .animation(
            motionActive
                ? .spring(response: 0.42, dampingFraction: 0.86).delay(Double(min(index, 10)) * 0.028)
                : nil,
            value: revealRows
        )
    }

    private var cardStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.55)
    }

    private var cardShadow: Color {
        Color.black.opacity(colorScheme == .dark ? 0.22 : 0.07)
    }

    private func directoryCard(_ item: FolderItem) -> some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                personalization.accentColor.opacity(0.22),
                                personalization.accentSecondaryColor.opacity(0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 52, height: 52)
                Image(systemName: "folder.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(personalization.accentColor)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text("文件夹 · 点击进入")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.8)
        )
        .shadow(color: cardShadow, radius: 9, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func fileCard(_ item: FolderItem, showSelectionMark: Bool) -> some View {
        let record = history.record(for: item.url)
        let isRead = (record?.markedRead ?? false) || ((record?.percent ?? 0) >= 100)
        let selected = selectedURLs.contains(item.url)

        return HStack(spacing: 13) {
            if showSelectionMark {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? personalization.accentColor : Color.secondary)
                    .transition(.scale.combined(with: .opacity))
            }

            CoverThumbnail(url: item.url, kind: item.kind, width: 64, height: 88, cornerRadius: 12)

            VStack(alignment: .leading, spacing: 6) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Text(item.kind.typeLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())

                    if let record {
                        if isRead {
                            Label("已读", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        } else {
                            Label("在读 \(record.percent)%", systemImage: "book.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(personalization.accentColor)
                                .contentTransition(.numericText())
                        }
                    } else {
                        Text("未读")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                if let record {
                    PillProgressBar(
                        progress: Double(record.percent) / 100.0,
                        tint: personalization.accentColor,
                        secondary: personalization.accentSecondaryColor,
                        height: 5
                    )
                    Text(isRead ? "已经读完" : "第 \(min(record.index + 1, max(record.total, 1))) / \(max(record.total, 1)) 页")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("还没有开始阅读")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 2)

            Image(systemName: showSelectionMark && selected ? "checkmark.circle.fill" : "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(showSelectionMark && selected ? personalization.accentColor : Color.secondary.opacity(0.55))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    showSelectionMark && selected
                        ? personalization.accentColor.opacity(0.65)
                        : cardStroke,
                    lineWidth: showSelectionMark && selected ? 1.5 : 0.8
                )
        )
        .shadow(color: cardShadow, radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func directoryGridCard(_ item: FolderItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                personalization.accentColor.opacity(0.24),
                                personalization.accentSecondaryColor.opacity(0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "folder.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(personalization.accentColor)
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)

            Text(item.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.leading)

            Text("文件夹")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.8)
        )
        .shadow(color: cardShadow, radius: 8, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func fileGridCard(_ item: FolderItem, showSelectionMark: Bool) -> some View {
        let record = history.record(for: item.url)
        let isRead = (record?.markedRead ?? false) || ((record?.percent ?? 0) >= 100)
        let selected = selectedURLs.contains(item.url)

        return VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                CoverThumbnail(url: item.url, kind: item.kind, width: nil, height: nil, cornerRadius: 14)

                if showSelectionMark || selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.92))
                        .background(
                            Circle()
                                .fill(selected ? personalization.accentColor : Color.black.opacity(0.36))
                                .frame(width: 22, height: 22)
                        )
                        .padding(7)
                        .transition(.scale.combined(with: .opacity))
                } else if isRead {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.green)
                        .padding(7)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(6)
                }
            }

            Text(item.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.leading)

            if let record {
                PillProgressBar(
                    progress: Double(record.percent) / 100.0,
                    tint: personalization.accentColor,
                    secondary: personalization.accentSecondaryColor,
                    height: 4
                )
                HStack {
                    Text(item.kind.typeLabel)
                    Spacer()
                    Text(isRead ? "已读" : "\(record.percent)%")
                        .monospacedDigit()
                        .foregroundStyle(isRead ? Color.green : personalization.accentColor)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text(item.kind.typeLabel)
                    Spacer()
                    Text("未读")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    showSelectionMark && selected
                        ? personalization.accentColor.opacity(0.65)
                        : cardStroke,
                    lineWidth: showSelectionMark && selected ? 1.5 : 0.8
                )
        )
        .shadow(color: cardShadow, radius: 8, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text("已选 \(selectedURLs.count)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("标记已读") {
                markSelected(asRead: true)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.small)
            .disabled(selectedURLs.isEmpty)

            Button("取消标记已读") {
                markSelected(asRead: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(selectedURLs.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlass(cornerRadius: 20)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func fileActions(_ item: FolderItem) -> some View {
        if history.hasResumableProgress(for: item.url) {
            if autoResumeEnabled {
                Button {
                    startReadingFromBeginning(item)
                } label: {
                    Label("从头开始阅读", systemImage: "arrow.counterclockwise")
                }
            } else {
                Button {
                    resumeReading(item)
                } label: {
                    Label("继续阅读", systemImage: "play.circle")
                }
                .tint(.blue)
            }
        }

        if history.isMarkedRead(item.url) {
            Button {
                history.unmarkRead(url: item.url)
            } label: {
                Label("取消标记已读", systemImage: "arrow.uturn.backward.circle")
            }
            .tint(.gray)
        } else {
            Button {
                history.markRead(url: item.url)
            } label: {
                Label("标记已读", systemImage: "checkmark.circle")
            }
            .tint(.green)
        }
    }

    // MARK: - 选择与批量操作

    private func startSelection() {
        selectedURLs.removeAll()
        withAnimation(motionActive ? .spring(response: 0.32, dampingFraction: 0.82) : nil) {
            isSelecting = true
        }
        replayReveal()
    }

    private func finishSelection() {
        withAnimation(motionActive ? .spring(response: 0.32, dampingFraction: 0.82) : nil) {
            isSelecting = false
        }
        selectedURLs.removeAll()
    }

    private func toggleSelection(_ target: URL) {
        withAnimation(motionActive ? .spring(response: 0.26, dampingFraction: 0.8) : nil) {
            if selectedURLs.contains(target) {
                selectedURLs.remove(target)
            } else {
                selectedURLs.insert(target)
            }
        }
    }

    private func markSelected(asRead read: Bool) {
        let targets = selectedURLs
        for target in targets {
            if read {
                history.markRead(url: target)
            } else {
                history.unmarkRead(url: target)
            }
        }
        selectedURLs.removeAll()
    }

    private func resumeReading(_ item: FolderItem) {
        guard let index = volumeIndexByURL[item.url] else { return }
        resumeDestination = ReaderDestination(
            volumes: volumeURLs,
            startIndex: index,
            resumeAtSaved: true
        )
    }

    private func startReadingFromBeginning(_ item: FolderItem) {
        guard let index = volumeIndexByURL[item.url] else { return }
        resumeDestination = ReaderDestination(
            volumes: volumeURLs,
            startIndex: index,
            resumeAtSaved: false
        )
    }

    // MARK: - 入场动画

    private func replayReveal() {
        revealRows = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
            revealRows = true
        }
    }

    // MARK: - 读取目录

    /// 目录枚举和子文件夹探测放到后台线程，并带短时缓存；同时预先算好可阅读卷列表与索引。
    private func load() async {
        isSelecting = false
        selectedURLs.removeAll()
        searchText = ""
        filter = .all
        revealRows = false

        let folder = url
        let scanTask = Task.detached(priority: .userInitiated) {
            MangaFolderScanner.scan(folder: folder)
        }
        let scanned = await withTaskCancellationHandler {
            await scanTask.value
        } onCancel: {
            scanTask.cancel()
        }

        guard !Task.isCancelled else { return }
        items = scanned.items
        loadError = scanned.error
        let readable = scanned.items.filter { $0.isReadable }.map { $0.url }
        volumeURLs = readable
        var indices: [URL: Int] = [:]
        indices.reserveCapacity(readable.count)
        for (index, itemURL) in readable.enumerated() {
            indices[itemURL] = index
        }
        volumeIndexByURL = indices
        replayReveal()
    }
}

struct CoverThumbnail: View {
    let url: URL
    let kind: FolderItemKind
    let width: CGFloat?
    let height: CGFloat?
    let cornerRadius: CGFloat

    @EnvironmentObject private var covers: CoverStore
    @EnvironmentObject private var personalization: AppPersonalization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?

    init(
        url: URL,
        kind: FolderItemKind,
        width: CGFloat? = 46,
        height: CGFloat? = 62,
        cornerRadius: CGFloat = 6
    ) {
        self.url = url
        self.kind = kind
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }

    private var shimmerActive: Bool {
        personalization.motionEnabled && !reduceMotion
    }

    var body: some View {
        Group {
            if let width, let height {
                artwork
                    .frame(width: width, height: height)
            } else {
                artwork
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
        .task(id: url) {
            let loaded = await covers.cover(for: url)
            withAnimation(.easeInOut(duration: 0.22)) {
                image = loaded
            }
        }
    }

    private var artwork: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity.combined(with: .scale(scale: 1.03)))
            } else {
                LinearGradient(
                    colors: [
                        Color(.secondarySystemFill),
                        Color(.tertiarySystemFill)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: kind.placeholderIcon)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .clipped()
        .shimmering(active: image == nil && shimmerActive)
    }
}
