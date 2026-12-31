import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Receives one photo, video or audio file from another app's share sheet and queues it for MB Converter.
///
/// Conversion stays in the app: extensions get little memory and stop when the sheet closes.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareView(model: model, onClose: { [weak self] in self?.close() }))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        model.receive(extensionContext?.inputItems ?? []) { [weak self] in
            self?.openApp()
        }
    }

    private func openApp() {
        // The host may decline the request. The file is already in the App
        // Group, so the user can always close the sheet and open the app.
        model.stage = .ready
        extensionContext?.open(SharedImportInbox.openURL) { [weak self] opened in
            guard opened else { return }
            Task { @MainActor in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        }
    }

    private func close() {
        switch model.stage {
        case .ready:
            extensionContext?.completeRequest(returningItems: nil)
        case .receiving, .failed:
            model.cancel()
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Stage: Equatable {
        case receiving
        /// A complete copy is waiting for the app.
        case ready
        case failed(String)
    }

    var stage: Stage = .receiving
    /// `nil` until the source reports how much there is to load, for example from iCloud.
    private(set) var fraction: Double?
    private var loading: Progress?
    private var observation: NSKeyValueObservation?

    func receive(_ inputItems: [Any], onStored: @escaping () -> Void) {
        guard let inbox = SharedImportInbox.shared else {
            stage = .failed("Sharing isn’t available in this copy of MB Converter. Open the app and choose the file there instead.")
            return
        }
        let attachments = inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        guard let (provider, type) = attachments.lazy.compactMap({ provider in
            Self.mediaType(of: provider).map { (provider, $0) }
        }).first else {
            stage = .failed("MB Converter can open photos, videos and audio files.")
            return
        }

        // The provided file disappears when this closure returns, so it is copied right here.
        let progress = provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
            let failure: String?
            do {
                guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                try inbox.store(url)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            Task { @MainActor in
                guard let self, self.loading?.isCancelled != true else {
                    inbox.clear()
                    return
                }
                self.observation = nil
                if let failure { self.stage = .failed(failure) } else { onStored() }
            }
        }
        loading = progress
        observation = progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.isIndeterminate ? nil : progress.fractionCompleted
            Task { @MainActor in self?.fraction = fraction }
        }
    }

    func cancel() {
        loading?.cancel()
        observation = nil
    }

    /// The first media type the source offers, which is the one it prefers.
    private static func mediaType(of provider: NSItemProvider) -> String? {
        provider.registeredTypeIdentifiers.first { identifier in
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .audiovisualContent)
        }
    }
}

private struct ShareView: View {
    let model: ShareModel
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            content
                .multilineTextAlignment(.center)
                .padding(32)
                .frame(maxWidth: 420, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
                .navigationTitle("MB Converter")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(model.stage == .receiving ? "Cancel" : "Close", action: onClose)
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .receiving:
            VStack(spacing: 16) {
                if let fraction = model.fraction, fraction > 0, fraction < 1 {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().controlSize(.large)
                }
                Text("Preparing file…").font(.headline)
            }
        case .ready:
            ContentUnavailableView("Ready to Convert", systemImage: "checkmark.circle",
                                   description: Text("Open MB Converter to continue. If you’re editing another file, finish it first."))
        case .failed(let message):
            ContentUnavailableView("Couldn’t Open This File", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        }
    }
}
