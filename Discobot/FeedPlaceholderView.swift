import SwiftUI

/// Placeholder cards shown while the feed loads, laid out like the real feed (current card plus
/// the peeking next one) so the content appears in place rather than jumping in.
struct FeedPlaceholderView: View {
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let cardSpacing: CGFloat
    let topInset: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Two cards overflow the screen, so pin them to the top of the available space and crop the
        // rest (a flexible frame would grow to fit them instead, centring the stack)
        Color.clear
            .overlay(alignment: .top) {
                VStack(spacing: cardSpacing) {
                    // The first layout pass can report a tiny size, so never go negative
                    PlaceholderCard(height: max(cardHeight, 0))
                    PlaceholderCard(height: max(cardHeight, 0))
                }
                .frame(width: max(cardWidth, 0))
                .padding(.top, topInset)
                // Keep layout out of the pulse's animated transactions, so when the real size arrives
                // the cards snap into place rather than visibly growing into each other
                .transaction { $0.animation = nil }
            }
            .clipped()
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

/// A card-shaped placeholder matching `FeedItemCardView`'s layout.
private struct PlaceholderCard: View {
    let height: CGFloat

    private let fill = Color(uiColor: .secondarySystemFill)

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                // Artwork
                Rectangle()
                    .fill(fill)
                    .frame(height: geometry.size.width)

                VStack(alignment: .leading, spacing: 16) {
                    // Track progress
                    Capsule().fill(fill).frame(height: 4)
                        .padding(.vertical, 16)
                    // Recommendation source
                    Capsule().fill(fill).frame(width: 120, height: 10)
                    // Title and artist
                    VStack(alignment: .leading, spacing: 10) {
                        Capsule().fill(fill).frame(width: geometry.size.width * 0.6, height: 16)
                        Capsule().fill(fill).frame(width: geometry.size.width * 0.4, height: 12)
                    }
                    .padding(.top, 8)

                    Spacer()

                    // Open and Play buttons
                    HStack {
                        Capsule().fill(fill).frame(height: 34)
                        Capsule().fill(fill).frame(height: 34)
                    }
                }
                .padding(20)
            }
            .background(Color(uiColor: .tertiarySystemFill))
            .clipShape(.rect(cornerRadius: cardCornerRadius, style: .continuous))
        }
        .frame(height: height)
    }
}

#Preview {
    FeedPlaceholderView(cardWidth: 378, cardHeight: 680, cardSpacing: 14, topInset: 12)
        .background(.black)
}
