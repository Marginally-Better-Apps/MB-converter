import ImageIO
import SwiftUI
import UIKit

/// Plays a GIF frame by frame, so long ones never have to fit in memory at once.
@MainActor
final class ImageAnimation {
    private final class Playback { var isStopped = false }

    private var playback: Playback?
    private var url: URL?

    /// Shows each frame of `url` in `imageView`, looping until stopped. Repeated calls for the same file keep playing.
    func play(_ url: URL, in imageView: UIImageView) {
        guard url != self.url else { return }
        stop()
        let playback = Playback()
        self.playback = playback
        self.url = url
        let options = [kCGImageAnimationLoopCount: Double.infinity] as CFDictionary
        CGAnimateImageAtURLWithBlock(url as CFURL, options) { [weak imageView] _, frame, stop in
            guard !playback.isStopped, let imageView else {
                stop.pointee = true
                return
            }
            imageView.image = UIImage(cgImage: frame)
        }
    }

    func stop() {
        playback?.isStopped = true
        playback = nil
        url = nil
    }
}

/// Covers a GIF's still preview with the moving one.
struct AnimatedImageView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        // SwiftUI sizes the view; the picture's own size must not push the layout around.
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            imageView.setContentCompressionResistancePriority(.defaultLow, for: axis)
            imageView.setContentHuggingPriority(.defaultLow, for: axis)
        }
        return imageView
    }

    func updateUIView(_ imageView: UIImageView, context: Context) {
        context.coordinator.play(url, in: imageView)
    }

    static func dismantleUIView(_ imageView: UIImageView, coordinator: ImageAnimation) {
        coordinator.stop()
    }

    func makeCoordinator() -> ImageAnimation { ImageAnimation() }
}
