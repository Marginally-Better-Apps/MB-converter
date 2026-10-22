import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Binding var path: [AppRoute]
    var showAllTools: () -> Void = {}

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var viewModel = HomeViewModel()
    @State private var searchText = ""
    @State private var isFileImporterPresented = false
    @State private var isLinkPromptPresented = false
    @State private var linkText = ""
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isDropTargeted = false
    @State private var pasteSummary: String?

    private var columns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.m), count: count)
    }

    var body: some View {
        ScrollView {
            if searchText.isEmpty {
                content
            } else {
                ToolSearchResults(query: searchText, path: $path)
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.top, Theme.Spacing.s)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .screenBackground()
        .navigationTitle("MB Converter")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search 100+ tools")
        .fileImporter(isPresented: $isFileImporterPresented, allowedContentTypes: FileIntake.allContentTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await open(urls) }
            case .failure(let error): viewModel.errorMessage = error.localizedDescription
            }
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                await openPhotos(items)
                photoItems = []
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { await open(urls) }
            return !urls.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .alert("Couldn't Open File", isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert("Open from Link", isPresented: $isLinkPromptPresented) {
            TextField("https://", text: $linkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Cancel", role: .cancel) { linkText = "" }
            Button("Download") {
                let text = linkText
                linkText = ""
                Task { route(await viewModel.importAnyFromRemoteLink(text)) }
            }
        } message: {
            Text("Paste a direct link to a file up to 150 MB.")
        }
        .onAppear(perform: refreshPasteboard)
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshPasteboard() } }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in refreshPasteboard() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxl) {
            openCard
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                SectionHeader(title: "Popular tools", action: ("See All", showAllTools))
                LazyVGrid(columns: columns, spacing: Theme.Spacing.m) {
                    ForEach(ToolCatalog.featured.prefix(horizontalSizeClass == .regular ? 9 : 8)) { tool in
                        NavigationLink(value: AppRoute.tool(tool.id, inputs: [])) {
                            ToolTile(tool: tool)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                SectionHeader(title: "Browse by category")
                VStack(spacing: 0) {
                    ForEach(Array(ToolCategory.allCases.enumerated()), id: \.element) { index, category in
                        NavigationLink(value: AppRoute.category(category)) {
                            CategoryRowLabel(category: category)
                                .padding(.horizontal, Theme.Spacing.l)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(PressableStyle())
                        if index < ToolCategory.allCases.count - 1 {
                            Divider().overlay(Theme.separator).padding(.leading, 62)
                        }
                    }
                }
                .card(padding: 0)
            }
            PrivacyNote()
                .padding(.bottom, Theme.Spacing.l)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.s)
        .frame(maxWidth: 860)
        .frame(maxWidth: .infinity)
    }

    private var openCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(alignment: .top, spacing: Theme.Spacing.m) {
                IconTile(symbol: "arrow.up.doc", tint: Theme.primary, size: 44, filled: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Open a file")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Text("Convert or edit PDFs, documents, spreadsheets, photos, video and audio.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if viewModel.isImporting {
                importProgress
            } else {
                HStack(spacing: Theme.Spacing.s) {
                    Button {
                        Haptics.impact(.light)
                        isFileImporterPresented = true
                    } label: {
                        QuickActionLabel(title: "Files", symbol: "folder")
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Open from Files")

                    PhotosPicker(selection: $photoItems, maxSelectionCount: 20, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                        QuickActionLabel(title: "Photos", symbol: "photo.on.rectangle")
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Open from Photos")

                    Button {
                        Haptics.impact(.light)
                        Task { route(await viewModel.importPasteboardAny()) }
                    } label: {
                        QuickActionLabel(title: pasteSummary.map { "Paste \($0)" } ?? "Paste", symbol: "doc.on.clipboard")
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(pasteSummary == nil)
                    .opacity(pasteSummary == nil ? 0.5 : 1)
                    .accessibilityLabel(pasteSummary.map { "Paste \($0) from clipboard" } ?? "Paste from clipboard")

                    Button {
                        Haptics.impact(.light)
                        isLinkPromptPresented = true
                    } label: {
                        QuickActionLabel(title: "Link", symbol: "link")
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Download from a link")
                }
            }
        }
        .card()
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(Theme.tint, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
    }

    @ViewBuilder
    private var importProgress: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if let progress = viewModel.remoteDownloadProgress {
                HStack {
                    Text("Downloading…").font(.subheadline.weight(.medium))
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: progress.bytesReceived, countStyle: .file))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.textMuted)
                }
                ProgressView(value: progress.displayFraction)
            } else {
                HStack(spacing: Theme.Spacing.s) {
                    ProgressView()
                    Text("Opening…").font(.subheadline).foregroundStyle(Theme.textMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
    }

    // MARK: Routing

    private func refreshPasteboard() {
        viewModel.refreshPasteboard()
        pasteSummary = viewModel.pasteboardImportLabel ?? FileIntake.pasteboardSummary()
    }

    private func open(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        if urls.count == 1 {
            route(await viewModel.importAny(urls[0]))
        } else if let files = viewModel.importFilesForTools(urls) {
            route(.files(files))
        }
    }

    private func openPhotos(_ items: [PhotosPickerItem]) async {
        if items.count == 1, let media = await viewModel.importFromPhotos(items[0]) {
            path.append(.inputDetail(media))
            return
        }
        do {
            route(.files(try await FileIntake.importPhotos(items)))
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func route(_ item: HomeViewModel.ImportedItem?) {
        switch item {
        case .media(let media):
            path.append(.inputDetail(media))
        case .files(let files):
            if files.count == 1 {
                path.append(.fileHub(files[0]))
            } else {
                // Several files: suggest the most relevant multi-file tool.
                let formats = Set(files.map(\.format))
                let tool: ToolID = if formats == [.pdf] {
                    "pdf.merge"
                } else if formats.allSatisfy({ $0.family == .image }) {
                    "pdf.fromimages"
                } else {
                    "convert.any"
                }
                path.append(.tool(tool, inputs: files))
            }
        case nil:
            break
        }
    }
}

/// Live search results shared by Home and the tool browser.
struct ToolSearchResults: View {
    let query: String
    @Binding var path: [AppRoute]

    var body: some View {
        let results = ToolCatalog.search(query)
        if results.isEmpty {
            ContentUnavailableView.search(text: query)
                .padding(.top, 60)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, tool in
                    NavigationLink(value: AppRoute.tool(tool.id, inputs: [])) {
                        ToolRowLabel(tool: tool)
                            .padding(.horizontal, Theme.Spacing.l)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(PressableStyle())
                    if index < results.count - 1 {
                        Divider().overlay(Theme.separator).padding(.leading, 62)
                    }
                }
            }
            .card(padding: 0)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
    }
}

#Preview {
    NavigationStack { HomeView(path: .constant([])) }
}
