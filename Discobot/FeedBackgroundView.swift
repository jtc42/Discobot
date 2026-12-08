import Observation
import SwiftUI

/// The feed's live scroll position, as a fractional page index (e.g. 2.5 is halfway between cards
/// 2 and 3). Kept in its own observable object so views that track it every frame (the background)
/// update without invalidating the whole feed.
@Observable
final class FeedScrollState {
    var position: Double = 0
}

/// A soft wash of the current card's artwork colour behind the feed, crossfading between cards as
/// the feed scrolls (in step with the preview audio crossfade).
struct FeedBackgroundView: View {
    /// Wash colour for each card, in feed order
    let colors: [Color]
    let scroll: FeedScrollState

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)

            if !colors.isEmpty {
                // Ignore rubber-banding past either end
                let position = min(max(scroll.position, 0), Double(colors.count - 1))
                let lowerIndex = Int(position.rounded(.down))
                let upperIndex = min(lowerIndex + 1, colors.count - 1)
                let fraction = position - Double(lowerIndex)

                // Blend the two colours into a single wash, rather than fading one translucent wash
                // over another: that way the colour reaches the next card's exactly as the scroll
                // lands, with no leftover layer to snap away at the end
                wash(colors[lowerIndex].mix(with: colors[upperIndex], by: fraction))
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// A subtle tint of the colour over the system background, slightly stronger at the top and
    /// settling to a darker tint (rather than plain black) at the bottom
    private func wash(_ color: Color) -> some View {
        LinearGradient(
            colors: [color.opacity(0.2), color.opacity(0.15)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

#Preview {
    let scroll = FeedScrollState()
    return FeedBackgroundView(colors: [.orange, .blue], scroll: scroll)
}
