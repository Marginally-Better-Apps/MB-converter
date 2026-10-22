import SwiftUI

struct SettingsView: View {
    @AppStorage("appColorMode") private var appColorModeRawValue = AppColorMode.system.rawValue
    @AppStorage(ConversionHistoryUserDefaults.isEnabledKey) private var conversionHistoryEnabled = false
    @AppStorage(PageSizePreference.key) private var defaultPageSize = PageSize.regionalDefault.rawValue
    @State private var isConfirmDisableHistoryPresented = false
    @Environment(\.openURL) private var openURL

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appColorModeRawValue) {
                    Text("System").tag(AppColorMode.system.rawValue)
                    Text("Light").tag(AppColorMode.light.rawValue)
                    Text("Dark").tag(AppColorMode.dark.rawValue)
                }
                Picker("Default page size", selection: $defaultPageSize) {
                    ForEach(PageSize.allCases) { Text($0.label).tag($0.rawValue) }
                }
            } header: {
                Text("General")
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle("Keep conversion history", isOn: historyBinding)
            } header: {
                Text("History")
            } footer: {
                Text(conversionHistoryEnabled
                     ? "Converted media is saved on this device until you delete it."
                     : "History only lasts until you close the app.")
            }
            .listRowBackground(Theme.surface)

            Section {
                Label("Files are processed entirely on this device.", systemImage: "lock.shield")
                Label("No accounts, tracking or uploads.", systemImage: "hand.raised")
            } header: {
                Text("Privacy")
            }
            .listRowBackground(Theme.surface)

            Section {
                LabeledContent("Version", value: version)
                LabeledContent("Tools", value: "\(ToolCatalog.all.count)")
                Button {
                    if let url = URL(string: "https://github.com/Marginally-Better-Apps/MB-converter") { openURL(url) }
                } label: {
                    Label("Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Button {
                    if let url = URL(string: "https://marginally-better.app") { openURL(url) }
                } label: {
                    Label("More from Marginally Better", systemImage: "sparkles")
                }
                NavigationLink("Acknowledgements") { AcknowledgementsView() }
            } header: {
                Text("About")
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 48)
        .screenBackground()
        .navigationTitle("Settings")
        .alert("Turn off saved history?", isPresented: $isConfirmDisableHistoryPresented) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off", role: .destructive) {
                ConversionHistoryStore.shared.clearPersistedHistory()
                conversionHistoryEnabled = false
                ConversionHistoryStore.shared.refreshForCurrentSettings()
            }
        } message: {
            Text("This deletes every saved conversion from this device.")
        }
    }

    private var historyBinding: Binding<Bool> {
        Binding(
            get: { conversionHistoryEnabled },
            set: { newValue in
                if conversionHistoryEnabled, !newValue {
                    isConfirmDisableHistoryPresented = true
                    return
                }
                conversionHistoryEnabled = newValue
                ConversionHistoryStore.shared.refreshForCurrentSettings()
            }
        )
    }
}

enum PageSizePreference {
    static let key = "defaultPageSize"

    static var current: PageSize {
        UserDefaults.standard.string(forKey: key).flatMap(PageSize.init(rawValue:)) ?? .regionalDefault
    }
}

struct AcknowledgementsView: View {
    private let entries: [(String, String, String)] = [
        ("FFmpeg / FFmpegKit", "LGPL 3.0", "Video and audio processing. FFmpeg is a trademark of Fabrice Bellard."),
        ("libwebp", "BSD 3-Clause", "WebP image encoding, © Google Inc."),
        ("ZIPFoundation", "MIT", "ZIP archives for Office, OpenDocument and EPUB files, © Thomas Zoechling."),
        ("Apple frameworks", "Apple SDK", "PDFKit, Vision, Core Image, WebKit and AVFoundation.")
    ]

    var body: some View {
        List(entries, id: \.0) { entry in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.0).font(.body.weight(.medium))
                    Spacer()
                    FormatBadge(text: entry.1)
                }
                Text(entry.2).font(.footnote).foregroundStyle(Theme.textMuted)
            }
            .padding(.vertical, 4)
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Acknowledgements")
    }
}
