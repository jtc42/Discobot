import FluidGradient
import Observation
import SwiftUI

/// The feed's live scroll position, as a fractional page index (e.g. 2.5 is halfway between pages
/// 2 and 3). Kept in its own observable object so views that track it every frame (the background)
/// update without invalidating the whole feed.
@Observable
final class FeedScrollState {
    var position: Double = 0
    /// Lets changes to `position` animate. Off by default, so the background follows the scroll
    /// exactly; on briefly when the position jumps (e.g. after a resize) so the change eases in.
    var isSmoothing = false
}

/// The feed's backdrop: a slowly moving gradient in the current item's artwork colours,
/// crossfading to the next item's as the feed scrolls (in step with the preview audio crossfade).
struct FeedBackgroundView: View {
    let palettes: [ArtworkPalette.Background]
    let scroll: FeedScrollState
    /// How fast the gradient moves (faster while a preview is playing)
    let speed: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)

            if !palettes.isEmpty {
                // Ignore rubber-banding past either end
                let position = min(max(scroll.position, 0), Double(palettes.count - 1))
                let lowerIndex = Int(position.rounded(.down))
                let upperIndex = min(lowerIndex + 1, palettes.count - 1)
                let fraction = position - Double(lowerIndex)

                // The artwork colour underneath, so the gradient's soft edges blend into it rather
                // than the system background. Also stands in for the gradient with Reduce Motion on.
                palettes[lowerIndex].base.mix(with: palettes[upperIndex].base, by: fraction)

                if !reduceMotion {
                    // The incoming page's gradient fades in over the outgoing one. Layers are keyed by
                    // page index, so a page's gradient keeps running as it goes from incoming to
                    // current, rather than being rebuilt (and jumping) as the scroll lands.
                    ForEach(Array(Set([lowerIndex, upperIndex])).sorted(), id: \.self) { index in
                        AnimatedGradient(blobs: palettes[index].blobs, speed: speed)
                            .equatable()
                            .opacity(index == lowerIndex ? 1 : fraction)
                            .transition(.opacity)
                    }
                }
            }
        }
        // Follow the scroll exactly, unless a jump is being eased
        .transaction { [scroll] transaction in
            if !scroll.isSmoothing {
                transaction.animation = nil
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A moving gradient of shades around one colour.
///
/// Equatable so it's only updated when its colour or speed changes, not every time the scroll
/// position moves its opacity: updating `FluidGradient` restarts its animation timers.
private struct AnimatedGradient: View, Equatable {
    let blobs: [Color]
    let speed: Double

    var body: some View {
        FluidGradient(blobs: blobs, speed: speed, blur: 0.85)
    }
}

#Preview {
    let scroll = FeedScrollState()
    let palettes = [UIColor.orange, UIColor.blue].map {
        ArtworkPalette.background(for: $0.cgColor, isDark: true)
    }
    return FeedBackgroundView(palettes: palettes, scroll: scroll, speed: 0.4)
}
