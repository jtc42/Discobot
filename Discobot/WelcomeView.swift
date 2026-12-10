/*
 WelcomeView.swift
 Discobot

 Created by Joel Collins on 19/03/2023.

 Copyright © 2021 Apple Inc.

 Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
 */

import FluidGradient
import MusicKit
import SwiftUI

// MARK: - Welcome view

/// `WelcomeView` is a view that introduces to users the purpose of the MusicAlbums app,
/// and demonstrates best practices for requesting user consent for an app to get access to
/// Apple Music data.
///
/// Present this view as a sheet using the convenience `.welcomeSheet()` modifier.
struct WelcomeView: View {
    // MARK: - Properties
    
    /// The current authorization status of MusicKit.
    @Binding var musicAuthorizationStatus: MusicAuthorization.Status
    
    /// Opens a URL using the appropriate system service.
    @Environment(\.openURL) private var openURL

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    // MARK: - View
    
    /// A declaration of the UI that this view presents.
    var body: some View {
        ZStack {
            FluidGradient(blobs: self.backgroundColors,
                          speed: 0.1,
                          blur: 0.9)
                .ignoresSafeArea()
                .background(Color(cgColor: primaryColor))
            VStack(spacing: 0) {
                Spacer()

                // Hero symbol, gently animated
                Image(systemName: "waveform")
                    .font(.system(size: 88, weight: .medium))
                    .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: !reduceMotion)
                    .foregroundStyle(.white)
                    .shadow(radius: 8)
                    .padding(.bottom, 32)
                    .accessibilityHidden(true)

                Text(LocalizedStringKey("title"))
                    .font(.largeTitle.bold())
                    .shadow(radius: 2)
                    .padding(.bottom, 12)
                explanatoryText
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.center)
                    .shadow(radius: 1)
                    .padding(.horizontal, 32)
                if let secondaryExplanatoryText = self.secondaryExplanatoryText {
                    secondaryExplanatoryText
                        .font(.body.weight(.medium))
                        .multilineTextAlignment(.center)
                        .shadow(radius: 1)
                        .padding(.horizontal, 32)
                        .padding(.top, 12)
                }

                Spacer()

                // Primary action pinned to the bottom, like the system's own onboarding screens
                if musicAuthorizationStatus == .notDetermined || musicAuthorizationStatus == .denied {
                    actionButton
                        .padding(.horizontal, 24)
                        .padding(.bottom, 16)
                }
            }
            .foregroundStyle(.white)
            .colorScheme(.dark)
        }
    }
    
    /// Continue / Open Settings, as a full-width white prominent glass button
    private var actionButton: some View {
        Button {
            handleButtonPressed()
        } label: {
            buttonText
                .font(.body.bold())
                // Not the accent colour: this view is forced dark, where the accent is white
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .tint(.white)
        .controlSize(.large)
    }

    private let primaryColor = CGColor(red: 255.0 / 255.0, green: 45.0 / 255.0, blue: 85.0 / 255.0, alpha: 1.0)
    
    private var backgroundColors: [Color] {
        let colors: [UIColor] =
            [
                UIColor(cgColor: primaryColor).shiftHSB(hueBy: 0.2, saturationBy: 0.2, brightnessBy: -0.1),
                UIColor(cgColor: primaryColor).shiftHSB(hueBy: 0.05, saturationBy: -0.1, brightnessBy: 0.0),
                UIColor(cgColor: primaryColor).shiftHSB(hueBy: -0.05, saturationBy: 0.1, brightnessBy: 0.0),
                UIColor(cgColor: primaryColor).shiftHSB(hueBy: -0.2, saturationBy: 0.2, brightnessBy: 0.1),
            ]
        
        return colors.map { uiColor in
            Color(cgColor: uiColor.cgColor)
        }
    }
    
    /// Constructs a gradient to use as the view background.
    private var gradient: some View {
        return LinearGradient(
            gradient: Gradient(colors: backgroundColors),
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .flipsForRightToLeftLayoutDirection(false)
        .ignoresSafeArea()
    }
    
    /// Provides text that explains how to use the app according to the authorization status.
    private var explanatoryText: Text {
        let explanatoryText: Text
        switch musicAuthorizationStatus {
            case .restricted:
                explanatoryText = Text(LocalizedStringKey("musicAuthorizationStatus.restricted"))
            default:
                explanatoryText = Text(LocalizedStringKey("musicAuthorizationStatus"))
        }
        return explanatoryText
    }
    
    /// Provides additional text that explains how to get access to Apple Music
    /// after previously denying authorization.
    private var secondaryExplanatoryText: Text? {
        var secondaryExplanatoryText: Text?
        switch musicAuthorizationStatus {
            case .denied:
                secondaryExplanatoryText = Text(LocalizedStringKey("musicAuthorizationStatus.denied"))
            default:
                break
        }
        return secondaryExplanatoryText
    }
    
    /// A button that the user taps to continue using the app according to the current
    /// authorization status.
    private var buttonText: Text {
        let buttonText: Text
        switch musicAuthorizationStatus {
            case .notDetermined:
                buttonText = Text(LocalizedStringKey("continue"))
            case .denied:
                buttonText = Text(LocalizedStringKey("openSettings"))
            default:
                fatalError("No button should be displayed for current authorization status: \(musicAuthorizationStatus).")
        }
        return buttonText
    }
    
    // MARK: - Methods
    
    /// Allows the user to authorize Apple Music usage when tapping the Continue/Open Setting button.
    private func handleButtonPressed() {
        switch musicAuthorizationStatus {
            case .notDetermined:
                Task { @MainActor in
                    let musicAuthorizationStatus = await MusicAuthorization.request()
                    update(with: musicAuthorizationStatus)
                }
            case .denied:
                if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settingsURL)
                }
            default:
                fatalError("No button should be displayed for current authorization status: \(musicAuthorizationStatus).")
        }
    }
    
    /// Safely updates the `musicAuthorizationStatus` property on the main thread.
    @MainActor
    private func update(with musicAuthorizationStatus: MusicAuthorization.Status) {
        withAnimation {
            self.musicAuthorizationStatus = musicAuthorizationStatus
        }
    }
    
    // MARK: - Presentation coordinator
    
    /// A presentation coordinator to use in conjuction with `SheetPresentationModifier`.
    class PresentationCoordinator: ObservableObject {
        static let shared = PresentationCoordinator()
        
        private init() {
            var authorizationStatus = MusicAuthorization.currentStatus
            #if DEBUG
            // Debug-only: force the welcome screen for testing by launching with the argument
            // `-DebugWelcomeStatus notDetermined` (Continue button) or `-DebugWelcomeStatus denied`
            // (Open Settings). Launch arguments are readable through UserDefaults.
            switch UserDefaults.standard.string(forKey: "DebugWelcomeStatus") {
            case "notDetermined": authorizationStatus = .notDetermined
            case "denied": authorizationStatus = .denied
            default:
                // The sample feed needs no Apple Music access, so skip the welcome screen
                if SampleFeed.isEnabled {
                    authorizationStatus = .authorized
                }
            }
            #endif
            musicAuthorizationStatus = authorizationStatus
            isWelcomeViewPresented = (authorizationStatus != .authorized)
        }
        
        @Published var musicAuthorizationStatus: MusicAuthorization.Status {
            didSet {
                isWelcomeViewPresented = (musicAuthorizationStatus != .authorized)
            }
        }
        
        @Published var isWelcomeViewPresented: Bool
    }
    
    // MARK: - Sheet presentation modifier
    
    /// A view modifier that changes the presentation and dismissal behavior of the welcome view.
    fileprivate struct SheetPresentationModifier: ViewModifier {
        @StateObject private var presentationCoordinator = PresentationCoordinator.shared
        
        func body(content: Content) -> some View {
            content
                .sheet(isPresented: $presentationCoordinator.isWelcomeViewPresented) {
                    WelcomeView(musicAuthorizationStatus: $presentationCoordinator.musicAuthorizationStatus)
                        .interactiveDismissDisabled()
                }
        }
    }
}

// MARK: - View extension

/// Allows the addition of the`welcomeSheet` view modifier to the top-level view.
extension View {
    func welcomeSheet() -> some View {
        modifier(WelcomeView.SheetPresentationModifier())
    }
}

// MARK: - Previews

struct WelcomeView_Previews: PreviewProvider {
    static var previews: some View {
        WelcomeView(musicAuthorizationStatus: .constant(.notDetermined))
    }
}
