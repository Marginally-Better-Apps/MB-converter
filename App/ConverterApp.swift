import SwiftUI

@main
struct ConverterApp: App {

    init() {
        FFmpegRuntimeInfo.logSummary()
        TempStorage.cleanAll()
        ImportStorage.cleanAll()
        ConversionHistoryStore.cleanSessionHistory()
    }

    var body: some Scene {
        WindowGroup {
            ConverterRootView()
        }
    }
}

enum AppRoute: Hashable {
    case inputDetail(MediaFile)
    case processing(MediaFile, ConversionConfig)
    case result(MediaFile, ConversionConfig, ConversionResult, fromHistory: Bool)
    case history
}

struct ConverterRootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var path: [AppRoute] = []
    @AppStorage("appColorMode") private var appColorModeRawValue = AppColorMode.system.rawValue

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    HomeView(path: $path, constrainedWidth: false)
                        .navigationSplitViewColumnWidth(min: 340, ideal: 380, max: 440)
                } detail: {
                    detailNavigation
                }
            } else {
                NavigationStack(path: $path) {
                    HomeView(path: $path)
                        .navigationDestination(for: AppRoute.self, destination: destination)
                }
            }
        }
        .tint(Theme.primary)
        .onAppear { applyColorMode() }
        .onChange(of: appColorModeRawValue) { _, _ in applyColorMode() }
    }

    /// Applied at the window so sheets and full-screen covers follow the same override,
    /// and switching back to System takes effect immediately.
    private func applyColorMode() {
        let style = (AppColorMode(rawValue: appColorModeRawValue) ?? .system).userInterfaceStyle
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                UIView.transition(with: window, duration: 0.25, options: .transitionCrossDissolve) {
                    window.overrideUserInterfaceStyle = style
                }
            }
        }
    }

    private var detailNavigation: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 18) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 104, height: 104)
                    .background(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Theme.brandGradient)
                            .shadow(color: Theme.brandBottom.opacity(0.3), radius: 18, y: 8)
                    )
                Text("Choose Media")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.text)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AmbientBackground())
            .navigationDestination(for: AppRoute.self, destination: destination)
        }
    }

    @ViewBuilder
    private func destination(for route: AppRoute) -> some View {
        switch route {
        case .inputDetail(let media):
            InputDetailView(media: media, path: $path)
        case .processing(let media, let config):
            ProcessingView(input: media, config: config, path: $path)
        case .result(let media, let config, let result, let fromHistory):
            ResultView(
                input: media,
                config: config,
                result: result,
                fromHistory: fromHistory,
                path: $path
            )
        case .history:
            ConversionHistoryListView(path: $path)
        }
    }

}

#Preview { ConverterRootView() }
