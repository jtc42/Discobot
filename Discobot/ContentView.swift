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
                    filterButton("Albums", systemImage: "square.stack", isOn: $albumsOn)
                    filterButton("Playlists", systemImage: "music.note.list", isOn: $playlistsOn)
                    filterButton("Stations", systemImage: "dot.radiowaves.left.and.right", isOn: $stationsOn)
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

    /// A toolbar button that toggles a content filter. Selected filters use the primary label colour,
    /// deselected ones a muted tertiary colour, so the state is clear without a background highlight.
    private func filterButton(_ title: String, systemImage: String, isOn: Binding<Bool>) -> some View {
        Button(title, systemImage: systemImage) {
            isOn.wrappedValue.toggle()
        }
        .tint(isOn.wrappedValue ? Color.primary : Color(uiColor: .tertiaryLabel))
        // Plain buttons don't expose their on/off state, so tell VoiceOver explicitly
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isOn.wrappedValue)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
