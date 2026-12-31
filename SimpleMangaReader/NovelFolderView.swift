import SwiftUI

enum NovelFolderKind: Hashable {
    case directory
    case txt
    case epub

    var typeLabel: String {
        switch self {
        case .directory: return "文件夹"
        case .txt: return "TXT"
        case .epub: return "EPUB"
        }
    }

    var icon: String {
        switch self {
        case .directory: return "folder.fill"
        case .txt: return "doc.text"
        case .epub: return "book.closed"
        }
    }
}

struct NovelFolderItem: Identifiable, Hashable {
    let url: URL
    let kind: NovelFolderKind

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var isDirectory: Bool { kind == .directory }
}

struct NovelFolderView: View {
    let url: URL

    @EnvironmentObject private var library: NovelLibraryStore
    @EnvironmentObject private var personalization: AppPersonalization
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var items: [NovelFolderItem] = []
    @State private var loadError: String?
    @State private var searchText = ""
    @State private var revealRows = false

    private var motionActive: Bool {
        personalization.motionEnabled && !reduceMotion
    }

    private var filteredItems: [NovelFolderItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return items }
        return items.filter { $0.name.lowercased().contains(query) }
    }

    private struct NovelFolderStats {
        var total = 0
        var reading = 0
        var read = 0
    }

    private var stats: NovelFolderStats {
        var result = NovelFolderStats()
        for item in items where !item.isDirectory {
            result.total += 1
            guard let progress = library.progress(for: item.url) else { continue }
            if progress.percent >= 100 {
                result.read += 1
            } else {
                result.reading += 1
            }
        }
        return result
    }

    private var continueItem: (item: NovelFolderItem, progress: NovelProgress)? {
        guard searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var best: (NovelFolderItem, NovelProgress)?
        for item in items where !item.isDirectory {
            guard let progress = library.progress(for: item.url), progress.percent < 100 else { continue }
            if best == nil || progress.updatedAt > best!.1.updatedAt {
                best = (item, progress)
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
                    "这里没有小说",
                    systemImage: "books.vertical",
                    description: Text("支持子文件夹、TXT 和 EPUB 文件")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if personalization.showLibraryInsights {
                            insightsRow
                        }

                        if let continueItem {
                            continueReadingCard(item: continueItem.item, progress: continueItem.progress)
                                .transition(.scale(scale: 0.97).combined(with: .opacity))
                        }

                        if filteredItems.isEmpty {
                            emptySearchState
                        } else {
                            libraryContent
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 36)
                }
                .scrollIndicators(.hidden)
                .animation(motionActive ? .spring(response: 0.38, dampingFraction: 0.84) : nil, value: searchText)
            }
        }
        .navigationTitle(url.lastPathComponent.isEmpty ? "小说" : url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索小说"
        )
        .onChange(of: personalization.libraryLayout) { _, _ in
            replayReveal()
        }
        .task(id: url) {
            await load()
        }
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

    private func continueReadingCard(item: NovelFolderItem, progress: NovelProgress) -> some View {
        NavigationLink {
            NovelReaderView(url: item.url)
        } label: {
            HStack(spacing: 13) {
                NovelCoverArt(item: item, width: 58, height: 80, cornerRadius: 12)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "play.circle.fill")
                        Text("最近在读")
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
                        progress: Double(progress.percent) / 100.0,
                        tint: personalization.accentColor,
                        secondary: personalization.accentSecondaryColor,
                        height: 5
                    )

                    Text("已读 \(progress.percent)% · 第 \(progress.chapterIndex + 1) 章")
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
            .shadow(color: cardShadow, radius: 10, y: 4)
        }
        .buttonStyle(CardPressButtonStyle())
        .accessibilityLabel("继续阅读 \(item.name)，已读 \(progress.percent)%")
    }

    private var emptySearchState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(personalization.accentColor)
            Text("没有找到小说")
                .font(.headline)
            Text("换个关键词试试")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("清除搜索") {
                withAnimation(motionActive ? .spring(response: 0.34, dampingFraction: 0.82) : nil) {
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

    private var cardStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.55)
    }

    private var cardShadow: Color {
        Color.black.opacity(colorScheme == .dark ? 0.22 : 0.07)
    }

    // MARK: - 卡片 / 网格

    @ViewBuilder
    private var libraryContent: some View {
        if personalization.libraryLayout == .grid {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 102, maximum: 150), spacing: 13)],
                spacing: 16
            ) {
                ForEach(filteredItems.indices, id: \.self) { index in
                    let item = filteredItems[index]
                    gridCell(item, index: index)
                }
            }
        } else {
            LazyVStack(spacing: 10) {
                ForEach(filteredItems.indices, id: \.self) { index in
                    let item = filteredItems[index]
                    cardCell(item, index: index)
                }
            }
        }
    }

    @ViewBuilder
    private func cardCell(_ item: NovelFolderItem, index: Int) -> some View {
        Group {
            if item.isDirectory {
                NavigationLink {
                    NovelFolderView(url: item.url)
                } label: {
                    directoryCard(item)
                }
                .buttonStyle(CardPressButtonStyle())
            } else {
                NavigationLink {
                    NovelReaderView(url: item.url)
                } label: {
                    novelRow(item)
                }
                .buttonStyle(CardPressButtonStyle())
                .contextMenu {
                    if library.progress(for: item.url) != nil {
                        Button(role: .destructive) {
                            library.resetProgress(for: item.url)
                        } label: {
                            Label("从头开始阅读", systemImage: "arrow.counterclockwise")
                        }
                    }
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
    private func gridCell(_ item: NovelFolderItem, index: Int) -> some View {
        Group {
            if item.isDirectory {
                NavigationLink {
                    NovelFolderView(url: item.url)
                } label: {
                    directoryGridCard(item)
                }
                .buttonStyle(CardPressButtonStyle())
            } else {
                NavigationLink {
                    NovelReaderView(url: item.url)
                } label: {
                    novelGridRow(item)
                }
                .buttonStyle(CardPressButtonStyle())
                .contextMenu {
                    if library.progress(for: item.url) != nil {
                        Button(role: .destructive) {
                            library.resetProgress(for: item.url)
                        } label: {
                            Label("从头开始阅读", systemImage: "arrow.counterclockwise")
                        }
                    }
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

    private func directoryCard(_ item: NovelFolderItem) -> some View {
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

    private func novelRow(_ item: NovelFolderItem) -> some View {
        let progress = library.progress(for: item.url)
        let isRead = (progress?.percent ?? 0) >= 100

        return HStack(spacing: 13) {
            NovelCoverArt(item: item, width: 64, height: 88, cornerRadius: 12)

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

                    if let progress {
                        if isRead {
                            Label("已读完", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        } else {
                            Label("已读 \(progress.percent)%", systemImage: "book.fill")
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

                if let progress {
                    PillProgressBar(
                        progress: Double(progress.percent) / 100.0,
                        tint: personalization.accentColor,
                        secondary: personalization.accentSecondaryColor,
                        height: 5
                    )
                    Text(isRead ? "已经读完" : "第 \(progress.chapterIndex + 1) 章")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("还没有开始阅读")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 2)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary.opacity(0.55))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.8)
        )
        .shadow(color: cardShadow, radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func directoryGridCard(_ item: NovelFolderItem) -> some View {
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

    private func novelGridRow(_ item: NovelFolderItem) -> some View {
        let progress = library.progress(for: item.url)
        let isRead = (progress?.percent ?? 0) >= 100

        return VStack(alignment: .leading, spacing: 7) {
            NovelCoverArt(item: item, width: nil, height: nil, cornerRadius: 14)
                .overlay(alignment: .topTrailing) {
                    if isRead {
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

            if let progress {
                PillProgressBar(
                    progress: Double(progress.percent) / 100.0,
                    tint: personalization.accentColor,
                    secondary: personalization.accentSecondaryColor,
                    height: 4
                )
                HStack {
                    Text(item.kind.typeLabel)
                    Spacer()
                    Text(isRead ? "已读" : "\(progress.percent)%")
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
                .strokeBorder(cardStroke, lineWidth: 0.8)
        )
        .shadow(color: cardShadow, radius: 8, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func replayReveal() {
        revealRows = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
            revealRows = true
        }
    }

    /// 目录枚举放到后台线程，避免网盘或大目录卡住界面。
    private func load() async {
        searchText = ""
        revealRows = false
        let folder = url
        let scanTask = Task.detached(priority: .userInitiated) { () -> (items: [NovelFolderItem], error: String?) in
            do {
                let urls = try FileManager.default.contentsOfDirectory(
                    at: folder,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
                var result: [NovelFolderItem] = []
                for child in urls {
                    if Task.isCancelled { return ([], nil) }
                    let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir {
                        result.append(NovelFolderItem(url: child, kind: .directory))
                        continue
                    }
                    let ext = child.pathExtension.lowercased()
                    if ext == "txt" {
                        result.append(NovelFolderItem(url: child, kind: .txt))
                    } else if ext == "epub" {
                        result.append(NovelFolderItem(url: child, kind: .epub))
                    }
                }
                result.sort { a, b in
                    if a.isDirectory != b.isDirectory {
                        return a.isDirectory && !b.isDirectory
                    }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
                return (result, nil)
            } catch {
                return ([], error.localizedDescription)
            }
        }
        let scanned = await withTaskCancellationHandler {
            await scanTask.value
        } onCancel: {
            scanTask.cancel()
        }

        guard !Task.isCancelled else { return }
        items = scanned.items
        loadError = scanned.error
        replayReveal()
    }
}

private struct NovelCoverArt: View {
    let item: NovelFolderItem
    let width: CGFloat?
    let height: CGFloat?
    let cornerRadius: CGFloat

    @EnvironmentObject private var personalization: AppPersonalization

    var body: some View {
        Group {
            if let width, let height {
                artwork.frame(width: width, height: height)
            } else {
                artwork.aspectRatio(3.0 / 4.0, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
    }

    private var artwork: some View {
        ZStack {
            LinearGradient(
                colors: [
                    personalization.accentColor.opacity(0.34),
                    personalization.accentSecondaryColor.opacity(0.16),
                    Color.primary.opacity(0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RoundedRectangle(cornerRadius: cornerRadius * 0.55, style: .continuous)
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
                .padding(6)
            Image(systemName: item.kind.icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(personalization.accentColor)
        }
        .clipped()
    }
}
