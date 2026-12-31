import SwiftUI

@main
struct SimpleMangaReaderApp: App {
    @StateObject private var settings = ReaderSettings()
    @StateObject private var history = ReadingHistoryStore()
    @StateObject private var covers = CoverStore()
    @StateObject private var bookmarks = BookmarkStore()
    @StateObject private var novelSettings = NovelSettingsStore()
    @StateObject private var novelLibrary = NovelLibraryStore()
    @StateObject private var personalization = AppPersonalization()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(history)
                .environmentObject(covers)
                .environmentObject(bookmarks)
                .environmentObject(novelSettings)
                .environmentObject(novelLibrary)
                .environmentObject(personalization)
                .tint(personalization.accentColor)
                .preferredColorScheme(personalization.appearance.colorScheme)
                .onChange(of: scenePhase) { _, phase in
                    // 进度是延迟落盘的，退到后台或被打断时先写一次
                    if phase != .active {
                        history.flush()
                    }
                }
        }
    }
}
