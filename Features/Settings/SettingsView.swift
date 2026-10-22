import SwiftUI

struct SettingsView: View {
    @AppStorage("appColorMode") private var appColorModeRawValue = AppColorMode.system.rawValue
    @AppStorage(ConversionHistoryUserDefaults.isEnabledKey) private var conversionHistoryEnabled = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isConfirmDisableSavedHistoryPresented = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(uiImage: Self.appIcon)
                            .resizable()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Theme.separator.opacity(0.5), lineWidth: 0.5)
                            )
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("MB Converter")
                                .font(.headline)
                            Text("Version \(Self.versionString)")
                                .font(.caption)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }

                Section {
                    Picker(selection: appColorModeBinding) {
                        Text("System").tag(AppColorMode.system)
                        Text("Light").tag(AppColorMode.light)
                        Text("Dark").tag(AppColorMode.dark)
                    } label: {
                        settingsLabel("Appearance", symbol: "circle.lefthalf.filled", tint: .indigo)
                    }
                } header: {
                    Text("Display")
                }

                Section {
                    Toggle(isOn: conversionHistoryEnabledBinding) {
                        settingsLabel("Save History", symbol: "clock.arrow.circlepath", tint: .blue)
                    }
                    .tint(Theme.primary)
                } header: {
                    Text("History")
                }

                Section {
                    linkRow("Source Code on GitHub", symbol: "chevron.left.forwardslash.chevron.right", tint: .gray, url: "https://github.com/Marginally-Better-Apps/MB-converter")
                    linkRow("More from Marginally Better", symbol: "sparkles", tint: .orange, url: "https://marginally-better.app")
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Haptics.impact(.light)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog(
                "Switch to session-only history?",
                isPresented: $isConfirmDisableSavedHistoryPresented,
                titleVisibility: .visible
            ) {
                Button("Remove Saved History", role: .destructive) {
                    Haptics.warning()
                    ConversionHistoryStore.shared.clearPersistedHistory()
                    conversionHistoryEnabled = false
                    ConversionHistoryStore.shared.refreshForCurrentSettings()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Turning off saved history removes every saved conversion from this device at once. "
                    + "Afterward, History only keeps items from this session until you quit and reopen the app."
                )
            }
        }
        .tint(Theme.primary)
    }

    private func settingsLabel(_ title: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(title)
                .foregroundStyle(Theme.text)
        } icon: {
            IconBadge(symbol: symbol, tint: tint, size: 29)
        }
    }

    private func linkRow(_ title: String, symbol: String, tint: Color, url: String) -> some View {
        Button {
            Haptics.impact(.light)
            if let url = URL(string: url) {
                openURL(url)
            }
        } label: {
            HStack {
                settingsLabel(title, symbol: symbol, tint: tint)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var appColorModeBinding: Binding<AppColorMode> {
        Binding(
            get: { AppColorMode(rawValue: appColorModeRawValue) ?? .system },
            set: { newValue in
                guard newValue.rawValue != appColorModeRawValue else { return }
                Haptics.selection()
                appColorModeRawValue = newValue.rawValue
            }
        )
    }

    private var conversionHistoryEnabledBinding: Binding<Bool> {
        Binding(
            get: { conversionHistoryEnabled },
            set: { newValue in
                if conversionHistoryEnabled, !newValue {
                    isConfirmDisableSavedHistoryPresented = true
                    return
                }
                Haptics.selection()
                conversionHistoryEnabled = newValue
                ConversionHistoryStore.shared.refreshForCurrentSettings()
            }
        )
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String
        if let build, build != version {
            return "\(version) (\(build))"
        }
        return version
    }

    private static var appIcon: UIImage {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String],
           let name = files.last,
           let image = UIImage(named: name) {
            return image
        }
        return UIImage(systemName: "doc.fill") ?? UIImage()
    }
}

#Preview { SettingsView() }
