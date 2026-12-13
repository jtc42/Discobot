import SwiftUI

/// Playback position within an item's preview tracks.
struct TrackProgress: Equatable {
    /// Index of the track playing (equal to `count` once every track has played)
    var index = 0
    /// Number of preview tracks, or 0 if not yet known
    var count = 0
    /// Progress through the current track, from 0 to 1
    var progress: Float = 0
}

/// Stories-style progress: one segment per preview track, filled as each track plays.
///
/// Long track lists are shown a page of segments at a time, so segments never get too thin.
struct TrackProgressView: View {
    let state: TrackProgress
    let color: Color
    let trackColor: Color

    /// Most segments shown at once
    private static let maxSegments = 12

    var body: some View {
        // Show a single empty segment until the track count is known
        let count = max(state.count, 1)
        let page = min(state.index, count - 1) / Self.maxSegments
        let firstTrack = page * Self.maxSegments
        let segmentCount = min(Self.maxSegments, count - firstTrack)

        HStack(spacing: 4) {
            ForEach(0..<segmentCount, id: \.self) { offset in
                segment(fill: fill(forTrack: firstTrack + offset))
            }
        }
        .frame(height: 4)
        // Progress updates arrive every 0.25s, so animate linearly between them for a smooth fill
        .animation(.linear(duration: 0.25), value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private func segment(fill: CGFloat) -> some View {
        Capsule()
            .fill(trackColor)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule()
                        .fill(color)
                        .frame(width: geometry.size.width * fill)
                }
            }
    }

    private func fill(forTrack track: Int) -> CGFloat {
        if track < state.index {
            return 1
        } else if track == state.index {
            return CGFloat(state.progress)
        } else {
            return 0
        }
    }

    private var accessibilityLabel: String {
        guard state.count > 0 else { return "Preview" }
        let track = min(state.index + 1, state.count)
        return "Preview track \(track) of \(state.count)"
    }
}

#Preview {
    VStack(spacing: 24) {
        TrackProgressView(state: TrackProgress(index: 2, count: 8, progress: 0.4), color: .white, trackColor: .gray)
        TrackProgressView(state: TrackProgress(index: 14, count: 40, progress: 0.7), color: .white, trackColor: .gray)
        TrackProgressView(state: TrackProgress(), color: .white, trackColor: .gray)
    }
    .padding()
    .background(.black)
}
