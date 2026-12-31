import SwiftUI
import UniformTypeIdentifiers

enum AppLibraryMode: String, CaseIterable, Identifiable {
    case manga
    case novel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manga: return "漫画"
        case .novel: return "小说"
        }
    }

    var icon: String {
        switch self {
        case .manga: return "books.vertical.fill"
        case .novel: return "book.closed.fill"
        }
    }
}

struct ContentView: View {
    @StateObject private var store = FolderStore()
    @StateObject private var novelStore = FolderStore(bookmarkKey: "SimpleMangaReader.novelRootBookmark")
    @EnvironmentObject private var personalization: AppPersonalization
    @EnvironmentObject private var history: ReadingHistoryStore
    @EnvironmentObject private var novelLibrary: NovelLibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var mode: AppLibraryMode = .manga
    @State private var showFolderPicker = false
    @State private var pickerMode: AppLibraryMode = .manga
    @Namespace private var modeNamespace

    private var motionActive: Bool {
        personalization.motionEnabled && !reduceMotion
    }

    private var errorText: String? {
        switch mode {
        case .manga:
            return store.errorMessage
        case .novel:
            return novelStore.errorMessage
        }
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<11: return "早上好"
        case 11..<14: return "中午好"
        case 14..<18: return "下午好"
        default: return "晚上好"
        }
    }

    private var readCount: Int {
        switch mode {
        case .manga:
            return history.records.values.filter { $0.markedRead || $0.percent >= 100 }.count
        case .novel:
            return novelLibrary.progressRecords.values.filter { $0.percent >= 100 }.count
        }
    }

    private var readingCount: Int {
        switch mode {
        case .manga:
            return history.records.values.filter { !($0.markedRead || $0.percent >= 100) }.count
        case .novel:
            return novelLibrary.progressRecords.values.filter { $0.percent < 100 }.count
        }
    }

    private var totalTrackedCount: Int {
        switch mode {
        case .manga:
            return history.records.count
        case .novel:
            return novelLibrary.progressRecords.count
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackdrop(
                    accent: personalization.accentColor,
                    secondary: personalization.accentSecondaryColor,
                    animated: motionActive
                )

                VStack(spacing: 0) {
                    if personalization.showLibraryInsights {
                        libraryHeader
                            .transition(.asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .opacity.combined(with: .scale(scale: 0.96))
                            ))
                    }

                    modePicker
                        .padding(.top, personalization.showLibraryInsights ? 2 : 10)

                    Group {
                        switch mode {
                        case .manga:
                            if let root = store.rootURL {
                                FolderView(url: root)
                            } else {
                                emptyState(for: .manga)
                            }
                        case .novel:
                            if let root = novelStore.rootURL {
                                NovelFolderView(url: root)
                            } else {
                                emptyState(for: .novel)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if mode == .manga {
                        SettingsButton()
                    } else {
                        NovelSettingsButton()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        pickFolder(for: mode)
                    } label: {
                        Label(mode == .manga ? "选择文件夹" : "选择小说文件夹", systemImage: "folder.badge.plus")
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $showFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    switch pickerMode {
                    case .manga:
                        store.adopt(url)
                    case .novel:
                        novelStore.adopt(url)
                    }
                }
            case .failure(let error):
                switch pickerMode {
                case .manga:
                    store.errorMessage = error.localizedDescription
                case .novel:
                    novelStore.errorMessage = error.localizedDescription
                }
            }
        }
        .alert("出错了", isPresented: Binding(
            get: { errorText != nil },
            set: { newValue in
                if !newValue {
                    store.errorMessage = nil
                    novelStore.errorMessage = nil
                }
            }
        )) {
            Button("好", role: .cancel) {
                store.errorMessage = nil
                novelStore.errorMessage = nil
            }
        } message: {
            Text(errorText ?? "")
        }
    }

    // MARK: - 书库头部

    private var libraryHeader: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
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
                .shadow(color: personalization.accentColor.opacity(0.26), radius: 18, y: 8)

            Circle()
                .fill(Color.white.opacity(0.11))
                .frame(width: 150, height: 150)
                .offset(x: 46, y: -68)
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 94, height: 94)
                .offset(x: -210, y: 88)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Label("简易阅读", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.94))
                    Spacer(minLength: 8)
                    Text("本地 · 私密")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }

                Text("\(greetingText)，\(personalization.displayNickname)")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)

                Text(mode == .manga ? "把喜欢的漫画，收进自己的书架" : "翻几页小说，留一点安静时间")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.82))
                    .contentTransition(.opacity)
                    .id("subtitle-\(mode.rawValue)")

                HStack(spacing: 8) {
                    headerStat(icon: "bookmark.fill", value: totalTrackedCount, label: "记录")
                    headerStat(icon: "eye.fill", value: readingCount, label: "在读")
                    headerStat(icon: "checkmark.seal.fill", value: readCount, label: "已读")
                }
            }
            .padding(16)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .animation(motionActive ? .spring(response: 0.42, dampingFraction: 0.82) : nil, value: mode)
        .animation(motionActive ? .spring(response: 0.42, dampingFraction: 0.82) : nil, value: personalization.accent)
    }

    private func headerStat(icon: String, value: Int, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
            Text("\(value)")
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label)
                .font(.caption2.weight(.medium))
                .opacity(0.82)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.16), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(AppLibraryMode.allCases) { item in
                Button {
                    guard mode != item else { return }
                    withAnimation(motionActive ? .spring(response: 0.36, dampingFraction: 0.78) : nil) {
                        mode = item
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.footnote.weight(.semibold))
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(mode == item ? Color.white : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if mode == item {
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
                                .shadow(color: personalization.accentColor.opacity(0.26), radius: 6, y: 2)
                                .matchedGeometryEffect(id: "library-mode-pill", in: modeNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    // MARK: - 空书库

    private func emptyState(for target: AppLibraryMode) -> some View {
        EmptyLibraryCard(mode: target) {
            pickFolder(for: target)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 32)
    }

    private func pickFolder(for target: AppLibraryMode) {
        pickerMode = target
        showFolderPicker = true
    }
}

private struct EmptyLibraryCard: View {
    let mode: AppLibraryMode
    let action: () -> Void

    @EnvironmentObject private var personalization: AppPersonalization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floating = false

    private var motionActive: Bool {
        personalization.motionEnabled && !reduceMotion
    }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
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
                    .frame(width: 92, height: 92)
                Image(systemName: mode == .manga ? "books.vertical.fill" : "book.closed.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(personalization.accentColor)
                    .offset(y: floating ? -4 : 4)
            }
            .onAppear {
                guard motionActive else { return }
                withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                    floating = true
                }
            }

            VStack(spacing: 7) {
                Text(mode == .manga ? "还没有选择漫画文件夹" : "还没有选择小说文件夹")
                    .font(.headline)
                Text(mode == .manga
                     ? "选择一个存放 ZIP / PDF / EPUB / 图片文件夹漫画的文件夹，之后会按原来的目录结构浏览。"
                     : "选择一个存放 TXT / EPUB 小说的文件夹，支持按子文件夹整理。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button(action: action) {
                Label(mode == .manga ? "选择漫画文件夹" : "选择小说文件夹", systemImage: "folder.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(
                        LinearGradient(
                            colors: [
                                personalization.accentColor,
                                personalization.accentSecondaryColor.opacity(0.88)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: Capsule()
                    )
                    .shadow(color: personalization.accentColor.opacity(0.28), radius: 10, y: 5)
            }
            .buttonStyle(CardPressButtonStyle())
        }
        .padding(26)
        .frame(maxWidth: 430)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
        )
    }
}
