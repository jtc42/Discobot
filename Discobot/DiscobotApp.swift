//
//  DiscobotApp.swift
//  Discobot
//
//  Created by Joel Collins on 11/03/2023.
//

import SwiftUI

@main
struct DiscobotApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                #if DEBUG
                .preferredColorScheme(SampleFeed.screenshotItemID == nil ? nil : .dark)
                #endif
        }
    }
}
