import SwiftUI
import UIKit

// MARK: - 个性化选项

enum AppAccentTheme: String, CaseIterable, Identifiable {
    case amber
    case sakura
    case ocean
    case forest
    case violet
    case graphite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .amber: return "琥珀暖阳"
        case .sakura: return "樱花绯红"
        case .ocean: return "海盐蓝"
        case .forest: return "森林绿"
        case .violet: return "暮光紫"
        case .graphite: return "石墨灰"
        }
    }

    var color: Color {
        switch self {
        case .amber: return Color(red: 0.86, green: 0.44, blue: 0.11)
        case .sakura: return Color(red: 0.82, green: 0.26, blue: 0.40)
        case .ocean: return Color(red: 0.08, green: 0.43, blue: 0.72)
        case .forest: return Color(red: 0.09, green: 0.47, blue: 0.35)
        case .violet: return Color(red: 0.42, green: 0.29, blue: 0.74)
        case .graphite: return Color(red: 0.22, green: 0.25, blue: 0.32)
        }
    }

    var secondaryColor: Color {
        switch self {
        case .amber: return Color(red: 0.97, green: 0.66, blue: 0.23)
        case .sakura: return Color(red: 0.96, green: 0.52, blue: 0.58)
        case .ocean: return Color(red: 0.25, green: 0.72, blue: 0.86)
        case .forest: return Color(red: 0.38, green: 0.72, blue: 0.46)
        case .violet: return Color(red: 0.66, green: 0.47, blue: 0.88)
        case .graphite: return Color(red: 0.43, green: 0.48, blue: 0.58)
        }
    }
}

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum LibraryLayoutStyle: String, CaseIterable, Identifiable {
    case cards
    case grid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cards: return "卡片列表"
        case .grid: return "封面网格"
        }
    }
}

enum ReaderCanvasStyle: String, CaseIterable, Identifiable {
    case midnight
    case inkBlue
    case warmCharcoal
    case deepForest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .midnight: return "午夜黑"
        case .inkBlue: return "墨海蓝"
        case .warmCharcoal: return "暖炭棕"
        case .deepForest: return "深松绿"
        }
    }

    var color: Color {
        switch self {
        case .midnight: return Color(red: 0.02, green: 0.02, blue: 0.03)
        case .inkBlue: return Color(red: 0.04, green: 0.07, blue: 0.12)
        case .warmCharcoal: return Color(red: 0.11, green: 0.09, blue: 0.07)
        case .deepForest: return Color(red: 0.04, green: 0.10, blue: 0.08)
        }
    }

    var uiColor: UIColor {
        switch self {
        case .midnight: return UIColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)
        case .inkBlue: return UIColor(red: 0.04, green: 0.07, blue: 0.12, alpha: 1)
        case .warmCharcoal: return UIColor(red: 0.11, green: 0.09, blue: 0.07, alpha: 1)
        case .deepForest: return UIColor(red: 0.04, green: 0.10, blue: 0.08, alpha: 1)
        }
    }

    /// 页面加载时的占位底色，比画布稍亮一点，避免大块死黑。
    var placeholderColor: UIColor {
        switch self {
        case .midnight: return UIColor(white: 0.07, alpha: 1)
        case .inkBlue: return UIColor(red: 0.07, green: 0.11, blue: 0.18, alpha: 1)
        case .warmCharcoal: return UIColor(red: 0.16, green: 0.13, blue: 0.10, alpha: 1)
        case .deepForest: return UIColor(red: 0.07, green: 0.15, blue: 0.12, alpha: 1)
        }
    }
}

@MainActor
final class AppPersonalization: ObservableObject {
    @Published var accent: AppAccentTheme {
        didSet { defaults.set(accent.rawValue, forKey: Keys.accent) }
    }
    @Published var appearance: AppAppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published var libraryLayout: LibraryLayoutStyle {
        didSet { defaults.set(libraryLayout.rawValue, forKey: Keys.libraryLayout) }
    }
    @Published var readerCanvas: ReaderCanvasStyle {
        didSet { defaults.set(readerCanvas.rawValue, forKey: Keys.readerCanvas) }
    }
    @Published var nickname: String {
        didSet { defaults.set(nickname, forKey: Keys.nickname) }
    }
    @Published var showLibraryInsights: Bool {
        didSet { defaults.set(showLibraryInsights, forKey: Keys.showLibraryInsights) }
    }
    @Published var motionEnabled: Bool {
        didSet { defaults.set(motionEnabled, forKey: Keys.motionEnabled) }
    }
    @Published var smoothPageTurn: Bool {
        didSet { defaults.set(smoothPageTurn, forKey: Keys.smoothPageTurn) }
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let accent = "SimpleMangaReader.app.accent"
        static let appearance = "SimpleMangaReader.app.appearance"
        static let libraryLayout = "SimpleMangaReader.app.libraryLayout"
        static let readerCanvas = "SimpleMangaReader.app.readerCanvas"
        static let nickname = "SimpleMangaReader.app.nickname"
        static let showLibraryInsights = "SimpleMangaReader.app.showLibraryInsights"
        static let motionEnabled = "SimpleMangaReader.app.motionEnabled"
        static let smoothPageTurn = "SimpleMangaReader.app.smoothPageTurn"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        accent = AppAccentTheme(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .amber
        appearance = AppAppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        libraryLayout = LibraryLayoutStyle(rawValue: defaults.string(forKey: Keys.libraryLayout) ?? "") ?? .cards
        readerCanvas = ReaderCanvasStyle(rawValue: defaults.string(forKey: Keys.readerCanvas) ?? "") ?? .midnight
        nickname = defaults.string(forKey: Keys.nickname) ?? "书友"
        showLibraryInsights = defaults.object(forKey: Keys.showLibraryInsights) as? Bool ?? true
        motionEnabled = defaults.object(forKey: Keys.motionEnabled) as? Bool ?? true
        smoothPageTurn = defaults.object(forKey: Keys.smoothPageTurn) as? Bool ?? true
    }

    var accentColor: Color { accent.color }
    var accentSecondaryColor: Color { accent.secondaryColor }

    var displayNickname: String {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "书友" : trimmed
    }
}

// MARK: - 共用组件

/// 会缓慢漂浮的主题光晕背景；关闭动态效果或系统「减弱动态效果」时保持静止。
struct AuroraBackdrop: View {
    let accent: Color
    let secondary: Color
    let animated: Bool

    @State private var drifting = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack {
                baseColor
                Circle()
                    .fill(accent.opacity(colorScheme == .dark ? 0.30 : 0.20))
                    .frame(width: width * 0.95, height: width * 0.95)
                    .blur(radius: 72)
                    .offset(x: drifting ? width * 0.28 : -width * 0.25,
                            y: drifting ? -height * 0.30 : -height * 0.16)
                Circle()
                    .fill(secondary.opacity(colorScheme == .dark ? 0.22 : 0.22))
                    .frame(width: width * 0.85, height: width * 0.85)
                    .blur(radius: 84)
                    .offset(x: drifting ? -width * 0.30 : width * 0.28,
                            y: drifting ? height * 0.32 : height * 0.16)
                Circle()
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.035 : 0.30))
                    .frame(width: width * 0.7, height: width * 0.7)
                    .blur(radius: 60)
                    .offset(x: drifting ? width * 0.12 : -width * 0.12,
                            y: drifting ? height * 0.12 : -height * 0.08)
            }
            .frame(width: width, height: height)
            .clipped()
            .onAppear {
                guard animated else { return }
                withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                    drifting = true
                }
            }
            .onChange(of: animated) { _, enabled in
                if enabled {
                    withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                        drifting = true
                    }
                } else {
                    drifting = false
                }
            }
        }
        .ignoresSafeArea()
    }

    private var baseColor: Color {
        colorScheme == .dark ? Color(red: 0.035, green: 0.04, blue: 0.06) : Color(red: 0.965, green: 0.955, blue: 0.94)
    }
}

struct CardPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.972 : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.74), value: configuration.isPressed)
    }
}

struct PillProgressBar: View {
    let progress: Double
    let tint: Color
    let secondary: Color
    var height: CGFloat = 6

    private var clamped: CGFloat {
        CGFloat(min(max(progress, 0), 1))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(LinearGradient(colors: [tint, secondary], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(clamped * proxy.size.width, clamped > 0 ? height : 0))
                    .animation(.spring(response: 0.48, dampingFraction: 0.82), value: clamped)
            }
        }
        .frame(height: height)
    }
}

struct ProgressRing: View {
    let progress: Double
    let tint: Color
    let secondary: Color
    var lineWidth: CGFloat = 4

    private var clamped: CGFloat {
        CGFloat(min(max(progress, 0), 1))
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(clamped, 0.025))
                .stroke(
                    AngularGradient(colors: [secondary, tint, secondary], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.55, dampingFraction: 0.82), value: clamped)
        }
    }
}

struct LibraryStatTile: View {
    let icon: String
    let value: String
    let label: String
    let tint: Color

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.footnote.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
        )
    }
}

struct ShimmerModifier: ViewModifier {
    let active: Bool
    @State private var sweep = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.28), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(geo.size.width * 0.7, 24))
                        .offset(x: sweep ? geo.size.width + 10 : -geo.size.width * 0.7)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipped()
            .onAppear {
                guard active else { return }
                withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                    sweep = true
                }
            }
            .onChange(of: active) { _, enabled in
                if enabled {
                    sweep = false
                    withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                        sweep = true
                    }
                } else {
                    sweep = false
                }
            }
    }
}

extension View {
    func shimmering(active: Bool) -> some View {
        modifier(ShimmerModifier(active: active))
    }
}

// MARK: - 设置页共用外观区块

struct AppearanceSettingsSection: View {
    @EnvironmentObject private var personalization: AppPersonalization
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Section {
            ThemePreviewCard()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(AppAccentTheme.allCases) { theme in
                        Button {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                                personalization.accent = theme
                            }
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [theme.color, theme.secondaryColor],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 36, height: 36)
                                    if personalization.accent == theme {
                                        Circle()
                                            .strokeBorder(Color.white, lineWidth: 2.5)
                                            .frame(width: 36, height: 36)
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.heavy))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .shadow(color: theme.color.opacity(0.35), radius: 5, y: 2)
                                Text(theme.title)
                                    .font(.caption2)
                                    .foregroundStyle(personalization.accent == theme ? Color.primary : Color.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("主题色：\(theme.title)")
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

            Picker("外观模式", selection: $personalization.appearance) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Picker("书库布局", selection: $personalization.libraryLayout) {
                ForEach(LibraryLayoutStyle.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 10) {
                Text("阅读画布")
                    .font(.subheadline)
                HStack(spacing: 12) {
                    ForEach(ReaderCanvasStyle.allCases) { canvas in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                personalization.readerCanvas = canvas
                            }
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(canvas.color)
                                        .frame(width: 48, height: 34)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(
                                                    personalization.readerCanvas == canvas
                                                        ? personalization.accentColor
                                                        : Color.primary.opacity(0.12),
                                                    lineWidth: personalization.readerCanvas == canvas ? 2.5 : 1
                                                )
                                        )
                                    if personalization.readerCanvas == canvas {
                                        Circle()
                                            .fill(personalization.accentColor)
                                            .frame(width: 12, height: 12)
                                            .overlay(
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 7, weight: .black))
                                                    .foregroundStyle(.white)
                                            )
                                    }
                                }
                                Text(canvas.title)
                                    .font(.caption2)
                                    .foregroundStyle(personalization.readerCanvas == canvas ? Color.primary : Color.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("阅读画布：\(canvas.title)")
                    }
                }
            }
            .padding(.vertical, 2)

            HStack {
                Image(systemName: "person.crop.circle")
                    .foregroundStyle(personalization.accentColor)
                TextField("书库称呼", text: $personalization.nickname)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Toggle("显示书库概览与统计", isOn: $personalization.showLibraryInsights)
            Toggle("启用界面动态效果", isOn: $personalization.motionEnabled)
            Toggle("平滑翻页动画", isOn: $personalization.smoothPageTurn)
        } header: {
            Label("个性外观", systemImage: "paintpalette.fill")
        } footer: {
            Text("主题色会应用到书库头部、筛选按钮、进度条和设置页预览；书库布局支持卡片列表与封面网格；阅读画布支持午夜黑、墨海蓝、暖炭棕和深松绿四种深色底。关闭动态效果后，背景光晕、卡片入场和悬浮动画都会停下；平滑动效还会遵循系统的「减弱动态效果」设置。")
        }
    }
}

private struct ThemePreviewCard: View {
    @EnvironmentObject private var personalization: AppPersonalization

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [personalization.accentColor, personalization.accentSecondaryColor.opacity(0.82)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 120, height: 120)
                .offset(x: 34, y: -42)
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 76, height: 76)
                .offset(x: -160, y: 54)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("简易阅读", systemImage: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.92))
                    Spacer()
                    Text(personalization.libraryLayout.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                Text("今天也要读得开心，\(personalization.displayNickname)")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 8) {
                    ProgressRing(progress: 0.68, tint: .white, secondary: .white.opacity(0.65), lineWidth: 3.5)
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("在读进度预览")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.82))
                        Text("翻页、书库和阅读画布都会跟着主题变化")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 132)
        .shadow(color: personalization.accentColor.opacity(0.24), radius: 12, y: 6)
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        .listRowBackground(Color.clear)
    }
}
