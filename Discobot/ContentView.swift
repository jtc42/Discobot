//
//  ContentView.swift
//  Discobot
//
//  Created by Joel Collins on 11/03/2023.
//

import SwiftUI

struct ContentView: View {
    @State var albumsOn = UserDefaults.standard.valueExists(forKey: "albumsOn") ? UserDefaults.standard.bool(forKey: "albumsOn") : true
    @State var playlistsOn = UserDefaults.standard.valueExists(forKey: "playlistsOn") ? UserDefaults.standard.bool(forKey: "playlistsOn") : true
    @State var stationsOn = UserDefaults.standard.valueExists(forKey: "stationsOn") ? UserDefaults.standard.bool(forKey: "stationsOn") : false

    var body: some View {
        NavigationStack {
            FeedView(
                albumsOn: $albumsOn,
                playlistsOn: $playlistsOn,
                stationsOn: $stationsOn
            )
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    FilterButton(title: "Albums", systemImage: "square.stack", isOn: $albumsOn)
                    FilterButton(title: "Playlists", systemImage: "music.note.list", isOn: $playlistsOn)
                    FilterButton(title: "Stations", systemImage: "dot.radiowaves.left.and.right", isOn: $stationsOn)
                }
            }
        }
        .onChange(of: albumsOn) {
            UserDefaults.standard.set(albumsOn, forKey: "albumsOn")
        }
        .onChange(of: playlistsOn) {
            UserDefaults.standard.set(playlistsOn, forKey: "playlistsOn")
        }
        .onChange(of: stationsOn) {
            UserDefaults.standard.set(stationsOn, forKey: "stationsOn")
        }
        // Display the welcome view when appropriate.
        .welcomeSheet()
    }
}

/// A toolbar button that toggles a content filter. Selected filters use the primary label colour,
/// deselected ones a muted tertiary colour, so the state is clear without a background highlight.
private struct FilterButton: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool

    /// Incremented each time the filter is switched on, so only enabling bounces the icon
    @State private var enableCount = 0

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            // A custom label (rather than Button(_:systemImage:)) keeps the icon in SwiftUI so
            // the symbol effect applies in the toolbar
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: enableCount)
        }
        .tint(isOn ? Color.primary : Color(uiColor: .tertiaryLabel))
        // Switching off is quieter: just a quick fade to the muted colour
        .animation(.easeOut(duration: 0.2), value: isOn)
        .onChange(of: isOn) { _, newValue in
            if newValue {
                enableCount += 1
            }
        }
        .accessibilityLabel(title)
        // Plain buttons don't expose their on/off state, so tell VoiceOver explicitly
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isOn)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
