import SwiftUI

struct ConversionHistoryListView: View {
    @Binding var path: [AppRoute]
    @State private var store = ConversionHistoryStore.shared
    @State private var isClearAllConfirming = false
    @State private var entryPendingDeletion: ConversionHistoryEntry?

    var body: some View {
        Group {
            if store.entries.isEmpty {
                ContentUnavailableView {
                    Label("No Conversions Yet", systemImage: "clock.arrow.circlepath")
                } actions: {
                    Button("Convert a File") {
                        Haptics.impact(.light)
                        path.removeAll()
                    }
                    .primaryActionStyle()
                }
            } else {
                List {
                    Section {
                        summaryRow
                            .listRowBackground(GlassRowBackground())
                    }

                    ForEach(store.entries) { entry in
                        Section {
                            Button {
                                Haptics.impact(.light)
                                path.append(.result(entry.input, entry.config, entry.result, fromHistory: true))
                            } label: {
                                HistoryRowContent(entry: entry)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(GlassRowBackground(interactive: true))
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    Haptics.warning()
                                    entryPendingDeletion = entry
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    Haptics.warning()
                                    entryPendingDeletion = entry
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .listSectionSpacing(10)
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .background(AmbientBackground())
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !store.entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            Haptics.warning()
                            isClearAllConfirming = true
                        } label: {
                            Label("Clear All History", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("History options")
                }
            }
        }
        .onAppear {
            store = ConversionHistoryStore.shared
            store.refreshForCurrentSettings()
        }
        .confirmationDialog(
            "Delete all history?",
            isPresented: $isClearAllConfirming,
            titleVisibility: .visible
        ) {
            Button("Clear All", role: .destructive) {
                Haptics.impact(.medium)
                withAnimation { store.removeAll() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all result files shown here. This cannot be undone.")
        }
        .confirmationDialog(
            "Delete this conversion?",
            isPresented: Binding(
                get: { entryPendingDeletion != nil },
                set: { if !$0 { entryPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: entryPendingDeletion
        ) { entry in
            Button("Delete", role: .destructive) {
                Haptics.impact(.medium)
                withAnimation { store.removeEntry(id: entry.id) }
                entryPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                entryPendingDeletion = nil
            }
        } message: { entry in
            Text("The converted file for “\(entry.input.originalFilename)” will be removed.")
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 14) {
            IconBadge(
                symbol: store.isEnabled ? "externaldrive.fill" : "hourglass",
                tint: store.isEnabled ? .blue : .orange,
                size: 40
            )
            Text(store.isEnabled ? "Saved History" : "This Session")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(MetadataFormatter.bytes(store.totalStorageBytes))
                    .font(.headline)
                    .foregroundStyle(Theme.primary)
                    .monospacedDigit()
                Text("Used")
                    .font(.caption2)
                    .foregroundStyle(Theme.textMuted)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Glass card behind an inset-grouped list row.
private struct GlassRowBackground: View {
    var interactive = false

    var body: some View {
        Color.clear
            .glassSurface(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous),
                interactive: interactive
            )
    }
}
