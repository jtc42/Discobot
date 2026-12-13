# Discobot

That Spotify UI everyone hated, but for Apple Music, using SwiftUI.

<p float="left">
  <img src="Resources/readme-screenshots/01.jpg" alt="Your Essentials playlist in Discobot" width="180" />
  <img src="Resources/readme-screenshots/02.jpg" alt="Ninja Tuna by Mr. Scruff in Discobot" width="180" />
  <img src="Resources/readme-screenshots/03.jpg" alt="Infinite Health by Tycho in Discobot" width="180" />
</p>

## Why?

In 2023 Spotify launched their [new feed design](https://newsroom.spotify.com/2023-03-08/new-home-page-scroll-clips-previews/), to [almost universal dislike](https://piunikaweb.com/2023/04/14/new-spotify-home-page-ui-on-android-and-ios-faces-backlash/). Almost.

Turns out I quite like it, which is particularly funny because I don't really use Spotify much. I generally prefer Apple Music.

Discobot is essentially a standalone app providing something a bit like the new Spotify feed, but based on your Apple Music recommendations. It provides previews of albums and playlists as you scroll, and allows you to quickly open or start playing items in the Apple Music app.

## Features

* Supports albums and playlists from your Apple Music personal recommendations
* Plays previews from the iTunes store as you scroll
* Integrates with the Apple Music app and player
* Animated card backgrounds for the aesthetic
* Supports system light and dark modes

## App Store screenshots

With the iPhone 18 Pro, iPhone 18 Pro Max, and iPhone Duo simulators installed in Xcode, switch the Duo to its inner display in Simulator. Run this from the repository root.

```sh
python3 Scripts/capture-app-store-screenshots.py
```

The script builds Discobot in Debug, launches it with `-UseSampleFeed YES`, and captures Your Essentials, Ninja Tuna, Infinite Health, Atmospheres, and Life on Planet B. Albums and playlists are enabled. Each card has its own fixed preview track and progress, consistent across devices.

The JPEGs go into device folders under `AppStoreScreenshots-<timestamp>`. Screenshot launches use Dark Mode. Use `--device duo` to capture only the Duo or `--output <folder>` to choose a destination.

Run `bash Scripts/resize-readme-screenshots.sh` to refresh the README images from the first three standard iPhone captures in `Resources/Store Screenshots/iphone`.

## Todo list

- [x] Add playlist/album filter 
- [x] Add an app icon
- [x] Publish to the App Store
- [ ] Button to quickly add items to your library
- [ ] Button to quickly add to a "Listen Later" playlist
