import SwiftUI

/// Placeholder content shown while the feed loads, laid out like a feed page (artwork, info and
/// buttons, with room for the next page button) so the content appears in place rather than jumping in.
struct FeedPlaceholderView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let fill = Color(uiColor: .secondarySystemFill)

    var body: some View {
        GeometryReader { geometry in
            // Mirrors the feed page's tall layout: a 20pt margin, and room for the info below the artwork
            let width = max(geometry.size.width - 40, 0)
            let artworkSide = max(min(width, 600, geometry.size.height - 40 - 260 - 44), 0)
            let infoWidth = min(width, max(artworkSide, 340))

            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(fill)
                    .frame(width: artworkSide, height: artworkSide)

                VStack(alignment: .leading, spacing: 16) {
                    // Track progress
                    Capsule().fill(fill).frame(height: 4)
                        .padding(.vertical, 16)
                    // Recommendation source
                    Capsule().fill(fill).frame(width: 120, height: 10)

                    Spacer(minLength: 8)

                    // Title and artist
                    VStack(alignment: .leading, spacing: 10) {
                        Capsule().fill(fill).frame(width: infoWidth * 0.6, height: 16)
                        Capsule().fill(fill).frame(width: infoWidth * 0.4, height: 12)
                    }

                    Spacer(minLength: 0)

                    // Open and Play buttons
                    HStack {
                        Capsule().fill(fill).frame(height: 34)
                        Capsule().fill(fill).frame(height: 34)
                    }
                }
                .frame(width: infoWidth, height: 260)
            }
            // Leave room for the next page button below, as the feed does
            .padding(.bottom, 44)
            .frame(width: geometry.size.width, height: geometry.size.height)
            // Keep layout out of the pulse's animated transactions, so when the real size arrives
            // the content snaps into place rather than visibly growing
            .transaction { $0.animation = nil }
        }
        // A gentle pulse signals loading; held steady when Reduce Motion is on
        .phaseAnimator(reduceMotion ? [1.0] : [1.0, 0.5]) { content, opacity in
            content.opacity(opacity)
        } animation: { _ in
            .easeInOut(duration: 0.9)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading recommendations")
    }
}

#Preview {
    FeedPlaceholderView()
}
