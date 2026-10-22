import SwiftUI

@main
struct ConverterApp: App {

    init() {
        FFmpegRuntimeInfo.logSummary()
        TempStorage.cleanAll()
        ImportStorage.cleanAll()
        ToolStorage.cleanAll()
        ConversionHistoryStore.cleanSessionHistory()
    }

    var body: some Scene {
        WindowGroup {
            ConverterRootView()
        }
    }
}

struct ToolRun: Hashable {
    let id = UUID()
    let toolID: ToolID
    let inputs: [ToolInputFile]
    let output: ToolOutput
}

enum AppRoute: Hashable {
    case inputDetail(MediaFile)
    case processing(MediaFile, ConversionConfig)
    case result(MediaFile, ConversionConfig, ConversionResult, fromHistory: Bool)
    case history
    case category(ToolCategory)
    case allTools
    case tool(ToolID, inputs: [ToolInputFile], preset: [String: String] = [:])
    case toolResult(ToolRun)
    case fileHub(ToolInputFile)
}

enum AppSection: Hashable, Identifiable {
    case home
    case tools
    case category(ToolCategory)
    case history
    case settings

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Home"
        case .tools: "All Tools"
        case .category(let category): category.title
        case .history: "History"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .tools: "square.grid.2x2"
        case .category(let category): category.symbol
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }
}

struct ConverterRootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("appColorMode") private var appColorModeRawValue = AppColorMode.system.rawValue
    @State private var selectedTab: AppSection = .home
    @State private var sidebarSelection: AppSection? = .home
    @State private var paths: [AppSection: [AppRoute]] = [:]

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                splitLayout
            } else {
                tabLayout
            }
        }
        .tint(Theme.primary)
        .preferredColorScheme(AppColorMode(rawValue: appColorModeRawValue)?.colorScheme)
        #if DEBUG
        .task {
            DebugLaunchRouter.apply(selectTab: { selectedTab = $0; sidebarSelection = $0 }) { route in
                let section = horizontalSizeClass == .regular ? (sidebarSelection ?? .home) : selectedTab
                paths[section, default: []].append(route)
            }
        }
        #endif
    }

    private func path(for section: AppSection) -> Binding<[AppRoute]> {
        Binding(get: { paths[section] ?? [] }, set: { paths[section] = $0 })
    }

    // MARK: iPhone

    private var tabLayout: some View {
        TabView(selection: $selectedTab) {
            ForEach([AppSection.home, .tools, .history, .settings]) { section in
                NavigationStack(path: path(for: section)) {
                    root(for: section, path: path(for: section))
                        .navigationDestination(for: AppRoute.self) { destination(for: $0, path: path(for: section)) }
                }
                .tabItem { Label(section == .tools ? "Tools" : section.title, systemImage: section.symbol) }
                .tag(section)
            }
        }
    }

    // MARK: iPad

    private var splitLayout: some View {
        NavigationSplitView {
            List(selection: $sidebarSelection) {
                Section {
                    sidebarRow(.home)
                    sidebarRow(.tools)
                }
                Section("Categories") {
                    ForEach(ToolCategory.allCases) { sidebarRow(.category($0)) }
                }
                Section {
                    sidebarRow(.history)
                    sidebarRow(.settings)
                }
            }
            .navigationTitle("MB Converter")
            .listStyle(.sidebar)
        } detail: {
            let section = sidebarSelection ?? .home
            NavigationStack(path: path(for: section)) {
                root(for: section, path: path(for: section))
                    .navigationDestination(for: AppRoute.self) { destination(for: $0, path: path(for: section)) }
            }
            .id(section)
        }
    }

    private func sidebarRow(_ section: AppSection) -> some View {
        Label {
            Text(section.title)
        } icon: {
            if case .category(let category) = section {
                Image(systemName: section.symbol).foregroundStyle(Theme.tint(for: category))
            } else {
                Image(systemName: section.symbol)
            }
        }
        .tag(section)
    }

    // MARK: Screens

    @ViewBuilder
    private func root(for section: AppSection, path: Binding<[AppRoute]>) -> some View {
        switch section {
        case .home:
            HomeView(path: path) { selectedTab = .tools; sidebarSelection = .tools }
        case .tools:
            ToolBrowserView(path: path)
        case .category(let category):
            CategoryView(category: category, path: path)
        case .history:
            ConversionHistoryListView(path: path)
        case .settings:
            SettingsView()
        }
    }

    @ViewBuilder
    private func destination(for route: AppRoute, path: Binding<[AppRoute]>) -> some View {
        switch route {
        case .inputDetail(let media):
            InputDetailView(media: media, path: path)
        case .processing(let media, let config):
            ProcessingView(input: media, config: config, path: path)
        case .result(let media, let config, let result, let fromHistory):
            ResultView(input: media, config: config, result: result, fromHistory: fromHistory, path: path)
        case .history:
            ConversionHistoryListView(path: path)
        case .category(let category):
            CategoryView(category: category, path: path)
        case .allTools:
            ToolBrowserView(path: path)
        case .tool(let id, let inputs, let preset):
            if let tool = ToolCatalog.tool(id) {
                ToolView(tool: tool, initialInputs: inputs, preset: preset, path: path)
            } else {
                ContentUnavailableView("Tool unavailable", systemImage: "questionmark.square.dashed")
            }
        case .toolResult(let run):
            ToolResultView(run: run, path: path)
        case .fileHub(let file):
            FileHubView(file: file, path: path)
        }
    }
}

#Preview { ConverterRootView() }
