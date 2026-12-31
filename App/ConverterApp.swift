import SwiftUI

@main
struct ConverterApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var conversionSession = ProcessingViewModel()

    init() {
        ConversionNotifications.shared.install()
        DiagnosticsLog.shared.beginSession()
        FFmpegRuntimeInfo.logSummary()
        TempStorage.cleanAll()
        ImportStorage.cleanAll()
        ConversionHistoryStore.cleanSessionHistory()
    }

    var body: some Scene {
        WindowGroup {
            ConverterRootView(session: conversionSession)
        }
        .onChange(of: scenePhase) { _, phase in
            conversionSession.setBackgrounded(phase == .background)
        }
    }
}

enum AppRoute: Hashable {
    case inputDetail(MediaFile)
    case processing(MediaFile, ConversionConfig)
    case result(MediaFile, ConversionConfig, ConversionResult, fromHistory: Bool)
}

enum RootSection: String, CaseIterable, Identifiable, Hashable {
    case convert
    case history

    var id: Self { self }

    var title: String {
        switch self {
        case .convert: "Convert"
        case .history: "History"
        }
    }

    var systemImage: String {
        switch self {
        case .convert: "arrow.triangle.2.circlepath"
        case .history: "clock.arrow.circlepath"
        }
    }
}

private struct RootSectionActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var isRootSectionActive: Bool {
        get { self[RootSectionActiveKey.self] }
        set { self[RootSectionActiveKey.self] = newValue }
    }
}

/// Convert and History are tabs, like Apple Music's sections. On iPad the
/// tab bar can expand into a sidebar.
struct ConverterRootView: View {
    @State private var session: ProcessingViewModel

    init(session: ProcessingViewModel? = nil) {
        _session = State(initialValue: session ?? ProcessingViewModel())
    }

    @State private var convertPath: [AppRoute] = []
    @State private var historyPath: [AppRoute] = []
    @State private var selectedSection: RootSection = .convert
    @State private var sharedImportRequest = 0
    @State private var isSharedFileWaiting = false
    @State private var notifiedShare: URL?
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appColorMode") private var appColorModeRawValue = AppColorMode.system.rawValue

    var body: some View {
        sections
            .tint(Theme.tint)
            .background {
                AppAppearance(mode: AppColorMode(rawValue: appColorModeRawValue) ?? .system)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onOpenURL { url in
                guard url.scheme == SharedImportInbox.openURL.scheme else { return }
                openSharedFile()
            }
            // The share extension can't always open the app, so also look whenever it comes forward.
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { openSharedFile() }
            }
            .onChange(of: convertPath.isEmpty) { _, isEmpty in
                if isEmpty { openSharedFile() }
            }
            // After "Conversion Interrupted" is answered, with a retry or by going back to the settings.
            .onChange(of: session.errorMessage) { _, message in
                if message == nil { openSharedFile() }
            }
            .alert("Shared File Waiting", isPresented: $isSharedFileWaiting) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("It will open when you’re finished with this file.")
            }
            .onReceive(NotificationCenter.default.publisher(for: .conversionWarningOpened)) { notification in
                guard let id = notification.object as? UUID, id == session.attemptID,
                      let input = session.input, let config = session.config else { return }
                selectedSection = .convert
                // Usually the existing screen is still on the stack. A notification
                // can also restore it after a navigation/layout reconstruction.
                if !isConversionRunning {
                    if let result = session.result {
                        convertPath = [.inputDetail(input), .result(input, config, result, fromHistory: false)]
                    } else {
                        convertPath = [.inputDetail(input), .processing(input, config)]
                    }
                }
            }
    }

    /// Keep the inbox intact until the user has finished or discarded the current edit.
    private func openSharedFile() {
        guard let file = SharedImportInbox.shared?.pendingFile, session.errorMessage == nil else { return }
        guard convertPath.isEmpty, !session.isRunning else {
            if notifiedShare != file {
                notifiedShare = file
                isSharedFileWaiting = true
            }
            return
        }
        notifiedShare = nil
        isSharedFileWaiting = false
        session.dismissAttempt()
        selectedSection = .convert
        sharedImportRequest += 1
    }

    @ViewBuilder
    private var sections: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: sectionSelection) {
                Tab(RootSection.convert.title, systemImage: RootSection.convert.systemImage, value: RootSection.convert) {
                    convertStack
                }
                Tab(RootSection.history.title, systemImage: RootSection.history.systemImage, value: RootSection.history) {
                    historyStack
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .minimizesTabBarOnScroll()
        } else {
            TabView(selection: sectionSelection) {
                convertStack
                    .tabItem { Label(RootSection.convert.title, systemImage: RootSection.convert.systemImage) }
                    .tag(RootSection.convert)
                historyStack
                    .tabItem { Label(RootSection.history.title, systemImage: RootSection.history.systemImage) }
                    .tag(RootSection.history)
            }
        }
    }

    /// History stays out of reach while a conversion is processing.
    private var sectionSelection: Binding<RootSection> {
        Binding(
            get: { selectedSection },
            set: { section in
                guard section != selectedSection else { return }
                guard section != .history || !isConversionRunning else {
                    Haptics.warning()
                    return
                }
                if section == .history {
                    ConversionHistoryStore.shared.refreshForCurrentSettings()
                }
                selectedSection = section
            }
        )
    }

    private var convertStack: some View {
        NavigationStack(path: $convertPath) {
            HomeView(path: $convertPath, onShowHistory: {
                sectionSelection.wrappedValue = .history
            }, sharedImportRequest: sharedImportRequest)
            .navigationDestination(for: AppRoute.self) { route in
                destination(for: route, path: $convertPath) {
                    session.dismissAttempt()
                    convertPath.removeAll()
                }
            }
        }
    }

    private var historyStack: some View {
        NavigationStack(path: $historyPath) {
            ConversionHistoryListView(path: $historyPath)
                .navigationDestination(for: AppRoute.self) { route in
                    destination(for: route, path: $historyPath) {
                        historyPath.removeAll()
                        if convertPath.isEmpty { selectedSection = .convert }
                    }
                }
        }
    }

    private var isConversionRunning: Bool {
        convertPath.contains { route in
            if case .processing = route { return true }
            return false
        }
    }

    @ViewBuilder
    private func destination(
        for route: AppRoute,
        path: Binding<[AppRoute]>,
        onConvertAnother: @escaping () -> Void
    ) -> some View {
        Group {
            switch route {
            case .inputDetail(let media):
                InputDetailView(media: media, path: path)
            case .processing(let media, let config):
                ProcessingView(input: media, config: config, path: path, session: session)
            case .result(let media, let config, let result, let fromHistory):
                ResultView(
                    input: media,
                    config: config,
                    result: result,
                    fromHistory: fromHistory,
                    path: path,
                    onConvertAnother: onConvertAnother
                )
            }
        }
        // Each step of a conversion is a focused task with its own bottom actions.
        .toolbar(.hidden, for: .tabBar)
    }
}

#Preview("App · Compact · Light", traits: .fixedLayout(width: 390, height: 844)) {
    ConverterRootView()
        .environment(\.horizontalSizeClass, .compact)
        .preferredColorScheme(.light)
}

#Preview("App · Regular · Dark", traits: .fixedLayout(width: 1_024, height: 768)) {
    ConverterRootView()
        .environment(\.horizontalSizeClass, .regular)
        .preferredColorScheme(.dark)
}
