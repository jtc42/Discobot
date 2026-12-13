#if DEBUG
import Foundation
import MusicKit
import UIKit

/// A canned recommendations feed for development: simulators (which can't sign in to Apple Music),
/// SwiftUI previews, and generating App Store screenshots.
///
/// Debug builds only. Controlled with launch arguments (read through `UserDefaults`):
/// - `-CaptureSampleFeed YES`: after a normal load, saves the raw recommendations JSON to the
///   app's Documents folder as `SampleFeed.json`, plus each item's preview links as
///   `SamplePreviews.json` (looking up tracks needs Apple Music access, which sample mode skips).
///   Copy both into `Preview Content`.
/// - `-UseSampleFeed YES`: skips Apple Music authorisation and loads the bundled `SampleFeed.json`.
///
/// The bundled file lives in `Preview Content`, a development asset folder, so it never ships.
enum SampleFeed {
    static let fileName = "SampleFeed.json"
    static let previewsFileName = "SamplePreviews.json"

    /// Whether to load the bundled sample feed instead of the user's recommendations
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "UseSampleFeed")
    }

    /// Launch options used by the App Store screenshot script.
    static var screenshotItemID: String? {
        isEnabled ? UserDefaults.standard.string(forKey: "ScreenshotItemID") : nil
    }

    private static let screenshotArtwork: UIImage? = {
        guard screenshotItemID != nil else { return nil }
        let file = URL.temporaryDirectory.appending(path: "DiscobotScreenshotArtwork.jpg")
        return UIImage(contentsOfFile: file.path)
    }()

    static func screenshotArtwork(for itemID: MusicItemID) -> UIImage? {
        itemID.rawValue == screenshotItemID ? screenshotArtwork : nil
    }

    static func screenshotProgress(for itemID: MusicItemID) -> TrackProgress? {
        guard itemID.rawValue == screenshotItemID else { return nil }
        let defaults = UserDefaults.standard
        let count = previewURLs(for: itemID).count
        let index = defaults.integer(forKey: "ScreenshotTrackIndex")
        let progress = defaults.float(forKey: "ScreenshotTrackProgress")
        guard (0..<count).contains(index), (0...1).contains(progress) else { return nil }
        return TrackProgress(index: index, count: count, progress: progress)
    }

    static func markScreenshotReady() {
        guard let token = UserDefaults.standard.string(forKey: "ScreenshotToken") else { return }
        let file = URL.temporaryDirectory.appending(path: "DiscobotScreenshotReady")
        do {
            try Data(token.utf8).write(to: file, options: .atomic)
        } catch {
            print("Couldn't mark the screenshot as ready: \(error)")
        }
    }

    /// Whether to save the live recommendations response for use as a sample feed
    static var shouldCapture: Bool {
        UserDefaults.standard.bool(forKey: "CaptureSampleFeed")
    }

    enum SampleFeedError: Error {
        case missingFile
    }

    /// Decodes the bundled sample feed.
    static func load() throws -> MusicItemCollection<MusicPersonalRecommendation> {
        guard let url = Bundle.main.url(forResource: "SampleFeed", withExtension: "json") else {
            throw SampleFeedError.missingFile
        }
        return try decode(Data(contentsOf: url))
    }

    /// Preview links for an item in the bundled sample feed.
    static func previewURLs(for id: MusicItemID) -> [URL] {
        bundledPreviews[id.rawValue] ?? []
    }

    /// Preview links keyed by item ID, loaded from the bundle on first use
    private static let bundledPreviews: [String: [URL]] = {
        guard let url = Bundle.main.url(forResource: "SamplePreviews", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let previews = try? JSONDecoder().decode([String: [URL]].self, from: data)
        else { return [:] }
        return previews
    }()

    /// Fetches the raw recommendations response and each item's preview links, and saves them to
    /// Documents, after checking the recommendations decode.
    static func capture(limit: Int = 25) async {
        do {
            let url = URL(string: "https://api.music.apple.com/v1/me/recommendations?limit=\(limit)")!
            let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
            let recommendations = try decode(response.data)

            let destination = URL.documentsDirectory.appending(path: fileName)
            try response.data.write(to: destination)
            print("Captured sample feed with \(recommendations.count) recommendation groups to \(destination.path)")

            var previews: [String: [URL]] = [:]
            for item in recommendations.flatMap(\.items) {
                if case .station = item { continue }
                if let urls = try? await PreviewCache.fetchCatalogPreviewURLs(for: item), !urls.isEmpty {
                    previews[item.id.rawValue] = urls
                }
            }
            let previewsDestination = URL.documentsDirectory.appending(path: previewsFileName)
            try JSONEncoder().encode(previews).write(to: previewsDestination)
            print("Captured preview links for \(previews.count) items to \(previewsDestination.path)")
        } catch {
            print("Failed to capture sample feed: \(error)")
        }
    }

    private static func decode(_ data: Data) throws -> MusicItemCollection<MusicPersonalRecommendation> {
        try JSONDecoder().decode(MusicItemCollection<MusicPersonalRecommendation>.self, from: data)
    }
}
#endif
